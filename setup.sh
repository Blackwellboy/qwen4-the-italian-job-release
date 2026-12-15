#!/usr/bin/env bash
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
sha256sum --strict -c SHA256SUMS
[[ $(uname -m) == aarch64 ]] || { echo 'Use a DGX Spark (Linux arm64).'; exit 1; }
for c in git make g++ nvcc docker hf ss curl python3 sha256sum; do command -v "$c" >/dev/null || { echo "Missing $c"; exit 1; }; done
python3 -c 'import sys; sys.exit(sys.version_info < (3,11))' || { echo 'Python 3.11+ required'; exit 1; }
nvcc --version | grep -F 'release 13.' || { echo 'CUDA 13 compiler required'; exit 1; }
docker info >/dev/null
rev=82d8055f39a10f7545d8c25469568cdf088e92dc
img=vllm/vllm-openai@sha256:63a160daa7b2c7eac713d2097c6d84d52d4ccf9a935788acdd610a563d39d286
if [[ ! -e data && ! -L data ]]; then
  mkdir -m 700 data
  echo "$rev" >data/.ij81
fi
[[ ! -L data && $(cat data/.ij81) == "$rev" ]] || { echo "Unrecognized data folder"; exit 1; }
D="$PWD/data"
[[ ! -e data/active ]] || { echo 'Stop this instance before setup'; exit 1; }
[[ "$D" != *[[:space:],:]* ]] || { echo "Choose a path without whitespace, commas or colons"; exit 1; }
if [[ $# == 1 && $1 == --github ]]; then
  mode=github
  gh auth status --hostname github.com >/dev/null || { echo "Install GitHub CLI and run gh auth login"; exit 1; }
elif [[ $# == 0 ]]; then
  mode=hub
else
  echo "Usage ./setup.sh [--github]"; exit 1
fi
for sub in parts base edited/assets; do [[ ! -L "$D/$sub" ]] || exit 1; done
[[ ! -e data/.source || "$(cat data/.source)" == "$mode" ]] || { echo "Use a fresh checkout to change setup methods"; exit 1; }
echo "$mode" > data/.source
for sub in upstream cal edited; do [[ ! -L "$D/$sub" ]] || { echo "Unexpected symlink $sub"; exit 1; }; done
if [[ ! -d data/upstream ]]; then
  git init -q data/upstream
  git -C data/upstream remote add origin https://github.com/Aldrise/aldrise-qwen4-spark.git
fi
if ! git -C data/upstream rev-parse --verify HEAD >/dev/null 2>&1; then
  git -C data/upstream fetch --depth 1 origin "$rev"
  git -C data/upstream checkout --detach "$rev"
fi
[[ "$(git -C data/upstream rev-parse HEAD)" == "$rev" ]]
git -C data/upstream diff --quiet HEAD --
make -C data/upstream -j2
if ! docker image inspect "$img" >/dev/null 2>&1; then docker pull "$img"; fi
tools/check-image.sh "$img"
model=BlackwellBoy/Qwen4-35B-A3B-The-Italian-Job
model_rev=5ff79c0b37e4f776fcbebf9f54bdcf5b25e913f4
if [[ "$mode" == github ]]; then
  tools/github.sh
else
  hf download "$model" --revision "$model_rev" --local-dir "$D/edited"
fi
(cd "$D/edited" && sha256sum --strict -c "$D/../tools/model.sha256")
mapfile -t files < tools/cal-files.txt
[[ ${#files[@]} == 33 ]]
hf download ALDRISE/Qwen4-35B-A3B-ALDRISE-SM121 "${files[@]}" --revision c3ec3195aad055550da53d7508ea34936b79fd0b --local-dir "$D/cal"
packed=q4_dense_qtip_swiftsb_tp1.bin
if [[ ! -e data/cal/$packed && ! -L data/cal/$packed ]]; then cp "data/edited/assets/$packed" "data/cal/$packed"; fi
python3 -IB tools/verify_edit.py data/edited data/edited/assets/swiftsb-attn.safetensors "data/cal/$packed"
python3 -IB data/upstream/scripts/check_v8_assets.py 0 q4_qtip_w13_w21_osaq10_tp1.bin q4_qtip_w2_w21_osaq10_tp1.bin "$D/cal" "$D/edited" "$D/edited" 1
sha256sum tools/model.sha256 > data/.verified
echo "Setup complete. No server started. Run ./start.sh on an idle Spark."
