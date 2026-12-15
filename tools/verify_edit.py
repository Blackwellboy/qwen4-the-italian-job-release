"""Verify the complete Swift + Spellbreaker overlay and K4 sidecar without mutating assets."""
import hashlib, re
import json
import struct
import sys
from pathlib import Path

def require(condition, reason):
    if not condition:
        raise ValueError(reason)

def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        while data := f.read(4 << 20):
            h.update(data)
    return h.hexdigest()

def header(f):
    n, = struct.unpack('<Q', f.read(8))
    require(0 < n <= 128 << 20, "bad safetensors header")
    h = json.loads(f.read(n))
    h.pop('__metadata__', None)
    return h, n + 8

def inside_model(model, name):
    """Permit normal files and relative links into this single Hub repo's blobs."""
    model=model.resolve(strict=True)
    require(Path(name).name==name and name not in (".",".."), "invalid checkpoint file")
    src=model/name
    resolved=src.resolve(strict=True)
    if resolved.is_relative_to(model):
        return resolved
    root=model.parent.parent
    blobs=root/"blobs"
    require(model.parent.name=="snapshots" and re.fullmatch("[0-9a-f]{40}",model.name)
            and root.name.startswith("models--") and blobs.is_dir() and not blobs.is_symlink()
            and src.is_symlink() and not src.readlink().is_absolute()
            and resolved.parent==blobs, "external checkpoint file")
    return resolved


def verify(model, overlay, packed):
    require(packed.resolve(strict=True).is_relative_to(packed.parent.resolve()), "external sidecar")
    require(digest(packed) == '9c5101a04be5d778fdb83d76ead842790109a00d06f2bd1d75039f20ef41d142', 'wrong K4 sidecar')
    require(digest(overlay) == 'ed1c8d57d4cc9230b189694843006c375f92e899f9b09e80b3a60d2e5cafecd7', 'wrong overlay')
    index = json.loads(inside_model(model,'model.safetensors.index.json').read_text())['weight_map']
    for filename in set(index.values()):
        inside_model(model,filename)
    plan = {}
    seen = set()
    with overlay.open('rb') as src:
        weights, offset = header(src)
        require(len(weights) == 130, 'incomplete overlay')
        for k, spec in weights.items():
            names = {k, 'model.language_model.' + k.removeprefix('model.'), k.replace('model.language_model.', 'model.')}
            matches = names.intersection(index)
            require(len(matches) == 1, k)
            name = matches.pop()
            require(name not in seen, name)
            seen.add(name)
            path = inside_model(model,index[name])
            plan.setdefault(path, []).append((name, spec))
        for path, items in plan.items():
            with path.open('rb') as sh:
                tensors, base = header(sh)
                for name, spec in items:
                    t = tensors[name]
                    require(t['shape'] == spec['shape'] and t['dtype'] == spec['dtype'] == 'BF16', name)
                    a,b = spec['data_offsets']
                    c,d = t['data_offsets']
                    require(0 < b-a == d-c, name)
                    src.seek(offset+a)
                    sh.seek(base+c)
                    left = b-a
                    while left:
                        n = min(left, 4 << 20)
                        chunk = src.read(n)
                        require(len(chunk) == n and chunk == sh.read(n), name)
                        left -= n
    print('Matched all 130 overlay tensors and the packed QTIP sidecar')

if __name__ == '__main__':
    verify(*map(Path, sys.argv[1:]))
