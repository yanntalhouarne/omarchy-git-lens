.pragma library

var HTTPS_URL_RE = /^https:\/\/[A-Za-z0-9][A-Za-z0-9.-]{0,127}\/[A-Za-z0-9._~\/@-]{1,200}$/

function isList(v) {
  return Array.isArray(v) || Boolean(v && typeof v === "object" && typeof v.length === "number")
}

function toArray(v) {
  if (!isList(v)) return []
  var out = []
  for (var i = 0; i < v.length; i++) out.push(v[i])
  return out
}

function truncateText(raw, maxLen) {
  var limit = maxLen > 0 ? maxLen : 120
  var s = String(raw === undefined || raw === null ? "" : raw)
    .replace(/[\x00-\x1f\x7f]+/g, " ")
    .trim()
  if (s.length <= limit) return s
  return s.slice(0, Math.max(1, limit - 1)) + "…"
}

function neutralizeMarkup(raw, maxLen) {
  var clean = truncateText(raw, maxLen || 160)
  return clean
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
}

function mergeInlineSettings(current, patch) {
  var out = {}
  if (current && typeof current === "object") {
    var keys = Object.keys(current)
    for (var i = 0; i < keys.length; i++) out[keys[i]] = current[keys[i]]
  }
  if (patch && typeof patch === "object") {
    var pkeys = Object.keys(patch)
    for (var j = 0; j < pkeys.length; j++) out[pkeys[j]] = patch[pkeys[j]]
  }
  return out
}

function sanitizeWebUrl(raw) {
  var s = String(raw || "").trim()
  if (!HTTPS_URL_RE.test(s) || s.indexOf("..") !== -1) return ""
  return s
}

function sanitizeRepoPath(raw) {
  var s = String(raw || "").trim()
  if (!s || s.charAt(0) !== "/" || /[\x00-\x1f\x7f]/.test(s)) return ""
  if (s.indexOf("/../") !== -1 || /\/\.\.$/.test(s)) return ""
  return s
}

function buildOpenRepoArgs(repoPath, openTool, hasLazygit) {
  var p = sanitizeRepoPath(repoPath)
  if (!p) return null
  var mode = String(openTool || "auto")
  if (mode === "lazygit" || (mode === "auto" && hasLazygit)) {
    return ["xdg-terminal-exec", "--", "lazygit", "-p", p]
  }
  return ["xdg-terminal-exec", "--dir=" + p]
}

function buildOpenEditorArgs(repoPath, editorName) {
  var p = sanitizeRepoPath(repoPath)
  if (!p) return null
  var ed = String(editorName || "").trim()
  if (ed === "antigravity" || ed === "code" || ed === "zed" || ed === "cursor") {
    return [ed, p]
  }
  if (ed === "nvim") {
    return ["xdg-terminal-exec", "--", "nvim", p]
  }
  return null
}

function formatAge(epochSec, nowEpochSec) {
  var t = Number(epochSec) || 0
  var now = Number(nowEpochSec) || 0
  if (t <= 0 || now <= 0) return ""
  var diff = Math.max(0, Math.floor(now - t))
  if (diff < 60) return "now"
  if (diff < 3600) return Math.floor(diff / 60) + "m"
  if (diff < 86400) return Math.floor(diff / 3600) + "h"
  if (diff < 2592000) return Math.floor(diff / 86400) + "d"
  return Math.floor(diff / 2592000) + "mo"
}

function filterRepos(repos, query, filterMode) {
  var list = toArray(repos)
  var q = String(query || "").trim().toLowerCase()
  var fm = String(filterMode || "all")
  var out = []
  for (var i = 0; i < list.length; i++) {
    var r = list[i]
    if (!r) continue
    if (fm === "dirty" && !r.dirty) continue
    if (fm === "ahead" && !(Number(r.ahead) > 0)) continue
    if (fm === "clean" && (r.dirty || Number(r.ahead) > 0)) continue
    if (q) {
      var hay = (
        String(r.name || "") + " " +
        String(r.branch || "") + " " +
        String((r.lastCommit && r.lastCommit.subject) || "")
      ).toLowerCase()
      if (hay.indexOf(q) === -1) continue
    }
    out.push(r)
  }
  return out
}

function buildBarTooltip(summary, labels) {
  var s = summary || {}
  var L = labels || {}
  var total = Number(s.totalRepos) || 0
  var dirty = Number(s.dirtyRepos) || 0
  var ahead = Number(s.aheadRepos) || 0
  var lines = [neutralizeMarkup(L.title || "GitLens", 48)]
  if (total === 0) {
    lines.push(neutralizeMarkup(L.empty || "No Git repositories found", 96))
  } else if (dirty === 0 && ahead === 0) {
    lines.push(neutralizeMarkup(String(L.clean || "All %1 local repositories are clean").replace("%1", String(total)), 96))
  } else {
    lines.push(neutralizeMarkup(
      String(L.dirty || "%1 dirty · %2 unpushed across %3 repos")
        .replace("%1", String(dirty))
        .replace("%2", String(ahead))
        .replace("%3", String(total)),
      96
    ))
  }
  if (L.hint) lines.push(neutralizeMarkup(L.hint, 120))
  return lines.join("\n")
}

