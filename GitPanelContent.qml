import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "GitModel.js" as Model

// 3-tab local multi-repository Git & worktree cockpit hosted inside KeyboardPanel:
//   1. Repos     — searchable dirty/unpushed radar, change badges, 1-click Terminal/Lazygit & GitHub Web
//   2. Worktrees — active git worktree checkouts across all scanned repositories
//   3. Commits   — unified cross-repo recent commit timeline
Item {
  id: popup

  required property var strings
  property bool open: false
  property string activeTab: "repos"
  property string barDisplayMode: "icon"
  property string openTool: "auto"
  property bool hasLazygit: false
  property string editorName: ""
  property string fetchingRepoPath: ""
  property int nowEpochSec: 0

  property var reposList: []
  property var worktreesList: []
  property var activityList: []
  property var summaryInfo: ({ totalRepos: 0, dirtyRepos: 0, aheadRepos: 0, aheadCommits: 0, conflictRepos: 0, linkedWorktrees: 0 })
  property bool loadingSnapshot: false
  property string lastError: ""
  property string toastText: ""
  property bool toastIsError: false

  property string searchQuery: ""
  property string filterMode: "all" // "all" | "dirty" | "ahead" | "clean"
  property string expandedRepoId: ""

  signal tabSelected(string tab)
  signal barDisplayChanged(string mode)
  signal closeRequested()
  signal refreshRequested()
  signal openRepoRequested(string repoPath, string label)
  signal openEditorRequested(string repoPath, string label)
  signal fetchRepoRequested(string repoPath, string label)
  signal openWebRequested(string url)
  signal copyRequested(string text)

  implicitWidth: Style.space(544)
  implicitHeight: mainCol.implicitHeight
  readonly property alias defaultFocusTarget: keySink

  readonly property color fg: Commons.Color.popups.text
  readonly property color muted: Commons.Color.muted
  readonly property color accent: Commons.Color.accent
  readonly property color warnCol: Commons.Color.warning
  readonly property color critCol: Commons.Color.urgent
  readonly property color okCol: "#34d399"
  readonly property color cardBg: Qt.rgba(fg.r, fg.g, fg.b, 0.04)
  readonly property color cardBorder: Qt.rgba(fg.r, fg.g, fg.b, 0.11)
  readonly property color inputBg: Qt.rgba(fg.r, fg.g, fg.b, 0.06)

  readonly property var filteredRepos: Model.filterRepos(reposList, searchQuery, filterMode)
  readonly property string openBtnLabel: (openTool === "lazygit" || (openTool === "auto" && hasLazygit))
    ? strings.t("action.lazygit")
    : strings.t("action.open")

  function _cardRadius() {
    var cr = Style.cornerRadius
    if (cr <= 0) return Style.space(4)
    return Math.min(cr, Style.space(8))
  }

  Item {
    id: keySink
    focus: popup.open && !searchInput.activeFocus
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) {
        popup.closeRequested(); event.accepted = true
      } else if (event.key === Qt.Key_1) {
        popup.tabSelected("repos"); event.accepted = true
      } else if (event.key === Qt.Key_2) {
        popup.tabSelected("worktrees"); event.accepted = true
      } else if (event.key === Qt.Key_3) {
        popup.tabSelected("activity"); event.accepted = true
      } else if (event.key === Qt.Key_Slash) {
        popup.tabSelected("repos")
        searchInput.forceActiveFocus()
        event.accepted = true
      } else if (event.key === Qt.Key_R && !(event.modifiers & Qt.ControlModifier)) {
        popup.refreshRequested(); event.accepted = true
      }
    }
  }

  Column {
    id: mainCol
    width: parent.width
    spacing: Style.space(8)

    // ==================== HEADER ====================
    RowLayout {
      width: parent.width
      spacing: Style.space(7)

      GitLensIcon {
        Layout.preferredWidth: Style.space(18)
        Layout.preferredHeight: Style.space(18)
        iconColor: (Number(popup.summaryInfo.dirtyRepos) || 0) > 0 || (Number(popup.summaryInfo.aheadRepos) || 0) > 0
          ? popup.accent
          : popup.fg
        Layout.alignment: Qt.AlignVCenter
      }

      Column {
        Layout.fillWidth: true
        spacing: 1
        PlainText {
          text: strings.t("plugin.name")
          color: popup.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
        }
        PlainText {
          text: {
            var d = Number(popup.summaryInfo.dirtyRepos) || 0
            var a = Number(popup.summaryInfo.aheadRepos) || 0
            var t = Number(popup.summaryInfo.totalRepos) || 0
            return (d > 0 || a > 0)
              ? strings.t("header.active").arg(d).arg(a).arg(t)
              : strings.t("header.clean").arg(t)
          }
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      // 3-tab strip
      Rectangle {
        radius: popup._cardRadius()
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        implicitWidth: tabRow.implicitWidth + Style.space(4)
        implicitHeight: Style.space(26)

        Row {
          id: tabRow
          anchors.centerIn: parent
          spacing: Style.space(2)

          Repeater {
            model: [
              { id: "repos", glyph: "󰊢", label: strings.t("tab.repos") },
              { id: "worktrees", glyph: "󰙅", label: strings.t("tab.worktrees") },
              { id: "activity", glyph: "󰜘", label: strings.t("tab.activity") }
            ]
            delegate: Rectangle {
              required property var modelData
              readonly property bool active: popup.activeTab === modelData.id
              radius: Math.max(2, popup._cardRadius() - 2)
              color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22) : "transparent"
              implicitWidth: tabLblRow.implicitWidth + Style.space(10)
              implicitHeight: Style.space(22)

              Row {
                id: tabLblRow
                anchors.centerIn: parent
                spacing: Style.space(4)
                PlainText { text: modelData.glyph; color: active ? popup.accent : popup.muted; font.family: Style.font.family; font.pixelSize: Style.font.caption; anchors.verticalCenter: parent.verticalCenter }
                PlainText { text: modelData.label; color: active ? popup.fg : popup.muted; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: active; anchors.verticalCenter: parent.verticalCenter }
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.tabSelected(modelData.id)
              }
            }
          }
        }
      }

      // Inline Icon / Pill toggle
      Rectangle {
        radius: Math.max(2, popup._cardRadius() - 2)
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        implicitWidth: bdTxt.implicitWidth + Style.space(10)
        implicitHeight: Style.space(24)
        PlainText {
          id: bdTxt
          anchors.centerIn: parent
          text: popup.barDisplayMode === "pill" ? strings.t("action.barPill") : strings.t("action.barIcon")
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.bold: true
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: popup.barDisplayChanged(popup.barDisplayMode === "pill" ? "icon" : "pill")
        }
      }

      Button {
        text: ""
        iconText: "󰑐"
        iconSize: Style.font.bodySmall
        bordered: true
        horizontalPadding: Style.space(6)
        verticalPadding: Style.space(3)
        tooltipText: Model.neutralizeMarkup(strings.t("action.refresh"))
        foreground: popup.loadingSnapshot ? popup.accent : popup.muted
        accent: popup.accent
        onClicked: popup.refreshRequested()
      }
    }

    // ==================== TOAST / ERROR BANNER ====================
    Rectangle {
      visible: Boolean(popup.toastText || popup.lastError)
      width: parent.width
      implicitHeight: bannerTxt.implicitHeight + Style.space(10)
      radius: popup._cardRadius()
      color: (popup.toastIsError || (!popup.toastText && popup.lastError))
        ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.14)
        : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.14)
      border.width: Style.spacing.hairline
      border.color: (popup.toastIsError || (!popup.toastText && popup.lastError))
        ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.45)
        : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.45)

      PlainText {
        id: bannerTxt
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Style.space(8)
        wrapMode: Text.WordWrap
        text: popup.toastText || popup.lastError
        color: popup.fg
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }

    // ==================== TAB 1: REPOS ====================
    Column {
      visible: popup.activeTab === "repos"
      width: parent.width
      spacing: Style.space(6)

      RowLayout {
        width: parent.width
        spacing: Style.space(5)

        Rectangle {
          Layout.fillWidth: true
          implicitHeight: Style.space(26)
          radius: Math.max(2, popup._cardRadius() - 2)
          color: popup.inputBg
          border.width: Style.spacing.hairline
          border.color: searchInput.activeFocus ? popup.accent : popup.cardBorder

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            spacing: Style.space(6)
            PlainText { text: "󰍉"; color: popup.muted; font.family: Style.font.family; font.pixelSize: Style.font.caption }
            TextInput {
              id: searchInput
              Layout.fillWidth: true
              color: popup.fg
              selectionColor: popup.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              clip: true
              onTextChanged: popup.searchQuery = text
              Keys.onEscapePressed: {
                if (text) text = ""
                else keySink.forceActiveFocus()
              }
              PlainText {
                visible: !searchInput.text
                text: strings.t("filter.placeholder")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
            }
          }
        }

        Repeater {
          model: [
            { id: "all", label: strings.t("filter.all") },
            { id: "dirty", label: strings.t("filter.dirty") },
            { id: "ahead", label: strings.t("filter.ahead") },
            { id: "clean", label: strings.t("filter.clean") }
          ]
          delegate: Rectangle {
            required property var modelData
            readonly property bool active: popup.filterMode === modelData.id
            implicitWidth: rfTxt.implicitWidth + Style.space(10)
            implicitHeight: Style.space(26)
            radius: Math.max(2, popup._cardRadius() - 2)
            color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22) : popup.cardBg
            border.width: Style.spacing.hairline
            border.color: active ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55) : popup.cardBorder
            PlainText {
              id: rfTxt
              anchors.centerIn: parent
              text: modelData.label
              color: active ? popup.fg : popup.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.bold: active
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: popup.filterMode = modelData.id
            }
          }
        }
      }

      Rectangle {
        visible: popup.filteredRepos.length === 0
        width: parent.width
        implicitHeight: Style.space(62)
        radius: popup._cardRadius()
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        PlainText {
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: Model.toArray(popup.reposList).length === 0 ? strings.t("repos.empty") : strings.t("repos.noMatch")
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Flickable {
        visible: popup.filteredRepos.length > 0
        width: parent.width
        height: Math.min(Style.space(316), repoCol.implicitHeight)
        contentHeight: repoCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: repoCol
          width: parent.width
          spacing: Style.space(5)

          Repeater {
            model: popup.filteredRepos.slice(0, 30)
            delegate: Rectangle {
              id: rCard
              required property var modelData
              readonly property bool isDirty: Boolean(modelData.dirty)
              readonly property bool hasConflict: Number(modelData.conflicts) > 0
              readonly property bool hasDrawerItems: Model.toArray(modelData.files).length > 0 || Number(modelData.stashCount) > 0
              readonly property bool expanded: popup.expandedRepoId === String(modelData.id || "")
              width: repoCol.width
              implicitHeight: rCol.implicitHeight + Style.space(12)
              radius: Math.max(2, popup._cardRadius() - 2)
              color: rCard.hasConflict
                ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.08)
                : (rCard.isDirty ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.055) : popup.cardBg)
              border.width: Style.spacing.hairline
              border.color: rCard.hasConflict
                ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.45)
                : (rCard.isDirty ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.28) : popup.cardBorder)

              Column {
                id: rCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Style.space(7)
                spacing: Style.space(3)

                RowLayout {
                  width: parent.width
                  spacing: Style.space(6)

                  PlainText {
                    text: rCard.expanded ? "▾" : "▸"
                    color: rCard.hasDrawerItems ? popup.accent : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    MouseArea {
                      anchors.fill: parent
                      anchors.margins: -Style.space(4)
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.expandedRepoId = rCard.expanded ? "" : String(rCard.modelData.id || "")
                    }
                  }

                  PlainText {
                    text: rCard.modelData.name
                    color: popup.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.expandedRepoId = rCard.expanded ? "" : String(rCard.modelData.id || "")
                    }
                  }

                  // Branch pill
                  Rectangle {
                    radius: Style.space(3)
                    color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16)
                    border.width: Style.spacing.hairline
                    border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.40)
                    implicitWidth: Math.min(Style.space(116), brTxt.implicitWidth + Style.space(10))
                    implicitHeight: Style.space(17)
                    PlainText {
                      id: brTxt
                      anchors.centerIn: parent
                      width: Math.min(implicitWidth, Style.space(106))
                      elide: Text.ElideRight
                      text: "󰘬 " + rCard.modelData.branch
                      color: popup.accent
                      font.family: Style.font.family
                      font.pixelSize: Math.max(8, Style.font.caption - 1)
                      font.bold: true
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.copyRequested(rCard.modelData.branch)
                    }
                  }

                  // Change counters (+S ~M ?U ↑A ↓B)
                  Row {
                    spacing: Style.space(4)
                    PlainText { visible: Number(rCard.modelData.conflicts) > 0; text: strings.t("repos.conflictBadge"); color: popup.critCol; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.staged) > 0; text: "+" + rCard.modelData.staged; color: popup.okCol; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.modified) > 0; text: "~" + rCard.modelData.modified; color: popup.warnCol; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.untracked) > 0; text: "?" + rCard.modelData.untracked; color: popup.muted; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.ahead) > 0; text: "↑" + rCard.modelData.ahead; color: popup.accent; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.behind) > 0; text: "↓" + rCard.modelData.behind; color: popup.warnCol; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: Number(rCard.modelData.stashCount) > 0; text: "󰆓" + rCard.modelData.stashCount; color: popup.muted; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1); font.bold: true }
                    PlainText { visible: !rCard.isDirty && Number(rCard.modelData.ahead) === 0 && Number(rCard.modelData.behind) === 0; text: strings.t("repos.cleanBadge"); color: popup.okCol; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1) }
                  }

                  Item { Layout.fillWidth: true }

                  Button {
                    visible: Boolean(rCard.modelData.remoteWebUrl)
                    text: strings.t("action.web")
                    fontSize: Math.max(9, Style.font.caption - 1)
                    bordered: true
                    horizontalPadding: Style.space(6)
                    verticalPadding: Style.space(1)
                    foreground: popup.muted
                    accent: popup.accent
                    onClicked: popup.openWebRequested(rCard.modelData.remoteWebUrl)
                  }

                  Button {
                    text: popup.openBtnLabel
                    fontSize: Math.max(9, Style.font.caption - 1)
                    bordered: true
                    horizontalPadding: Style.space(7)
                    verticalPadding: Style.space(1)
                    foreground: popup.accent
                    accent: popup.accent
                    onClicked: popup.openRepoRequested(rCard.modelData.path, rCard.modelData.name)
                  }
                }

                RowLayout {
                  width: parent.width
                  spacing: Style.space(6)
                  PlainText {
                    visible: Boolean(rCard.modelData.lastCommit && rCard.modelData.lastCommit.hash)
                    text: (rCard.modelData.lastCommit && rCard.modelData.lastCommit.hash) || ""
                    color: popup.accent
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                  }
                  PlainText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: (rCard.modelData.lastCommit && rCard.modelData.lastCommit.subject) || rCard.modelData.displayPath
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                  }
                  PlainText {
                    visible: Boolean(rCard.modelData.lastCommit && Number(rCard.modelData.lastCommit.epoch) > 0)
                    text: Model.formatAge(rCard.modelData.lastCommit ? rCard.modelData.lastCommit.epoch : 0, popup.nowEpochSec)
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                  }
                }

                // Expandable v1.1.0 Changed Files + Stashes + Quick Actions Drawer
                Column {
                  visible: rCard.expanded
                  width: parent.width
                  spacing: Style.space(4)
                  topPadding: Style.space(4)

                  Rectangle {
                    width: parent.width
                    height: Style.spacing.hairline
                    color: popup.cardBorder
                  }

                  PlainText {
                    visible: Model.toArray(rCard.modelData.files).length > 0
                    text: strings.t("repos.filesTitle")
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }

                  Repeater {
                    model: Model.toArray(rCard.modelData.files).slice(0, 8)
                    delegate: RowLayout {
                      required property var modelData
                      width: parent.width
                      spacing: Style.space(5)
                      PlainText {
                        Layout.preferredWidth: Style.space(12)
                        text: modelData.code
                        color: modelData.code === "!" ? popup.critCol : (modelData.code === "S" ? popup.okCol : (modelData.code === "M" ? popup.warnCol : popup.muted))
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                        font.bold: true
                      }
                      PlainText {
                        Layout.fillWidth: true
                        elide: Text.ElideMiddle
                        text: modelData.path
                        color: popup.fg
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 1)
                      }
                      PlainText {
                        visible: Number(modelData.added) > 0
                        text: "+" + modelData.added
                        color: popup.okCol
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                        font.bold: true
                      }
                      PlainText {
                        visible: Number(modelData.deleted) > 0
                        text: "-" + modelData.deleted
                        color: popup.critCol
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                        font.bold: true
                      }
                    }
                  }

                  PlainText {
                    visible: Model.toArray(rCard.modelData.stashes).length > 0
                    text: strings.t("repos.stashesTitle")
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }

                  Repeater {
                    model: Model.toArray(rCard.modelData.stashes).slice(0, 3)
                    delegate: RowLayout {
                      required property var modelData
                      width: parent.width
                      spacing: Style.space(6)
                      PlainText { text: modelData.ref; color: popup.accent; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2); font.bold: true }
                      PlainText { Layout.fillWidth: true; elide: Text.ElideRight; text: modelData.message; color: popup.muted; font.family: Style.font.family; font.pixelSize: Math.max(8, Style.font.caption - 2) }
                    }
                  }

                  RowLayout {
                    width: parent.width
                    spacing: Style.space(5)
                    Button {
                      text: strings.t("action.fetch")
                      fontSize: Math.max(8, Style.font.caption - 2)
                      bordered: true
                      horizontalPadding: Style.space(6)
                      verticalPadding: Style.space(1)
                      foreground: popup.fetchingRepoPath === rCard.modelData.path ? popup.accent : popup.fg
                      accent: popup.accent
                      enabled: !popup.fetchingRepoPath
                      onClicked: popup.fetchRepoRequested(rCard.modelData.path, rCard.modelData.name)
                    }
                    Button {
                      visible: Boolean(popup.editorName)
                      text: strings.t("action.editor")
                      fontSize: Math.max(8, Style.font.caption - 2)
                      bordered: true
                      horizontalPadding: Style.space(6)
                      verticalPadding: Style.space(1)
                      foreground: popup.accent
                      accent: popup.accent
                      onClicked: popup.openEditorRequested(rCard.modelData.path, rCard.modelData.name)
                    }
                    Button {
                      visible: Boolean(rCard.modelData.lastCommit && rCard.modelData.lastCommit.hash)
                      text: strings.t("action.copySha")
                      fontSize: Math.max(8, Style.font.caption - 2)
                      bordered: true
                      horizontalPadding: Style.space(6)
                      verticalPadding: Style.space(1)
                      foreground: popup.muted
                      accent: popup.accent
                      onClicked: popup.copyRequested(rCard.modelData.lastCommit.hash)
                    }
                    Item { Layout.fillWidth: true }
                    PlainText {
                      text: rCard.modelData.displayPath
                      color: popup.muted
                      font.family: Style.font.family
                      font.pixelSize: Math.max(8, Style.font.caption - 2)
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    // ==================== TAB 2: WORKTREES ====================
    Column {
      visible: popup.activeTab === "worktrees"
      width: parent.width
      spacing: Style.space(5)

      Rectangle {
        visible: Model.toArray(popup.worktreesList).length === 0
        width: parent.width
        implicitHeight: Style.space(62)
        radius: popup._cardRadius()
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        PlainText {
          anchors.centerIn: parent
          text: strings.t("worktrees.empty")
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Flickable {
        visible: Model.toArray(popup.worktreesList).length > 0
        width: parent.width
        height: Math.min(Style.space(296), wtCol.implicitHeight)
        contentHeight: wtCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: wtCol
          width: parent.width
          spacing: Style.space(5)

          Repeater {
            model: Model.toArray(popup.worktreesList).slice(0, 24)
            delegate: Rectangle {
              id: wRow
              required property var modelData
              width: wtCol.width
              height: Style.space(40)
              radius: Math.max(2, popup._cardRadius() - 2)
              color: !wRow.modelData.isMain
                ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.06)
                : popup.cardBg
              border.width: Style.spacing.hairline
              border.color: !wRow.modelData.isMain
                ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.30)
                : popup.cardBorder

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(9)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(7)

                Rectangle {
                  implicitWidth: wKindTxt.implicitWidth + Style.space(8)
                  implicitHeight: Style.space(16)
                  radius: height / 2
                  color: !wRow.modelData.isMain
                    ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.20)
                    : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08)
                  PlainText {
                    id: wKindTxt
                    anchors.centerIn: parent
                    text: wRow.modelData.isMain ? strings.t("worktrees.main") : strings.t("worktrees.linked")
                    color: !wRow.modelData.isMain ? popup.accent : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                    font.bold: true
                  }
                }

                Column {
                  Layout.fillWidth: true
                  spacing: 0
                  Row {
                    spacing: Style.space(6)
                    PlainText { text: wRow.modelData.name; color: popup.fg; font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true }
                    PlainText { text: "󰘬 " + wRow.modelData.branch; color: popup.accent; font.family: Style.font.family; font.pixelSize: Math.max(9, Style.font.caption - 1) }
                  }
                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: wRow.modelData.displayPath
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                  }
                }

                Button {
                  text: popup.openBtnLabel
                  fontSize: Math.max(9, Style.font.caption - 1)
                  bordered: true
                  horizontalPadding: Style.space(7)
                  verticalPadding: Style.space(1)
                  foreground: popup.accent
                  accent: popup.accent
                  onClicked: popup.openRepoRequested(wRow.modelData.path, wRow.modelData.name)
                }
              }
            }
          }
        }
      }
    }

    // ==================== TAB 3: COMMITS ACTIVITY ====================
    Column {
      visible: popup.activeTab === "activity"
      width: parent.width
      spacing: Style.space(5)

      Rectangle {
        visible: Model.toArray(popup.activityList).length === 0
        width: parent.width
        implicitHeight: Style.space(62)
        radius: popup._cardRadius()
        color: popup.cardBg
        border.width: Style.spacing.hairline
        border.color: popup.cardBorder
        PlainText {
          anchors.centerIn: parent
          text: strings.t("activity.empty")
          color: popup.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      Flickable {
        visible: Model.toArray(popup.activityList).length > 0
        width: parent.width
        height: Math.min(Style.space(296), actCol.implicitHeight)
        contentHeight: actCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: actCol
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: Model.toArray(popup.activityList).slice(0, 16)
            delegate: Rectangle {
              id: aRow
              required property var modelData
              width: actCol.width
              height: Style.space(38)
              radius: Math.max(2, popup._cardRadius() - 2)
              color: popup.cardBg
              border.width: Style.spacing.hairline
              border.color: popup.cardBorder

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(7)

                PlainText {
                  Layout.preferredWidth: Style.space(54)
                  text: aRow.modelData.hash
                  color: popup.accent
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: true
                }

                Column {
                  Layout.fillWidth: true
                  spacing: 0
                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: aRow.modelData.subject
                    color: popup.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }
                  PlainText {
                    width: parent.width
                    elide: Text.ElideRight
                    text: aRow.modelData.repo + " · " + aRow.modelData.branch
                    color: popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                  }
                }

                PlainText {
                  text: Model.formatAge(aRow.modelData.epoch, popup.nowEpochSec)
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                }
              }
            }
          }
        }
      }
    }
  }
}
