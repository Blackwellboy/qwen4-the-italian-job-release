#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
[[ -s data/active ]] || { echo 'No active test recorded'; exit 1; }
curl --noproxy '*' -fsS --max-time 120 http://127.0.0.1:8014/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"Qwen/Qwen4-35B-A3B","messages":[{"role":"user","content":"What is 17 + 25? Respond only with the number."}],"temperature":0,"max_tokens":64,"chat_template_kwargs":{"enable_thinking":false,"reasoning_effort":"off"}}' | python3 -c 'import json,sys; c=json.load(sys.stdin)["choices"][0]; print(c["message"]["content"]); sys.exit(c["finish_reason"]!="stop" or c["message"]["content"].strip()!="42")'