function buildDemoState() {
  var now = 1797055000
  var repos = [
    {
      id: "/home/yann/Work/omarchy-git-lens", name: "omarchy-git-lens",
      path: "/home/yann/Work/omarchy-git-lens", displayPath: "~/Work/omarchy-git-lens",
      branch: "feat/worktrees", ahead: 2, behind: 0, staged: 2, modified: 3, untracked: 1, conflicts: 0, dirty: true,
      files: [
        { path: "GitPanelContent.qml", code: "S", staged: true, modified: false, added: 68, deleted: 12 },
        { path: "helpers/git_helper.py", code: "M", staged: true, modified: true, added: 54, deleted: 9 },
        { path: "tests/git_helper_test.py", code: "?", staged: false, modified: false, added: 0, deleted: 0 }
      ],
      stashes: [
        { ref: "stash@{0}", message: "WIP on feat/worktrees: diff drawer animation" }
      ],
      stashCount: 1,
      remoteWebUrl: "https://github.com/yanntalhouarne/omarchy-git-lens", worktreeCount: 2,
      lastCommit: { hash: "a7c1e29", epoch: now - 420, subject: "feat: add diff & stash drawer and explicit on-demand fetch" }
    },
    {
      id: "/home/yann/Work/ha-coap-server", name: "ha-coap-server",
      path: "/home/yann/Work/ha-coap-server", displayPath: "~/Work/ha-coap-server",
      branch: "main", ahead: 1, behind: 0, staged: 0, modified: 2, untracked: 0, conflicts: 0, dirty: true,
      files: [
        { path: "src/mesh.py", code: "M", staged: false, modified: true, added: 19, deleted: 4 }
      ],
      stashes: [], stashCount: 0,
      remoteWebUrl: "https://github.com/yanntalhouarne/ha-coap-server", worktreeCount: 1,
      lastCommit: { hash: "9d4f20b", epoch: now - 3100, subject: "fix: keep mesh topology node labels synced on refresh" }
    },
    {
      id: "/home/yann/Work/omarchy-home-lens", name: "omarchy-home-lens",
      path: "/home/yann/Work/omarchy-home-lens", displayPath: "~/Work/omarchy-home-lens",
      branch: "main", ahead: 1, behind: 0, staged: 0, modified: 0, untracked: 0, conflicts: 0, dirty: false,
      files: [], stashes: [], stashCount: 0,
      remoteWebUrl: "https://github.com/yanntalhouarne/omarchy-home-lens", worktreeCount: 1,
      lastCommit: { hash: "3e84aae", epoch: now - 5400, subject: "fix: bind lock/cover confirmation to exact device action" }
    },
    {
      id: "/home/yann/Work/omarchy-prox-lens", name: "omarchy-prox-lens",
      path: "/home/yann/Work/omarchy-prox-lens", displayPath: "~/Work/omarchy-prox-lens",
      branch: "main", ahead: 0, behind: 0, staged: 0, modified: 0, untracked: 0, conflicts: 0, dirty: false,
      files: [], stashes: [], stashCount: 0,
      remoteWebUrl: "https://github.com/yanntalhouarne/omarchy-prox-lens", worktreeCount: 1,
      lastCommit: { hash: "f0b544d", epoch: now - 14400, subject: "feat: add in-plugin Bar Indicator style toggle (v1.0.1)" }
    }
  ]
  var worktrees = [
    { repo: "omarchy-git-lens", name: "omarchy-git-lens-wt", path: "/home/yann/Work/omarchy-git-lens-wt", displayPath: "~/Work/omarchy-git-lens-wt", branch: "fix/porcelain-v2", isMain: false, dirty: false },
    { repo: "omarchy-git-lens", name: "omarchy-git-lens", path: "/home/yann/Work/omarchy-git-lens", displayPath: "~/Work/omarchy-git-lens", branch: "feat/worktrees", isMain: true, dirty: true },
    { repo: "ha-coap-server", name: "ha-coap-server", path: "/home/yann/Work/ha-coap-server", displayPath: "~/Work/ha-coap-server", branch: "main", isMain: true, dirty: true }
  ]
  var activity = [
    { repo: "omarchy-git-lens", repoPath: "/home/yann/Work/omarchy-git-lens", branch: "feat/worktrees", hash: "a7c1e29", epoch: now - 420, subject: "feat: add worktrees tab and cross-repo commit timeline" },
    { repo: "ha-coap-server", repoPath: "/home/yann/Work/ha-coap-server", branch: "main", hash: "9d4f20b", epoch: now - 3100, subject: "fix: keep mesh topology node labels synced on refresh" },
    { repo: "omarchy-home-lens", repoPath: "/home/yann/Work/omarchy-home-lens", branch: "main", hash: "3e84aae", epoch: now - 5400, subject: "fix: bind lock/cover confirmation to exact device action" },
    { repo: "omarchy-prox-lens", repoPath: "/home/yann/Work/omarchy-prox-lens", branch: "main", hash: "f0b544d", epoch: now - 14400, subject: "feat: add in-plugin Bar Indicator style toggle (v1.0.1)" }
  ]
  return {
    nowEpochSec: now,
    tools: { terminal: true, lazygit: true, editor: "code" },
    repos: repos,
    worktrees: worktrees,
    activity: activity,
    summary: { totalRepos: 4, dirtyRepos: 2, aheadRepos: 3, aheadCommits: 4, conflictRepos: 0, linkedWorktrees: 1 }
  }
}
