#!/usr/bin/env python3
"""
GitLens helper for Omarchy.

Pure Python 3 stdlib only. Read-only local multi-repository Git & worktree
scanner using `--no-optional-locks`, streaming `selectors` byte caps, home-
confined symlink-safe traversal, and owner UID verification.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import selectors
import shutil
import signal
import stat
import subprocess
import sys
import time
import urllib.parse
from typing import Any

MAX_OUT_BYTES = 256 * 1024
MAX_ERR_BYTES = 32 * 1024
MAX_REPOS = 40
MAX_DISCOVERY_ENTRIES = 1500
MAX_DISCOVERY_SEC = 1.5
MAX_WORKTREES_TOTAL = 80
MAX_ACTIVITY = 24
MAX_FILES_PER_REPO = 16
MAX_STASHES_PER_REPO = 5
ALLOWED_EDITORS = ("antigravity", "code", "zed", "cursor", "nvim")
SKIP_DIRS = {
    ".git", "node_modules", ".venv", "venv", "__pycache__", "target",
    "dist", "build", ".cache", ".next", ".nuxt", ".cargo", ".rustup",
    "vendor", ".Trash", ".local",
}
SSH_SCP_RE = re.compile(r"^(?:[A-Za-z0-9._-]+@)?([A-Za-z0-9][A-Za-z0-9.-]{0,127}):([A-Za-z0-9._/@-]{1,200})$")
HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9.-]{0,127}$")
SAFE_PATH_SEG_RE = re.compile(r"^/[A-Za-z0-9._~/@-]{1,200}$")


def clean_text(raw: Any, max_len: int = 120) -> str:
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", str("" if raw is None else raw)).strip()
    if len(s) > max_len:
        return s[: max(1, max_len - 1)] + "…"
    return s


def _terminate_and_reap(proc: subprocess.Popen[bytes]) -> None:
    pgid = proc.pid
    if pgid and pgid > 0:
        try:
            os.killpg(pgid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        except OSError:
            try:
                proc.kill()
            except OSError:
                pass
    else:
        try:
            proc.kill()
        except OSError:
            pass
    try:
        proc.wait(timeout=2.0)
    except (subprocess.TimeoutExpired, OSError):
        pass
    if pgid and pgid > 0:
        reap_deadline = time.monotonic() + 1.0
        while time.monotonic() < reap_deadline:
            try:
                os.killpg(pgid, 0)
            except (ProcessLookupError, OSError):
                break
            try:
                os.killpg(pgid, signal.SIGKILL)
            except OSError:
                break
            time.sleep(0.025)


def _run_bounded(
    argv: list[str],
    timeout: float = 2.0,
    max_bytes: int = MAX_OUT_BYTES,
    max_err_bytes: int = MAX_ERR_BYTES,
    env: dict[str, str] | None = None,
) -> tuple[int, str, str]:
    try:
        proc = subprocess.Popen(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            start_new_session=True,
        )
    except OSError as exc:
        return 127, "", clean_text(str(exc), 120)

    assert proc.stdout is not None and proc.stderr is not None
    sel = selectors.DefaultSelector()
    os.set_blocking(proc.stdout.fileno(), False)
    os.set_blocking(proc.stderr.fileno(), False)
    sel.register(proc.stdout.fileno(), selectors.EVENT_READ, data="out")
    sel.register(proc.stderr.fileno(), selectors.EVENT_READ, data="err")

    out_chunks: list[bytes] = []
    err_chunks: list[bytes] = []
    out_total = 0
    err_total = 0
    deadline = time.monotonic() + max(0.3, float(timeout))
    overflowed = False
    timed_out = False

    try:
        while sel.get_map():
            rem = deadline - time.monotonic()
            if rem <= 0:
                timed_out = True
                _terminate_and_reap(proc)
                break
            events = sel.select(timeout=min(0.15, rem))
            if not events:
                if proc.poll() is not None:
                    break
                continue
            for key, _ in events:
                try:
                    part = os.read(key.fileobj, 16384)
                except (BlockingIOError, OSError):
                    part = b""
                if not part:
                    sel.unregister(key.fileobj)
                    continue
                if key.data == "out":
                    if out_total + len(part) > max_bytes:
                        overflowed = True
                        _terminate_and_reap(proc)
                        break
                    out_chunks.append(part)
                    out_total += len(part)
                else:
                    if err_total + len(part) > max_err_bytes:
                        overflowed = True
                        _terminate_and_reap(proc)
                        break
                    err_chunks.append(part)
                    err_total += len(part)
            if overflowed:
                break
        if timed_out:
            return 124, "", "Git command timed out."
        if overflowed:
            return 122, "", "Git output exceeded safety size limit."
        rc = proc.wait(timeout=max(0.2, deadline - time.monotonic()))
        return (
            int(rc),
            b"".join(out_chunks).decode("utf-8", errors="replace"),
            b"".join(err_chunks).decode("utf-8", errors="replace"),
        )
    except subprocess.TimeoutExpired:
        _terminate_and_reap(proc)
        return 124, "", "Git command timed out."
    finally:
        sel.close()
        for fh in (proc.stdout, proc.stderr):
            try:
                fh.close()
            except OSError:
                pass
        _terminate_and_reap(proc)


def parse_remote_web_url(raw: str) -> str:
    """Convert an origin git remote URL (SSH or HTTPS) into a safe credential-free https:// URL."""
    s = (raw or "").strip()
    if not s or any(c in s for c in ("\r", "\n", "\x00", " ")):
        return ""
    m = SSH_SCP_RE.match(s)
    if m and "://" not in s:
        host = m.group(1).lower()
        path = "/" + m.group(2).lstrip("/")
    else:
        try:
            u = urllib.parse.urlparse(s)
        except ValueError:
            return ""
        if (u.scheme or "").lower() not in ("https", "http", "ssh"):
            return ""
        host = (u.hostname or "").strip().lower()
        path = u.path or ""
    if not host or not HOST_RE.match(host) or host.startswith("-"):
        return ""
    if path.endswith(".git"):
        path = path[:-4]
    path = path.rstrip("/")
    if not path or not SAFE_PATH_SEG_RE.match(path) or ".." in path:
        return ""
    return f"https://{host}{path}"


