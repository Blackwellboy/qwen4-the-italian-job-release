#!/usr/bin/env bash
# The Italian Job — Guarded Standalone V8.1 Launcher for Qwen4-35B-A3B (Swift + Spellbreaker + Native GPU Vision)
# Single NVIDIA DGX Spark (GB10, sm_121a, TP=1) on ALDRISE Engine V8.1 (82d8055f+, PRs #15-#19 merged).
#
# Safety guarantees:
#   - Verifies pinned SHA-256 of q4_dense_qtip_swiftsb_tp1.bin before launching.
#   - Checks /proc/meminfo MemAvailable against a safe memory floor before starting Docker.
#   - Refuses to overwrite existing containers or bind occupied ports (strict no-clobber).
#   - Releases Linux page cache (POSIX_FADV_DONTNEED) for all loaded weights INCLUDING the custom Swift+SB sidecar.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
fail() { echo "[italian-job] ERROR: $*" >&2; exit 1; }

PINNED_SIDECAR_FILE="q4_dense_qtip_swiftsb_tp1.bin"
PINNED_SIDECAR_SHA256="9c5101a04be5d778fdb83d76ead842790109a00d06f2bd1d75039f20ef41d142"

# This release exposes only the tested K4 configuration.
D="$SCRIPT_DIR/data"
PROFILE=godmode
ALDRISE_REPO="$D/upstream"
MODEL_DIR="$D/edited"
QUANT_CAL="$D/cal"
OVERLAY="$MODEL_DIR/assets/swiftsb-attn.safetensors"
IMAGE=vllm/vllm-openai@sha256:63a160daa7b2c7eac713d2097c6d84d52d4ccf9a935788acdd610a563d39d286
MODEL_PATH=/hf
HOST=127.0.0.1
PORT=8014
NAME_PREFIX=italian_job_k4
MOE_VARIANT=osaq10
W13=q4_qtip_w13_w21_osaq10_tp1.bin
W2=q4_qtip_w2_w21_osaq10_tp1.bin
MAX_BATCH=8
MAX_CTX=1048576
PREFILL_CHUNK=8192
KEEP_OUT=4
TOPK=12
KV=fp8
ARCHIVE_MB=2048
GDN_PIPE=0
MIN_AVAIL_GIB=89
NO_VISION=0
THINK_ONLY=1
THINK_LIMIT=0
LOOP_BREAK=0
MIRROR=0
DRY_RUN=0
if [[ $# == 1 && $1 == --dry-run ]]; then DRY_RUN=1
elif [[ $# != 1 || $1 != --launch || -z "${IJ_LOG:-}" ]]; then fail "Use ./start.sh"; fi

# Resolve paths & validate artifacts
if ((DRY_RUN == 0)); then
  MODEL_DIR="$(realpath -e -- "$MODEL_DIR")"
  MODEL_MOUNT="$MODEL_DIR"
  if [[ "$MODEL_DIR" =~ ^(.*/models--[^/]+)/snapshots/([a-f0-9]{40})$ ]]; then
    MODEL_MOUNT="${BASH_REMATCH[1]}"
    MODEL_PATH="/hf/snapshots/${BASH_REMATCH[2]}"
    [[ -d "$MODEL_MOUNT/blobs" && ! -L "$MODEL_MOUNT/blobs" ]] || fail "Invalid snapshot blob directory"
  fi
  QUANT_CAL="$(realpath -e -- "$QUANT_CAL")"
  ALDRISE_REPO="$(realpath -e -- "$ALDRISE_REPO")"
  [[ -x "$ALDRISE_REPO/build/q4_engine" ]] || fail "Missing $ALDRISE_REPO/build/q4_engine (run make -j4)"
  [[ -s "$ALDRISE_REPO/build/libdual_sam_v2.so" ]] || fail "Missing $ALDRISE_REPO/build/libdual_sam_v2.so"
  [[ -s "$ALDRISE_REPO/server/server_ipc.py" ]] || fail "Missing $ALDRISE_REPO/server/server_ipc.py"
  [[ -s "$QUANT_CAL/$PINNED_SIDECAR_FILE" ]] || fail "Missing $QUANT_CAL/$PINNED_SIDECAR_FILE"
  [[ -s "$QUANT_CAL/$W13" && -s "$QUANT_CAL/$W2" ]] || fail "Missing MoE sidecars $W13 / $W2 in $QUANT_CAL"
  [[ -f "$OVERLAY" ]] || fail "Missing overlay. Run ./setup.sh"
  for dir in "$MODEL_DIR" "$QUANT_CAL" "$ALDRISE_REPO"; do
    [[ "$dir" != *:* && "$dir" != / ]] || fail "Invalid bind mount"
  done
  [[ "$(git -C "$ALDRISE_REPO" rev-parse HEAD)" == 82d8055f39a10f7545d8c25469568cdf088e92dc ]] || fail "Unexpected upstream revision"
  git -C "$ALDRISE_REPO" diff --quiet HEAD -- src server scripts unified_decode.env SHA256SUMS.sidecars || fail "Upstream checkout changed"
  python3 -IB "$SCRIPT_DIR/tools/verify_edit.py" "$MODEL_DIR" "$OVERLAY" "$QUANT_CAL/$PINNED_SIDECAR_FILE"
  python3 -IB "$ALDRISE_REPO/scripts/check_v8_assets.py" 0 "$W13" "$W2" "$QUANT_CAL" "$MODEL_MOUNT" "$MODEL_DIR" 1
  [[ -r /proc/meminfo ]] || fail "No memory telemetry"
  {
    avail_kb="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
    avail_gib="$((avail_kb / 1024 / 1024))"
    ((avail_gib >= MIN_AVAIL_GIB)) || fail "Insufficient MemAvailable: ${avail_gib} GiB < ${MIN_AVAIL_GIB} GiB required for profile=$PROFILE"
  }
fi

ENV_SRC="$ALDRISE_REPO/unified_decode.env"
ENGINE_NAME="${NAME_PREFIX}_engine"
HTTP_NAME="${NAME_PREFIX}_http"

# Build engine CLI arguments
ENGINE_ARGS=(
  --model "$MODEL_PATH" --cache-dir "__RUNTIME__" --tp 1 --threads 10
  --max-ctx "$MAX_CTX" --max-batch "$MAX_BATCH" --prefill-chunk "$PREFILL_CHUNK"
  --kv-dtype "$KV" --prefix-cache --moe-decode-topk "$TOPK" --dense-qtip-keep-out "$KEEP_OUT"
  --dense-mode fp8 --no-qtip-short-prefill --dense-qtip "/cal/$PINNED_SIDECAR_FILE"
  --gdn-treewy --lm-cert-pca32 /cal/q4_lm_cert_pca32.bin
  --ple-4bit /cal/q4_ple_4bit_tp1.bin --disagg-nvfp4-prefill --moe-qtip-safe25b
  --moe-qtip-w13 "/cal/$W13" --moe-qtip-w2 "/cal/$W2"
  --judge-max-bridges 0 --l2-pin --cuda-graph --rsm standard
  --dspark16-3bit --dspark-bs 24
  --sam-lib /engine/libdual_sam_v2.so --sam-bypass-m 160 --sam-min-match 9
)

if ((THINK_ONLY == 1)); then
  ENGINE_ARGS+=(--moe-decode-thinking-only)
fi

  CPP=/cal/aldrise_q4_dspark24_v20_deep_98k_q3
  WEB=/cal/aldrise_q4_dspark24_v20_webpy_98k_q3
  TXT=/cal/aldrise_q4_dspark24_v20_think_98k_q3
  GO=/cal/aldrise_q4_dspark24_v20_go_98k_q3
  ENGINE_ARGS+=(
    --tree-mode dtfork --v8-tree-fill 1 --draft-temp-cap 0.55 --no-auto-0tv --temp 0
    --dspark16-dir "$CPP" --dspark-2pass 0
    --dspark-pool "cpp=$CPP,web=$WEB,py=$WEB,prose=$TXT,go=$GO" --tree-m 16
    --sam-graft-min-match 3 --template-sam-bypass-run 10 --template-sam-bypass-m 24
    --template-sam-corpus /cal/q4_slot_sam_corpus_v4_clean.ssam3
  )

OVERRIDES=(
  "Q4_RC20_FP8_QSA=$MIRROR"
  "Q4_MAX_THINK_TOKS=$THINK_LIMIT"
  "Q4_THINK_LOOP_BREAK=$LOOP_BREAK"
  "Q4_ARCHIVE_MAX_MB=$ARCHIVE_MB"
  "Q4_PF_POST_SNAP=0"
  "Q4_PF_SNAP_TAIL=256"
)
OVERRIDES+=("Q4_W10_GDN_PIPE=$GDN_PIPE")
OVERRIDES+=("Q4_DISAGG_MIN_M=64" "Q4_W18_RTE_LOG=0")
echo "[italian-job] minimum_available_gib=$MIN_AVAIL_GIB"

echo "[italian-job] profile=$PROFILE moe=$MOE_VARIANT kv=$KV mirror=$MIRROR keep_out=$KEEP_OUT topk=$TOPK think_only=$THINK_ONLY slots=$MAX_BATCH ctx=$MAX_CTX vision=$((1-NO_VISION))"
echo "[italian-job] sidecar=$PINNED_SIDECAR_FILE (pinned sha256=${PINNED_SIDECAR_SHA256:0:12}...)"
echo "[italian-job] env_src=$ENV_SRC overrides=(${OVERRIDES[*]})"

if ((DRY_RUN == 1)); then
  echo "[italian-job] DRY-RUN engine container=$ENGINE_NAME http container=$HTTP_NAME listen=$HOST:$PORT"
  printf '[italian-job] DRY-RUN engine args: %s\n' "${ENGINE_ARGS[*]}"
  exit 0
fi

# Strict no-clobber checks
IMAGE=$(docker image inspect --format '{{.Id}}' "$IMAGE") || fail "Missing serving image"
# The classic and containerd stores expose different IDs for this pinned arm64 image.
case "$IMAGE" in
  sha256:b20a53a612d55298b1c4fe27af64c9e41216928120adce6166129fbd0cfb56a2|sha256:63a160daa7b2c7eac713d2097c6d84d52d4ccf9a935788acdd610a563d39d286) ;;
  *) fail "Image differs from measured build" ;;
esac
image_fingerprint=$(docker image inspect -f '{{json .RootFS.Layers}} {{json .Config}}' "$IMAGE" | sha256sum)
[[ "${image_fingerprint%% *}" == eb8bc8233706d7f2ec3c2650fe71b5f674d70d97c5a7f37db45e30baaba3a768 ]] || fail "Image layers or configuration changed"
for cname in "$ENGINE_NAME" "$HTTP_NAME"; do
  if docker container inspect "$cname" &>/dev/null; then
    fail "Container '$cname' already exists; stop/remove it first"
  fi
done
command -v ss >/dev/null || fail "Install iproute2"
{
  listeners="$(ss -Hlt "sport = :$PORT")"
  [[ -z "$listeners" ]] || fail "Port $PORT is already in use"
}

RUNTIME="$(mktemp -d /dev/shm/italian-job.XXXXXXXX)"
SOCK="$RUNTIME/engine.sock"
cp "$QUANT_CAL/q4_lt_algos_sm121.bin" "$RUNTIME/"
sed -e 's/^export //' -e 's|=/release/|=/cal/|' "$ENV_SRC" > "$RUNTIME/engine.env"
for pair in "${OVERRIDES[@]}"; do
  sed -i "/^${pair%%=*}=/d" "$RUNTIME/engine.env"
  printf '%s\n' "$pair" >> "$RUNTIME/engine.env"
done

ENGINE_ID=""
HTTP_ID=""
cleanup() {
  for id in "$HTTP_ID" "$ENGINE_ID"; do
    [[ -n "$id" ]] || continue
    docker logs --tail 40 "$id" >&2 || true
    docker rm -f "$id" >/dev/null || true
  done
  rm -rf "$RUNTIME"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Substitute runtime path in ENGINE_ARGS
FINAL_ENGINE_ARGS=()
for tok in "${ENGINE_ARGS[@]}"; do
  FINAL_ENGINE_ARGS+=("${tok/__RUNTIME__/$RUNTIME}")
done

COMMON=(
  --memory=120g --memory-swap=120g --pull=never --network host --ipc host --gpus all
  --cpuset-cpus 5-9,15-19 --init -u "$(id -u):$(id -g)"
  -e HOME=/tmp -e HF_HUB_OFFLINE=1 -e TRANSFORMERS_OFFLINE=1
  -v "$MODEL_MOUNT:/hf:ro" -v "$RUNTIME:$RUNTIME"
)

ENGINE_ID="$(docker create --name "$ENGINE_NAME" "${COMMON[@]}" --ulimit memlock=-1:-1 \
  --env-file "$RUNTIME/engine.env" -v "$QUANT_CAL:/cal:ro" -v "$ALDRISE_REPO/build:/engine:ro" \
  --entrypoint /usr/bin/taskset "$IMAGE" -c 5-9,15-19 /engine/q4_engine \
  "${FINAL_ENGINE_ARGS[@]}" --ipc-sock "$SOCK")"

HTTP_ENV=()
HTTP_FLAGS=(--ipc-sock "$SOCK" --tokenizer "$MODEL_PATH" --max-ctx "$MAX_CTX" --served-model-name Qwen/Qwen4-35B-A3B --default-rsm standard --max-batch "$MAX_BATCH" --host "$HOST" --port "$PORT")
if ((NO_VISION == 0)); then
  HTTP_ENV+=(-e Q4_REQUIRE_VISION_GPU=1 -e Q4_PRELOAD_VISION=1)
  HTTP_FLAGS+=(--preload-vision)
else
  HTTP_ENV+=(-e Q4_PRELOAD_VISION=0)
fi

HTTP_ID="$(docker create --name "$HTTP_NAME" "${COMMON[@]}" -v "$ALDRISE_REPO/server:/server:ro" \
  "${HTTP_ENV[@]}" \
  --entrypoint /usr/bin/taskset "$IMAGE" -c 5-9,15-19 python3 -Bu /server/server_ipc.py \
  "${HTTP_FLAGS[@]}")"

running() { [[ "$(docker inspect -f '{{.State.Running}}' "$1")" == true ]] || fail "Container $1 stopped"; }
docker start "$ENGINE_ID" >/dev/null
for ((n=0; n<420; n++)); do
  running "$ENGINE_ID"
  [[ -S "$SOCK" ]] && break
  sleep 1
done
[[ -S "$SOCK" ]] || fail "Engine readiness timeout"
docker logs "$ENGINE_ID" > "$RUNTIME/engine-start.log" 2>&1

grep -Fq -- "Opened --dense-qtip (custom): /cal/$PINNED_SIDECAR_FILE" "$RUNTIME/engine-start.log" || fail "Wrong dense weights"
grep -F "effective: batch=$MAX_BATCH ctx=$MAX_CTX prefill_chunk=$PREFILL_CHUNK kv=$KV " "$RUNTIME/engine-start.log" | grep -F 'vmm_kv=1' || fail "Effective engine configuration changed"
  grep -Fq 'DSpark pool active: 4' "$RUNTIME/engine-start.log" || fail "Missing draft pool"
docker start "$HTTP_ID" >/dev/null
PROBE="$HOST"
[[ "$HOST" == "0.0.0.0" ]] && PROBE="127.0.0.1"
for ((n=0; n<180; n++)); do
  running "$ENGINE_ID"; running "$HTTP_ID"
  if curl --noproxy '*' -fsS --max-time 3 "http://$PROBE:$PORT/health" 2>/dev/null; then
    echo
    docker logs "$HTTP_ID" > "$RUNTIME/http-start.log" 2>&1
    if ((NO_VISION == 0)); then
      grep -Fq 'Preloaded Qwen4ExpVisionModel on cuda:0' "$RUNTIME/http-start.log" || fail "GPU vision not ready"
    fi
    # Release Linux page cache for checkpoint + ALL loaded sidecars INCLUDING our custom Swift+SB dense QTIP!
    python3 -IB - "$ALDRISE_REPO/scripts" "$QUANT_CAL" "$MODEL_DIR" "$PINNED_SIDECAR_FILE" "$W13" "$W2" <<'PYTHON'
import os, sys
from pathlib import Path
sys.path.insert(0,sys.argv.pop(1))
from check_v8_assets import selected_files
cal, model = Path(sys.argv[1]), Path(sys.argv[2])
files = [cal / f for f in selected_files("0",sys.argv[4],sys.argv[5]) + [sys.argv[3]]]
files += [model / f"model-{n:05d}-of-00011.safetensors" for n in range(1, 12)]
advised = 0
for p in files:
    if p.is_file():
        with p.open("rb") as h:
            try:
                os.posix_fadvise(h.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)
                advised += 1
            except (AttributeError, OSError):
                pass
print(f"[italian-job] Requested clean page cache release for {advised} weight/sidecar files")
PYTHON
    python3 -IB "$SCRIPT_DIR/tools/manifest.py" "$ALDRISE_REPO" "$ENV_SRC" "$IMAGE" "$ENGINE_ID" "$HTTP_ID" "$RUNTIME/engine.env" > "$RUNTIME/manifest.json"
    trap - EXIT INT TERM
    echo "[italian-job] READY ($PROFILE) at http://$PROBE:$PORT/v1 (runtime=$RUNTIME)"
    exit 0
  fi
  sleep 1
done
fail "HTTP readiness timeout"
