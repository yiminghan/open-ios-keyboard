#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_FILE="$REPO_ROOT/Config/LocalSecrets.xcconfig"

mkdir -p "$(dirname "$OUT_FILE")"

python3 - "$REPO_ROOT" "$OUT_FILE" <<'PY'
import os
import subprocess
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
out_file = Path(sys.argv[2])

# TODO: Add DASHSCOPE_API_KEY and CLEANUP_API_KEY when re-enabling additional cloud providers.
allowed_keys = ("OPENAI_API_KEY",)

candidate_dirs = []
try:
    out = subprocess.check_output(
        ["git", "-C", str(repo_root), "worktree", "list", "--porcelain"],
        stderr=subprocess.DEVNULL,
        text=True,
    )
    for line in out.splitlines():
        if line.startswith("worktree "):
            wt = Path(line[len("worktree "):].strip())
            if wt != repo_root and wt not in candidate_dirs:
                candidate_dirs.append(wt)
except Exception:
    pass

# Current repo root has highest precedence over other worktrees.
candidate_dirs.append(repo_root)

values = {k: "" for k in allowed_keys}
loaded_sources = []

def parse_env_file(path: Path):
    if not path.is_file():
        return
    used = False
    for raw in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export "):].strip()
        if "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        if key not in values:
            continue
        val = val.strip()
        if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or (val[0] == "'" and val[-1] == "'")):
            val = val[1:-1]
        if val:
            values[key] = val
            used = True
    if used:
        loaded_sources.append(str(path))

for d in candidate_dirs:
    parse_env_file(d / ".env")
    parse_env_file(d / ".env.local")

def escape_xcconfig(val: str) -> str:
    # xcconfig treats `//` as a comment and `$()` as variable expansion.
    return val.replace("//", "/$()/").replace("\n", "").replace("\r", "")

lines = [
    "// Auto-generated from local .env (gitignored — DO NOT COMMIT).",
]
for key in allowed_keys:
    lines.append(f"{key} = {escape_xcconfig(values[key])}")

out_file.write_text("\n".join(lines) + "\n", encoding="utf-8")
os.chmod(out_file, 0o600)

present = [k for k in allowed_keys if values[k]]
if present:
    print(f"Synced local env keys into Config/LocalSecrets.xcconfig: {', '.join(present)}")
else:
    print("No local API keys found in .env; wrote empty Config/LocalSecrets.xcconfig")
PY
