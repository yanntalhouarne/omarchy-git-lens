import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const ROOT = path.resolve(__dirname, "..")

function loadModel() {
  const src = fs.readFileSync(path.join(ROOT, "GitModel.js"), "utf8").replace(/^\s*\.pragma\s+library\s*$/m, "")
  const sandbox = {}
  vm.createContext(sandbox)
  vm.runInContext(src, sandbox, { filename: "GitModel.js" })
  return sandbox
}

const M = loadModel()

// 1. URL & path sanitization + launch args
assert.equal(M.sanitizeWebUrl("https://github.com/yanntalhouarne/omarchy-git-lens"), "https://github.com/yanntalhouarne/omarchy-git-lens")
assert.equal(M.sanitizeWebUrl("javascript:alert(1)"), "")
assert.equal(M.sanitizeWebUrl("http://github.com/a/b"), "")
assert.equal(M.sanitizeWebUrl("https://github.com/a/../etc/passwd"), "")
assert.equal(M.sanitizeWebUrl("https://user:pass@github.com/a/b"), "")

assert.equal(M.sanitizeRepoPath("/home/yann/Work/repo"), "/home/yann/Work/repo")
assert.equal(M.sanitizeRepoPath("relative/path"), "")
assert.equal(M.sanitizeRepoPath("/home/yann/../etc"), "")
assert.equal(M.sanitizeRepoPath("/home/yann/bad\npath"), "")

assert.deepEqual(
  Array.from(M.buildOpenRepoArgs("/home/yann/Work/r", "auto", true)),
  ["xdg-terminal-exec", "--", "lazygit", "-p", "/home/yann/Work/r"]
)
assert.deepEqual(
  Array.from(M.buildOpenRepoArgs("/home/yann/Work/r", "auto", false)),
  ["xdg-terminal-exec", "--dir=/home/yann/Work/r"]
)
assert.deepEqual(
  Array.from(M.buildOpenRepoArgs("/home/yann/Work/r", "terminal", true)),
  ["xdg-terminal-exec", "--dir=/home/yann/Work/r"]
)
assert.equal(M.buildOpenRepoArgs("../bad", "auto", true), null)
assert.deepEqual(Array.from(M.buildOpenEditorArgs("/home/yann/Work/r", "code")), ["code", "/home/yann/Work/r"])
assert.deepEqual(Array.from(M.buildOpenEditorArgs("/home/yann/Work/r", "nvim")), ["xdg-terminal-exec", "--", "nvim", "/home/yann/Work/r"])
assert.equal(M.buildOpenEditorArgs("/home/yann/Work/r", "rm -rf /"), null)

// 2. Filtering & age formatting
const demo = M.buildDemoState()
assert.equal(M.filterRepos(demo.repos, "", "all").length, 4)
assert.equal(M.filterRepos(demo.repos, "", "dirty").length, 2)
assert.equal(M.filterRepos(demo.repos, "", "ahead").length, 3)
assert.equal(M.filterRepos(demo.repos, "", "clean").length, 1)
assert.equal(M.filterRepos(demo.repos, "worktrees", "all").length, 1)
assert.equal(M.formatAge(demo.nowEpochSec - 30, demo.nowEpochSec), "now")
assert.equal(M.formatAge(demo.nowEpochSec - 420, demo.nowEpochSec), "7m")
assert.equal(M.formatAge(demo.nowEpochSec - 7200, demo.nowEpochSec), "2h")
assert.equal(M.formatAge(demo.nowEpochSec - 172800, demo.nowEpochSec), "2d")

// 3. Tooltip markup neutralization
const tip = M.buildBarTooltip(demo.summary, {
  title: "GitLens",
  dirty: "%1 dirty · %2 unpushed across %3 repos",
  hint: "<b>Click</b>"
})
assert.ok(tip.includes("2 dirty · 3 unpushed across 4 repos"))
assert.ok(tip.includes("&lt;b&gt;Click&lt;/b&gt;"))

// 4. QML static safety audit
for (const fname of ["BarWidget.qml", "GitPanelContent.qml", "GitLensIcon.qml", "PlainText.qml"]) {
  const src = fs.readFileSync(path.join(ROOT, fname), "utf8")
  assert.ok(!src.includes("IconButton"), `${fname} must not reference non-existent IconButton`)
  assert.ok(!src.includes("pluginSettings"), `${fname} must use setting(...) not pluginSettings`)
  assert.ok(!/\bText\s*\{/.test(src) || fname === "PlainText.qml", `${fname} must use PlainText instead of raw Text`)
}

// 5. 7-locale i18n parity audit
const locales = ["en", "da", "de", "es", "fr", "ja", "pt-BR"]
const enKeys = Object.keys(JSON.parse(fs.readFileSync(path.join(ROOT, "i18n/en.json"), "utf8"))).sort()
for (const loc of locales) {
  const data = JSON.parse(fs.readFileSync(path.join(ROOT, `i18n/${loc}.json`), "utf8"))
  assert.deepEqual(Object.keys(data).sort(), enKeys, `i18n/${loc}.json keys must match en.json`)
  for (const k of enKeys) {
    assert.ok(typeof data[k] === "string" && data[k].trim().length > 0, `i18n/${loc}.json:${k} must be non-empty`)
  }
}

console.log("git_model_test.mjs: ALL TESTS PASSED")
