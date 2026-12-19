#!/usr/bin/env bash
# Review only. A snapshot may be incomplete. Select each change by hand.
set -euo pipefail
umask 077
root=$(git rev-parse --show-toplevel)
self=$(realpath "$0")
cd "$root"
[[ -f LICENSE && ! -L LICENSE ]] || { echo 'Run this in the Axiom workspace.' >&2; exit 1; }
mode=${1:-review}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
case "$mode" in
  --pack)
    git archive --prefix=axiom/ --format=tar.gz HEAD >"$tmp/main.tgz"
    ;;
  review)
    if [[ "$self" == "$root/"* ]]; then
      [[ "$self" == "$root/axiom-pull.sh" ]] || { echo 'Use axiom-pull.sh in the root or run from /tmp.' >&2; exit 1; }
      exclude=$(git rev-parse --git-path info/exclude)
      mkdir -p "$(dirname "$exclude")"
      grep -Fxq /axiom-pull.sh "$exclude" 2>/dev/null || printf '\n/axiom-pull.sh\n' >> "$exclude"
      git check-ignore -q axiom-pull.sh
    fi
    ref=${AXIOM_REVIEW_REF:-privacy/migration-02}
    [[ "$ref" =~ ^[a-zA-Z0-9][a-zA-Z0-9._/-]*$ && "$ref" != *..* ]] || exit 2
    gh api "repos/DotNaos/axiom/tarball/$ref" >"$tmp/main.tgz"
    ;;
  *) echo 'Usage: bash axiom-pull.sh [--pack]' >&2; exit 2 ;;
esac

# Strip the archive prefix and all Git metadata. Neither branch nor author
# information is required. Keep known personal material out before transfer.
python3 - "$tmp/main.tgz" "$mode" "$self" <<'PY'
import base64, hashlib, io, os, re, sys, tarfile
from pathlib import Path

skip = {'Axiom.ax', 'LICENSE', 'AGENTS.md', 'GOALS.md', 'CLAUDE.md', 'work.axiom', 'roadmap.axiom', 'scripts/axiom-pull.sh', 'axiom-pull.sh',
        'web/src/defaults.ts', 'lib/icons.axiom', 'compiler/embedded.ax',
        'src/pages/AGENTS.axiom', 'src/pages/docs-sketch-README.axiom', 'src/settings/gitignore.axiom'}
skip_dirs = {'private', 'backup', 'backups', 'draft', 'drafts', 'sketch', 'research', 'deploy', 'project-channels'}
private = re.compile(rb'(?im)^\s*@draft\b|/Users/|/home/|/var/folders/|docs/sketch|DotNaos|doppler|\xe2\x80[\x9e\x9c]|\b[A-Z0-9._%+-]+@(?!example\.(?:com|org|net|invalid)\b)[A-Z0-9.-]+\.[A-Z]{2,}\b')
# Also catch private examples with underscores, workstation addresses and local login paths.
internal = re.compile(rb'(?i)(?:\b(?:net\.[a-z]{2}-home|[a-z]{2}-home\.net)\b|\b(?!qa[-_])[a-z]{2}[-_](?:pc|vps|macbook|yoga|mac)\b|\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+\b|(?:/Users/|/home/)\w+/|PRIVATE KEY-----|(?m:^\s*//[^:\n]{1,32},\s*20\d\d-\d\d-\d\d:\s*["\x27]))')
buf = io.BytesIO()
with tarfile.open(sys.argv[1], 'r:gz') as src, tarfile.open(fileobj=buf, mode='w:gz') as dst:
    # Refuse archives from before the privacy cleanup.
    policies = [m for m in src if m.isfile() and Path(m.name).parts[1:] == ('README.axiom',)]
    policy = src.extractfile(policies[0]).read() if len(policies) == 1 else b''
    if b'config ReviewPrivacy {' not in policy or b'config SourceFormats {' not in policy:
        sys.exit('Missing privacy checkpoint. Set AXIOM_REVIEW_REF to a cleaned private revision.')
    for member in src:
        parts = Path(member.name).parts[1:]
        if not member.isfile() or not parts or any(s.startswith('.') or s.lower() in skip_dirs for s in parts):
            continue
        path = Path(*parts)
        if path.is_absolute() or str(path) in skip or path.name.casefold() in {'agents.md', 'goals.md', 'claude.md', 'agents.axiom', 'goals.axiom'}:
            continue
        if private.search(str(path).encode()) or internal.search(str(path).encode()):
            continue
        data = src.extractfile(member).read()
        if b'\0' in data or private.search(data) or internal.search(data):
            continue
        record = tarfile.TarInfo(str(path))
        record.mode = member.mode & 0o777
        record.size = len(data)
        dst.addfile(record, io.BytesIO(data))
