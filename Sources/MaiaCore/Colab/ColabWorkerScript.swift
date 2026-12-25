import Foundation

/// Generates the self-contained, loopback-only (`127.0.0.1:8090`) Python worker script uploaded to a
/// user's Google Colab VM over `colab upload` and reached strictly via `127.0.0.1` SSH port forwarding.
///
/// Security & ToS invariants:
/// - Binds ONLY to `127.0.0.1` (never `0.0.0.0`, never ngrok/Cloudflared/public proxies).
/// - Requires a constant-time verified 256-bit per-session `Authorization: Bearer <token>` on every route.
/// - Validates all Hugging Face repository IDs against a strict regex (zero shell injection).
/// - Implements MaiaChat Desktop's exact OpenAI + Remote GPU Media contract:
///   `GET /v1/models`, `GET /v1/status`, `POST /v1/chat/completions` (streaming SSE & non-streaming),
///   `POST /v1/images/generations` (PNG base64), `POST /v1/videos`, `GET /v1/videos/{id}`,
///   `GET /v1/videos/{id}/content`, `POST /v1/videos/{id}/cancel`,
///   plus `/v1/colab/models/load`, `/v1/colab/models/jobs/{id}`, `/v1/colab/drive/sync`, `/v1/colab/exec`.
public enum ColabWorkerScript {
    public static let remoteScriptPath = "/content/.maia_colab_worker.py"
    public static let remoteEnvPath = "/content/.maia_colab_env.json"
    public static let remoteLogPath = "/content/.maia_colab_worker.log"
    public static let remotePort = 8090
    public static let internalVLLMPort = 8000

    public static let source: String = #"""
#!/usr/bin/env python3
"""MaiaChat Google Colab Loopback Worker (127.0.0.1 only)."""

import base64
import gc
import hmac
import http.client
import io
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = "127.0.0.1"
PORT = int(os.environ.get("MAIA_COLAB_PORT", "8090"))
VLLM_PORT = int(os.environ.get("MAIA_VLLM_PORT", "8000"))
ENV_FILE = os.environ.get("MAIA_COLAB_ENV_FILE", "/content/.maia_colab_env.json")

REPO_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,78}/[A-Za-z0-9][A-Za-z0-9._-]{0,78}$")
JOB_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
SIZE_RE = re.compile(r"^(\d{2,4})x(\d{2,4})$")


def load_config():
    cfg = {}
    if os.path.exists(ENV_FILE):
        with open(ENV_FILE, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
    token = os.environ.get("MAIA_COLAB_TOKEN") or cfg.get("token") or ""
    if not token:
        raise RuntimeError("MAIA_COLAB_TOKEN missing; refusing to start unauthenticated worker.")
    cfg["token"] = token
    hf_token = os.environ.get("HF_TOKEN") or cfg.get("hf_token") or ""
    if hf_token:
        os.environ["HF_TOKEN"] = hf_token
        os.environ["HUGGING_FACE_HUB_TOKEN"] = hf_token
    os.environ["HF_HUB_ENABLE_HF_TRANSFER"] = "1"
    storage_mode = cfg.get("storage_mode", "ephemeral")
    drive_folder = re.sub(r"[^A-Za-z0-9_-]", "", str(cfg.get("drive_folder", "MaiaChat-Models"))) or "MaiaChat-Models"
    drive_root = os.path.join("/content/drive/MyDrive", drive_folder)
    if storage_mode == "google_drive" and os.path.isdir("/content/drive/MyDrive"):
        os.makedirs(drive_root, exist_ok=True)
        cache_dir = os.path.join(drive_root, "hf-cache")
        os.makedirs(cache_dir, exist_ok=True)
        os.environ["HF_HOME"] = cache_dir
        os.environ["HUGGINGFACE_HUB_CACHE"] = os.path.join(cache_dir, "hub")
        cfg["resolved_cache_dir"] = cache_dir
        cfg["drive_models_dir"] = drive_root
    else:
        cache_dir = os.environ.get("MAIA_HF_CACHE_DIR", "/content/hf-cache")
        os.makedirs(cache_dir, exist_ok=True)
        os.environ["HF_HOME"] = cache_dir
        os.environ["HUGGINGFACE_HUB_CACHE"] = os.path.join(cache_dir, "hub")
        cfg["resolved_cache_dir"] = cache_dir
        cfg["drive_models_dir"] = drive_root if os.path.isdir("/content/drive/MyDrive") else None
    return cfg


def is_valid_repo(repo_id):
    return isinstance(repo_id, str) and bool(REPO_RE.match(repo_id.strip())) and ".." not in repo_id


def parse_size(size_str, default=(1024, 1024)):
    if not isinstance(size_str, str):
        return default
    m = SIZE_RE.match(size_str.strip())
    if not m:
        return default
    w = max(256, min(2048, int(m.group(1))))
    h = max(256, min(2048, int(m.group(2))))
    return (w - (w % 8), h - (h % 8))


def query_gpu_info():
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=name,memory.used,memory.total", "--format=csv,noheader,nounits"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=3,
        ).strip()
        if out:
            line = out.splitlines()[0]
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 3:
                return parts[0], int(float(parts[1])), int(float(parts[2]))
    except Exception:
        pass
    return "CPU Runtime", 0, 0


