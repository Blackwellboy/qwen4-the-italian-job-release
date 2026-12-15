"""Build a separate checkpoint from a verified base and fixed BF16 overlay."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys

sys.path.insert(0,str(Path(__file__).resolve().parent))
from verify_edit import require, header, digest, verify

FILES = json.loads(Path(__file__).with_name("base.json").read_text())
OVERLAY = "ed1c8d57d4cc9230b189694843006c375f92e899f9b09e80b3a60d2e5cafecd7"

def check_file(path, spec):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size==spec["size"], f"Bad size or path: {path.name}")
    if "lfs" in spec:
        require(digest(path)==spec["lfs"]["sha256"], f"Base SHA-256 mismatch: {path.name}")
    else:
        raw=path.read_bytes()
        require(hashlib.sha1(b"blob "+str(len(raw)).encode()+b"\0"+raw).hexdigest()==spec["blobId"],f"Git blob mismatch: {path.name}")

def apply(model,overlay):
    require(digest(overlay)==OVERLAY,"Wrong edit")
    mapping=json.loads((model/'model.safetensors.index.json').read_text())['weight_map']
    used=set()
    plan={}
    with overlay.open('rb') as src:
        edits,offset=header(src)
        require(len(edits)==130,'Expected 130 tensors')
        for k,spec in edits.items():
            keys={k,'model.language_model.'+k.removeprefix('model.'),k.replace('model.language_model.','model.')}
            matches=keys.intersection(mapping)
            require(len(matches)==1,'Unmatched tensor '+k)
            name=matches.pop()
            require(name not in used,'Duplicate edit')
            used.add(name)
            filename=mapping[name]
            require(filename in {f'model-{i:05d}-of-00011.safetensors' for i in range(1,12)},'Unexpected shard')
            plan.setdefault(filename,[]).append((name,spec))
        for filename,edits in plan.items():
            path=model/filename
            require(not path.is_symlink() and path.stat().st_nlink==1,'Expected a private shard copy')
            with path.open('r+b') as dst:
                weights,base=header(dst)
                for name,spec in edits:
                    item=weights[name]
                    require(item['dtype']==spec['dtype']=='BF16' and item['shape']==spec['shape'],name)
                    a,b=spec['data_offsets']
                    c,d=item['data_offsets']
                    require(0<=a<b and 0<=c<d and b-a==d-c and base+d<=path.stat().st_size,name)
                    src.seek(offset+a)
                    dst.seek(base+c)
                    remaining=b-a
                    while remaining:
                        buf=src.read(min(4<<20,remaining))
                        require(bool(buf) and dst.write(buf)==len(buf),'Short I/O')
                        remaining-=len(buf)
                dst.flush()
                os.fsync(dst.fileno())

def assemble(base,out,overlay,packed):
    require(not out.exists() and not out.is_symlink(),'Destination already exists')
    stage=out.with_name(out.name+'.building')
    stage.mkdir(mode=0o700)
    for f in FILES:
        rel=Path(f['rfilename'])
        require(not rel.is_absolute() and '..' not in rel.parts,'Invalid path')
        p=stage/rel
        p.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(base/rel,p)
        check_file(p,f)
        print('Verified',rel,flush=True)
    apply(stage,overlay)
    verify(stage,overlay,packed)
    require(not out.exists(),'Destination appeared during build')
    stage.rename(out)

if __name__=='__main__':
    assemble(*map(Path,sys.argv[1:]))