payload = buf.getvalue()
if sys.argv[2] == '--pack':
    source = Path(sys.argv[3]).read_text()
    header = source.split('# OFFLINE START\n', 1)[1].split('\n# OFFLINE END', 1)[0]
    target = Path('target/axiom-pull.sh')
    target.parent.mkdir(exist_ok=True)
    if target.parent.is_symlink() or target.is_symlink():
        sys.exit('Refusing linked output path')
    target.write_bytes(header.replace('@SHA@', hashlib.sha256(payload).hexdigest()).encode() + b'\n' + base64.encodebytes(payload) + b'AXIOM_END\n')
    print(target)
else:
    Path(sys.argv[1]).write_bytes(payload)
PY
if [[ "$mode" == --pack ]]; then exit 0; fi
python3 - "$tmp/main.tgz" <<'PY'
import sys, tarfile
from pathlib import Path
n = 0
with tarfile.open(sys.argv[1], 'r:gz') as src:
    for item in src:
        p = Path(item.name)
        if p.exists() or p.is_symlink() or any(d.is_symlink() or (d.exists() and not d.is_dir()) for d in p.parents):
            continue
        p.parent.mkdir(parents=True, exist_ok=True)
        with p.open('xb') as out:
            out.write(src.extractfile(item).read())
        p.chmod(item.mode)
        n += 1
print(n, 'new files. Nothing staged. Review each file before adding it.')
PY
exit 0

: <<'OFFLINE_TEMPLATE'
# OFFLINE START
#!/usr/bin/env bash
set -euo pipefail
self=$(realpath "$0")
cd "$(git rev-parse --show-toplevel)"
[[ -f LICENSE && ! -L LICENSE ]] || exit 1
if [[ "$self" == "$PWD/"* ]]; then
  [[ "$self" == "$PWD/axiom-pull.sh" ]] || { echo 'Use axiom-pull.sh at the root or run from /tmp.'; exit 1; }
  exclude=$(git rev-parse --git-path info/exclude)
  mkdir -p "$(dirname "$exclude")"
  grep -Fxq /axiom-pull.sh "$exclude" 2>/dev/null || printf '\n/axiom-pull.sh\n' >> "$exclude"
  git check-ignore -q axiom-pull.sh
fi
python3 - "$self" <<'PY'
import base64, hashlib, io, sys, tarfile
from pathlib import Path
data = base64.b64decode(Path(sys.argv[1]).read_bytes().split(b'\n# DATA\n', 1)[1].split(b'\nAXIOM_END\n', 1)[0])
if hashlib.sha256(data).hexdigest() != '@SHA@':
    sys.exit('Damaged snapshot')
n = 0
with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as src:
    for item in src:
        p = Path(item.name)
        if not item.isfile() or p.is_absolute() or any(s.startswith('.') for s in p.parts):
            continue
        if p.name.casefold() in {'agents.md', 'goals.md', 'claude.md', 'agents.axiom', 'goals.axiom'}:
            continue
        if p.exists() or p.is_symlink() or any(d.is_symlink() or (d.exists() and not d.is_dir()) for d in p.parents):
            continue
        p.parent.mkdir(parents=True, exist_ok=True)
        with p.open('xb') as out:
            out.write(src.extractfile(item).read())
        p.chmod(item.mode)
        n += 1
print(n, 'new files. Nothing staged. Review each file before adding it.')
PY
exit 0
: <<'AXIOM_END'
# DATA
# OFFLINE END
OFFLINE_TEMPLATE
