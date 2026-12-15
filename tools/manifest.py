"""Record actual local launch provenance without exporting host paths or unrelated environment."""
import hashlib, json, subprocess, sys
from pathlib import Path

repo, env, image, engine, http = sys.argv[1:6]
def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def inspect(cid):
    cfg, = json.loads(subprocess.check_output(["docker","inspect",cid]))
    if cfg["Id"] != cid or cfg["Image"] != image or not cfg["State"]["Running"]:
        raise SystemExit("Container identity or readiness changed")
    return cfg
e, h = inspect(engine), inspect(http)
values = dict(v.split("=",1) for v in e["Config"]["Env"] if "=" in v)
keys = ["Q4_DISAGG_MIN_M","Q4_W18_RTE_LOG","Q4_QTIP_SHORT_PF","Q4_DISAGG_NVFP4_PF","Q4_MAX_THINK_TOKS","Q4_THINK_LOOP_BREAK","Q4_PF_POST_SNAP","Q4_PF_SNAP_TAIL","Q4_W10_GDN_PIPE","Q4_ARCHIVE_MAX_MB",
        "Q4_RC20_FP8_QSA","Q4_THINK_BUDGET_CAP","Q4_RAGGED_SHORT_PF",
        "Q4_SAM_FP8_DENSE","Q4_SAM_PF160_MOE"]
print(json.dumps(dict(upstream=subprocess.check_output(["git","-C",repo,"rev-parse","HEAD"],text=True).strip(),
    image=image, engine_args=e["Args"],http_args=h["Args"], policy={k:values.get(k) for k in keys},
    file_sha256={f:sha(Path(repo)/f) for f in ("build/q4_engine","build/libdual_sam_v2.so","server/server_ipc.py","SHA256SUMS.sidecars")},
    env_sha256=sha(env), effective_env_sha256=sha(Path(sys.argv[6])), launcher_sha256=sha(Path(__file__).resolve().parents[1]/"serve_italian_job.sh"),
    dense_sha256="9c5101a04be5d778fdb83d76ead842790109a00d06f2bd1d75039f20ef41d142"),indent=2))
