#!/usr/bin/env python3
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "helpers"))
import git_helper as gh  # noqa: E402


class GitHelperTests(unittest.TestCase):
    def test_parse_remote_web_url(self):
        self.assertEqual(
            gh.parse_remote_web_url("git@github.com:yanntalhouarne/omarchy-git-lens.git"),
            "https://github.com/yanntalhouarne/omarchy-git-lens",
        )
        self.assertEqual(
            gh.parse_remote_web_url("https://token:secret@github.com/org/repo.git"),
            "https://github.com/org/repo",
        )
        self.assertEqual(
            gh.parse_remote_web_url("ssh://git@gitlab.com/team/sub/proj.git"),
            "https://gitlab.com/team/sub/proj",
        )
        self.assertEqual(gh.parse_remote_web_url("file:///etc/passwd"), "")
        self.assertEqual(gh.parse_remote_web_url("https://github.com/a/../b"), "")
        self.assertEqual(gh.parse_remote_web_url("javascript:alert(1)"), "")

    def test_parse_status_porcelain_v2(self):
        sample = "\n".join([
            "# branch.oid 1234567890abcdef",
            "# branch.head feat/test",
            "# branch.ab +3 -1",
            "1 M. N... 100644 100644 100644 a b staged.txt",
            "1 .M N... 100644 100644 100644 a b mod.txt",
            "1 MM N... 100644 100644 100644 a b both.txt",
            "u UU N... 100644 100644 100644 100644 a b c conflict.txt",
            "? untracked.txt",
        ])
        st = gh.parse_status_porcelain_v2(sample)
        self.assertEqual(st["branch"], "feat/test")
        self.assertEqual(st["ahead"], 3)
        self.assertEqual(st["behind"], 1)
        self.assertEqual(st["staged"], 2)
        self.assertEqual(st["modified"], 2)
        self.assertEqual(st["conflicts"], 1)
        self.assertEqual(st["untracked"], 1)
        self.assertTrue(st["dirty"])

        detached = gh.parse_status_porcelain_v2("# branch.oid abcdef1234567\n# branch.head (detached)\n")
        self.assertEqual(detached["branch"], "abcdef1")
        self.assertFalse(detached["dirty"])

    def test_parse_worktree_porcelain(self):
        sample = "\n".join([
            "worktree /tmp/repo",
            "HEAD 11111112222222",
            "branch refs/heads/main",
            "",
            "worktree /tmp/repo-wt",
            "HEAD 33333334444444",
            "branch refs/heads/feat/wt",
            "",
        ])
        wts = gh.parse_worktree_porcelain(sample, "/tmp/repo")
        self.assertEqual(len(wts), 2)
        self.assertTrue(wts[0]["isMain"])
        self.assertEqual(wts[0]["branch"], "main")
        self.assertFalse(wts[1]["isMain"])
        self.assertEqual(wts[1]["branch"], "feat/wt")

    def test_run_bounded_overflow_and_timeout(self):
        rc, _, err = gh._run_bounded(
            [sys.executable, "-c", "print('A' * 50000)"],
            timeout=2.0,
            max_bytes=1024,
        )
        self.assertEqual(rc, 122)
        self.assertIn("limit", err.lower())

        rc2, _, err2 = gh._run_bounded(
            [sys.executable, "-c", "import time; time.sleep(2)"],
            timeout=0.35,
        )
        self.assertEqual(rc2, 124)
        self.assertIn("timed out", err2.lower())

        # Timeout MUST kill the full process group including spawned descendants!
        with tempfile.TemporaryDirectory() as td:
            pid_file = os.path.join(td, "child.pid")
            parent_code = (
                "import pathlib, subprocess, sys, time; "
                f"c = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)']); "
                f"pathlib.Path({pid_file!r}).write_text(str(c.pid)); "
                "time.sleep(30)"
            )
            rc3, _, err3 = gh._run_bounded([sys.executable, "-c", parent_code], timeout=0.45)
            self.assertEqual(rc3, 124)
            self.assertIn("timed out", err3.lower())
            child_pid = int(Path(pid_file).read_text(encoding="utf-8").strip())
            with self.assertRaises(ProcessLookupError):
                os.kill(child_pid, 0)

    def test_discover_home_confined_symlink_safe_and_live_snapshot(self):
        with tempfile.TemporaryDirectory() as fake_home:
            work = os.path.join(fake_home, "Work")
            repo = os.path.join(work, "demo-repo")
            os.makedirs(repo)
            # Symlink loop must not cause infinite recursion
            os.symlink(work, os.path.join(work, "loop-link"))
            # Outside fake_home must be ignored when require_home_confined=True
            with tempfile.TemporaryDirectory() as outside:
                os.makedirs(os.path.join(outside, "evil", ".git"))
                subprocess.run(["git", "init", "-b", "main", repo], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                subprocess.run(["git", "-C", repo, "config", "user.email", "test@example.com"], check=True)
                subprocess.run(["git", "-C", repo, "config", "user.name", "Tester"], check=True)
                subprocess.run(["git", "-C", repo, "remote", "add", "origin", "git@github.com:yanntalhouarne/demo-repo.git"], check=True)
                Path(repo, "hello.txt").write_text("hi\n", encoding="utf-8")
                subprocess.run(["git", "-C", repo, "add", "hello.txt"], check=True)
                subprocess.run(["git", "-C", repo, "commit", "-m", "initial commit"], check=True, stdout=subprocess.DEVNULL)
                Path(repo, "dirty.txt").write_text("untracked\n", encoding="utf-8")

                found = gh.discover_repos(f"{work},{outside}", max_depth=2, home_dir=fake_home, require_home_confined=True)
                self.assertEqual(found, [os.path.realpath(repo)])

                snap = gh.cmd_snapshot(scan_roots=work, max_depth=2, full=True, home_dir=fake_home, require_home_confined=True)
                self.assertTrue(snap["ok"])
                self.assertEqual(snap["summary"]["totalRepos"], 1)
                self.assertEqual(snap["summary"]["dirtyRepos"], 1)
                r0 = snap["repos"][0]
                self.assertEqual(r0["name"], "demo-repo")
                self.assertEqual(r0["branch"], "main")
                self.assertEqual(r0["untracked"], 1)
                self.assertEqual(r0["remoteWebUrl"], "https://github.com/yanntalhouarne/demo-repo")
                self.assertEqual(r0["lastCommit"]["subject"], "initial commit")

    def test_discover_enforces_entry_and_time_budgets(self):
        with tempfile.TemporaryDirectory() as fake_home:
            work = os.path.join(fake_home, "Work")
            os.makedirs(work)
            # Create 40 plain directories + 10 git repos (50 entries total)
            for i in range(40):
                os.makedirs(os.path.join(work, f"dir-{i:02d}"))
            for i in range(10):
                os.makedirs(os.path.join(work, f"repo-{i:02d}", ".git"))

            # With a tight max_entries=5 budget, discovery must stop well short of scanning all 50
            bounded = gh.discover_repos(
                work, max_depth=2, home_dir=fake_home, require_home_confined=True, max_entries=5, time_budget_sec=2.0
            )
            self.assertLessEqual(len(bounded), 5)

            # With sufficient budget, all 10 repos are discovered
            full = gh.discover_repos(
                work, max_depth=2, home_dir=fake_home, require_home_confined=True, max_entries=500, time_budget_sec=2.0
            )
            self.assertEqual(len(full), 10)

    def test_numstat_stash_and_fetch_guards(self):
        ns = gh.parse_diff_numstat("12\t3\tBarWidget.qml\n-\t-\tpreview.png\n4\t1\tBarWidget.qml\n")
        self.assertEqual(ns["BarWidget.qml"], (16, 4))
        self.assertEqual(ns["preview.png"], (0, 0))

        st = gh.parse_stash_list("stash@{0}\x1fWIP on main: drawer\nstash@{1}\x1fold\n")
        self.assertEqual(len(st), 2)
        self.assertEqual(st[0]["ref"], "stash@{0}")

        # cmd_fetch MUST refuse outside-home paths
        with tempfile.TemporaryDirectory() as fake_home, tempfile.TemporaryDirectory() as outside:
            os.makedirs(os.path.join(outside, ".git"))
            r = gh.cmd_fetch(outside, home_dir=fake_home, require_home_confined=True)
            self.assertFalse(r["ok"])
            self.assertIn("home directory", r["error"])


if __name__ == "__main__":
    unittest.main()
