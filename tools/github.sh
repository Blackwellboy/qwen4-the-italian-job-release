#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
repo=Blackwellboy/qwen4-the-italian-job-release
tag=v8.1-k4-rc1
stage=data/parts
mkdir -p "$stage"
for asset in swiftsb.part1 swiftsb.part2 q4_dense_qtip_swiftsb_tp1.bin; do
  if [[ ! -f "$stage/$asset" ]]; then
    gh release download "$tag" --repo "$repo" --pattern "$asset" --dir "$stage"
  fi
done
(cd "$stage" && sha256sum --strict -c ../../tools/parts.sha256)
overlay=swiftsb-attn.safetensors
packed=q4_dense_qtip_swiftsb_tp1.bin
if [[ ! -d data/edited ]]; then
  cat "$stage/swiftsb.part1" "$stage/swiftsb.part2" > "$stage/$overlay"
  hf download RadixArk/Qwen4-35B-A3B-NVFP4 --revision 7d83fac3c8f038eebf69d6373e332853fb5001a7 --local-dir "$PWD/data/base"
  python3 -IB tools/assemble.py data/base data/edited "$stage/$overlay" "$stage/$packed"
fi
mkdir -p data/edited/assets
for f in "$overlay" "$packed"; do
  if [[ ! -e "data/edited/assets/$f" ]]; then cp "$stage/$f" "data/edited/assets/$f"; fi
done
