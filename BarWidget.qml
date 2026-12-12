import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "GitModel.js" as Model

// GitLens: Read-only local multi-repository Git & worktree cockpit for Omarchy.
BarWidget {
  id: root

  property bool popupOpen: false
  property string activeTab: "repos" // "repos" | "worktrees" | "activity"
  property bool demoMode: false
  property string previewBarDisplay: ""

  readonly property string barDisplayMode: previewBarDisplay || String(setting("barDisplay", "icon") || "icon")
  readonly property string scanRoots: String(setting("scanRoots", "~/Work,~/Projects,~/Code,~/dev") || "~/Work,~/Projects,~/Code,~/dev")
  readonly property int maxDepth: Math.max(1, Math.min(4, Math.round(Number(setting("maxDepth", 2)) || 2)))
  readonly property int refreshIntervalSec: Math.max(10, Math.min(180, Math.round(Number(setting("refreshIntervalSec", 30)) || 30)))
  readonly property string openTool: String(setting("openTool", "auto") || "auto")

  property int nowEpochSec: 0
  property var toolsInfo: ({ terminal: true, lazygit: false, editor: "" })
  property var reposList: []
  property var worktreesList: []
  property var activityList: []
  property var summaryInfo: ({ totalRepos: 0, dirtyRepos: 0, aheadRepos: 0, aheadCommits: 0, conflictRepos: 0, linkedWorktrees: 0 })
  property bool loadingSnapshot: false
  property string fetchingRepoPath: ""
  property string lastError: ""
  property string toastText: ""
  property bool toastIsError: false

  readonly property var demoData: demoMode ? Model.buildDemoState() : null
  readonly property int effectiveNowEpoch: (demoMode && demoData) ? demoData.nowEpochSec : nowEpochSec
  readonly property var effectiveTools: (demoMode && demoData) ? demoData.tools : toolsInfo
  readonly property var effectiveRepos: (demoMode && demoData) ? demoData.repos : reposList
  readonly property var effectiveWorktrees: (demoMode && demoData) ? demoData.worktrees : worktreesList
  readonly property var effectiveActivity: (demoMode && demoData) ? demoData.activity : activityList
  readonly property var effectiveSummary: (demoMode && demoData) ? demoData.summary : summaryInfo

  readonly property int dirtyRepos: (effectiveSummary && Number(effectiveSummary.dirtyRepos)) ? Number(effectiveSummary.dirtyRepos) : 0
  readonly property int aheadCommits: (effectiveSummary && Number(effectiveSummary.aheadCommits)) ? Number(effectiveSummary.aheadCommits) : 0
  readonly property int conflictRepos: (effectiveSummary && Number(effectiveSummary.conflictRepos)) ? Number(effectiveSummary.conflictRepos) : 0
  readonly property bool hasAttention: dirtyRepos > 0 || aheadCommits > 0 || conflictRepos > 0
  readonly property bool showBarPill: barDisplayMode === "pill" && !vertical && (Number(effectiveSummary.totalRepos) || 0) > 0

  readonly property string pluginDir: {
    var u = String(Qt.resolvedUrl("."))
    if (u.indexOf("file://") === 0) u = u.slice(7)
    return u.replace(/\/+$/, "")
  }
  readonly property string helperPath: pluginDir + "/helpers/git_helper.py"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n").toString()
  }

  function _showToast(msg, isErr) {
    toastText = Model.truncateText(msg, 140)
    toastIsError = Boolean(isErr)
    if (toastText) toastTimer.restart()
  }

  function _persistPatch(patch) {
    var next = Model.mergeInlineSettings(root.settings, patch)
    next.id = root.moduleName
    root.settings = next
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, next)
    }
  }

  function setBarDisplay(mode) {
    var next = mode === "pill" ? "pill" : "icon"
    if (demoMode) {
      previewBarDisplay = next
      return
    }
    _persistPatch({ barDisplay: next })
  }

  function open(tab) {
    if (tab) activeTab = tab
    popupOpen = true
    if (!demoMode) refreshSnapshot(true)
  }

  function close() {
    popupOpen = false
  }

  function refreshSnapshot(full) {
    if (demoMode || snapshotProc.running) return
    loadingSnapshot = true
    snapshotProc.buf = ""
    var cmd = [
      "python3", "-B", helperPath, "snapshot",
      "--roots", scanRoots,
      "--depth", String(maxDepth)
    ]
    if (full) cmd.push("--full")
    snapshotProc.command = cmd
    snapshotProc.running = true
    snapshotWatchdog.restart()
  }

  function openRepo(repoPath, label) {
    var argv = Model.buildOpenRepoArgs(repoPath, openTool, Boolean(effectiveTools && effectiveTools.lazygit))
    if (!argv) return
    if (demoMode) {
      _showToast(strings.t("toast.opened").arg(label || repoPath), false)
      return
    }
    if (effectiveTools && effectiveTools.terminal === false) {
      _showToast(strings.t("error.noTerminal"), true)
      return
    }
    Quickshell.execDetached(argv)
    _showToast(strings.t("toast.opened").arg(label || repoPath), false)
    close()
  }

  function openEditor(repoPath, label) {
    var ed = (effectiveTools && effectiveTools.editor) ? String(effectiveTools.editor) : ""
    var argv = Model.buildOpenEditorArgs(repoPath, ed)
    if (!argv) return
    if (demoMode) {
      _showToast(strings.t("toast.opened").arg(label || repoPath), false)
      return
    }
    Quickshell.execDetached(argv)
    _showToast(strings.t("toast.opened").arg(label || repoPath), false)
    close()
  }

  function fetchRepo(repoPath, label) {
    var p = Model.sanitizeRepoPath(repoPath)
    if (!p) return
    if (demoMode) {
      _showToast(strings.t("toast.fetched").arg(label || p), false)
      return
    }
    if (fetchProc.running || root.fetchingRepoPath !== "") return
    fetchingRepoPath = p
    lastError = ""
    fetchProc.buf = ""
    fetchProc.timedOut = false
    fetchProc.repoLabel = label || p
    fetchProc.command = ["python3", "-B", helperPath, "fetch", "--repo", p]
    fetchProc.running = true
    fetchWatchdog.restart()
  }

  function openWeb(rawUrl) {
    var url = Model.sanitizeWebUrl(rawUrl)
    if (!url) return
    if (demoMode) {
      _showToast(strings.t("toast.opened").arg(url), false)
      return
    }
    Quickshell.execDetached(["xdg-open", url])
  }

  function copyText(text) {
    var s = String(text || "").trim()
    if (!s) return
    if (demoMode) {
      _showToast(strings.t("toast.copied").arg(s), false)
      return
    }
    if (wlCopyProc.running) {
      wlCopyProc.payload = ""
      wlCopyProc.stdinEnabled = false
      wlCopyProc.running = false
    }
    wlCopyProc.copiedLabel = s
    wlCopyProc.payload = s
    wlCopyProc.stdinEnabled = true
    wlCopyProc.command = ["wl-copy"]
    wlCopyProc.running = true
  }

  Component.onCompleted: {
    if (!demoMode) refreshSnapshot(false)
  }

  Component.onDestruction: {
    snapshotWatchdog.stop()
    fetchWatchdog.stop()
    fetchKillTimer.stop()
    if (snapshotProc.running) snapshotProc.running = false
    if (fetchProc.running) {
      fetchProc.signal(15)
      fetchProc.running = false
    }
    if (wlCopyProc.running) {
      wlCopyProc.payload = ""
      wlCopyProc.stdinEnabled = false
      wlCopyProc.running = false
    }
  }

  Timer {
    id: pollTimer
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: !root.demoMode
    onTriggered: root.refreshSnapshot(root.popupOpen)
  }

  Timer {
    id: snapshotWatchdog
    interval: 14000
    onTriggered: {
      if (snapshotProc.running) {
        snapshotProc.running = false
        snapshotProc.buf = ""
        root.loadingSnapshot = false
        root.lastError = strings.t("error.requestFailed")
      }
    }
  }

  Timer {
    id: toastTimer
    interval: 3000
    onTriggered: {
      root.toastText = ""
      root.toastIsError = false
    }
  }

  Process {
    id: snapshotProc
    property string buf: ""
    stdout: SplitParser { onRead: function(line) { snapshotProc.buf += line } }
    onExited: function() {
      snapshotWatchdog.stop()
      root.loadingSnapshot = false
      if (!snapshotProc.buf) return
      try {
        var d = JSON.parse(snapshotProc.buf)
        if (!d) return
        if (d.ok) {
          root.nowEpochSec = Number(d.nowEpochSec) || 0
          if (d.tools) root.toolsInfo = d.tools
          root.reposList = d.repos || []
          root.worktreesList = d.worktrees || []
          root.activityList = d.activity || []
          if (d.summary) root.summaryInfo = d.summary
          root.lastError = ""
        } else {
          root.lastError = String(d.error || strings.t("error.requestFailed"))
        }
      } catch (e) {}
    }
  }

  Timer {
    id: fetchWatchdog
    interval: 14000
    onTriggered: {
      if (fetchProc.running) {
        fetchProc.timedOut = true
        fetchProc.signal(15)
        fetchKillTimer.restart()
      }
    }
  }

  Timer {
    id: fetchKillTimer
    interval: 2500
    onTriggered: {
      if (fetchProc.running) {
        fetchProc.signal(9)
        fetchProc.running = false
      }
    }
  }

  Process {
    id: fetchProc
    property string buf: ""
    property string repoLabel: ""
    property bool timedOut: false
    stdout: SplitParser { onRead: function(line) { fetchProc.buf += line } }
    onRunningChanged: {
      if (!running) {
        fetchWatchdog.stop()
        fetchKillTimer.stop()
        root.fetchingRepoPath = ""
      }
    }
    onExited: function(code) {
      fetchWatchdog.stop()
      fetchKillTimer.stop()
      var wasTimedOut = fetchProc.timedOut
      var raw = fetchProc.buf
      fetchProc.buf = ""
      fetchProc.timedOut = false
      root.fetchingRepoPath = ""
      if (wasTimedOut) {
        root.lastError = strings.t("error.requestFailed")
        return
      }
      var d = null
      try { d = JSON.parse(raw || "{}") } catch (e) {}
      if (code === 0 && d && d.ok) {
        root._showToast(strings.t("toast.fetched").arg(d.fetchedRepo || fetchProc.repoLabel), false)
        root.refreshSnapshot(true)
      } else {
        root.lastError = (d && d.error) ? String(d.error) : strings.t("error.requestFailed")
      }
    }
  }

  Process {
    id: wlCopyProc
    property string payload: ""
    property string copiedLabel: ""
    onStarted: {
      if (stdinEnabled && payload) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
    onExited: function(code) {
      if (code === 0) root._showToast(strings.t("toast.copied").arg(wlCopyProc.copiedLabel), false)
    }
  }

  // ==================== COMPACT / PILL BAR INDICATOR ====================
  WidgetButton {
    id: button
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    fixedWidth: root.vertical ? -1 : Math.ceil(barContent.implicitWidth + (root.showBarPill ? Style.spaceReal(12) : Style.spaceReal(9)))
    fixedHeight: root.vertical ? Math.ceil(barContent.implicitHeight + Style.spaceReal(7)) : -1
    tooltipText: Model.buildBarTooltip(root.effectiveSummary, {
      title: strings.t("plugin.name"),
      clean: strings.t("tooltip.clean"),
      dirty: strings.t("tooltip.dirty"),
      empty: strings.t("tooltip.empty"),
      hint: strings.t("tooltip.hint")
    })

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) {
        root.refreshSnapshot(true)
      } else if (mouseButton === Qt.RightButton) {
        if (root.popupOpen && root.activeTab === "activity") root.close()
        else root.open("activity")
      } else {
        if (root.popupOpen) root.close()
        else root.open("repos")
      }
    }

    Item {
      id: barContent
      anchors.centerIn: parent
      implicitWidth: root.showBarPill ? gitPill.implicitWidth : barIcon.width
      implicitHeight: root.showBarPill ? gitPill.implicitHeight : barIcon.height

      readonly property color stateCol: {
        if (root.conflictRepos > 0) return Commons.Color.urgent
        if (root.dirtyRepos > 0 || root.aheadCommits > 0) return Commons.Color.accent
        return root.bar ? root.bar.barForeground : Commons.Color.foreground
      }

      GitLensIcon {
        id: barIcon
        visible: !root.showBarPill
        anchors.centerIn: parent
        width: Math.max(15, Math.round(Style.font.body + 2))
        height: width
        iconColor: barContent.stateCol
      }

      Rectangle {
        id: gitPill
        visible: root.showBarPill
        anchors.centerIn: parent
        radius: Math.min(Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(4), Style.space(6))
        color: root.hasAttention
          ? Qt.rgba(barContent.stateCol.r, barContent.stateCol.g, barContent.stateCol.b, 0.16)
          : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
        border.width: Style.spacing.hairline
        border.color: root.hasAttention
          ? Qt.rgba(barContent.stateCol.r, barContent.stateCol.g, barContent.stateCol.b, 0.55)
          : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.18)
        implicitWidth: pillRow.implicitWidth + Style.space(10)
        implicitHeight: Style.space(20)

        Row {
          id: pillRow
          anchors.centerIn: parent
          spacing: Style.space(4)

          GitLensIcon {
            width: Math.max(13, Math.round(Style.font.bodySmall + 2))
            height: width
            iconColor: barContent.stateCol
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            text: {
              if (root.dirtyRepos > 0) return strings.t("bar.dirty").arg(root.dirtyRepos)
              if (root.aheadCommits > 0) return strings.t("bar.ahead").arg(root.aheadCommits)
              return strings.t("bar.clean")
            }
            color: root.bar ? root.bar.barForeground : Commons.Color.foreground
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Math.max(10, Math.round(Style.font.bodySmall))
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }
  }

  // ==================== 3-TAB KEYBOARD DASHBOARD PANEL ====================
  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: panel.defaultFocusTarget
    contentWidth: popup.fittedContentWidth(Style.space(544))
    contentHeight: popup.fittedContentHeight(panel.implicitHeight)

    GitPanelContent {
      id: panel
      width: parent.width
      open: root.popupOpen
      strings: strings
      activeTab: root.activeTab
      barDisplayMode: root.barDisplayMode
      openTool: root.openTool
      hasLazygit: Boolean(root.effectiveTools && root.effectiveTools.lazygit)
      editorName: (root.effectiveTools && root.effectiveTools.editor) ? String(root.effectiveTools.editor) : ""
      fetchingRepoPath: root.fetchingRepoPath
      nowEpochSec: root.effectiveNowEpoch
      reposList: root.effectiveRepos
      worktreesList: root.effectiveWorktrees
      activityList: root.effectiveActivity
      summaryInfo: root.effectiveSummary
      loadingSnapshot: root.loadingSnapshot
      lastError: root.lastError
      toastText: root.toastText
      toastIsError: root.toastIsError

      onTabSelected: function(tab) { root.activeTab = tab }
      onBarDisplayChanged: function(mode) { root.setBarDisplay(mode) }
      onCloseRequested: root.close()
      onRefreshRequested: root.refreshSnapshot(true)
      onOpenRepoRequested: function(p, lbl) { root.openRepo(p, lbl) }
      onOpenEditorRequested: function(p, lbl) { root.openEditor(p, lbl) }
      onFetchRepoRequested: function(p, lbl) { root.fetchRepo(p, lbl) }
      onOpenWebRequested: function(u) { root.openWeb(u) }
      onCopyRequested: function(txt) { root.copyText(txt) }
    }
  }
}