def parse_status_porcelain_v2(raw: str) -> dict[str, Any]:
    branch = ""
    head_oid = ""
    ahead = 0
    behind = 0
    staged = 0
    modified = 0
    untracked = 0
    conflicts = 0
    files: list[dict[str, Any]] = []

    def add_file(fpath: str, code: str, is_staged: bool, is_mod: bool) -> None:
        if len(files) >= MAX_FILES_PER_REPO:
            return
        fp = clean_text(fpath, 120)
        if not fp:
            return
        files.append({
            "path": fp,
            "code": code,
            "staged": is_staged,
            "modified": is_mod,
            "added": 0,
            "deleted": 0,
        })

    for line in (raw or "").splitlines():
        if line.startswith("# branch.head "):
            b = line[14:].strip()
            branch = "" if b == "(detached)" else clean_text(b, 48)
        elif line.startswith("# branch.oid "):
            oid = line[13:].strip()
            if oid != "(initial)":
                head_oid = oid[:7]
        elif line.startswith("# branch.ab "):
            parts = line[12:].strip().split()
            for tok in parts:
                if tok.startswith("+") and tok[1:].isdigit():
                    ahead = int(tok[1:])
                elif tok.startswith("-") and tok[1:].isdigit():
                    behind = int(tok[1:])
        elif line.startswith("1 "):
            xy = line[2:4]
            is_s = len(xy) == 2 and xy[0] != "."
            is_m = len(xy) == 2 and xy[1] != "."
            if is_s:
                staged += 1
            if is_m:
                modified += 1
            parts = line.split(" ", 8)
            if len(parts) >= 9:
                add_file(parts[8], "S" if (is_s and not is_m) else "M", is_s, is_m)
        elif line.startswith("2 "):
            xy = line[2:4]
            is_s = len(xy) == 2 and xy[0] != "."
            is_m = len(xy) == 2 and xy[1] != "."
            if is_s:
                staged += 1
            if is_m:
                modified += 1
            parts = line.split(" ", 9)
            if len(parts) >= 10:
                fpath = parts[9].split("\t", 1)[0]
                add_file(fpath, "S" if (is_s and not is_m) else "M", is_s, is_m)
        elif line.startswith("u "):
            conflicts += 1
            parts = line.split(" ", 10)
            if len(parts) >= 11:
                add_file(parts[10], "!", False, True)
        elif line.startswith("? "):
            untracked += 1
            add_file(line[2:].strip(), "?", False, False)

    if not branch:
        branch = head_oid or "HEAD"
    return {
        "branch": branch,
        "ahead": ahead,
        "behind": behind,
        "staged": staged,
        "modified": modified,
        "untracked": untracked,
        "conflicts": conflicts,
        "dirty": (staged + modified + untracked + conflicts) > 0,
        "files": files,
    }


