#!/usr/bin/env bash
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
D="$PWD/data"
if [[ $# == 1 && $1 == --dry-run ]]; then exec ./serve_italian_job.sh --dry-run; fi
[[ $# == 0 && -d "$D/edited" ]] || { echo 'Run setup.sh first. Usage ./start.sh [--dry-run]'; exit 1; }
[[ ! -e data/active && ! -L data/active ]] || { echo 'Check data/active and run ./stop.sh first'; exit 1; }
sha256sum --quiet --strict -c SHA256SUMS
[[ $(cat data/.verified) == "$(sha256sum tools/model.sha256)" ]] || { echo "Run ./setup.sh"; exit 1; }
log=$(mktemp "$D/launch.XXXXXXXX")
IJ_LOG="$log" ./serve_italian_job.sh --launch 2>&1 | tee "$log"
runtime=$(sed -n 's/.*READY .*runtime=\(\/dev\/shm\/italian-job\.[A-Za-z0-9]*\)).*/\1/p' "$log")
[[ -f "$runtime/manifest.json" ]]
(set -C; printf '%s\n' "$runtime" >data/active)
echo 'Run ./test.sh to send one local request. Run ./stop.sh to stop this test.'
