# tungsten-llama

Tungsten transformer inference with Metal kernels on Apple Silicon. The
bit includes GGUF and safetensors readers, a byte-level BPE tokenizer,
and [model-specific implementations](lib/models/README.md).

## Qwen 4 on Apple Silicon

The [Qwen 4 implementation](lib/models/qwen4/README.md) reads Ollama’s
`qwen4:35b-a3b-nvfp4` weights directly. Tungsten runs the forward pass,
token selection and decoding locally. The Ollama server can be stopped
after the download. Keep the weights installed.

From the Tungsten repository root, run the following once. Skip the pull
if the exact tag is already installed. Preparation uses Ruby and the
existing Python 3 tokenizer packer, then builds the release executable.

```sh
ollama pull qwen4:35b-a3b-nvfp4
bits/tungsten-llama/scripts/prepare_qwen4.sh
```

For a single prompt, the optional last argument limits the number of new
tokens. It defaults to 256.

```sh
bits/tungsten-llama/bin/llama run qwen4 'In one sentence, explain why the square of an odd number is odd.' 96
```

For repeated prompts, start the line-oriented server.

```sh
bits/tungsten-llama/bin/llama serve qwen4
```

Wait for `READY`, then send one prompt per line. Each nonblank line starts
an independent request. Replies occupy one line with embedded line breaks
escaped as `\n` and `\r`. A request error starts with `ERROR `. EOF closes
the server. The default server budget is 1,000 new tokens. The existing
one-word, short-sentence and paragraph directives use smaller budgets.

The server caches matching prompt prefixes in memory across requests.
It generates each reply anew. Set `QWEN4_CACHE=0` to disable reuse.
See [cache limits and benchmarks](lib/models/qwen4/README.md#prompt-prefix-reuse)
for the memory budget, tuning options and measured timings.

This implementation supports text, greedy decoding and a **2,048-token
combined limit** for the chat template, prompt and requested output.
Single-token decode uses fused Metal kernels by default. To try the
checkpoint’s [speculative decoder](lib/models/qwen4/README.md#decode-and-speculative-generation),
set `QWEN4_MTP=auto` for adaptive drafting or `QWEN4_MTP=1`, `2` or `3`
for a fixed maximum depth. `QWEN4_DRAFT_HEAD=short` reduces the number
of candidates scored by the draft. The target still checks the full
vocabulary. Drafting uses additional memory. Speed
depends on the prompt. Vision, tool calls and long-context sparse attention
are unsupported. The [Flash Next HTTP server](docs/serve.md) is a separate runner.

### Measured Qwen 4 configuration

For the settings used in the [M3 Max comparison](lib/models/qwen4/README.md#packed-expert-benchmark),
enable one speculative token and the short draft head. Leave the other
settings at their defaults. The same flags work with `run qwen4`.

```sh
QWEN4_MTP=1 QWEN4_DRAFT_HEAD=short bits/tungsten-llama/bin/llama serve qwen4
```

On the seven timed prompts, median decode throughput was **109.20 and
109.29 tokens/s** in the two run orders. Ollama 0.40.25 streamed 100.66
and 104.12 tokens/s. Tungsten finished every timed response sooner.
Ollama returned the first token sooner on all six fresh questions.
Drafting remains opt-in. Performance depends on the prompt and hardware.

## Checks

The tokenizer test runs without model weights. The server smoke test uses
the prepared checkpoint and Apple GPU.

```sh
BIT_HOME="$PWD/bits" bin/tungsten bits/tungsten-llama/tests/tokenizer_roundtrip.w
BIT_HOME="$PWD/bits" bin/tungsten run --interpret bits/tungsten-llama/tests/tokenizer_roundtrip.w
ruby bits/tungsten-llama/tests/qwen4_smoke.rb
```