def parse_diff_numstat(raw: str) -> dict[str, tuple[int, int]]:
    stats: dict[str, tuple[int, int]] = {}
    for line in (raw or "").splitlines():
        parts = line.split("\t", 2)
        if len(parts) < 3:
            continue
        add_s, del_s, fpath = parts[0].strip(), parts[1].strip(), parts[2].strip()
        add_n = int(add_s) if add_s.isdigit() else 0
        del_n = int(del_s) if del_s.isdigit() else 0
        prev = stats.get(fpath, (0, 0))
        stats[fpath] = (prev[0] + add_n, prev[1] + del_n)
    return stats


def parse_stash_list(raw: str) -> list[dict[str, str]]:
    out: list[dict[str, str]] = []
    for line in (raw or "").splitlines():
        parts = line.split("\x1f", 1)
        if len(parts) >= 2:
            out.append({
                "ref": clean_text(parts[0], 20),
                "message": clean_text(parts[1], 72),
            })
        if len(out) >= MAX_STASHES_PER_REPO:
            break
    return out


def detect_editor() -> str:
    for ed in ALLOWED_EDITORS:
        if shutil.which(ed):
            return ed
    return ""


def parse_worktree_porcelain(raw: str, main_path: str) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    cur: dict[str, Any] = {}
    main_real = os.path.realpath(main_path) if main_path else ""

    def flush() -> None:
        if not cur.get("path"):
            return
        wpath = str(cur["path"])
        wbranch = str(cur.get("branch") or cur.get("head") or "HEAD")
        if wbranch.startswith("refs/heads/"):
            wbranch = wbranch[11:]
        is_main = bool(main_real and os.path.realpath(wpath) == main_real)
        out.append({
            "path": wpath,
            "name": clean_text(os.path.basename(wpath.rstrip("/")) or wpath, 40),
            "branch": clean_text(wbranch, 48),
            "isMain": is_main,
            "bare": bool(cur.get("bare")),
        })

    for line in (raw or "").splitlines():
        if not line.strip():
            flush()
            cur = {}
            continue
        if line.startswith("worktree "):
            cur["path"] = line[9:].strip()
        elif line.startswith("HEAD "):
            cur["head"] = line[5:].strip()[:7]
        elif line.startswith("branch "):
            cur["branch"] = line[7:].strip()
        elif line.strip() == "bare":
            cur["bare"] = True
    flush()
    return [w for w in out if not w.get("bare")]


def _shorten_home(path: str, home_dir: str) -> str:
    if home_dir and (path == home_dir or path.startswith(home_dir + os.sep)):
        return "~" + path[len(home_dir):]
    return path


def discover_repos(
    scan_roots_csv: str,
    max_depth: int = 2,
    home_dir: str | None = None,
    require_home_confined: bool = True,
    max_entries: int = MAX_DISCOVERY_ENTRIES,
    time_budget_sec: float = MAX_DISCOVERY_SEC,
) -> list[str]:
    home = os.path.realpath(home_dir or os.path.expanduser("~"))
    uid = os.getuid()
    depth_limit = max(1, min(4, int(max_depth or 2)))
    entry_limit = max(1, int(max_entries or MAX_DISCOVERY_ENTRIES))
    deadline = time.monotonic() + max(0.05, float(time_budget_sec or MAX_DISCOVERY_SEC))
    roots_raw = [r.strip() for r in (scan_roots_csv or "").split(",") if r.strip()][:8]

    repos: list[str] = []
    seen_inodes: set[tuple[int, int]] = set()
    seen_repos: set[str] = set()
    visited_entries = 0

    def budget_exhausted() -> bool:
        return (
            len(repos) >= MAX_REPOS
            or visited_entries >= entry_limit
            or time.monotonic() >= deadline
        )

    def walk(cur: str, depth: int) -> None:
        nonlocal visited_entries
        if budget_exhausted():
            return
        try:
            st = os.lstat(cur)
        except OSError:
            return
        if not stat.S_ISDIR(st.st_mode) or stat.S_ISLNK(st.st_mode) or st.st_uid != uid:
            return
        ino_key = (st.st_dev, st.st_ino)
        if ino_key in seen_inodes:
            return
        seen_inodes.add(ino_key)

        git_entry = os.path.join(cur, ".git")
        try:
            gst = os.lstat(git_entry)
            if (stat.S_ISDIR(gst.st_mode) or stat.S_ISREG(gst.st_mode)) and gst.st_uid == uid:
                real = os.path.realpath(cur)
                if real not in seen_repos:
                    seen_repos.add(real)
                    repos.append(real)
                return
        except OSError:
            pass

        if depth >= depth_limit or budget_exhausted():
            return
        try:
            with os.scandir(cur) as it:
                for ent in it:
                    if budget_exhausted():
                        break
                    visited_entries += 1
                    if ent.name.startswith(".") or ent.name in SKIP_DIRS:
                        continue
                    try:
                        if ent.is_dir(follow_symlinks=False):
                            walk(ent.path, depth + 1)
                    except OSError:
                        pass
        except OSError:
            return

    for r in roots_raw:
        if budget_exhausted():
            break
        expanded = os.path.expanduser(r)
        real = os.path.realpath(expanded)
        if require_home_confined and not (real == home or real.startswith(home + os.sep)):
            continue
        if os.path.isdir(real):
            walk(real, 0)

    repos.sort(key=lambda p: os.path.basename(p).lower())
    return repos


