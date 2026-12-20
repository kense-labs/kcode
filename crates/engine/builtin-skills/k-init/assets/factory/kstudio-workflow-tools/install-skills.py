#!/usr/bin/env python3
"""Install Kburn skills into verified discovery directories, preserving customization."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile

if sys.version_info < (3, 10):
    raise SystemExit('Kburn requires Python 3.10 or newer.')

SKILLS = ('k-init', 'k-status', 'k-progress', 'k-plan', 'k-go', 'k-yolo', 'k-task', 'k-loop', 'k-goal', 'k-wiki', 'k-clean', 'k-review')
# Discovery paths verified against official documentation; native runtime is a separate check.
AGENTS = {
    'generic': ('.agents/skills', '.agents/skills'),
    'codex': ('.agents/skills', '.agents/skills'),
    'claude': ('.claude/skills', '.claude/skills'),
    'cursor': ('.cursor/skills', '.cursor/skills'),
    'copilot': ('.github/skills', '.copilot/skills'),
    'opencode': ('.opencode/skills', '.config/opencode/skills'),
    'gemini': ('.gemini/skills', '.gemini/skills'),
    'antigravity': ('.agents/skills', '.gemini/config/skills'),
    'amp': ('.agents/skills', '.config/agents/skills'),
    'pi': ('.agents/skills', '.agents/skills'),
    'cline': ('.cline/skills', '.cline/skills'),
    'roo': ('.roo/skills', '.roo/skills'),
    'kilo': ('.kilo/skills', '.kilo/skills'),
    'kiro': ('.kiro/skills', '.kiro/skills'),
    'windsurf': ('.agents/skills', '.agents/skills'),
    'qwen': ('.qwen/skills', '.qwen/skills'),
    'kimi': ('.kimi-code/skills', '.kimi-code/skills'),
    'codebuddy': ('.codebuddy/skills', '.codebuddy/skills'),
    'qoder': ('.qoder/skills', '.qoder/skills'),
    'goose': ('.agents/skills', '.agents/skills'),
    'droid': ('.factory/skills', '.factory/skills'),
    'continue': ('.continue/skills', '.continue/skills'),
    'trae': ('.trae/skills', '.trae/skills'),
}
ALIASES = {'claude-code': 'claude', 'copilot-cli': 'copilot', 'qwen-code': 'qwen', 'kimi-code': 'kimi', 'factory': 'droid'}
OVERRIDES = {'claude': 'CLAUDE_CONFIG_DIR', 'continue': 'CONTINUE_GLOBAL_DIR', 'codebuddy': 'CODEBUDDY_CONFIG_DIR', 'kimi': 'KIMI_CODE_HOME'}
MANIFEST = '.kburn-manifest.json'
SCHEMA = 'kburn.skill-install.v1'


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def safe(path: Path) -> Path:
    path = Path(os.path.abspath(path.expanduser()))
    for component in (*reversed(path.parents), path):
        if component.is_symlink() or (hasattr(component, 'is_junction') and component.is_junction()):
            raise ValueError(f'refusing symbolic link or junction: {component}')
        if component != path and component.exists() and not component.is_dir():
            raise ValueError(f'parent is not a directory: {component}')
    return path


def files_under(directory: Path, *, exclude_cache: bool = False) -> dict[str, bytes]:
    safe(directory)
    files = {}
    if not directory.is_dir():
        raise ValueError(f'expected a directory: {directory}')
    for item in sorted(directory.rglob('*')):
        safe(item)
        if exclude_cache and ('__pycache__' in item.parts or item.suffix == '.pyc'):
            continue
        if item.is_dir():
            continue
        if not stat.S_ISREG(item.stat().st_mode):
            raise ValueError(f'not a regular file: {item}')
        files[item.relative_to(directory).as_posix()] = item.read_bytes()
    return files


def source_files(source: Path) -> dict[str, bytes]:
    result = {}
    for name in SKILLS:
        folder = source / name
        items = files_under(folder, exclude_cache=True)
        if 'SKILL.md' not in items:
            raise ValueError(f'missing SKILL.md: {folder}')
        result.update({name + '/' + key: data for key, data in items.items()})
    return result


def managed_files(base: Path) -> dict[str, str]:
    path = safe(base / MANIFEST)
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(data, dict) or data.get('schema') != SCHEMA or data.get('package') != 'kense-labs/kburn' or not isinstance(data.get('files'), dict):
        raise ValueError(f'unknown or invalid ownership manifest: {path}')
    for name, sha in data['files'].items():
        relative = Path(name)
        if not relative.parts or relative.is_absolute() or '..' in relative.parts or relative.parts[0] not in SKILLS or not isinstance(sha, str) or len(sha) != 64 or any(char not in '0123456789abcdef' for char in sha):
            raise ValueError(f'invalid managed file: {name}')
        safe(base / relative)
    return data['files']


def plan(base: Path, incoming: dict[str, bytes]) -> dict:
    safe(base)
    if base.exists() and not base.is_dir():
        raise ValueError(f'discovery path is not a directory: {base}')
    managed = managed_files(base)
    conflicts, changes, current = [], [], {}
    for skill in SKILLS:
        folder = safe(base / skill)
        if folder.exists():
            current.update({skill + '/' + key: data for key, data in files_under(folder).items()})
    for name in sorted(set(incoming) | set(managed)):
        target = safe(base / name)
        if target.exists() and not target.is_file():
            raise ValueError(f'file destination is not a regular file: {target}')
        if any(existing.casefold() == name.casefold() and existing != name for existing in current):
            conflicts.append(name)
        actual, desired, old_hash = current.get(name), incoming.get(name), managed.get(name)
        if actual is not None and old_hash is not None and digest(actual) != old_hash:
            if desired != actual:
                conflicts.append(name)
        elif actual is not None and old_hash is None and desired != actual:
            conflicts.append(name)
        if actual != desired:
            changes.append(name)
    manifest = {'schema': SCHEMA, 'package': 'kense-labs/kburn', 'files': {name: digest(data) for name, data in sorted(incoming.items())}}
    encoded = (json.dumps(manifest, sort_keys=True, indent=2) + '\n').encode()
    path = base / MANIFEST
    manifest_changed = not path.exists() or path.read_bytes() != encoded
    return {'base': base, 'incoming': incoming, 'current': current, 'managed': managed, 'conflicts': conflicts,
            'changes': changes, 'manifest': encoded, 'manifest_changed': manifest_changed}


def write_tree(directory: Path, files: dict[str, bytes]) -> None:
    for name, data in files.items():
        target = directory / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        target.chmod(0o755 if target.suffix == '.sh' else 0o644)


def apply(plans: list[dict]) -> None:
    """Stage complete skill directories; roll back directory swaps on a write failure."""
    locks, stages, swaps, old_manifests, created_directories = [], [], [], [], []
    try:
        for item in plans:
            base = item['base']
            pending = []
            parent = base
            while not parent.exists():
                pending.append(parent)
                parent = parent.parent
            for directory in reversed(pending):
                safe(directory).mkdir()
                created_directories.append(directory)
            lock = safe(base / '.kburn-install.lock')
            descriptor = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            os.close(descriptor)
            locks.append(lock)
            fresh = plan(base, item['incoming'])
            if fresh['conflicts'] or fresh['current'] != item['current'] or fresh['managed'] != item['managed']:
                raise ValueError(f'destination changed since preflight: {base}')
            staging = Path(tempfile.mkdtemp(prefix='.kburn-stage-', dir=base))
            stages.append(staging)
            for skill in SKILLS:
                if not any(name.startswith(skill + '/') for name in item['changes']):
                    continue
                new = staging / ('new-' + skill)
                existing = base / skill
                if existing.exists():
                    shutil.copytree(existing, new, copy_function=shutil.copy2)
                else:
                    new.mkdir()
                for name in item['managed']:
                    if name.startswith(skill + '/') and name not in item['incoming']:
                        (new / name[len(skill) + 1:]).unlink(missing_ok=True)
                write_tree(new, {name[len(skill) + 1:]: data for name, data in item['incoming'].items() if name.startswith(skill + '/')})
            (staging / 'manifest').write_bytes(item['manifest'])
            old_manifests.append((base / MANIFEST, (base / MANIFEST).read_bytes() if (base / MANIFEST).exists() else None))
            for skill in SKILLS:
                new = staging / ('new-' + skill)
                if not new.exists():
                    continue
                target = safe(base / skill)
                backup = staging / ('old-' + skill)
                existed = target.exists()
                if existed:
                    os.replace(target, backup)
                swaps.append((target, backup, existed))
                os.replace(new, target)
            os.replace(staging / 'manifest', base / MANIFEST)
    except BaseException:
        for path, data in reversed(old_manifests):
            if data is None:
                path.unlink(missing_ok=True)
            else:
                path.write_bytes(data)
        for target, backup, existed in reversed(swaps):
            if target.exists():
                shutil.rmtree(target)
            if existed and backup.exists():
                os.replace(backup, target)
        raise
    finally:
        for directory in stages:
            shutil.rmtree(directory, ignore_errors=True)
        for lock in locks:
            lock.unlink(missing_ok=True)
        for directory in reversed(created_directories):
            try:
                directory.rmdir()
            except OSError:
                pass


def main(argv=None, *, home: Path | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--agent', action='append', default=[], help='agent name, comma-separated names, or all (default: generic)')
    scope = parser.add_mutually_exclusive_group()
    scope.add_argument('--project', type=Path, help='project directory (default: current directory)')
    scope.add_argument('--global', dest='global_install', action='store_true', help='use user discovery directories')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--dry-run', action='store_true', help='report the plan without any filesystem writes')
    mode.add_argument('--check', action='store_true', help='read-only check; exit 1 on drift')
    parser.add_argument('--list-agents', action='store_true')
    parser.add_argument('--source', type=Path, default=Path(__file__).resolve().parents[1] / 'skills', help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    report = {'schema': SCHEMA, 'status': 'blocked', 'mode': 'check' if args.check else 'dry_run' if args.dry_run else 'install', 'native_runtime_verified': False}
    try:
        if args.list_agents:
            print(json.dumps([{'agent': name, 'project': paths[0], 'global': '~/' + paths[1]} for name, paths in AGENTS.items()], indent=2))
            return 0
        requested = [ALIASES.get(name, name) for value in (args.agent or ['generic']) for name in value.split(',')]
        unknown = set(requested) - AGENTS.keys() - {'all'}
        if unknown:
            raise ValueError('unknown agents: ' + ', '.join(sorted(unknown)))
        if 'all' in requested:
            requested = list(AGENTS)
        incoming = source_files(safe(args.source))
        root = safe((home or Path.home()) if args.global_install else (args.project or Path.cwd()))
        targets = {}
        for agent in requested:
            path = root / AGENTS[agent][int(args.global_install)]
            variable = OVERRIDES.get(agent)
            if args.global_install and variable and os.environ.get(variable):
                override = Path(os.environ[variable]).expanduser()
                if not override.is_absolute():
                    raise ValueError(f'{variable} must be absolute')
                path = override / 'skills'
            if args.global_install and agent == 'opencode' and os.environ.get('XDG_CONFIG_HOME'):
                override = Path(os.environ['XDG_CONFIG_HOME']).expanduser()
                if not override.is_absolute():
                    raise ValueError('XDG_CONFIG_HOME must be absolute')
                path = override / 'opencode/skills'
            targets.setdefault(safe(path), []).append(agent)
        plans = [plan(base, incoming) for base in sorted(targets)]
        report['targets'] = [{'path': str(item['base']), 'agents': targets[item['base']], 'changed_files': item['changes'], 'manifest_changed': item['manifest_changed'], 'conflicts': item['conflicts']} for item in plans]
        if any(item['conflicts'] for item in plans):
            report['status'] = 'conflict'
            code = 1
        elif args.check:
            code = int(any(item['changes'] or item['manifest_changed'] for item in plans))
            report['status'] = 'drift' if code else 'current'
        elif args.dry_run:
            report['status'], code = 'planned', 0
        else:
            changed = [item for item in plans if item['changes'] or item['manifest_changed']]
            if changed:
                apply(changed)
            report['status'], code = 'installed' if changed else 'current', 0
        print(json.dumps(report, indent=2))
        return code
    except (OSError, ValueError, TypeError, KeyError) as error:
        report['error'] = str(error)
        print(json.dumps(report, indent=2), file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
