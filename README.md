# GitLens

Local multi-repository Git and worktree cockpit for the [Omarchy](https://omarchy.org) desktop shell.

![GitLens preview](preview.png)

## Features

- **Dirty & unpushed repo radar (`Repos` tab):** Scans your configured workspace folders (`~/Work`, `~/Projects`, `~/Code`, `~/dev`) and shows branch pills, staged (`+`), modified (`~`), untracked (`?`), merge conflict, stash (`󰆓`), and ahead/behind (`↑`/`↓`) counters at a glance.
- **Expandable diff & stash drawer (`v1.1.0`):** Click any repository row to inspect its changed files with `+add / -del` diff counts (`git diff --numstat`), view active stashes, copy the latest commit SHA, launch your detected editor (`antigravity`, `code`, `zed`, `cursor`, or `nvim`), or trigger an explicit on-demand `Fetch`.
- **Filter & instant search:** Press `/` to filter by repo name, branch, or latest commit message, or switch between `All`, `Dirty`, `Ahead`, and `Clean`.
- **Worktrees tab:** Lists all active Git worktrees (linked and main) across every scanned repository with 1-click launch.
- **Cross-repo commit timeline (`Commits` tab):** Unified recent commit feed sorted by timestamp across all local repositories.
- **1-click Terminal / Lazygit & Remote Web links:** Open any repository or worktree directly in Lazygit (if installed) or your default Omarchy terminal (`xdg-terminal-exec`), click a branch pill to copy its name, or jump to the repository's `https://` web page.
- **Selectable bar indicator:** Compact monochrome icon by default (turns theme accent when repos have uncommitted or unpushed changes, urgent on conflicts), or toggle the inline `Icon` / `Pill` switcher in the panel header to display live dirty/ahead counts in the bar.
- **7 built-in languages:** English, Danish, German, Spanish, French, Japanese, and Brazilian Portuguese.

## Security & Privacy

- **Read-only background scans & explicit-only fetch:** Background scans never contact any remote server and never mutate repository state. Remote `git fetch --prune --no-tags` runs **only** when you explicitly click **Fetch** inside a repository drawer, using `GIT_TERMINAL_PROMPT=0`, `-c core.fsmonitor=false`, `-c core.hooksPath=/dev/null`, and `-c protocol.ext.allow=never`.
- **Lock-free & hook-safe:** Uses `git --no-optional-locks` and `-c core.fsmonitor=false` so scans never contend with your editor or trigger passive fsmonitor hooks.
- **Home-confined, owner-verified discovery:** Directory traversal streams `os.scandir` with strict entry and elapsed-time budgets, stays inside your home directory, refuses symlink loops, and only inspects repositories owned by your user ID.
- **Bounded execution:** Every helper subprocess enforces streaming `selectors` stdout/stderr byte limits and wall-clock timeouts.
- **Credential-free web URLs:** Remote links strip any embedded userinfo and only allow normalized `https://` URLs.

## Configuration

Open the Omarchy bar settings (or use `omarchy bar set io.github.yanntalhouarne.git-lens <key> <value>`) to customize:

| Setting | Default | Description |
| --- | --- | --- |
| `barDisplay` | `icon` | `icon` (compact icon) or `pill` (icon + dirty/ahead count). Also toggleable inside the panel header. |
| `scanRoots` | `~/Work,~/Projects,~/Code,~/dev` | Comma-separated folders under `$HOME` to scan. |
| `maxDepth` | `2` | Maximum folder depth per workspace root (`1`–`4`). |
| `refreshIntervalSec` | `30` | Background status poll interval in seconds (`10`–`180`). |
| `openTool` | `auto` | `auto` (Lazygit if installed, else terminal), `terminal`, or `lazygit`. |

## Keyboard Shortcuts

- `1` / `2` / `3`: Switch between Repos, Worktrees, and Commits tabs
- `/`: Focus repository search box
- `r`: Force refresh now
- `Esc`: Clear search or close panel

## Requirements

- `git` and `python3` (standard library only, no third-party packages)
- Optional: `lazygit`, `xdg-terminal-exec`, `wl-copy`, `xdg-open`

## Installation & Removal

Install from the Omarchy Plugin Marketplace (or clone into `~/.config/omarchy/plugins/io.github.yanntalhouarne.git-lens` and add `io.github.yanntalhouarne.git-lens` to your Omarchy bar):

```bash
omarchy plugin install io.github.yanntalhouarne.git-lens
```

To remove GitLens, uninstall via Omarchy or delete the plugin directory and restart the shell:

```bash
omarchy plugin remove io.github.yanntalhouarne.git-lens
```

## License

MIT — see [LICENSE](LICENSE).
