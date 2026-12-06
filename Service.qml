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

  // The dot color follows the selected theme background: each background is
  // named for its color (01-white.png ... 18-ash.png). Omarchy replaces the
  // `background` link when you switch, so watching its folder (no polling)
  // tells us to read the link again.
  readonly property var palette: ({
    "white": "#f4f4f5", "ice-blue": "#6fd0ff", "sage": "#8fe57a", "amber": "#ffb52e",
    "soft-violet": "#b19bff", "purple": "#a45cff", "rose": "#ff7ab8", "teal": "#2fe6d2",
    "mint": "#6dffc9", "coral": "#ff7a5c", "steel": "#8fb4e8", "red": "#ff4d5a",
    "sand": "#e6c9a0", "dusk-blue": "#7f9bd6", "butter": "#f2e18c", "cobalt": "#5b7cff",
    "orchid": "#e07be0", "ash": "#a8a8b0"
  })
  property string backgroundPath: ""
  // The color comes from the theme background's file name (NN-<color>.png).
  readonly property string backgroundName: {
    var m = /\/\d+-([a-z-]+)\.[a-z]+$/.exec(backgroundPath)
    return m && palette[m[1]] ? m[1] : "white"
  }
  // A color picked in the panel shows on the dots at once. The theme background
  // follows a moment after the last pick (switching it takes a moment), and once
  // it has, the dots read their color from it again. If the switch never lands,
  // the pick lapses back to the background's color.
  property string pickedName: ""
  readonly property string colorName: pickedName !== "" && palette[pickedName] ? pickedName : backgroundName
  readonly property string dotColor: palette[colorName]
  onBackgroundNameChanged: if (backgroundName === pickedName) pickedName = ""
  Timer { id: pickLapse; interval: 8000; onTriggered: root.pickedName = "" }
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

  // Share the dot color so other widgets can match it (OmaFade's popup does).
  // Empty while another theme is active, so they fall back to their own tint.
  // It lives in the per-user runtime directory, which is owner-only (0700) and
  // never shared, so no other account can plant a link in its place; nothing
  // is written when that directory is unknown. Only "#rrggbb" ever goes in.
  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
  // With workspace colors on, panels follow the focused workspace's color.
  readonly property string focusedColor: workspaceColors && Hyprland.focusedWorkspace
    ? colorForWorkspace(Hyprland.focusedWorkspace.id) : dotColor
  readonly property string sharedColor: themeActive && backgroundPath !== "" && /^#[0-9a-f]{6}$/.test(focusedColor) ? focusedColor : ""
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

  // The pointer's recent path for the meteor trail: up to twelve points,
  // newest first, each at least 8 px from the previous one, kept for trailMs.
  readonly property int trailMs: 420
  property var trail: []
  function noteTrail(x, y, t) {
    var last = trail.length ? trail[0] : null
    if (last && Math.abs(last.x - x) + Math.abs(last.y - y) < 8) {
      var head = trail.slice(); head[0] = { x: x, y: y, t: t }; trail = head
      return
    }
    trail = [{ x: x, y: y, t: t }].concat(trail).slice(0, 12)
  }

  // The dot pointer: bin/dot-cursor.py runs while this is on, and the default
  // pointer is restored when it stops (the helper also restores on SIGTERM).
  property bool dotCursor: false
  // "" follows the dot color; otherwise a palette color name for the pointer.
  property string cursorColor: ""
  // A resting pointer pings every this many seconds (5, 7 or 10), so you can
  // find it without moving it; 0 is off.
  property int pingEvery: 7
  // Dot shape: round (soft) or square (block).
  property bool squareDots: false
  readonly property string cursorHex: {
    var c = palette[cursorColor] ? palette[cursorColor] : dotColor
    return String(c).replace("#", "")
  }
  readonly property string cursorHelper: {
    var u = Qt.resolvedUrl("bin/dot-cursor.py").toString()
    return u.indexOf("file://") === 0 ? decodeURIComponent(u.substring(7)) : ""
  }
  Process {
    id: cursorProc
    command: ["python3", "-I", root.cursorHelper, "run", root.cursorHex]
    stdinEnabled: true
    onRunningChanged: {
      if (!running) { restoreCursor.running = true; root.cursorTwinkling = false }
      else if (root.cursorTwinkling) write("ping\n")
    }
  }
  // While a resting pointer pings, the pointer itself twinkles too (the helper
  // switches to its twinkling theme), so it shows over windows, not only on the
  // wallpaper. Every screen reports; the first change wins.
  property bool cursorTwinkling: false
  function noteTwinkle(on) {
    if (on === cursorTwinkling) return
    cursorTwinkling = on
    if (cursorProc.running) cursorProc.write(on ? "ping\n" : "rest\n")
  }
  // Start and stop with the switch; a new color restarts it, after the old one
  // has put the default pointer back, so it redraws in the new color.
  function syncCursor() { cursorProc.running = dotCursor && cursorHelper !== "" }
  onDotCursorChanged: syncCursor()
  onCursorHexChanged: if (dotCursor) { cursorProc.running = false; cursorRestart.restart() }
  Timer { id: cursorRestart; interval: 500; repeat: false; onTriggered: root.syncCursor() }
  Process {
    id: restoreCursor
    command: ["hyprctl", "setcursor", "default", "24"]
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
            root.noteTrail(c.x, c.y, root.lastMove)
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

  // The dot border: the grid lights up around the focused window. Its place
  // comes from the same Hyprland socket, asked about 12 times a second and
  // only while the switch is on. Fullscreen and empty desktops show none.
  property bool dotBorder: false
  property var focusRect: ({ x: 0, y: 0, w: 0, h: 0, monitor: -1 })
  property bool focusValid: false
  property string focusBuffer: ""

  function noteFocus(text) {
    var w = JSON.parse(text)
    var ok = w && w.mapped !== false && w.hidden !== true && Number(w.fullscreen || 0) === 0
      && Array.isArray(w.at) && Array.isArray(w.size) && Number(w.size[0]) > 0 && Number(w.size[1]) > 0
    if (!ok) { focusValid = false; return }
    var r = { x: Number(w.at[0]), y: Number(w.at[1]), w: Number(w.size[0]), h: Number(w.size[1]), monitor: Number(w.monitor) }
    if (r.x !== focusRect.x || r.y !== focusRect.y || r.w !== focusRect.w || r.h !== focusRect.h || r.monitor !== focusRect.monitor) focusRect = r
    focusValid = true
  }

  Socket {
    id: hyprFocus
    path: root.hyprSocket
    onConnectedChanged: if (connected) { write("j/activewindow"); flush() }
    parser: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        root.focusBuffer = (root.focusBuffer + data).slice(0, 16384)
        try { root.noteFocus(root.focusBuffer) } catch (e) { return }   // wait for the rest
        root.focusBuffer = ""
        hyprFocus.connected = false
      }
    }
  }

  Timer {
    interval: 80
    repeat: true
    running: root.themeActive && root.dotBorder
    onTriggered: if (!hyprFocus.connected) hyprFocus.connected = true
  }

  // `omarchy-shell io.github.labrat-0.dot-matrice status` for troubleshooting.
  // Look settings, adjustable live (the panel drives them over IPC).
  // Master brightness, 0.2..1, applied after the grid/effect contrast, like a
  // backlight: lower dims everything while the trail stays as distinct.
  property real brightness: 1
  // Grid strength: a tuned default.
  readonly property real contrast: 7.0
  // Dot size: small pinpoints, medium (the original), or large LED-like dots.
  property string dotSize: "medium"
  readonly property var dotSizes: ({ "small": 1.0, "medium": 1.4, "large": 2.0 })
  readonly property real dotScale: dotSizes[dotSize] || 1.4
  property real glowStrength: 0.5   // halo brightness (0 = off)
  // Grid density: fine (5 px), normal (7 px, the original), wide (10 px).
  property string density: "normal"
  readonly property var densities: ({ "fine": 5, "normal": 7, "wide": 10 })
  readonly property real spacing: densities[density] || 7

  // Per-workspace color: workspace N takes the Nth palette color, starting
  // from the theme's current color, so workspace 1 keeps today's look.
  property bool workspaceColors: false
  function colorForWorkspace(id) {
    var keys = Object.keys(palette)
    var start = Math.max(0, keys.indexOf(colorName))
    var n = Math.max(1, Math.round(Number(id) || 1))
    return palette[keys[(start + n - 1) % keys.length]]
  }


  function clampNumber(value, lo, hi, fallback) {
    var n = Number(value)
    if (!isFinite(n)) return fallback
    return Math.max(lo, Math.min(hi, n))
  }

  function settingsJson() {
    return JSON.stringify({ brightness: root.brightness, glowStrength: root.glowStrength, density: root.density,
      workspaceColors: root.workspaceColors, cursor: root.dotCursor, cursorColor: root.cursorColor, ping: root.pingEvery, shape: root.squareDots ? "block" : "round", size: root.dotSize, border: root.dotBorder,
      color: root.colorName, colors: Object.keys(root.palette),
      palette: root.palette, themeActive: root.themeActive })
  }

  // Picking a color: the dots change now; the background file is looked up and
  // set a moment after the last pick, so stepping through colors stays smooth.
  function setColor(name) {
    name = String(name || "")
    if (!palette[name] || !root.themeActive) return "no"
    root.pickedName = name === root.backgroundName ? "" : name
    pickLapse.restart()
    commitColor.restart()
    return "ok"
  }
  Timer {
    id: commitColor
    interval: 600
    onTriggered: {
      if (findBackground.running) { restart(); return }
      var name = root.colorName
      if (name === root.backgroundName) return
      findBackground.command = ["/usr/bin/find", "-L", root.stateDir + "/theme/backgrounds", "-maxdepth", "1",
                                "-type", "f", "-regextype", "posix-extended",
                                "-regex", ".*/[0-9]+-" + name + "\\.(png|jpg|jpeg|webp)"]
      findBackground.running = true
    }
  }
  Process {
    id: findBackground
    clearEnvironment: true
    stdout: StdioCollector {
      id: foundOut
      onStreamFinished: {
        var path = String(foundOut.text || "").split("\n")[0].trim()
        if (path.indexOf(root.stateDir + "/theme/backgrounds/") === 0 && path.length < 512)
          Quickshell.execDetached(["omarchy", "theme", "bg", "set", path])
      }
    }
  }

  IpcHandler {
    target: "io.github.labrat-0.dot-matrice"
    function status(): string {
      return JSON.stringify({ themeActive: root.themeActive, background: root.backgroundPath, dotColor: root.dotColor, cursor: [root.cursor.x, root.cursor.y],
        msSinceMove: Math.round(Date.now() - root.lastMove), trail: root.trail.length })
    }
    function settings(): string { return root.settingsJson() }
    function setBrightness(value: string): string { root.brightness = root.clampNumber(value, 0.2, 1, root.brightness); return root.settingsJson() }
    function setBorder(value: string): string { root.dotBorder = value === "on"; return root.settingsJson() }
    function setShape(value: string): string { root.squareDots = value === "block"; return root.settingsJson() }
    function setPing(value: string): string {
      var n = value === "on" ? 7 : (value === "off" ? 0 : Number(value))
      if ([0, 5, 7, 10].indexOf(n) >= 0) root.pingEvery = n
      return root.settingsJson()
    }
    function setCursorColor(value: string): string {
      if (value === "match" || palette[value]) root.cursorColor = value === "match" ? "" : value
      return root.settingsJson()
    }
    function setCursor(value: string): string { root.dotCursor = value === "on"; return root.settingsJson() }
    function setGlowStrength(value: string): string { root.glowStrength = root.clampNumber(value, 0, 1, root.glowStrength); return root.settingsJson() }
    function setColor(name: string): string { return root.setColor(name) }
    function setDotSize(name: string): string { if (root.dotSizes[name]) root.dotSize = name; return root.settingsJson() }
    function setDensity(name: string): string { if (root.densities[name]) root.density = name; return root.settingsJson() }
    function setWorkspaceColors(state: string): string { if (state === "on" || state === "off") root.workspaceColors = state === "on"; return root.settingsJson() }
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
      // The trail needs frames until its last point has faded.
      readonly property bool trailing: root.trail.length > 0 && now - root.trail[root.trail.length - 1].t < root.trailMs
      // A resting pointer (with the dot pointer on) breathes the dots around it for
      // a few seconds, the way they part when you move: out and back, eased in and
      // out, so you can tell where it is. Then the grid settles and stays still.
      readonly property real restFor: now - root.lastMove
      // Each ping lasts up to 4 s, and leaves at least 1.5 s of rest before the next.
      readonly property real pingLength: Math.min(4000, root.pingEvery * 1000 - 1500)
      readonly property real pingAge: root.pingEvery > 0 ? (restFor - 700) % (root.pingEvery * 1000) : 0
      readonly property bool pulsing: root.dotCursor && root.pingEvery > 0 && visible && restFor > 700 && pingAge < pingLength
      onPulsingChanged: root.noteTwinkle(pulsing)
      readonly property real pulseNow: !pulsing ? 0
        : 0.7 * Math.min(1, pingAge / 300) * Math.min(1, (pingLength - pingAge) / 500)
            * (0.5 - 0.5 * Math.cos(2 * Math.PI * pingAge / 1800))
      readonly property bool live: visible && (moving || trailing || pulsing || field.mouseK > 0.002
                                               || Math.abs(field.heat - field.heatTarget) > 0.002)
      // The border shows on the screen the focused window is on.
      readonly property bool ringOn: root.dotBorder && root.focusValid && monitor !== null && monitor.id === root.focusRect.monitor
      readonly property point local: Qt.point(root.cursor.x - (modelData ? modelData.x : 0),
                                              root.cursor.y - (modelData ? modelData.y : 0))

      ShaderEffect {
        id: field
        anchors.fill: parent
        property real intensity: root.contrast
        property real level: root.brightness
        property real dotScale: root.dotScale
        property real glowStrength: root.glowStrength
        property real squareDots: root.squareDots ? 1 : 0
        // The window rectangle eases to its new place and the border fades in
        // and out, so moving focus slides the lit dots instead of jumping.
        property real ringK: win.ringOn ? 1 : 0
        property real rx: root.focusRect.x - (win.modelData ? win.modelData.x : 0)
        property real ry: root.focusRect.y - (win.modelData ? win.modelData.y : 0)
        property real rw: root.focusRect.w
        property real rh: root.focusRect.h
        property vector4d winRect: Qt.vector4d(rx, ry, rw, rh)
        Behavior on ringK { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on rx { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on ry { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on rw { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on rh { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        // Trail points in this screen's coordinates, and their ages (0..1).
        function tp(i) {
          var p = root.trail[i]
          return p ? Qt.point(p.x - (win.modelData ? win.modelData.x : 0), p.y - (win.modelData ? win.modelData.y : 0))
                   : Qt.point(-9999, -9999)
        }
        function ta(i) {
          var p = root.trail[i]
          return p ? Math.max(0, Math.min(1, (win.now - p.t) / root.trailMs)) : 1
        }
        property vector4d trail01: Qt.vector4d(tp(0).x, tp(0).y, tp(1).x, tp(1).y)
        property vector4d trail23: Qt.vector4d(tp(2).x, tp(2).y, tp(3).x, tp(3).y)
        property vector4d trail45: Qt.vector4d(tp(4).x, tp(4).y, tp(5).x, tp(5).y)
        property vector4d trail67: Qt.vector4d(tp(6).x, tp(6).y, tp(7).x, tp(7).y)
        property vector4d trail89: Qt.vector4d(tp(8).x, tp(8).y, tp(9).x, tp(9).y)
        property vector4d trailAB: Qt.vector4d(tp(10).x, tp(10).y, tp(11).x, tp(11).y)
        property vector4d age0123: Qt.vector4d(ta(0), ta(1), ta(2), ta(3))
        property vector4d age4567: Qt.vector4d(ta(4), ta(5), ta(6), ta(7))
        property vector4d age89AB: Qt.vector4d(ta(8), ta(9), ta(10), ta(11))
        property real spacing: root.spacing
        property real dpr: win.modelData && win.modelData.devicePixelRatio > 0 ? win.modelData.devicePixelRatio : 1
        property size size: Qt.size(width, height)
        property point mouse: win.local
        property real mouseK: win.now - root.lastMove < 700 ? 1 : 0
        property real pulse: win.pulseNow
        property real pulseT: win.pingAge / 1000
        // Bloom: once the mouse rests ~0.7 s, the dots around it light up in color.
        readonly property real heatTarget: win.now - root.lastMove > 700 ? 1 : 0
        property real heat: heatTarget
        // The cursor fades are the effect itself (dots settle back), cost nothing
        // while the mouse is still.
        Behavior on heat { NumberAnimation { duration: field.heat < 0.5 ? 900 : 300; easing.type: Easing.OutCubic } }
        property color tint: root.workspaceColors && win.workspace
          ? root.colorForWorkspace(win.workspace.id) : root.dotColor
        fragmentShader: Qt.resolvedUrl("shaders/dotfield.frag.qsb")

        Behavior on mouseK { NumberAnimation { duration: field.mouseK > 0.5 ? 450 : 160; easing.type: Easing.OutCubic } }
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
          last = now
        }
      }

      Timer { interval: 250; repeat: true; running: win.visible && !win.live; onTriggered: win.now = Date.now() }

    }
  }
}
