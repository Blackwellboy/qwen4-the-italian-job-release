from pathlib import Path
import json, os, re, shutil, subprocess as sp

state=Path("data/active")
if not state.is_file() or state.is_symlink():
    raise SystemExit("No active test recorded")
p=Path(state.read_text().strip())
if not re.fullmatch(r"/dev/shm/italian-job\.[a-zA-Z0-9]{8}",str(p)) or p.is_symlink() or p.stat().st_uid!=os.getuid():
    raise SystemExit("Unexpected runtime")
meta=json.loads((p/'manifest.json').read_text())
ids=[]
for suffix in ('http','engine'):
    name='italian_job_k4_'+suffix
    cid=sp.check_output(['docker','ps','-aq','--no-trunc','--filter','name=^/'+name+'$'],text=True).strip()
    if not cid: continue
    item,=json.loads(sp.check_output(['docker','inspect',cid]))
    if (item['Name']!='/'+name or item['Id']!=cid or item['Image']!=meta['image']
        or item['Args']!=meta[suffix+'_args'] or not any(m['Source']==str(p) and m['Destination']==str(p) for m in item['Mounts'])):
        raise SystemExit("Ownership could not be confirmed. No containers stopped.")
    ids.append(cid)
for cid in ids:
    sp.run(['docker','stop','-t','30',cid],check=True)
    sp.run(['docker','rm',cid],check=True)
shutil.rmtree(p)
state.unlink()
print("Stopped this test. Model files retained.")