def _inspect_repo(git_bin: str, repo_path: str, home_dir: str, full: bool) -> dict[str, Any] | None:
    rc, st_out, _ = _run_bounded(
        [git_bin, "-C", repo_path, "-c", "core.fsmonitor=false", "--no-optional-locks", "status", "--porcelain=v2", "--branch"],
        timeout=1.8,
    )
    if rc != 0:
        return None
    st = parse_status_porcelain_v2(st_out)

    rc_log, log_out, _ = _run_bounded(
        [git_bin, "-C", repo_path, "--no-optional-locks", "log", "-n", "3" if full else "1", "--format=%h%x1f%ct%x1f%s"],
        timeout=1.5,
    )
    commits: list[dict[str, Any]] = []
    if rc_log == 0 and log_out.strip():
        for ln in log_out.splitlines():
            parts = ln.split("\x1f")
            if len(parts) >= 3 and parts[1].isdigit():
                commits.append({
                    "hash": clean_text(parts[0], 12),
                    "epoch": int(parts[1]),
                    "subject": clean_text(parts[2], 80),
                })

    remote_url = ""
    worktrees: list[dict[str, Any]] = []
    stashes: list[dict[str, str]] = []
    files = list(st.get("files") or [])
    if full:
        if st["modified"] > 0 or st["staged"] > 0:
            diff_map: dict[str, tuple[int, int]] = {}
            if st["modified"] > 0:
                rc_d, d_out, _ = _run_bounded(
                    [git_bin, "-C", repo_path, "-c", "core.fsmonitor=false", "--no-optional-locks", "diff", "--numstat"],
                    timeout=0.9, max_bytes=65536,
                )
                if rc_d == 0:
                    for fp, (a, d) in parse_diff_numstat(d_out).items():
                        diff_map[fp] = (diff_map.get(fp, (0, 0))[0] + a, diff_map.get(fp, (0, 0))[1] + d)
            if st["staged"] > 0:
                rc_dc, dc_out, _ = _run_bounded(
                    [git_bin, "-C", repo_path, "-c", "core.fsmonitor=false", "--no-optional-locks", "diff", "--cached", "--numstat"],
                    timeout=0.9, max_bytes=65536,
                )
                if rc_dc == 0:
                    for fp, (a, d) in parse_diff_numstat(dc_out).items():
                        diff_map[fp] = (diff_map.get(fp, (0, 0))[0] + a, diff_map.get(fp, (0, 0))[1] + d)
            for item in files:
                if item["path"] in diff_map:
                    item["added"], item["deleted"] = diff_map[item["path"]]

        rc_st, st_list_out, _ = _run_bounded(
            [git_bin, "-C", repo_path, "-c", "core.fsmonitor=false", "--no-optional-locks", "stash", "list", "-n", str(MAX_STASHES_PER_REPO), "--format=%gd%x1f%gs"],
            timeout=0.8, max_bytes=16384,
        )
        if rc_st == 0 and st_list_out.strip():
            stashes = parse_stash_list(st_list_out)

        rc_rem, rem_out, _ = _run_bounded(
            [git_bin, "-C", repo_path, "--no-optional-locks", "remote", "get-url", "origin"],
            timeout=1.0,
        )
        if rc_rem == 0:
            remote_url = parse_remote_web_url(rem_out.strip())

        rc_wt, wt_out, _ = _run_bounded(
            [git_bin, "-C", repo_path, "--no-optional-locks", "worktree", "list", "--porcelain"],
            timeout=1.2,
        )
        if rc_wt == 0:
            worktrees = parse_worktree_porcelain(wt_out, repo_path)

    name = clean_text(os.path.basename(repo_path.rstrip("/")) or repo_path, 44)
    return {
        "id": repo_path,
        "name": name,
        "path": repo_path,
        "displayPath": _shorten_home(repo_path, home_dir),
        "branch": st["branch"],
        "ahead": st["ahead"],
        "behind": st["behind"],
        "staged": st["staged"],
        "modified": st["modified"],
        "untracked": st["untracked"],
        "conflicts": st["conflicts"],
        "dirty": st["dirty"],
        "files": files,
        "stashes": stashes,
        "stashCount": len(stashes),
        "remoteWebUrl": remote_url,
        "worktrees": worktrees,
        "worktreeCount": len(worktrees) if worktrees else 1,
        "lastCommit": commits[0] if commits else {"hash": "", "epoch": 0, "subject": ""},
        "_recentCommits": commits,
    }


