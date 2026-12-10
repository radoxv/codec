#!/usr/bin/env python3
"""Local V import DAG and strict allow-list audit for radoxv/codec."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXCLUDED = {'vendor', 'drift_tests', 'dist', 'build', 'profiles', 'governance', 'verifier', 'bridges', 'tools', '__pycache__'}
IMPORT = re.compile(r'^\s*import\s+([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)(?:\s|$|\{)', re.M)
MODULE = re.compile(r'^\s*module\s+([A-Za-z_]\w*)', re.M)
VMOD_NAME = re.compile(r"^\s*name:\s*'([^']+)'", re.M)
VMOD_DEPS_BLOCK = re.compile(r'^\s*dependencies:\s*\[([^\]]*)\]', re.M | re.S)
SINGLE_QUOTED = re.compile(r"'([^']*)'")

ALLOWED_VMOD_DEPENDENCIES = {
    'https://github.com/radoxv/base',
    'https://github.com/radoxv/memory',
    'https://github.com/radoxv/kernels',
}

# Strict per-module allowed runtime imports (Phase 03 acyclic DAG):
# - Allowed external runtime dependencies: ONLY `base`, `memory`, `kernels`
# - Forbidden: `collections`, `tasks`, `flow`, `storage`, `query`, `wire`, `ai`, `check`, `drift_v`
# - Strictly acyclic 2-layer internal DAG + audited vlib only
ALLOWED_RUNTIME_IMPORTS = {
    'codec': {'base.errors', 'memory', 'kernels.bits', 'kernels.bytes', 'io', 'math'},
    'codec.schema': {'base.errors', 'base.validate', 'kernels.bytes'},
    'codec.text': {'base.errors', 'memory', 'kernels.bytes'},
    'codec.json': {'codec', 'codec.schema', 'base.errors', 'memory', 'kernels.bytes', 'math', 'strconv'},
    'codec.schema_codec': {'codec', 'codec.schema', 'base.errors', 'memory', 'kernels.bits', 'kernels.bytes', 'math'},
    'codec.compress': {'codec', 'base.errors', 'base.resources', 'memory', 'kernels.bits', 'kernels.bytes'},
    'codec.interop': {'codec.schema', 'base.errors', 'memory', 'memory.layout'},
}

ALLOWED_ENTRYPOINT_IMPORTS = {
    'codec',
    'codec.schema',
    'codec.json',
    'codec.schema_codec',
    'codec.text',
    'codec.compress',
    'codec.interop',
    'base.errors',
    'base.validate',
    'base.resources',
    'memory',
    'memory.layout',
    'kernels.bits',
    'kernels.bytes',
}

FORBIDDEN_PREFIXES = ('drift_v', 'collections', 'tasks', 'flow', 'storage', 'query', 'wire', 'ai', 'check')
SHADOWED_BARE_IMPORTS = ('schema', 'json', 'schema_codec', 'text', 'compress', 'interop')


def root_module_name(root: Path) -> str:
    vmod = root / 'v.mod'
    if vmod.is_file():
        m = VMOD_NAME.search(vmod.read_text(encoding='utf-8'))
        if m:
            return m[1]
    return root.name


def module_key_for_path(root: Path, root_mod: str, path: Path) -> str:
    rel_parts = path.parent.relative_to(root).parts
    if not rel_parts:
        return root_mod
    if rel_parts[0] == root_mod:
        return '.'.join(rel_parts)
    return '.'.join((root_mod, *rel_parts))


def scan(root: Path, require_complete: bool = False):
    root_mod = root_module_name(root)
    paths = [
        p for p in root.rglob('*.v')
        if not any(x.startswith('.') or x in EXCLUDED for x in p.relative_to(root).parts)
    ]
    modules = {}
    file_mod = {}
    violations = []
    for p in paths:
        m = MODULE.search(p.read_text(encoding='utf-8'))
        if m and m[1] != 'main' and not p.name.endswith('_test.v'):
            key = module_key_for_path(root, root_mod, p)
            modules.setdefault(key, set()).add(m[1])
            file_mod[p] = key
            if key not in ALLOWED_RUNTIME_IMPORTS:
                violations.append(f'{p.relative_to(root)}: undeclared production module {key}')

    if require_complete:
        missing = sorted(set(ALLOWED_RUNTIME_IMPORTS) - set(modules))
        for mkey in missing:
            violations.append(f'missing expected production module: {mkey}')

    edges, entrypoints, external = set(), set(), set()
    vmod_path = root / 'v.mod'
    if not vmod_path.is_file():
        violations.append('v.mod: missing module manifest')
    else:
        vmod_txt = vmod_path.read_text(encoding='utf-8')
        dm = VMOD_DEPS_BLOCK.search(vmod_txt)
        if not dm:
            violations.append('v.mod: missing dependencies list')
        else:
            declared = set(SINGLE_QUOTED.findall(dm[1]))
            unexpected = sorted(declared - ALLOWED_VMOD_DEPENDENCIES)
            for dep in unexpected:
                violations.append(f'v.mod: disallowed external dependency {dep}')
            missing_deps = sorted(ALLOWED_VMOD_DEPENDENCIES - declared)
            for dep in missing_deps:
                violations.append(f'v.mod: missing required external dependency {dep}')

    for p in paths:
        rel = str(p.relative_to(root))
        imports_in_file = IMPORT.findall(p.read_text(encoding='utf-8'))
        for dst in imports_in_file:
            for sh in SHADOWED_BARE_IMPORTS:
                if dst == sh or dst.startswith(sh + '.'):
                    violations.append(
                        f'{rel}: bare import "{dst}" is shadowed inside repo by ./{sh}/; use codec.{sh}'
                    )
            if any(dst == pref or dst.startswith(pref + '.') for pref in FORBIDDEN_PREFIXES):
                violations.append(f'{rel} imports forbidden dependency {dst}')
        if p.name.endswith('_test.v'):
            continue
        src = file_mod.get(p, '')
        for dst in imports_in_file:
            if src in modules:
                allowed = ALLOWED_RUNTIME_IMPORTS.get(src)
                if allowed is not None and dst not in allowed:
                    violations.append(f'{rel}: disallowed runtime import {dst} from {src}')
                if dst in modules:
                    edges.add((src, dst))
                else:
                    external.add((rel, dst))
            elif dst in modules:
                entrypoints.add((rel, dst))
            else:
                if dst not in ALLOWED_ENTRYPOINT_IMPORTS:
                    violations.append(f'{rel}: disallowed entrypoint import {dst}')
                external.add((rel, dst))

    adj = {n: [] for n in modules}
    for a, b in edges:
        adj[a].append(b)
    visiting, done = set(), set()

    def visit(n):
        if n in visiting:
            violations.append(f'local import cycle through {n}')
            return
        if n in done:
            return
        visiting.add(n)
        for x in adj[n]:
            visit(x)
        visiting.remove(n)
        done.add(n)

    for n in sorted(adj):
        visit(n)

    return {
        'scope': 'direct local source imports with strict acyclic Phase-03 DAG (base + memory + kernels only) and vlib allow-list enforcement',
        'modules': sorted(modules),
        'runtime_import_candidates': sorted(edges),
        'entrypoint_import_candidates': sorted(entrypoints),
        'allowed_external_and_vlib_imports': sorted(external),
        'violations': sorted(set(violations)),
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root', type=Path, default=ROOT)
    p.add_argument('--allow-incomplete', action='store_true', help='Skip full 7-module completeness check during pre-implementation scaffold')
    a = p.parse_args()
    report = scan(a.root.resolve(), require_complete=not a.allow_incomplete)
    print(json.dumps(report, indent=2))
    raise SystemExit(1 if report['violations'] else 0)


if __name__ == '__main__':
    main()
