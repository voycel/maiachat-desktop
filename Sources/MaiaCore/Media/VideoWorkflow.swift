import Foundation

extension MediaRequest {
    func videoCommand(output: URL, video: VideoSettings, weights: VideoWeights) -> EngineLaunchCommand {
        let (w, h) = video.preset.dimensions()
        let frames = video.latentFrames(model.family)
        var args = ["--width", String(w), "--height", String(h), "--steps", String(settings.steps),
                    "--seed", String(settings.seed ?? 0)]
        if engine == .mlxVideo {
            args += ["--model-dir", weights.network.deletingLastPathComponent().path, "--prompt=" + settings.prompt,
                     "--output-path", output.path, "--num-frames", String(frames), "--guide-scale", String(settings.guidance),
                     "--tiling", video.tiled ? "auto" : "none"]
            if let image = settings.reference { args += ["--image", image.path] }
            if !settings.negative.isEmpty { args.append("--negative-prompt=" + settings.negative) }
        } else if engine == .sd, let vae = weights.vae {
            args += ["-M", "vid_gen", "--diffusion-model", weights.network.path, "--t5xxl", weights.encoder.path,
                     "--vae", vae.path, "--video-frames", String(frames), "--fps", String(video.fps),
                     "--cfg-scale", String(settings.guidance), "--sampling-method", "euler", "--flow-shift", "3.0",
                     "-p", settings.prompt, "-o", output.path]
            if video.tiled {
                // The CLI's 256-pixel tiles with 50% overlap repeat most of the Wan decode.
                args += ["--vae-tiling", "--vae-tile-size", "640x640", "--vae-tile-overlap", "0.125"]
            }
            if let image = settings.reference { args += ["--init-img", image.path] }
            if !settings.negative.isEmpty { args += ["--negative-prompt", settings.negative] }
        }
        return EngineLaunchCommand(executable: executable.path, arguments: args, environment: Self.videoEnvironment, port: 0)
    }

    static var videoEnvironment: [String: String] {
        ["HF_HOME": VideoWeights.cache.path, "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
         "HF_HUB_DISABLE_TELEMETRY": "1", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1",
         "PYTORCH_ENABLE_MPS_FALLBACK": "1", "XDG_CACHE_HOME": VideoWeights.cache.appending(path: "runtime").path]
    }