def cmd_snapshot(
    scan_roots: str = "~/Work,~/Projects,~/Code,~/dev",
    max_depth: int = 2,
    full: bool = False,
    home_dir: str | None = None,
    require_home_confined: bool = True,
) -> dict[str, Any]:
    git_bin = shutil.which("git")
    if not git_bin:
        return {"ok": False, "error": "git is not installed.", "repos": [], "worktrees": [], "activity": [], "summary": {}}

    home = os.path.realpath(home_dir or os.path.expanduser("~"))
    repo_paths = discover_repos(scan_roots, max_depth=max_depth, home_dir=home, require_home_confined=require_home_confined)
    repos: list[dict[str, Any]] = []

    if repo_paths:
        ex = concurrent.futures.ThreadPoolExecutor(max_workers=min(len(repo_paths), 6))
        futs = [ex.submit(_inspect_repo, git_bin, rp, home, full) for rp in repo_paths]
        done, _ = concurrent.futures.wait(futs, timeout=5.5)
        for fut in done:
            try:
                res = fut.result()
                if res is not None:
                    repos.append(res)
            except Exception:
                pass
        ex.shutdown(wait=False, cancel_futures=True)

    activity: list[dict[str, Any]] = []
    worktrees_out: list[dict[str, Any]] = []
    seen_wt_paths: set[str] = set()
    for r in repos:
        for c in r.pop("_recentCommits", []):
            activity.append({
                "repo": r["name"],
                "repoPath": r["path"],
                "branch": r["branch"],
                "hash": c["hash"],
                "epoch": c["epoch"],
                "subject": c["subject"],
            })
        for wt in r.get("worktrees") or []:
            wt_real = os.path.realpath(wt["path"])
            if wt_real in seen_wt_paths:
                continue
            seen_wt_paths.add(wt_real)
            worktrees_out.append({
                "repo": r["name"],
                "name": wt["name"],
                "path": wt["path"],
                "displayPath": _shorten_home(wt["path"], home),
                "branch": wt["branch"],
                "isMain": wt["isMain"],
                "dirty": r["dirty"] if wt["isMain"] else False,
            })

    repos.sort(key=lambda x: (
        0 if x["conflicts"] > 0 else (1 if x["dirty"] else (2 if x["ahead"] > 0 else 3)),
        -(x["lastCommit"].get("epoch") or 0),
        x["name"].lower(),
    ))
    worktrees_out.sort(key=lambda w: (0 if not w["isMain"] else 1, w["repo"].lower(), w["name"].lower()))
    activity.sort(key=lambda a: -(a.get("epoch") or 0))

    dirty_count = sum(1 for r in repos if r["dirty"])
    ahead_repos = sum(1 for r in repos if r["ahead"] > 0)
    ahead_commits = sum(r["ahead"] for r in repos)
    conflict_count = sum(1 for r in repos if r["conflicts"] > 0)
    linked_wt_count = sum(1 for w in worktrees_out if not w["isMain"])

    return {
        "ok": True,
        "nowEpochSec": int(time.time()),
        "tools": {
            "terminal": bool(shutil.which("xdg-terminal-exec")),
            "lazygit": bool(shutil.which("lazygit")),
            "editor": detect_editor(),
        },
        "repos": repos,
        "worktrees": worktrees_out[:MAX_WORKTREES_TOTAL],
        "activity": activity[:MAX_ACTIVITY],
        "summary": {
            "totalRepos": len(repos),
            "dirtyRepos": dirty_count,
            "aheadRepos": ahead_repos,
            "aheadCommits": ahead_commits,
            "conflictRepos": conflict_count,
            "linkedWorktrees": linked_wt_count,
        },
    }


