"""Rebuild both implementations and run the supplied public checker on Windows."""
import argparse
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
DATA = ROOT / '数据'
sys.path.insert(0, str(DATA))
import rt_eval


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def vcvars():
    if 'VCVARS64' in os.environ:
        return os.environ['VCVARS64']
    finder = Path(os.environ['ProgramFiles(x86)']) / 'Microsoft Visual Studio/Installer/vswhere.exe'
    path = subprocess.check_output([finder, '-latest', '-products', '*', '-utf8', '-find',
                                    r'VC\Auxiliary\Build\vcvars64.bat'], encoding='utf8').strip()
    if not path:
        raise RuntimeError('Set VCVARS64 to the path of vcvars64.bat')
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick', action='store_true', help='one pair without the idle gate')
    parser.add_argument('--arch', default='sm_120', choices=['sm_120', 'sm_89'])
    args = parser.parse_args()
    cpus = f'0-{min(28, os.cpu_count() or 1)-1}'
    flags = f'-O3 -std=c++17 -arch={args.arch} -Xcompiler "/O2 /utf-8 /Zc:preprocessor"'
    dest = ROOT / 'runs' / datetime.now().strftime('%Y%m%d_%H%M%S_%f')
    dest.mkdir(parents=True)
    print(dest)
    meta = dict(source='solution.cu', sha256=sha(ROOT/'solution.cu'), baseline=sha(ROOT/'reference.cu'),
                flags=flags, cpus=cpus, formal=False, full=not args.quick)
    (dest/'local.json').write_text(json.dumps(meta, indent=2), 'utf8')
    with tempfile.TemporaryDirectory(prefix='garden_') as work:
        p = Path(work)
        for name in ('rt.h','render_math.cuh','bvh.hpp','grader.cu','tests/micro.cu',
                     'reference.cu','solution.cu','数据/sample.bin'):
            shutil.copyfile(ROOT/name, p/Path(name).name)
        cmds = ['@echo off', f'call "{vcvars()}" >nul || exit /b 1']
        nvcc = Path(os.environ['CUDA_PATH'])/'bin/nvcc.exe'
        for name, main_source, impl in [('reference','grader','reference'),
                                        ('solution','grader','solution'), ('micro','micro','solution')]:
            cmds.append(f'"{nvcc}" {flags} -o {name}.exe {main_source}.cu {impl}.cu || exit /b 1')
        (p/'compile.cmd').write_text('\n'.join(cmds)+'\n', encoding='mbcs')
        subprocess.run(['cmd.exe','/d','/c','compile.cmd'], cwd=p, check=True,
                       env=dict(os.environ, TEMP=work, TMP=work))
        tests = subprocess.run([p/'micro.exe'], cwd=p, text=True, stdout=subprocess.PIPE)
        print(tests.stdout)
        (dest/'micro.txt').write_text(tests.stdout,'utf8')
        tests.check_returncode()
        subprocess.run([p/'solution.exe','sample.bin','sample-out.bin'], cwd=p, check=True)
        sample = rt_eval.compare(p/'sample-out.bin', DATA/'sample_expected.bin', 0, 16, 12)
        print('Sample',sample)
        (dest/'sample.json').write_text(json.dumps(sample,indent=2),'utf8')
        if sample['status'] != 'pass' or sample['exception_pixels']:
            raise SystemExit('Sample failed')
        report = rt_eval.evaluate(p/'solution.exe',DATA,json.loads((DATA/'manifest.json').read_text('utf8')),
                                  cpus=cpus, quick=args.quick, idle=not args.quick, output_dir=dest,
                                  baseline_exe=p/'reference.exe')
    if not all(r['status']=='pass' for row in report['rows'] for r in row['runs']):
        raise SystemExit('Check results.json')
    print('PUBLIC CHECK PASS')


if __name__ == '__main__':
    main()