def list_cached_hf_repos(cache_dir):
    hub = os.path.join(cache_dir, "hub")
    if not os.path.isdir(hub):
        return []
    repos = []
    try:
        for name in sorted(os.listdir(hub)):
            if name.startswith("models--"):
                raw = name[len("models--"):]
                repos.append(raw.replace("--", "/", 1))
    except Exception:
        pass
    return repos


class WorkerState:
    def __init__(self, cfg):
        self.cfg = cfg
        self.token = cfg["token"]
        self.started_at = time.time()
        self.lock = threading.RLock()
        self.gpu_lock = threading.Lock()
        self.active_requests = 0

        self.workload_mode = cfg.get("workload_mode", "all_in_one")
        self.llm_backend = cfg.get("llm_backend", "vllm")
        self.chat_model = cfg.get("chat_model") or ""
        self.image_model = cfg.get("image_model") or ""
        self.video_model = cfg.get("video_model") or ""

        self.vllm_proc = None
        self.vllm_ready = False
        self.vllm_model = None
        self.vllm_error = None

        self.tf_model = None
        self.tf_tokenizer = None
        self.tf_model_id = None

        self.image_pipe = None
        self.image_pipe_id = None
        self.video_pipe = None
        self.video_pipe_id = None

        self.video_jobs = {}
        self.download_jobs = {}

    def verify_bearer(self, auth_header):
        if not auth_header or not auth_header.startswith("Bearer "):
            return False
        provided = auth_header[7:]
        return hmac.compare_digest(provided.encode("utf-8"), self.token.encode("utf-8"))

    def is_drive_mounted(self):
        return os.path.isdir("/content/drive/MyDrive")

    def list_models(self):
        rows = []
        with self.lock:
            if self.workload_mode in ("all_in_one", "chat_coding") and is_valid_repo(self.chat_model):
                rows.append({
                    "id": self.chat_model,
                    "object": "model",
                    "modality": "chat",
                    "capabilities": ["chat"],
                    "status": "ready" if (self.vllm_ready or self.tf_model_id == self.chat_model or self.llm_backend == "transformers") else "loading",
                })
            if self.workload_mode in ("all_in_one", "media") and is_valid_repo(self.image_model):
                rows.append({
                    "id": self.image_model,
                    "object": "model",
                    "modality": "images",
                    "capabilities": ["images"],
                    "status": "ready",
                })
            if self.workload_mode in ("all_in_one", "media") and is_valid_repo(self.video_model):
                rows.append({
                    "id": self.video_model,
                    "object": "model",
                    "modality": "videos",
                    "capabilities": ["videos"],
                    "status": "ready",
                })
        return rows

    def status_payload(self):
        gpu_name, used_mb, total_mb = query_gpu_info()
        with self.lock:
            active_video = sum(1 for j in self.video_jobs.values() if j["status"] in ("queued", "in_progress"))
            active_dl = sum(1 for j in self.download_jobs.values() if j["status"] in ("queued", "downloading", "loading"))
            cached = list_cached_hf_repos(self.cfg["resolved_cache_dir"])
            drive_dir = self.cfg.get("drive_models_dir")
            if drive_dir and os.path.isdir(os.path.join(drive_dir, "hf-cache")):
                for r in list_cached_hf_repos(os.path.join(drive_dir, "hf-cache")):
                    if r not in cached:
                        cached.append(r)
            return {
                "ok": True,
                "gpuName": gpu_name,
                "vramUsedMB": used_mb,
                "vramTotalMB": total_mb,
                "activeRequests": self.active_requests,
                "activeVideoJobs": active_video,
                "activeDownloadJobs": active_dl,
                "loadedChatModel": self.vllm_model or self.tf_model_id or (self.chat_model if self.workload_mode in ("all_in_one", "chat_coding") else None),
                "loadedImageModel": self.image_pipe_id or (self.image_model if self.workload_mode in ("all_in_one", "media") else None),
                "loadedVideoModel": self.video_pipe_id or (self.video_model if self.workload_mode in ("all_in_one", "media") else None),
                "driveMounted": self.is_drive_mounted(),
                "driveModelsDir": drive_dir,
                "cachedModels": cached[:200],
                "uptimeSeconds": int(max(0, time.time() - self.started_at)),
            }

    def release_diffusion_vram(self):
        self.image_pipe = None
        self.image_pipe_id = None
        self.video_pipe = None
        self.video_pipe_id = None
        gc.collect()
        try:
            import torch
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
        except Exception:
            pass

    def stop_vllm(self):
        proc = self.vllm_proc
        self.vllm_proc = None
        self.vllm_ready = False
        self.vllm_model = None
        if proc and proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=8)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
        gc.collect()
        try:
            import torch
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
        except Exception:
            pass

    def release_llm_vram_if_needed(self):
        _, _, total_mb = query_gpu_info()
        # Keep vLLM resident only on very large cards (>= 76 GB) when running small image models;
        # on smaller cards or video renders, cleanly release LLM VRAM before diffusion.
        if total_mb < 76000:
            self.stop_vllm()
            self.tf_model = None
            self.tf_tokenizer = None
            self.tf_model_id = None
            gc.collect()
            try:
                import torch
                if torch.cuda.is_available():
                    torch.cuda.empty_cache()
            except Exception:
                pass

    def ensure_package(self, import_name, pip_packages):
        try:
            __import__(import_name)
            return True
        except Exception:
            pass
        installer = shutil.which("uv")
        cmd = [installer, "pip", "install", "--system", "-q"] + pip_packages if installer else [sys.executable, "-m", "pip", "install", "-q"] + pip_packages
        try:
            subprocess.check_call(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return True
        except Exception:
            return False

    def start_chat_backend_async(self, repo_id):
        if not is_valid_repo(repo_id):
            return
        with self.lock:
            self.chat_model = repo_id
        threading.Thread(target=self._boot_chat_backend, args=(repo_id,), daemon=True).start()

    def _boot_chat_backend(self, repo_id):
        with self.gpu_lock:
            self.release_diffusion_vram()
            self.stop_vllm()
            self.vllm_error = None

            if self.llm_backend == "vllm":
                has_vllm = self.ensure_package("vllm", ["vllm", "hf_transfer"])
                if has_vllm:
                    _, _, total_mb = query_gpu_info()
                    util = "0.86" if total_mb < 76000 else "0.75"
                    cmd = [
                        sys.executable, "-m", "vllm.entrypoints.openai.api_server",
                        "--model", repo_id,
                        "--served-model-name", repo_id,
                        "--host", "127.0.0.1",
                        "--port", str(VLLM_PORT),
                        "--gpu-memory-utilization", util,
                        "--enable-auto-tool-choice",
                        "--tool-call-parser", "hermes",
                        "--trust-remote-code",
                    ]
                    log_fh = open("/content/.maia_vllm.log", "ab")
                    proc = subprocess.Popen(cmd, stdout=log_fh, stderr=subprocess.STDOUT, env=os.environ.copy())
                    self.vllm_proc = proc
                    deadline = time.time() + 900
                    while time.time() < deadline:
                        if proc.poll() is not None:
                            self.vllm_error = "vLLM exited during startup; falling back to Transformers."
                            break
                        try:
                            with urllib.request.urlopen(f"http://127.0.0.1:{VLLM_PORT}/v1/models", timeout=2) as resp:
                                if resp.status == 200:
                                    self.vllm_ready = True
                                    self.vllm_model = repo_id
                                    return
                        except Exception:
                            time.sleep(2)
                    if not self.vllm_ready:
                        self.stop_vllm()

            # Fallback or explicit Transformers mode
            try:
                self.ensure_package("transformers", ["transformers", "accelerate", "hf_transfer"])
                import torch
                from transformers import AutoModelForCausalLM, AutoTokenizer
                dtype = torch.bfloat16 if torch.cuda.is_available() and torch.cuda.is_bf16_supported() else (torch.float16 if torch.cuda.is_available() else torch.float32)
                tok = AutoTokenizer.from_pretrained(repo_id, trust_remote_code=True)
                mdl = AutoModelForCausalLM.from_pretrained(
                    repo_id,
                    torch_dtype=dtype,
                    device_map="auto" if torch.cuda.is_available() else None,
                    trust_remote_code=True,
                )
                self.tf_tokenizer = tok
                self.tf_model = mdl
                self.tf_model_id = repo_id
            except Exception as exc:
                self.vllm_error = str(exc)

    def start_download_job(self, repo_id, modality, save_to_drive):
        job_id = "dl_" + uuid.uuid4().hex[:12]
        job = {
            "id": job_id,
            "repoID": repo_id,
            "modality": modality,
            "status": "queued",
            "message": f"Queued download for {repo_id}",
            "savedToDrive": False,
            "progress": 0.0,
        }
        with self.lock:
            self.download_jobs[job_id] = job
        threading.Thread(target=self._run_download_job, args=(job_id, repo_id, modality, save_to_drive), daemon=True).start()
        return job

    def _run_download_job(self, job_id, repo_id, modality, save_to_drive):
        try:
            with self.lock:
                self.download_jobs[job_id]["status"] = "downloading"
                self.download_jobs[job_id]["message"] = f"Downloading {repo_id} with hf_transfer..."
                self.download_jobs[job_id]["progress"] = 0.15

            self.ensure_package("huggingface_hub", ["huggingface_hub", "hf_transfer"])
            from huggingface_hub import snapshot_download
            snapshot_download(repo_id=repo_id)

            saved = False
            if save_to_drive and self.is_drive_mounted() and self.cfg.get("drive_models_dir"):
                with self.lock:
                    self.download_jobs[job_id]["message"] = f"Syncing {repo_id} to Google Drive cache..."
                    self.download_jobs[job_id]["progress"] = 0.75
                saved = self.sync_cache_to_drive()

            with self.lock:
                self.download_jobs[job_id]["status"] = "loading"
                self.download_jobs[job_id]["progress"] = 0.88
                self.download_jobs[job_id]["savedToDrive"] = saved or (self.cfg.get("storage_mode") == "google_drive" and self.is_drive_mounted())
                if modality == "chat":
                    self.chat_model = repo_id
                elif modality == "image":
                    self.image_model = repo_id
                elif modality == "video":
                    self.video_model = repo_id

            if modality == "chat":
                self._boot_chat_backend(repo_id)

            with self.lock:
                self.download_jobs[job_id]["status"] = "completed"
                self.download_jobs[job_id]["progress"] = 1.0
                self.download_jobs[job_id]["message"] = f"Ready: {repo_id}"
        except Exception as exc:
            with self.lock:
                self.download_jobs[job_id]["status"] = "failed"
                self.download_jobs[job_id]["message"] = str(exc)[:300]

    def sync_cache_to_drive(self):
        drive_dir = self.cfg.get("drive_models_dir")
        if not drive_dir or not self.is_drive_mounted():
            return False
        src = os.path.join(self.cfg["resolved_cache_dir"], "hub")
        dst = os.path.join(drive_dir, "hf-cache", "hub")
        if os.path.abspath(src) == os.path.abspath(dst):
            return True
        if not os.path.isdir(src):
            return False
        os.makedirs(dst, exist_ok=True)
        shutil.copytree(src, dst, dirs_exist_ok=True)
        return True

    def generate_image_png(self, model_id, prompt, width, height):
        with self.gpu_lock:
            self.release_llm_vram_if_needed()
            self.ensure_package("diffusers", ["diffusers", "transformers", "accelerate", "safetensors", "pillow", "sentencepiece"])
            import torch
            from diffusers import AutoPipelineForText2Image

            target_model = model_id if is_valid_repo(model_id) else self.image_model
            if not is_valid_repo(target_model):
                raise RuntimeError("No valid image model configured on this Colab runtime.")

            if self.image_pipe is None or self.image_pipe_id != target_model:
                self.release_diffusion_vram()
                dtype = torch.bfloat16 if torch.cuda.is_available() and torch.cuda.is_bf16_supported() else (torch.float16 if torch.cuda.is_available() else torch.float32)
                pipe = AutoPipelineForText2Image.from_pretrained(target_model, torch_dtype=dtype)
                if torch.cuda.is_available():
                    try:
                        pipe.to("cuda")
                    except Exception:
                        pipe.enable_model_cpu_offload()
                self.image_pipe = pipe
                self.image_pipe_id = target_model

            steps = 4 if ("schnell" in target_model.lower() or "turbo" in target_model.lower()) else 20
            guidance = 0.0 if ("schnell" in target_model.lower() or "turbo" in target_model.lower()) else 3.5
            result = self.image_pipe(
                prompt=prompt,
                width=width,
                height=height,
                num_inference_steps=steps,
                guidance_scale=guidance,
            )
            img = result.images[0]
            if img.size != (width, height):
                img = img.resize((width, height))
            buf = io.BytesIO()
            img.save(buf, format="PNG")
            return buf.getvalue()

    def submit_video_job(self, model_id, prompt, width, height, seconds, fps):
        job_id = "vid_" + uuid.uuid4().hex[:14]
        out_path = os.path.join(tempfile.gettempdir(), f"{job_id}.mp4")
        job = {
            "id": job_id,
            "status": "queued",
            "progress": 0.0,
            "cancelled": False,
            "output_path": out_path,
            "error": None,
        }
        with self.lock:
            self.video_jobs[job_id] = job
        threading.Thread(
            target=self._run_video_job,
            args=(job_id, model_id, prompt, width, height, seconds, fps, out_path),
            daemon=True,
        ).start()
        return {"id": job_id, "status": "queued", "progress": 0.0}

    def _run_video_job(self, job_id, model_id, prompt, width, height, seconds, fps, out_path):
        try:
            with self.lock:
                if self.video_jobs[job_id]["cancelled"]:
                    self.video_jobs[job_id]["status"] = "cancelled"
                    return
                self.video_jobs[job_id]["status"] = "in_progress"
                self.video_jobs[job_id]["progress"] = 5.0

            with self.gpu_lock:
                self.stop_vllm()
                self.tf_model = None
                self.tf_tokenizer = None
                self.tf_model_id = None
                self.image_pipe = None
                self.image_pipe_id = None
                gc.collect()

                self.ensure_package("diffusers", ["diffusers", "transformers", "accelerate", "safetensors", "imageio", "imageio-ffmpeg", "sentencepiece"])
                import torch
                from diffusers import DiffusionPipeline
                from diffusers.utils import export_to_video

                target_model = model_id if is_valid_repo(model_id) else self.video_model
                if not is_valid_repo(target_model):
                    raise RuntimeError("No valid video model configured on this Colab runtime.")

                if self.video_pipe is None or self.video_pipe_id != target_model:
                    dtype = torch.bfloat16 if torch.cuda.is_available() and torch.cuda.is_bf16_supported() else (torch.float16 if torch.cuda.is_available() else torch.float32)
                    pipe = DiffusionPipeline.from_pretrained(target_model, torch_dtype=dtype)
                    if torch.cuda.is_available():
                        try:
                            pipe.enable_model_cpu_offload()
                        except Exception:
                            pipe.to("cuda")
                    self.video_pipe = pipe
                    self.video_pipe_id = target_model

                num_frames = max(9, min(161, int(seconds * fps) + 1))
                steps = 25

                def on_step(_pipe, step_index, _timestep, kwargs):
                    with self.lock:
                        if self.video_jobs[job_id]["cancelled"]:
                            raise RuntimeError("Cancelled by user")
                        self.video_jobs[job_id]["progress"] = min(92.0, 10.0 + (float(step_index + 1) / float(steps)) * 82.0)
                    return kwargs

                call_kwargs = {
                    "prompt": prompt,
                    "width": width,
                    "height": height,
                    "num_frames": num_frames,
                    "num_inference_steps": steps,
                }
                try:
                    out = self.video_pipe(**call_kwargs, callback_on_step_end=on_step)
                except TypeError:
                    out = self.video_pipe(**call_kwargs)

                frames = out.frames[0]
                export_to_video(frames, out_path, fps=fps)

            with self.lock:
                if self.video_jobs[job_id]["cancelled"]:
                    self.video_jobs[job_id]["status"] = "cancelled"
                else:
                    self.video_jobs[job_id]["status"] = "completed"
                    self.video_jobs[job_id]["progress"] = 100.0
        except Exception as exc:
            with self.lock:
                self.video_jobs[job_id]["status"] = "cancelled" if self.video_jobs[job_id]["cancelled"] else "failed"
                self.video_jobs[job_id]["error"] = str(exc)[:300]


STATE = None


class ColabWorkerHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _send_json(self, status, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self, max_bytes=16 * 1024 * 1024):
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > max_bytes:
            return {}
        raw = self.rfile.read(length)
        return json.loads(raw.decode("utf-8"))

    def _authorize(self):
        if not STATE.verify_bearer(self.headers.get("Authorization", "")):
            self._send_json(401, {"error": "Unauthorized"})
            return False
        return True

    def do_GET(self):
        if not self._authorize():
            return
        path = self.path.split("?", 1)[0]

        if path in ("/v1/health", "/v1/status"):
            self._send_json(200, STATE.status_payload())
            return

        if path == "/v1/models":
            self._send_json(200, {"object": "list", "data": STATE.list_models()})
            return

        if path.startswith("/v1/videos/"):
            rest = path[len("/v1/videos/"):]
            if rest.endswith("/content"):
                job_id = rest[:-len("/content")]
                if not JOB_ID_RE.match(job_id):
                    self._send_json(400, {"error": "Invalid job id"})
                    return
                with STATE.lock:
                    job = STATE.video_jobs.get(job_id)
                if not job or job["status"] != "completed" or not os.path.exists(job["output_path"]):
                    self._send_json(404, {"error": "Video content not ready"})
                    return
                data = open(job["output_path"], "rb").read()
                self.send_response(200)
                self.send_header("Content-Type", "video/mp4")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(data)
                return
            job_id = rest
            with STATE.lock:
                job = STATE.video_jobs.get(job_id)
            if not job:
                self._send_json(404, {"error": "Video job not found"})
                return
            self._send_json(200, {"id": job["id"], "status": job["status"], "progress": job["progress"]})
            return

        if path.startswith("/v1/colab/models/jobs/"):
            job_id = path[len("/v1/colab/models/jobs/"):]
            with STATE.lock:
                job = STATE.download_jobs.get(job_id)
            if not job:
                self._send_json(404, {"error": "Download job not found"})
                return
            self._send_json(200, job)
            return

        self._send_json(404, {"error": "Not found"})

    def do_POST(self):
        if not self._authorize():
            return
        path = self.path.split("?", 1)[0]
        with STATE.lock:
            STATE.active_requests += 1
        try:
            if path == "/v1/chat/completions":
                self._handle_chat()
            elif path == "/v1/images/generations":
                body = self._read_json()
                prompt = str(body.get("prompt", "")).strip()
                if not prompt:
                    self._send_json(400, {"error": "Prompt is required"})
                    return
                w, h = parse_size(body.get("size", "1024x1024"))
                png_bytes = STATE.generate_image_png(body.get("model", ""), prompt, w, h)
                self._send_json(200, {
                    "created": int(time.time()),
                    "data": [{"b64_json": base64.b64encode(png_bytes).decode("ascii")}],
                })
            elif path == "/v1/videos":
                body = self._read_json()
                prompt = str(body.get("prompt", "")).strip()
                if not prompt:
                    self._send_json(400, {"error": "Prompt is required"})
                    return
                w, h = parse_size(body.get("size", "768x512"), default=(768, 512))
                seconds = max(1, min(12, int(body.get("seconds", 3))))
                fps = max(8, min(30, int(body.get("fps", 16))))
                res = STATE.submit_video_job(body.get("model", ""), prompt, w, h, seconds, fps)
                self._send_json(200, res)
            elif path.startswith("/v1/videos/") and path.endswith("/cancel"):
                job_id = path[len("/v1/videos/"):-len("/cancel")]
                with STATE.lock:
                    job = STATE.video_jobs.get(job_id)
                    if job:
                        job["cancelled"] = True
                        job["status"] = "cancelled"
                self._send_json(200, {"id": job_id, "status": "cancelled"})
            elif path == "/v1/colab/models/load":
                body = self._read_json()
                repo_id = str(body.get("repoID", "")).strip()
                modality = str(body.get("modality", "chat")).strip().lower()
                save_to_drive = bool(body.get("saveToDrive", False))
                if not is_valid_repo(repo_id) or modality not in ("chat", "image", "video"):
                    self._send_json(400, {"error": "Invalid model repository ID or modality"})
                    return
                job = STATE.start_download_job(repo_id, modality, save_to_drive)
                self._send_json(200, job)
            elif path == "/v1/colab/drive/sync":
                ok = STATE.sync_cache_to_drive()
                self._send_json(200, {"ok": ok, "driveMounted": STATE.is_drive_mounted()})
            elif path == "/v1/colab/exec":
                body = self._read_json()
                code = str(body.get("code", ""))
                timeout = max(5, min(600, int(body.get("timeoutSeconds", 120))))
                if not code.strip():
                    self._send_json(400, {"error": "Code is empty"})
                    return
                t0 = time.time()
                proc = subprocess.run(
                    [sys.executable, "-c", code],
                    capture_output=True,
                    text=True,
                    timeout=timeout,
                    cwd="/content" if os.path.isdir("/content") else None,
                )
                dur_ms = int((time.time() - t0) * 1000)
                self._send_json(200, {
                    "ok": proc.returncode == 0,
                    "stdout": proc.stdout[-65536:],
                    "stderr": proc.stderr[-32768:],
                    "exitCode": proc.returncode,
                    "durationMs": dur_ms,
                })
            else:
                self._send_json(404, {"error": "Not found"})
        except subprocess.TimeoutExpired:
            self._send_json(504, {"error": "Execution timed out on Colab runtime"})
        except Exception as exc:
            self._send_json(500, {"error": str(exc)[:500]})
        finally:
            with STATE.lock:
                STATE.active_requests = max(0, STATE.active_requests - 1)

    def _handle_chat(self):
        raw_len = int(self.headers.get("Content-Length", "0"))
        raw_body = self.rfile.read(raw_len) if raw_len > 0 else b"{}"
        body = json.loads(raw_body.decode("utf-8"))
        stream = bool(body.get("stream", False))

        # Restart vLLM transparently if VRAM had been yielded for a diffusion job
        if STATE.llm_backend == "vllm" and not STATE.vllm_ready and is_valid_repo(STATE.chat_model) and STATE.tf_model is None:
            STATE._boot_chat_backend(STATE.chat_model)

        if STATE.vllm_ready:
            conn = http.client.HTTPConnection("127.0.0.1", VLLM_PORT, timeout=600)
            try:
                conn.request("POST", "/v1/chat/completions", body=raw_body, headers={"Content-Type": "application/json"})
                resp = conn.getresponse()
                if stream:
                    self.send_response(resp.status)
                    self.send_header("Content-Type", resp.getheader("Content-Type", "text/event-stream"))
                    self.send_header("Cache-Control", "no-cache")
                    self.send_header("Connection", "close")
                    self.end_headers()
                    while True:
                        chunk = resp.read(4096)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        self.wfile.flush()
                else:
                    data = resp.read()
                    self.send_response(resp.status)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(data)))
                    self.send_header("Connection", "close")
                    self.end_headers()
                    self.wfile.write(data)
            finally:
                conn.close()
            return

        # Transformers fallback (works on every GPU without extra vLLM binary requirements)
        with STATE.gpu_lock:
            if STATE.tf_model is None or STATE.tf_tokenizer is None:
                STATE._boot_chat_backend(STATE.chat_model)
            if STATE.tf_model is None or STATE.tf_tokenizer is None:
                self._send_json(503, {"error": STATE.vllm_error or "Chat model is still loading on Colab GPU."})
                return
            import torch
            messages = body.get("messages", [])
            max_tokens = int(body.get("max_tokens") or 1024)
            temp = float(body.get("temperature") if body.get("temperature") is not None else 0.7)
            prompt = STATE.tf_tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
            inputs = STATE.tf_tokenizer(prompt, return_tensors="pt")
            if torch.cuda.is_available():
                inputs = {k: v.to("cuda") for k, v in inputs.items()}
            with torch.no_grad():
                out = STATE.tf_model.generate(
                    **inputs,
                    max_new_tokens=max_tokens,
                    do_sample=temp > 0,
                    temperature=max(0.05, temp) if temp > 0 else 1.0,
                )
            gen_ids = out[0][inputs["input_ids"].shape[1]:]
            reply = STATE.tf_tokenizer.decode(gen_ids, skip_special_tokens=True)

        completion_id = "chatcmpl-" + uuid.uuid4().hex[:12]
        created = int(time.time())
        model_name = body.get("model") or STATE.chat_model
        if stream:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            chunk_payload = {
                "id": completion_id,
                "object": "chat.completion.chunk",
                "created": created,
                "model": model_name,
                "choices": [{"index": 0, "delta": {"role": "assistant", "content": reply}, "finish_reason": "stop"}],
            }
            self.wfile.write(f"data: {json.dumps(chunk_payload)}\n\n".encode("utf-8"))
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        else:
            self._send_json(200, {
                "id": completion_id,
                "object": "chat.completion",
                "created": created,
                "model": model_name,
                "choices": [{"index": 0, "message": {"role": "assistant", "content": reply}, "finish_reason": "stop"}],
            })


def main():
    global STATE
    cfg = load_config()
    STATE = WorkerState(cfg)
    if STATE.workload_mode in ("all_in_one", "chat_coding") and is_valid_repo(STATE.chat_model):
        STATE.start_chat_backend_async(STATE.chat_model)

    server = ThreadingHTTPServer((HOST, PORT), ColabWorkerHandler)
    server.daemon_threads = True

    def handle_signal(_sig, _frame):
        STATE.stop_vllm()
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    print(f"MaiaChat Colab Worker listening on http://{HOST}:{PORT}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
"""#
}
