import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Qt.labs.folderlistmodel
import qs.Commons

// Live wallpaper for the Dot Matrice theme: the mickdonahue.io dot field drawn
// full screen on the desktop layer. It exists only while the theme is active.
// Like the site, the dots follow the mouse anywhere on screen: the cursor
// position comes from Hyprland's request socket (30 times a second, no process
// spawned), so it works over windows too. Unlike the site there are no
// background waves: the grid stays still and straight, only the dots near the
// pointer brighten and move aside, then settle back. It redraws at 30 fps only
// around mouse movement and holds a still frame otherwise.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  readonly property string themeSlug: "dot-matrice"
  readonly property bool themeActive: String(themeFile.text()).trim() === themeSlug

  // The dot colour follows the selected theme background: each background is
  // named for its colour (01-white.png ... 11-steel.png). Omarchy replaces the
  // `background` link when you switch, so watching its folder (no polling)
  // tells us to read the link again.
  readonly property var palette: ({
    "white": "#f4f4f5", "ice-blue": "#8ccaf5", "sage": "#92c486", "amber": "#f5b84a",
    "soft-violet": "#a994f0", "purple": "#9a5cf0", "rose": "#f590b4", "teal": "#4cc7bb",
    "mint": "#86f2c4", "coral": "#f58a72", "steel": "#8aa2bf"
  })
  property string backgroundPath: ""
  readonly property string dotColor: {
    var m = /\/\d+-([a-z-]+)\.[a-z]+$/.exec(backgroundPath)
    return m && palette[m[1]] ? palette[m[1]] : palette["white"]
  }
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/current"

  Process {
    id: readBackground
    command: ["/usr/bin/readlink", "-f", "--", root.stateDir + "/background"]
    clearEnvironment: true
    stdout: StdioCollector { onStreamFinished: root.backgroundPath = String(text || "").trim() }
  }
  function refreshBackground() { if (!readBackground.running) readBackground.running = true }

  FolderListModel {
    id: stateFolder
    folder: "file://" + root.stateDir
    nameFilters: ["background"]
    showDirs: false
    showHidden: false
    onCountChanged: root.refreshBackground()
    onStatusChanged: if (status === FolderListModel.Ready) root.refreshBackground()
  }
  Connections {
    target: stateFolder
    function onRowsInserted() { root.refreshBackground() }
    function onRowsRemoved() { root.refreshBackground() }
    function onDataChanged() { root.refreshBackground() }
    function onModelReset() { root.refreshBackground() }
  }
  Connections {
    target: themeFile
    function onTextChanged() { root.refreshBackground() }
  }
  Component.onCompleted: refreshBackground()

  // Share the dot colour so other widgets can match it (OmaFade's popup does).
  // Empty while another theme is active, so they fall back to their own tint.
  // It lives in the per-user runtime directory, which is owner-only (0700) and
  // never shared, so no other account can plant a link in its place; nothing
  // is written when that directory is unknown. Only "#rrggbb" ever goes in.
  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
  readonly property string sharedColor: themeActive && backgroundPath !== "" && /^#[0-9a-f]{6}$/.test(dotColor) ? dotColor : ""
  onSharedColorChanged: if (runtimeDir.charAt(0) === "/") colorFile.setText(sharedColor + "\n")
  FileView {
    id: colorFile
    path: root.runtimeDir.charAt(0) === "/" ? root.runtimeDir + "/dot-matrice-color" : ""
    atomicWrites: true
    printErrors: false
  }

  FileView {
    id: themeFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme.name"
    watchChanges: true
    onFileChanged: reload()
  }

  // Global cursor position (logical px) from Hyprland, polled while active.
  property point cursor: Qt.point(-9999, -9999)
  property real lastMove: 0
  readonly property string hyprSocket: Quickshell.env("XDG_RUNTIME_DIR") + "/hypr/"
    + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") + "/.socket.sock"

  Socket {
    id: hypr
    path: root.hyprSocket
    onConnectedChanged: if (connected) { write("j/cursorpos"); flush() }
    parser: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        try {
          var c = JSON.parse(data)
          if (c.x !== root.cursor.x || c.y !== root.cursor.y) {
            root.cursor = Qt.point(c.x, c.y)
            root.lastMove = Date.now()
          }
        } catch (e) {}
        hypr.connected = false
      }
    }
  }

  Timer {
    interval: 33
    repeat: true
    running: root.themeActive
    onTriggered: if (!hypr.connected) hypr.connected = true
  }

  // `omarchy-shell io.github.labrat-0.dot-matrice status` for troubleshooting.
  IpcHandler {
    target: "io.github.labrat-0.dot-matrice"
    function status(): string {
      return JSON.stringify({ themeActive: root.themeActive, background: root.backgroundPath, dotColor: root.dotColor, cursor: [root.cursor.x, root.cursor.y],
        msSinceMove: Math.round(Date.now() - root.lastMove) })
    }
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: win
      required property var modelData
      screen: modelData
      visible: root.themeActive
      color: "#0a0a0b"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "labrat-dot-matrice"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      readonly property var monitor: Hyprland.monitorFor(modelData)
      readonly property var workspace: monitor ? monitor.activeWorkspace : null
      readonly property int windowCount: workspace && workspace.toplevels ? workspace.toplevels.values.length : 0
      property real now: Date.now()
      readonly property bool moving: now - root.lastMove < 2000
      // Only the mouse moves the dots, so redraw only around mouse activity.
      readonly property bool live: visible && (moving || field.mouseK > 0.002
                                               || Math.abs(field.heat - field.heatTarget) > 0.002)
      readonly property point local: Qt.point(root.cursor.x - (modelData ? modelData.x : 0),
                                              root.cursor.y - (modelData ? modelData.y : 0))

      ShaderEffect {
        id: field
        anchors.fill: parent
        property real intensity: 1.8
        property real time: 0
        property real dpr: win.modelData && win.modelData.devicePixelRatio > 0 ? win.modelData.devicePixelRatio : 1
        property size size: Qt.size(width, height)
        property point mouse: win.local
        property real mouseK: win.now - root.lastMove < 700 ? 1 : 0
        // A still, straight grid: no background waves. Only the pointer moves
        // dots (glow and push), and they settle back after it stops.
        property real sway: 0
        property real waves: 0
        // Bloom: once the mouse rests ~0.7 s, the dots around it light up in colour.
        readonly property real heatTarget: win.now - root.lastMove > 700 ? 1 : 0
        property real heat: heatTarget
        Behavior on heat { NumberAnimation { duration: Style.duration(field.heat < 0.5 ? 900 : 300); easing.type: Easing.OutCubic } }
        property color tint: root.dotColor
        fragmentShader: Qt.resolvedUrl("shaders/dotfield.frag.qsb")

        Behavior on mouseK { NumberAnimation { duration: Style.duration(field.mouseK > 0.5 ? 450 : 160); easing.type: Easing.OutCubic } }
      }

      // 30 fps clock, running only while the desktop is visible.
      Timer {
        interval: 33
        repeat: true
        running: win.live
        property real last: 0
        onRunningChanged: last = Date.now()
        onTriggered: {
          var now = Date.now()
          win.now = now
          field.time = (field.time + Math.min(0.1, (now - last) / 1000)) % 3600
          last = now
        }
      }

      Timer { interval: 250; repeat: true; running: win.visible && !win.live; onTriggered: win.now = Date.now() }

    }
  }
}
