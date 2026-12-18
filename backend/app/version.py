"""Which version of the code is running.

- `version` is the human-friendly number from the VERSION file at the repository root (bump it by hand for a release).
- `commit` is the exact Git commit. On Render it comes from RENDER_GIT_COMMIT, which Render sets to the commit it
  deployed. Elsewhere APP_GIT_COMMIT can be set; on a developer computer it is read from the local git checkout
  (`dirty` is true when there are uncommitted changes). If none of these is available, it is "unknown", never a guess.
"""
import os
import re
import subprocess
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
_SHA = re.compile(r"^[0-9a-f]{7,64}$")
_SLUG = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")


def _read_version() -> str:
    try:
        text = (ROOT / "VERSION").read_text().strip()
    except OSError:
        return "unknown"
    return text if re.fullmatch(r"[0-9A-Za-z.+-]{1,32}", text) else "unknown"


def _git(*args: str) -> str | None:
    if not (ROOT / ".git").exists():
        return None
    try:
        out = subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True, timeout=3, check=True)
    except (OSError, subprocess.SubprocessError):
        return None
    return out.stdout.strip()


@lru_cache(maxsize=1)
def get_version_info() -> dict:
    commit = None
    source = "unknown"
    dirty = None
    branch = None
    for name, label in (("RENDER_GIT_COMMIT", "render"), ("APP_GIT_COMMIT", "env")):
        value = os.getenv(name, "").strip().lower()
        if _SHA.match(value):
            commit, source = value, label
            break
    if commit:
        branch = os.getenv("RENDER_GIT_BRANCH", "").strip() or None
    else:
        head = (_git("rev-parse", "HEAD") or "").lower()
        if _SHA.match(head):
            commit, source = head, "local-git"
            dirty = bool(_git("status", "--porcelain", "--untracked-files=no"))
            branch = _git("rev-parse", "--abbrev-ref", "HEAD") or None
    repo = os.getenv("RENDER_GIT_REPO_SLUG", "").strip() or os.getenv("APP_GIT_REPO", "").strip()
    repo = repo if _SLUG.match(repo) else None
    return {
        "version": _read_version(),
        "commit": commit or "unknown",
        "commit_short": commit[:7] if commit else "unknown",
        "commit_source": source,  # render | env | local-git | unknown
        "branch": branch,
        "dirty": dirty,  # only known for local-git: true = the running code has uncommitted changes
        "repository": repo,
        "commit_url": f"https://github.com/{repo}/commit/{commit}" if repo and commit else None,
    }
