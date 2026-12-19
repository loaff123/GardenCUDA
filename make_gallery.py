"""Regenerate the static viewer from the measured float32 output and public oracle."""
import hashlib
import json
from pathlib import Path
import sys
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent
DATA = ROOT/'数据'
sys.path.insert(0, str(DATA))
import rt_eval

docs = ROOT/'docs'
evidence = ROOT/'evidence'
def load(path):
    return json.loads((evidence/path).read_text('utf8'))

def image(path):
    return np.fromfile(path,dtype='<f4').reshape(1080,1920,3).astype('float64')

def display(x):
    x = np.maximum(0, x*1.25)
    tone = np.clip(x*(2.51*x+.03)/(x*(2.43*x+.59)+.14),0,1)
    return np.rint(tone**(1/2.2)*255).astype('uint8')

def heat(error):
    # The fourth-root transfer makes sub-threshold differences visible.
    z = np.minimum(error*256, 1)**.25
    palette = [(7,23,32),(24,93,110),(78,193,178),(255,207,97),(255,75,50)]
    return np.stack([np.rint(np.interp(z,[0,.2,.45,.72,1],c)).astype('uint8')
                     for c in zip(*palette)],axis=-1)

machine = load('machine.json')
assert load('final/local.json')['sha256'] == machine['sha256']['solution.cu']
published = {**machine['sha256'], 'solution.cu': machine['published_solution_sha256']}
for filename,digest in published.items():
    assert hashlib.sha256((ROOT/filename).read_bytes()).hexdigest()==digest, filename
out,expected = evidence/'garden.f32',DATA/'expected/expected_01.bin'
report = load('final/results.json')
rows = report['rows']
g = rows[-1]
check = rt_eval.compare(out,expected,803,1920,1080)
assert check['status']=='pass'
for entry in g['runs']:
    assert all(entry[k]==v or (isinstance(v,(float,list)) and np.allclose(entry[k],v,atol=1e-14,rtol=1e-10))
               for k,v in check.items())
assert all(x['status']=='pass' for r in rows for x in r['runs']+r.get('baseline_runs',[]))
a, b = image(out), image(expected)
diff = np.abs(a-b).max(axis=2)
for name, rgb in [('garden',display(a)), ('standard',display(b)), ('heat',heat(diff))]:
    Image.fromarray(rgb).save(docs/(name+'.png'))
    print(name,rgb.shape)
def metric(item):
    r = item['runs'][-1]
    return [r[k] for k in ('exception_pixels','exception_limit','bias','rmse','max_error','worst_xy')]
payload = dict(baseline=[r['ms'] for r in g['baseline_runs']],solution=[r['ms'] for r in g['runs']],
               speedup=g['speedup'],quality=[metric(row) for row in rows],clean=load('clean/results.json')['rows'][-1]['speedup'],
               sha=machine['sha256']['solution.cu'],output=machine['sha256']['evidence/garden.f32'])
(docs/'data.js').write_text('const run = '+json.dumps(payload,indent=2)+';\n','utf8')
print('Max error',diff.max(),'at',check['worst_xy'],'exceptions',check['exception_pixels'])
