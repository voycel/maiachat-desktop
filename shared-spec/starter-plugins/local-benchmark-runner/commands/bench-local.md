---
name: bench-local
description: Benchmark an active local inference server on code generation and report median TTFT, tok/s, and memory usage.
---
Discover the active local OpenAI-compatible server on localhost (oMLX :8000, LM Studio :1234, Ollama :11434, llama-server :8081), run 1 warmup + 3 timed code-generation prompts, and output a clean Markdown table of TTFT (ms), decode tok/s, and memory telemetry.