    /// Fixed ComfyUI API templates. Links and class names are application constants.
    /// Prompt text and model filenames are JSON values, never interpolated source.
    func workflow(encoder: String) throws -> Data {
        guard engine == .comfy, let video = settings.video, let weights = model.videoWeights else {
            throw MediaFailure("No ComfyUI workflow for this model.")
        }
        var graph = [String: Any]()
        func node(_ id: String, _ type: String, _ inputs: [String: Any]) {
            graph[id] = ["class_type": type, "inputs": inputs]
        }
        func link(_ id: String, _ output: Int = 0) -> [Any] { [id, output] }
        let (width, height) = video.preset.dimensions()
        var shape: [String: Any] = ["width": width, "height": height, "length": video.latentFrames(model.family), "batch_size": 1]
        if settings.reference != nil { node("1", "LoadImage", ["image": "first.png"]) }
        let ltx = model.family == .ltx, h3 = model.family == .h3
        node("2", "CLIPLoader", ["clip_name": encoder, "type": ltx ? "ltxv" : h3 ? "minimax" : "wan", "device": "default"])
        let vae = ltx ? link("3", 2) : link("4")
        if ltx {
            node("3", "CheckpointLoaderSimple", ["ckpt_name": weights.network.lastPathComponent])
        } else if let file = weights.vae {
            node("3", "UNETLoader", ["unet_name": weights.network.lastPathComponent, "weight_dtype": "default"])
            node("4", "VAELoader", ["vae_name": file.lastPathComponent])
        }
        var network = link("3"), positive = link("5"), negative = link("6"), latent = link("7")
        if !h3 { node("5", "CLIPTextEncode", ["clip": link("2"), "text": settings.prompt]) }
        node("6", "CLIPTextEncode", ["clip": link("2"), "text": settings.negative])
        switch model.family {
        case .wan:
            shape["vae"] = vae
            if settings.reference != nil { shape["start_image"] = link("1") }
            node("7", "Wan22ImageToVideoLatent", shape)
            node("8", "ModelSamplingSD3", ["model": network, "shift": 8.0])
            network = link("8")
        case .ltx:
            if settings.reference != nil {
                shape["positive"] = positive
                shape["negative"] = negative
                shape["vae"] = vae
                shape["image"] = link("1")
                shape["strength"] = 1.0
                node("7", "LTXVImgToVideo", shape)
                positive = link("7"); negative = link("7", 1); latent = link("7", 2)
            } else {
                node("7", "EmptyLTXVLatentVideo", shape)
            }
            node("8", "LTXVConditioning", ["positive": positive, "negative": negative, "frame_rate": video.fps])
            positive = link("8"); negative = link("8", 1)
        case .h3:
            guard let adapter = weights.adapter else { throw MediaFailure("Missing H3 Turbo adapter.") }
            shape["batch_size"] = nil
            shape["clip"] = link("2")
            shape["vae"] = vae
            shape["prompt"] = settings.prompt
            if settings.reference != nil { shape["first_frame"] = link("1") }
            node("7", "MiniMaxH3ImageToVideo", shape)
            node("8", "LoraLoaderModelOnly", ["model": network, "lora_name": adapter.lastPathComponent, "strength_model": 1.0])
            node("9", "MiniMaxH3SigmaShift", ["model": link("8"), "shift_video": 12.0, "shift_audio": 3.0])
            positive = link("7"); latent = link("7", 1); network = link("9")
        default: throw MediaFailure("Unsupported video model.")
        }
        var sampling: [String: Any] = ["model": network, "positive": positive, "negative": negative,
                                       "latent_image": latent, "cfg": settings.guidance]
        if ltx && settings.steps == 8 {
            node("10", "ManualSigmas", ["sigmas": "1.0, 0.99375, 0.9875, 0.98125, 0.975, 0.909375, 0.725, 0.421875, 0.0"])
            node("11", "KSamplerSelect", ["sampler_name": "euler"])
            sampling["add_noise"] = true
            sampling["noise_seed"] = settings.seed ?? 0
            sampling["sigmas"] = link("10")
            sampling["sampler"] = link("11")
            node("12", "SamplerCustom", sampling)
        } else {
            sampling["seed"] = settings.seed ?? 0
            sampling["steps"] = settings.steps
            sampling["sampler_name"] = model.family == .wan ? "uni_pc" : h3 ? "res_multistep" : "euler"
            sampling["scheduler"] = "simple"
            sampling["denoise"] = 1.0
            node("12", "KSampler", sampling)
        }
        if h3 { node("13", "LTXVSeparateAVLatent", ["av_latent": link("12")]) }
        var decode: [String: Any] = ["samples": link(h3 ? "13" : "12"), "vae": vae]
        if video.tiled {
            decode["tile_size"] = 512
            decode["overlap"] = 64
            decode["temporal_size"] = 32
            decode["temporal_overlap"] = 8
        }
        node("14", video.tiled ? "VAEDecodeTiled" : "VAEDecode", decode)
        node("15", "ImageFromBatch", ["image": link("14"), "batch_index": 0, "length": video.frames])
        node("16", "CreateVideo", ["images": link("15"), "fps": video.fps])
        node("17", "SaveVideo", ["video": link("16"), "filename_prefix": "maia", "format": "mp4",
                                 "format.codec": "h264", "format.codec.encoding": "auto"])
        return try JSONSerialization.data(withJSONObject: graph, options: .sortedKeys)
    }
}
