---
name: local-benchmark
description: Standardized local LLM benchmarking methodology measuring cold/warm TTFT, prompt processing speed, decode tok/s, and unified memory / VRAM usage on realistic code and prose workloads.
---

# Local LLM Benchmark Protocol

1. Record exact hardware & runtime metadata: CPU/GPU/UMA total RAM, OS version, engine version (oMLX, Ollama, LM Studio, llama.cpp, vLLM), model ID, quantization, and context length.
2. Verify no competing background model servers are holding memory before running.
3. Run at least two realistic workloads (never prose-only):
   - **Code Generation:** multi-file TypeScript/Swift/Rust implementation with unit tests.
   - **Long-Context Analysis:** structured summary and bug finding over 8K+ tokens of code.
4. Measure 1 warmup pass + 3 timed passes and report median TTFT (ms), prefill tok/s, decode tok/s, and peak resident memory (GB).
