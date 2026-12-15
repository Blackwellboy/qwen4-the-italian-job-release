![Blackwellboy · The Italian Job · ALDRISE Engine V8.1 · Qwen4-35B-A3B on DGX Spark](https://raw.githubusercontent.com/Blackwellboy/qwen4-the-italian-job-release/11fe9342e4b997178a8afbe8868836b63f65774c/assets/italian-job.png)

# The Italian Job · V8.1 K4

**Qwen4-35B-A3B · Swift + Spellbreaker · one NVIDIA DGX Spark**

**K4 is the default.** Run `./setup.sh` and `./start.sh` from the GitHub recipe. No profile flags are required.

A single-GB10 coding and vision build for ALDRISE V8.1. This release candidate uses an NVFP4 base, OSAQ10 experts, the matching packed QTIP sidecar, FP8 KV, keep-out 4 and eight slots. The Swift and Spellbreaker edits change 130 projections across the model and can change refusal behavior. Review outputs before using generated code.

[Install K4 on a DGX Spark · GitHub recipe](https://github.com/Blackwellboy/qwen4-the-italian-job-release#install) · [Complete model on Hugging Face](https://huggingface.co/BlackwellBoy/Qwen4-35B-A3B-The-Italian-Job)

## Single-Spark measurements

| Test | Measured result |
|---|---|
| Code decode, thinking off | 281.2 tokens/s, mean of two run medians |
| Suite | 54/54 on each of two launches |
| Quality | 53/56 on each launch |
| LRU formatting | 30/30 on each launch |
| Agent turns and edits | 24/24 turns and 8/8 edits |
| Long context | 18/18 through approximately 128K |
| Vision | 4/4 |
| API | 24/25 |

The two repeat launches used a 2,000 MHz clock cap. Agent, long-context, vision and API checks came from a separate run. The raw completions check hit its eight-token limit. Prefer chat completions and check finish reasons. Configured context is 1,048,576 tokens. Retrieval on this profile was tested only through approximately 128K. These are measured profile results. A clean installation of the packaged release still needs confirmation on a fresh Spark.

## Install

Use an idle DGX Spark with Linux ARM64, CUDA 13 including nvcc, NVIDIA Container Toolkit, Docker GPU access, Git, curl, iproute2, Bash, coreutils, make, g++, Python 3.11+ and venv. Allow an estimated 200 GB free on local SSD including Docker storage. Keep the checkout path free of spaces, colons and commas. The service needs at least 89 GiB of available RAM at launch.

```bash
git clone https://github.com/Blackwellboy/qwen4-the-italian-job-release.git
cd qwen4-the-italian-job-release
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -U huggingface_hub
./start.sh --dry-run
```

Choose **one** setup method. Both fetch pinned public ALDRISE sidecars, compile the engine on the Spark, pull the pinned Docker image and verify the same model hashes. Expect approximately 100 GB of downloads. Keep the data directory in place.

**Recommended** · Download the complete edited checkpoint from Hugging Face. No login is required.

```bash
./setup.sh
```

**Alternative** · If you prefer to assemble the model locally, install GitHub CLI and run `gh auth login` first. The installer downloads the release assets and applies them to the public RadixArk base. Allow space for a second local copy. Use a fresh checkout.

```bash
./setup.sh --github
```

## Serve and test

```bash
./start.sh && ./test.sh
```

The local test expects 42 and a clean finish. The service stays running. Set an OpenAI-compatible client to `http://127.0.0.1:8014/v1`, model `Qwen/Qwen4-35B-A3B`, and key `local` if required. There is no authentication. Keep it on loopback. Use SSH forwarding for remote clients.

```bash
curl -fsS http://127.0.0.1:8014/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"Qwen/Qwen4-35B-A3B","messages":[{"role":"user","content":"Write a Python function to merge sorted lists."}],"max_tokens":1024,"chat_template_kwargs":{"enable_thinking":false}}'
```

Stop after requests finish with `./stop.sh`. Weights remain on disk. The scripts do not change clocks. Monitor temperatures and memory during use.

## Troubleshooting

- If the model download is interrupted, rerun the same setup command to resume. The alternative method still downloads the public base and ALDRISE files from Hugging Face.
- For a checksum or Docker fingerprint failure, check the file or image revision before retrying. Keep verification enabled.
- If the build stops during reconstruction, preserve `data/edited.building` under an unused backup name before retrying.
- For vision startup failures, check available memory and `data/launch.*`. A different prefill setting previously ran out of memory during vision preload.
- Stop this instance before rebooting. After a reboot, check both container names and the state file before retrying. Avoid sharing your data folder or credentials.

## Sources and attribution

- [Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) and [RadixArk NVFP4 base](https://huggingface.co/RadixArk/Qwen4-35B-A3B-NVFP4/tree/7d83fac3c8f038eebf69d6373e332853fb5001a7)
- Swift by @jovan_kis and Spellbreaker by @benthecarman
- [ALDRISE V8.1](https://github.com/Aldrise/aldrise-qwen4-spark/tree/82d8055f39a10f7545d8c25469568cdf088e92dc) and [ALDRISE runtime files](https://huggingface.co/ALDRISE/Qwen4-35B-A3B-ALDRISE-SM121/tree/c3ec3195aad055550da53d7508ea34936b79fd0b)
- [vLLM runtime image](https://hub.docker.com/r/vllm/vllm-openai) pinned by digest

Upstream licenses and permissions remain in effect. The base model card identifies Apache 2.0. This release modifies the base and adds a custom dense sidecar. No new license for third-party assets is implied.
