#!/usr/bin/env python3
"""Optional curated radoxv/codec mutation probe (manual review only, not a release gate)."""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MUTANTS = {
    'frame_skip_crc32c_check': (
        'frame.v',
        'if actual_crc != expected_crc {',
        'if false && actual_crc != expected_crc {',
    ),
    'json_allow_lone_surrogate': (
        'json/tokenizer.v',
        'if code >= 0xdc00 && code <= 0xdfff {',
        'if false && code >= 0xdc00 && code <= 0xdfff {',
    ),
    'compress_skip_ratio_guard': (
        'compress/limits.v',
        'if output_bytes > max_by_ratio {',
        'if false && output_bytes > max_by_ratio {',
    ),
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--run', action='store_true', help='execute baseline and mutants with installed V')
    a = p.parse_args()
    if not a.run:
        print(json.dumps(MUTANTS, indent=2))
        return
    if not shutil.which('v'):
        raise SystemExit('V is required')
    for rel, old, _ in MUTANTS.values():
        code = (ROOT / rel).read_text(encoding='utf-8')
        if code.count(old) != 1:
            raise SystemExit(f'Mutant anchor not unique in {rel}: review curated mutations')
    vmodules = f'{ROOT.parent}{os.pathsep}{Path.home() / ".vmodules"}'
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED='1', VMODULES=vmodules)
    (ROOT / '.drift-work').mkdir(exist_ok=True)
    result_dir = Path(tempfile.mkdtemp(prefix='mutation.', dir=ROOT / '.drift-work'))
    results = []
    copy_items = [
        'v.mod',
        'codec.v',
        'reader.v',
        'writer.v',
        'varint.v',
        'frame.v',
        'codec_test.v',
        'codec_laws_test.v',
        'schema',
        'json',
        'schema_codec',
        'text',
        'compress',
        'interop',
        'examples',
        'tools',
    ]
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / 'codec'
        target.mkdir()
        for item in copy_items:
            src = ROOT / item
            if src.is_dir():
                shutil.copytree(src, target / item)
            elif src.is_file():
                shutil.copyfile(src, target / item)
        baseline = subprocess.run(['python3', 'tools/test.py'], cwd=target, env=env)
        if baseline.returncode:
            raise SystemExit('Isolated baseline failed; no mutation result')
        for name, (rel, old, new) in MUTANTS.items():
            path = target / rel
            orig = path.read_text(encoding='utf-8')
            path.write_text(orig.replace(old, new, 1), encoding='utf-8')
            try:
                proc = subprocess.run(
                    ['python3', 'tools/test.py'],
                    cwd=target,
                    env=env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    timeout=240,
                )
                (result_dir / (name + '.log')).write_bytes(proc.stdout)
                status = 'survived' if proc.returncode == 0 else 'nonzero_unclassified'
                results.append({'mutant': name, 'status': status, 'exit_code': proc.returncode})
            except subprocess.TimeoutExpired:
                results.append({'mutant': name, 'status': 'timeout_unclassified'})
            finally:
                path.write_text(orig, encoding='utf-8')
    (result_dir / 'results.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    print(result_dir)
    print('Review nonzero outcomes manually; do not infer a mutation score.')
    if any(x['status'] == 'survived' for x in results):
        raise SystemExit(1)
    raise SystemExit('Manual classification required; no release verdict')


if __name__ == '__main__':
    main()