def cmd_fetch(
    repo_path: str,
    home_dir: str | None = None,
    require_home_confined: bool = True,
) -> dict[str, Any]:
    """Explicit user-triggered git fetch on a verified, home-confined, owner-UID repository."""
    git_bin = shutil.which("git")
    if not git_bin:
        return {"ok": False, "error": "git is not installed."}
    raw = str(repo_path or "").strip()
    if not raw or not raw.startswith("/") or any(c in raw for c in ("\x00", "\r", "\n")):
        return {"ok": False, "error": "Invalid repository path."}
    home = os.path.realpath(home_dir or os.path.expanduser("~"))
    real = os.path.realpath(raw)
    if require_home_confined and not (real == home or real.startswith(home + os.sep)):
        return {"ok": False, "error": "Refused fetch: repository must reside under your home directory."}
    uid = os.getuid()
    try:
        st = os.lstat(real)
        gst = os.lstat(os.path.join(real, ".git"))
    except OSError:
        return {"ok": False, "error": "Refused fetch: path is not a readable Git repository."}
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != uid or gst.st_uid != uid:
        return {"ok": False, "error": "Refused fetch: repository is not owned by the current user."}
    if not (stat.S_ISDIR(gst.st_mode) or stat.S_ISREG(gst.st_mode)):
        return {"ok": False, "error": "Refused fetch: invalid .git metadata."}

    env = dict(os.environ)
    env["GIT_TERMINAL_PROMPT"] = "0"

    def _on_sigterm(_signum: int, _frame: Any) -> None:
        raise SystemExit(143)

    prev_term = None
    installed_term = False
    try:
        prev_term = signal.signal(signal.SIGTERM, _on_sigterm)
        installed_term = True
    except (ValueError, OSError):
        pass
    try:
        rc, _, err = _run_bounded(
            [
                git_bin, "-C", real,
                "-c", "core.fsmonitor=false",
                "-c", "core.hooksPath=/dev/null",
                "-c", "protocol.ext.allow=never",
                "-c", "fetch.recurseSubmodules=no",
                "fetch", "--prune", "--no-tags", "--no-recurse-submodules",
            ],
            timeout=8.0,
            max_bytes=65536,
            max_err_bytes=16384,
            env=env,
        )
    finally:
        if installed_term:
            try:
                signal.signal(signal.SIGTERM, prev_term)
            except (ValueError, OSError):
                pass
    if rc != 0:
        return {"ok": False, "error": clean_text(err or "git fetch failed.", 140)}
    return {"ok": True, "fetchedRepo": clean_text(os.path.basename(real) or real, 44)}


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="git_helper.py", add_help=False)
    sub = parser.add_subparsers(dest="cmd")

    p_snap = sub.add_parser("snapshot")
    p_snap.add_argument("--roots", default="~/Work,~/Projects,~/Code,~/dev")
    p_snap.add_argument("--depth", type=int, default=2)
    p_snap.add_argument("--full", action="store_true")

    p_fetch = sub.add_parser("fetch")
    p_fetch.add_argument("--repo", required=True)

    try:
        ns = parser.parse_args(argv)
    except SystemExit:
        print(json.dumps({"ok": False, "error": "Invalid arguments."}))
        return 1

    if ns.cmd == "snapshot":
        res = cmd_snapshot(scan_roots=ns.roots, max_depth=ns.depth, full=ns.full)
    elif ns.cmd == "fetch":
        res = cmd_fetch(ns.repo)
    else:
        res = {"ok": False, "error": "Unknown command."}

    print(json.dumps(res, ensure_ascii=False))
    return 0 if res.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
