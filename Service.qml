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
// position comes from Hyprland's request socket (30 times a second while the
// pointer moves, 4 while it rests, no process spawned), so it works over
// windows too. Unlike the site there are no
// background waves: the grid stays still and straight, only the dots near the
// pointer brighten and move aside, then settle back. It redraws at 30 fps only
// around mouse movement and holds a still frame otherwise.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  readonly property string themeSlug: "dot-matrice"
  // With the Dot Matrice theme the wallpaper is the whole desktop: its own dark
  // grid, colored by the theme's 18 backgrounds. With any other theme it is an
  // overlay: transparent, the dots drawn over that theme's own wallpaper, in the
  // theme's accent color unless another color is picked.
  readonly property bool fullTheme: String(themeFile.text()).trim() === themeSlug
  // The master switch: off puts everything back to normal (no dots, the normal
  // pointer, the theme's border and gap, solid windows) and keeps the settings.
  property bool powered: true
  // Brightness 0 turns the dots off (the pointer, borders and opacity keep working).
  readonly property bool wallpaperOn: powered && brightness > 0

  // The dot color follows the selected theme background: each background is
  // named for its color (01-white.png ... 18-ash.png). Omarchy replaces the
  // `background` link when you switch, so watching its folder (no polling)
  // tells us to read the link again.
  readonly property var dotPalette: ({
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
    return m && dotPalette[m[1]] ? m[1] : "white"
  }
  // A color picked in the panel shows on the dots at once. The theme background
  // follows a moment after the last pick (switching it takes a moment), and once
  // it has, the dots read their color from it again. If the switch never lands,
  // the pick lapses back to the background's color.
  property string pickedName: ""
  property string overlayColor: ""   // under other themes: "" follows the theme's accent
  readonly property string colorName: fullTheme ? (pickedName !== "" && dotPalette[pickedName] ? pickedName : backgroundName)
    : (dotPalette[overlayColor] ? overlayColor : "")
  readonly property string dotColor: colorName !== "" ? dotPalette[colorName] : accentHex
  readonly property string accentHex: {
    var m = /^\s*accent\s*=\s*"(#[0-9a-fA-F]{6})"/m.exec(String(themeColors.text()).slice(0, 16384))
    return m ? m[1].toLowerCase() : "#f4f4f5"
  }
  FileView {
    id: themeColors
    path: root.stateDir + "/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
  }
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
    // A theme switch replaces the whole theme folder, so its colors are read again.
    function onTextChanged() { root.refreshBackground(); themeColors.reload() }
  }
  Component.onCompleted: { refreshBackground(); readTitlebars(); if (nativeFile.path === "") readTheme() }

  // Share the dot color so other widgets can match it (OmaFade's popup does).
  // Empty while another theme is active, so they fall back to their own tint.
  // It lives in the per-user runtime directory, which is owner-only (0700) and
  // never shared, so no other account can plant a link in its place; nothing
  // is written when that directory is unknown. Only "#rrggbb" ever goes in.
  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
  // With workspace colors on, panels follow the focused workspace's color.
  readonly property string focusedColor: workspaceColors && Hyprland.focusedWorkspace
    ? colorForWorkspace(Hyprland.focusedWorkspace.id) : dotColor
  readonly property string sharedColor: /^#[0-9a-f]{6}$/.test(focusedColor) ? focusedColor : ""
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
    var c = dotPalette[cursorColor] ? dotPalette[cursorColor] : dotColor
    return String(c).replace("#", "")
  }
  readonly property string cursorHelper: {
    var u = Qt.resolvedUrl("bin/dot-cursor.py").toString()
    return u.indexOf("file://") === 0 ? decodeURIComponent(u.substring(7)) : ""
  }
  // The helper runs as /usr/bin/python3 -I -S -B with only the variables it
  // needs: HOME and XDG_DATA_HOME to find the icon folder, and the two Hyprland
  // ones so `hyprctl setcursor` reaches this session. It stops itself if the
  // shell dies, and puts the default pointer back as it goes.
  readonly property var helperEnv: {
    var e = { "HOME": Quickshell.env("HOME") || "" }
    var keep = ["XDG_DATA_HOME", "XDG_RUNTIME_DIR", "HYPRLAND_INSTANCE_SIGNATURE"]
    for (var i = 0; i < keep.length; i++) { var v = Quickshell.env(keep[i]); if (v) e[keep[i]] = v }
    return e
  }
  Process {
    id: cursorProc
    command: ["/usr/bin/python3", "-I", "-S", "-B", "--", root.cursorHelper, "run", root.cursorHex]
    clearEnvironment: true
    environment: root.helperEnv
    onRunningChanged: if (!running) restoreCursor.running = true
  }
  // Start and stop with the switch; a new color restarts it, after the old one
  // has put the default pointer back, so it redraws in the new color.
  function syncCursor() { cursorProc.running = powered && dotCursor && cursorHelper !== "" }
  onDotCursorChanged: syncCursor()
  onPoweredChanged: { syncCursor(); opacityRetries = 0; syncOpacity() }
  onCursorHexChanged: if (dotCursor) { cursorProc.running = false; cursorRestart.restart() }
  Timer { id: cursorRestart; interval: 500; repeat: false; onTriggered: root.syncCursor() }
  Process {
    id: restoreCursor
    command: ["/usr/bin/hyprctl", "setcursor", "default", "24"]
    clearEnvironment: true
    environment: root.helperEnv
  }

  // Every short command gets a deadline: SIGTERM after 3 s, SIGKILL 2 s later.
  // (The pointer helper is meant to run for as long as the switch is on.)
  component Deadline: Timer {
    required property var proc
    property int ticks: 0
    interval: 1000
    repeat: true
    running: proc.running
    onRunningChanged: ticks = 0
    onTriggered: { ticks += 1; if (ticks === 3) proc.signal(15); else if (ticks === 5) proc.signal(9) }
  }
  Deadline { proc: restoreCursor }
  Deadline { proc: readBackground }
  Deadline { proc: findBackground }
  Deadline { proc: borderProc }
  Deadline { proc: opacityProc }
  Deadline { proc: omafadeCheck }

  // A question to Hyprland's request socket (`j/cursorpos`, `j/clients`, ...):
  // ask() connects and sends it, the JSON answer arrives in answered(), and the
  // socket closes. Answers are capped in size; an oversized one is dropped.
  readonly property string hyprSocket: Quickshell.env("XDG_RUNTIME_DIR") + "/hypr/"
    + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") + "/.socket.sock"
  component HyprQuery: Socket {
    id: query
    required property string request
    property int limit: 16384
    property string buffer: ""
    signal answered(var value)
    function ask() { if (!connected) connected = true }
    path: root.hyprSocket
    onConnectedChanged: if (connected) { buffer = ""; write(request); flush() }
    parser: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        query.buffer += data
        if (query.buffer.length > query.limit) { query.buffer = ""; query.connected = false; return }
        var value
        try { value = JSON.parse(query.buffer) } catch (e) { return }   // wait for the rest
        query.buffer = ""
        query.connected = false
        query.answered(value)
      }
    }
  }

  // Global cursor position (logical px) from Hyprland, asked while active.
  property point cursor: Qt.point(-9999, -9999)
  property real lastMove: 0
  HyprQuery {
    id: cursorQuery
    request: "j/cursorpos"
    onAnswered: function(c) {
      if (!c || c.x === undefined || (c.x === root.cursor.x && c.y === root.cursor.y)) return
      root.cursor = Qt.point(c.x, c.y)
      root.lastMove = Date.now()
      root.noteTrail(c.x, c.y, root.lastMove)
    }
  }

  // 30 times a second while the pointer moved in the last two seconds, 4 times
  // a second while it rests (a first move then starts the trail within 0.25 s;
  // asking more often at rest cost a few percent of a core for nothing).
  property real polledAt: 0
  Timer {
    interval: root.polledAt - root.lastMove < 2000 ? 33 : 250
    repeat: true
    running: root.wallpaperOn
    onTriggered: { root.polledAt = Date.now(); cursorQuery.ask() }
  }

  // The dot border: the grid lights up around the focused window. Its place
  // comes from the same Hyprland socket, asked about 12 times a second and
  // only while the switch is on. Fullscreen and empty desktops show none.
  // Window borders: "line" is Hyprland's own, "dots" lights the grid around the
  // focused window instead, "none" has neither.
  property string borderMode: "line"
  readonly property bool dotBorder: borderMode === "dots"

  // Hyprland's own border and top gap. DOTS and NONE hide the border (width 0);
  // DOTS also opens a top gap just tall enough for one row of dots, so the dot
  // border shows above the window too instead of behind the bar. Both are set
  // in one `hyprctl eval`. Putting them back (LINE, OmaDots off, the plugin
  // stopping) reloads the config, so they return to exactly what it says, with
  // nothing remembered that could go stale; after any reload whatever is still
  // wanted is set again. The gap's other sides are read from Hyprland while
  // untouched, and kept in the runtime folder so a restarted shell knows them.
  // At start it waits a moment, so the saved mode arrives first.
  readonly property bool nativeHidden: powered && borderMode !== "line"
  readonly property bool topGapOpen: borderMode === "dots" && wallpaperOn
  property var themeGaps: null         // [top, right, bottom, left], logical px
  property bool nativeTouched: false   // the wallpaper has changed them since the last reload
  property string nativeApplied: ""
  property bool borderReady: false
  property bool borderAgain: false
  readonly property int gapTop: !themeGaps ? -1 : topGapOpen ? Math.max(themeGaps[0], Math.ceil(spacing) + 2) : themeGaps[0]
  onNativeHiddenChanged: syncNative()
  onGapTopChanged: syncNative()
  Timer { interval: 3000; running: true; onTriggered: { root.borderReady = true; root.syncNative() } }

  HyprQuery {
    id: gapsQuery
    request: "j/getoption general:gaps_out"
    onAnswered: function(o) {
      var v = o && typeof o.css === "string" ? o.css.trim().split(/\s+/).map(Number) : []
      if (v.length === 1) v = [v[0], v[0], v[0], v[0]]
      if (root.nativeTouched || v.length !== 4 || !v.every(function(n) { return n >= 0 && n <= 200 })) return
      root.themeGaps = v.map(Math.round)
      if (root.runtimeDir.charAt(0) === "/") nativeFile.setText(JSON.stringify({ gaps: root.themeGaps }) + "\n")
      root.syncNative()
    }
  }
  function readTheme() { gapsQuery.ask() }
  HyprQuery {
    id: startQuery
    request: "j/getoption general:border_size"
    onAnswered: function(o) { root.nativeTouched = o && Number(o.int) === 0; root.syncNative() }
  }
  FileView {
    id: nativeFile
    path: root.runtimeDir.charAt(0) === "/" ? root.runtimeDir + "/dot-matrice-native" : ""
    atomicWrites: true
    printErrors: false
    onLoaded: {
      var d = null
      try { d = JSON.parse(String(text()).slice(0, 512)) } catch (e) { d = null }
      if (d && Array.isArray(d.gaps) && d.gaps.length === 4 && d.gaps.every(function(n) { return n >= 0 && n <= 200 })) {
        // A shell from earlier in this session read them. Whatever the wallpaper
        // changes includes a zero border, so a zero border now means it was left changed.
        root.themeGaps = d.gaps.map(Math.round)
        startQuery.ask()
      } else root.readTheme()
    }
    onLoadFailed: root.readTheme()
  }

  function syncNative() {
    if (!borderReady) return
    if (borderProc.running) { borderAgain = true; return }
    var parts = []
    if (nativeHidden) parts.push("border_size = 0")
    if (themeGaps && (gapTop !== themeGaps[0] || (nativeTouched && parts.length)))
      parts.push("gaps_out = { top = " + gapTop + ", right = " + themeGaps[1] + ", bottom = " + themeGaps[2] + ", left = " + themeGaps[3] + " }")
    var cmd
    if (parts.length) cmd = ["/usr/bin/hyprctl", "eval", "hl.config({ general = { " + parts.join(", ") + " } })"]
    else if (nativeTouched) cmd = ["/usr/bin/hyprctl", "reload"]   // back to exactly what the config says
    else return
    var key = cmd.join(" ")
    if (key === nativeApplied) return
    nativeApplied = key
    if (cmd[1] === "eval") nativeTouched = true
    borderProc.command = cmd
    borderProc.running = true
  }
  Process {
    id: borderProc
    clearEnvironment: true
    environment: root.helperEnv
    onExited: if (root.borderAgain) { root.borderAgain = false; root.syncNative() }
  }

  // What each screen's bars reserve ([left, top, right, bottom], logical px),
  // asked of Hyprland when the dot border turns on, a moment after start, and
  // when screens or the config change.
  property var reservedBy: ({})
  HyprQuery {
    id: monitorsQuery
    request: "j/monitors"
    limit: 65536
    onAnswered: function(list) {
      if (!Array.isArray(list)) return
      var map = {}
      for (var i = 0; i < list.length; i++) {
        var r = list[i] && list[i].reserved
        if (typeof list[i].name === "string" && Array.isArray(r) && r.length === 4)
          map[list[i].name] = r.map(function(v) { return Math.max(0, Math.min(2000, Number(v) || 0)) })
      }
      root.reservedBy = map
    }
  }
  onDotBorderChanged: if (dotBorder) monitorsQuery.ask()
  Timer { interval: 4000; running: true; onTriggered: monitorsQuery.ask() }
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      root.noteActivity()
      if (root.opacityEvents[event.name]) root.syncOpacity()
      if (event.name.indexOf("monitor") === 0) monitorsQuery.ask()
      if (event.name !== "configreloaded") return
      monitorsQuery.ask()
      root.readTitlebars()
      root.nativeTouched = false; root.nativeApplied = ""   // the config put its own values back
      root.readTheme()
      root.opacityRevision += 1
      root.forgetOpacityLevels()
      root.syncOpacity()
    }
  }
  property var focusRect: ({ x: 0, y: 0, w: 0, h: 0, monitor: -1 })
  property bool focusValid: false


  function noteFocus(w) {
    var ok = w && w.mapped !== false && w.hidden !== true && Number(w.fullscreen || 0) === 0
      && Array.isArray(w.at) && Array.isArray(w.size) && Number(w.size[0]) > 0 && Number(w.size[1]) > 0
    if (!ok) { focusValid = false; return }
    var r = { x: Number(w.at[0]), y: Number(w.at[1]), w: Number(w.size[0]), h: Number(w.size[1]), monitor: Number(w.monitor) }
    // Omarchy draws a titlebar above every floating window (outside the size
    // Hyprland reports), so the border goes around that too.
    if (w.floating === true && titlebarHeight > 0 && !noTitlebar(w)) { r.y -= titlebarHeight; r.h += titlebarHeight }
    if (r.x !== focusRect.x || r.y !== focusRect.y || r.w !== focusRect.w || r.h !== focusRect.h || r.monitor !== focusRect.monitor) focusRect = r
    focusValid = true
  }

  HyprQuery { id: focusQuery; request: "j/activewindow"; onAnswered: function(w) { root.noteFocus(w) } }

  // Omarchy's floating-window titlebars (its hyprbars plugin): their height while
  // they are on, 0 while they are off or not installed. Asked at start and after
  // each config reload. Apps Omarchy leaves without one (browsers with their own
  // frame, picture-in-picture, its webcam overlay and Hermes HUD) are skipped.
  property int titlebarHeight: 0
  property bool titlebarsOn: false
  HyprQuery {
    id: titlebarOnQuery
    request: "j/getoption plugin:hyprbars:enabled"
    onAnswered: function(o) { root.titlebarsOn = !!(o && (o.bool === true || Number(o.int) === 1)); titlebarSizeQuery.ask() }
  }
  HyprQuery {
    id: titlebarSizeQuery
    request: "j/getoption plugin:hyprbars:bar_height"
    onAnswered: function(o) {
      var n = o ? Math.round(Number(o.int)) : 0
      root.titlebarHeight = root.titlebarsOn && n > 0 && n <= 100 ? n : 0
    }
  }
  function readTitlebars() { titlebarOnQuery.ask() }
  readonly property var selfFramedPattern: /^((google-)?[cC]hrom(e|ium)|[bB]rave-(browser|origin)|[mM]icrosoft-edge|Vivaldi-stable|helium|WebcamOverlay-(small|medium|large))$/
  function noTitlebar(w) {
    var tags = Array.isArray(w.tags) ? w.tags.join(" ") : ""
    return selfFramedPattern.test(String(w["class"] || "")) || /\bpip\b/.test(tags)
      || (String(w["class"] || "") === "Hermes" && String(w.title || "") === "Hermes HUD")
  }

  // Windows only move after something happens (a Hyprland event, the pointer
  // moving), so it is asked 12 times a second for a moment after that, and once a
  // second otherwise (which still catches the rare keyboard-only resize).
  property real activeAt: 0
  function noteActivity() {
    activeAt = Date.now()
    if (focusTimer.running && focusTimer.interval !== 80) { focusTimer.interval = 80; focusTimer.restart(); focusQuery.ask() }
  }
  Timer {
    id: focusTimer
    interval: 80
    repeat: true
    running: root.wallpaperOn && root.dotBorder
    onTriggered: { focusQuery.ask(); interval = Date.now() - root.activeAt < 1500 ? 80 : 1000 }
  }

  // Is the resting pointer over a solid window? Then the wallpaper's ping is
  // hidden behind it, so it is skipped instead of redrawing the screen for
  // nothing. Through a see-through window it shows, so it plays. (With OmaFade
  // owning opacity the level is unknown here, so it always plays.) Asked once
  // when the pointer comes to rest and again at each ping.
  property bool pointerCovered: false
  function noteClients(list) {
    if (!Array.isArray(list)) return
    var shown = {}
    var mons = Hyprland.monitors.values
    for (var m = 0; m < mons.length; m++) if (mons[m].activeWorkspace) shown[mons[m].activeWorkspace.id] = true
    var x = root.cursor.x, y = root.cursor.y, covered = false
    for (var i = 0; i < list.length && !covered; i++) {
      var c = list[i]
      if (!c || c.mapped === false || c.hidden === true || !c.workspace || !shown[c.workspace.id]) continue
      if (!Array.isArray(c.at) || !Array.isArray(c.size)) continue
      var under = x >= c.at[0] && y >= c.at[1] && x < c.at[0] + c.size[0] && y < c.at[1] + c.size[1]
      var solid = !root.opacityHere ? false : (!root.powered || root.opacityLevel >= 100 || root.keepSolid(c))
      covered = under && solid
    }
    pointerCovered = covered
  }
  HyprQuery { id: clientsQuery; request: "j/clients"; limit: 262144; onAnswered: function(list) { root.noteClients(list) } }
  function checkCovered() { if (pingEvery > 0) clientsQuery.ask() }
  onLastMoveChanged: { pointerCovered = false; restCheck.restart(); noteActivity() }
  Timer { id: restCheck; interval: 600; onTriggered: root.checkCovered() }

  // `omarchy-shell io.github.labrat-0.dot-matrice status` for troubleshooting.
  // Look settings, adjustable live (the panel drives them over IPC).
  // Master brightness, 0.2..1, applied after the grid/effect contrast, like a
  // backlight: lower dims everything while the trail stays as distinct.
  property real brightness: 0.4
  // Grid strength: a tuned default.
  readonly property real contrast: 7.0
  // Dot size: scales with the spacing in the shader, so wide spacing has bigger dots.
  readonly property real dotScale: 1.4
  property real glowStrength: 0.75  // trail and ping glow, 0 (off) to 1.5; the panel shows 0.5-1.5 as 0-100%
  // Grid density: fine (5 px), normal (7 px, the original), wide (10 px).
  property string density: "fine"
  readonly property var densities: ({ "fine": 5, "normal": 7, "wide": 10 })
  readonly property real spacing: densities[density] || 7
  // Grid layout: square, honeycomb (every other row shifted, rows packed
  // closer) or diamond (the grid turned 45 degrees). Dots stay as far apart.
  property string pattern: "honeycomb"
  readonly property var patterns: ["square", "honeycomb", "diamond"]

  // Per-workspace color: workspace N takes the Nth palette color, starting
  // from the theme's current color, so workspace 1 keeps today's look.
  property bool workspaceColors: false
  function colorForWorkspace(id) {
    var keys = Object.keys(dotPalette)
    var start = Math.max(0, keys.indexOf(colorName))
    var n = Math.max(1, Math.round(Number(id) || 1))
    return dotPalette[keys[(start + n - 1) % keys.length]]
  }


  function clampNumber(value, lo, hi, fallback) {
    var n = Number(value)
    if (!isFinite(n)) return fallback
    return Math.max(lo, Math.min(hi, n))
  }

  function settingsJson() {
    return JSON.stringify({ brightness: root.brightness, glowStrength: root.glowStrength, density: root.density,
      workspaceColors: root.workspaceColors, cursor: root.dotCursor, cursorColor: root.cursorColor, ping: root.pingEvery, shape: root.squareDots ? "block" : "round", pattern: root.pattern, border: root.dotBorder, borderMode: root.borderMode,
      color: root.colorName, colors: Object.keys(root.dotPalette),
      palette: root.dotPalette, fullTheme: root.fullTheme, overlayColor: root.overlayColor,
      opacity: root.opacityLevel, opacityHere: root.opacityHere, enabled: root.powered })
  }

  // Picking a color: the dots change now; the background file is looked up and
  // set a moment after the last pick, so stepping through colors stays smooth.
  function setColor(name) {
    name = String(name || "")
    if (!root.fullTheme) {   // an overlay: just the dots, the theme's wallpaper stays
      if (name !== "" && name !== "theme" && !dotPalette[name]) return "no"
      root.overlayColor = dotPalette[name] ? name : ""
      return "ok"
    }
    if (!dotPalette[name]) return "no"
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
          Quickshell.execDetached(["/usr/bin/omarchy", "theme", "bg", "set", path])
      }
    }
  }

  // ------------------------------------------------------------ window opacity
  // One rule for every window, new ones too: opacity L% (100 is solid). Video
  // windows and fullscreen windows always stay solid: known players and video
  // apps, video sites installed as web apps (judged by title), picture-in-
  // picture, and anything that tells Hyprland it shows video. A video in an
  // ordinary browser tab follows the rule until it goes fullscreen. Opacity is
  // set per window with Hyprland's set_prop (0.55+), batched into one `hyprctl
  // eval` after windows change, and put back to solid when the plugin stops.
  // If OmaFade is installed it owns window opacity, and this stays out of the way.
  // (The detection patterns are OmaFade's, same author, MIT.)
  property int opacityLevel: 100
  property bool omafadeHere: true      // assume yes until asked, so nothing is touched twice
  readonly property bool opacityHere: !omafadeHere
  readonly property var videoClassPattern: /^(mpv|vlc|org\.videolan\.vlc|celluloid|io\.github\.celluloid_player\.celluloid|haruna|org\.kde\.haruna|totem|org\.gnome\.totem|org\.gnome\.showtime|smplayer|mplayer|kodi|stremio|freetube|jellyfinmediaplayer|com\.github\.iwalton3\.jellyfin-media-player|plexmediaplayer|mpc-qt|io\.github\.mpc_qt\.mpc-qt|org\.kde\.dragonplayer|discord|vesktop|webcord|legcord|equibop)$/i
  readonly property var videoSitePattern: /(youtube|netflix|twitch|primevideo|disneyplus|hulu|vimeo|crunchyroll|plex|jellyfin|tubi|peacocktv|paramountplus|discord|twitter)\.|(^|[-.])x\.com__/i
  readonly property var videoTitlePattern: /\b(YouTube|Discord)\b| \/ X( - |$)|^X( - |$)| - (Netflix|Twitch|Prime Video|Disney\+|Hulu|Vimeo|Crunchyroll|Plex|Jellyfin)( - |$)|^(Netflix|Twitch|Prime Video|Disney\+|Hulu|Plex|Jellyfin)( - |$)/
  readonly property var pwaClassPattern: /^(chrome|chromium|brave|msedge|vivaldi|opera|thorium|helium)-|^FFPWA-/i
  readonly property var pipPattern: /^picture.in.picture$/i
  function keepSolid(c) {
    if (Number(c.fullscreen || 0) > 0 || String(c.contentType || "") === "video") return true
    var cls = String(c["class"] || c.initialClass || ""), title = String(c.title || "")
    if (videoClassPattern.test(cls) || videoSitePattern.test(cls) || pipPattern.test(title)) return true
    return pwaClassPattern.test(cls) && videoTitlePattern.test(title)
  }
  function lua(value) { return "\"" + String(value).replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\"" }
  function propCall(addr, prop, value) {
    return "hl.dispatch(hl.dsp.window.set_prop({ window = " + lua("address:" + addr) + ", prop = " + lua(prop) + ", value = " + lua(value) + " }))"
  }
  function levelLines(addr, percent) {
    var solid = percent >= 100, amount = solid ? "1" : (percent / 100).toFixed(2), over = solid ? "false" : "true"
    return [propCall(addr, "opacity", amount), propCall(addr, "opacity_override", over),
            propCall(addr, "opacity_inactive", amount), propCall(addr, "opacity_inactive_override", over),
            propCall(addr, "opacity_fullscreen", amount), propCall(addr, "opacity_fullscreen_override", over),
            // See-through means see-through: blur would smear the desktop into a solid look.
            propCall(addr, "no_blur", solid ? "unset" : "true")]
  }
  // Keep every window that may still have an override. A null level means
  // the last batch may have partially applied or a config reload intervened.
  property var opacityApplied: ({})
  property int opacityRevision: 0
  property bool opacityAgain: false
  property int opacityRetries: 0
  function forgetOpacityLevels(possiblyChanged) {
    var unknown = {}
    for (var addr in opacityApplied) unknown[addr] = null
    if (possiblyChanged) {
      for (var pendingAddr in possiblyChanged) unknown[pendingAddr] = null
    }
    opacityApplied = unknown
  }
  function syncOpacity() {
    if (opacityHere || opacityProc.pending !== null || Object.keys(opacityApplied).length)
      opacityTimer.restart()
  }
  Timer { id: opacityTimer; interval: 150; onTriggered: windowsQuery.ask() }
  HyprQuery {
    id: windowsQuery
    request: "j/clients"
    limit: 262144
    onAnswered: function(list) {
      if (!Array.isArray(list)) return
      // One eval at a time: while one runs, work out the next pass when it ends,
      // from what it confirmed.
      if (opacityProc.pending !== null) { root.opacityAgain = true; return }
      var lines = [], next = {}
      for (var i = 0; i < list.length; i++) {
        var c = list[i], addr = String(c && c.address || "")
        if (!/^0x[0-9a-fA-F]{1,16}$/.test(addr) || c.mapped === false) continue
        var want = root.opacityHere && root.powered && !root.keepSolid(c) ? root.opacityLevel : 100
        var had = root.opacityApplied[addr]
        if (want < 100 || had !== undefined) next[addr] = want
        if (had !== want && (want < 100 || had !== undefined)) lines = lines.concat(root.levelLines(addr, want))
      }
      for (var a in next) if (next[a] >= 100) delete next[a]
      // Windows that closed leave the record without a command.
      if (!lines.length) { root.opacityApplied = next; return }
      root.runOpacity(["do"].concat(lines, ["end"]).join("\n"), next)
    }
  }
  function runOpacity(script, after) {
    opacityProc.pending = after
    opacityProc.revision = opacityRevision
    opacityProc.command = ["/usr/bin/hyprctl", "eval", script]
    opacityProc.running = true
  }
  Process {
    id: opacityProc
    property var pending: null           // the record this eval makes true once it succeeds
    property int revision: 0
    clearEnvironment: true
    environment: root.helperEnv
    onExited: function(code, status) {
      if (code === 0 && status === 0) {
        if (revision !== root.opacityRevision) {
          root.forgetOpacityLevels(pending)
          root.opacityAgain = true
        } else {
          root.opacityApplied = pending
        }
        root.opacityRetries = 0
      } else {
        root.forgetOpacityLevels(pending)
        if (root.opacityRetries < 3) {
          root.opacityRetries += 1
          root.opacityAgain = true
        }
      }
      pending = null
      if (root.opacityAgain) { root.opacityAgain = false; root.syncOpacity() }
    }
  }
  onOpacityLevelChanged: { opacityRetries = 0; syncOpacity() }
  onOpacityHereChanged: { opacityRetries = 0; syncOpacity() }
  // Is OmaFade installed? Asked at start, half a minute later, and when the level changes.
  function checkOmafade() { if (!omafadeCheck.running) omafadeCheck.running = true }
  Process {
    id: omafadeCheck
    command: ["/usr/bin/omarchy-shell", "io.github.labrat-0.omafade", "status"]
    stdout: StdioCollector { }
    onExited: function(code) { root.omafadeHere = code === 0 }
  }
  Timer { interval: 30000; running: true; triggeredOnStart: true; onTriggered: root.checkOmafade() }
  readonly property var opacityEvents: ({ openwindow: true, windowtitlev2: true, fullscreen: true, movewindowv2: true })

  // When the plugin stops (disabled, shell reloaded), put windows back to solid
  // and the border and top gap back to what the config says.
  Component.onDestruction: {
    var lines = [], seen = {}, pending = opacityProc.pending || {}
    if (opacityProc.running) opacityProc.signal(9)
    for (var a in opacityApplied) seen[a] = true
    for (var b in pending) seen[b] = true
    for (var w in seen) lines = lines.concat(levelLines(w, 100))
    if (lines.length) Quickshell.execDetached(["/usr/bin/hyprctl", "eval", ["do"].concat(lines, ["end"]).join("\n")])
    if (nativeTouched) Quickshell.execDetached(["/usr/bin/hyprctl", "reload"])
  }

  // One way in for every setting, used by the panel directly and by the
  // commands below. Switches take true/false or "on"/"off"; anything out of
  // range is ignored. Returns the settings as JSON.
  function apply(key, value) {
    var flag = value === true || value === "on" ? 1 : (value === false || value === "off" ? 0 : -1)
    switch (key) {
    case "brightness": var b = clampNumber(value, 0, 1, brightness); brightness = b < 0.1 ? 0 : Math.max(0.2, b); break
    case "opacity": var o = Math.round(clampNumber(value, 50, 100, opacityLevel)); opacityLevel = o; checkOmafade(); break
    case "glowStrength": glowStrength = clampNumber(value, 0, 1.5, glowStrength); break
    case "density": if (densities[value]) density = value; break
    case "pattern": if (patterns.indexOf(value) >= 0) pattern = value; break
    case "workspaceColors": if (flag >= 0) workspaceColors = flag === 1; break
    case "border":   // "line", "dots" or "none"; on/off and true/false mean dots/line
      var mode = flag === 1 ? "dots" : (flag === 0 ? "line" : String(value))
      if (["line", "dots", "none"].indexOf(mode) >= 0) borderMode = mode
      break
    case "cursor": if (flag >= 0) dotCursor = flag === 1; break
    case "shape": if (value === "block" || value === "round") squareDots = value === "block"; break
    case "ping":
      var n = value === "on" ? 7 : (value === "off" ? 0 : Number(value))
      if ([0, 5, 7, 10].indexOf(n) >= 0) pingEvery = n
      break
    case "cursorColor": if (value === "match" || value === "" || dotPalette[value]) cursorColor = dotPalette[value] ? value : ""; break
    case "color": setColor(value); break
    case "overlayColor": overlayColor = dotPalette[value] ? value : ""; break
    case "enabled": if (flag >= 0) powered = flag === 1; break
    }
    return settingsJson()
  }

  IpcHandler {
    target: "io.github.labrat-0.dot-matrice"
    function status(): string {
      return JSON.stringify({ fullTheme: root.fullTheme, background: root.backgroundPath, dotColor: root.dotColor, cursor: [root.cursor.x, root.cursor.y],
        msSinceMove: Math.round(Date.now() - root.lastMove), trail: root.trail.length })
    }
    function settings(): string { return root.settingsJson() }
    function setBrightness(value: string): string { return root.apply("brightness", value) }
    function setGlowStrength(value: string): string { return root.apply("glowStrength", value) }
    function setDensity(name: string): string { return root.apply("density", name) }
    function setPattern(name: string): string { return root.apply("pattern", name) }
    function setWorkspaceColors(state: string): string { return root.apply("workspaceColors", state) }
    function setBorder(state: string): string { return root.apply("border", state) }
    function setCursor(state: string): string { return root.apply("cursor", state) }
    function setShape(shape: string): string { return root.apply("shape", shape) }
    function setPing(value: string): string { return root.apply("ping", value) }
    function setCursorColor(name: string): string { return root.apply("cursorColor", name) }
    function setColor(name: string): string { return root.setColor(name) }
    function setOpacity(percent: string): string { return root.apply("opacity", percent) }
    function setEnabled(state: string): string { return root.apply("enabled", state) }
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: win
      required property var modelData
      screen: modelData
      visible: root.wallpaperOn
      color: root.fullTheme ? "#0a0a0b" : "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "labrat-dot-matrice"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      readonly property var monitor: Hyprland.monitorFor(modelData)
      readonly property var workspace: monitor ? monitor.activeWorkspace : null
      property real now: Date.now()
      readonly property bool moving: now - root.lastMove < 2000
      // Only the mouse moves the dots, so redraw only around mouse activity.
      // The trail needs frames until its last point has faded.
      readonly property bool trailing: root.trail.length > 0 && now - root.trail[root.trail.length - 1].t < root.trailMs
      // A resting pointer (with any pointer) breathes the dots around it for
      // a few seconds, the way they part when you move: out and back, eased in and
      // out, so you can tell where it is. Then the grid settles and stays still.
      readonly property real restFor: now - root.lastMove
      // Each ping lasts up to 4 s, and leaves at least 1.5 s of rest before the next.
      readonly property real pingLength: Math.min(4000, root.pingEvery * 1000 - 1500)
      readonly property real pingAge: root.pingEvery > 0 ? (restFor - 700) % (root.pingEvery * 1000) : 0
      readonly property bool pulsing: root.pingEvery > 0 && !root.pointerCovered
        && visible && restFor > 700 && pingAge < pingLength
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
        // The screen minus what bars reserve, so the dot border stays clear of them.
        readonly property var reserved: root.reservedBy[win.modelData ? win.modelData.name : ""] || [0, 0, 0, 0]
        property vector4d usable: Qt.vector4d(reserved[0], reserved[1], width - reserved[0] - reserved[2], height - reserved[1] - reserved[3])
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
        property real pattern: Math.max(0, root.patterns.indexOf(root.pattern))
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

      // The clock: 30 fps around pointer movement, 20 fps for the slow ping alone,
      // and only while the desktop is visible.
      Timer {
        interval: win.moving || win.trailing ? 33 : 50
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

      // While still, nothing ticks at all. With pings on, one timer wakes exactly
      // when the next ping is due.
      readonly property real nextPingIn: restFor < 700 ? 700 - restFor
        : root.pingEvery * 1000 - ((restFor - 700) % (root.pingEvery * 1000))
      Timer {
        id: pingWake
        repeat: false
        interval: Math.max(30, Math.round(win.nextPingIn) + 5)
        running: win.visible && !win.live && root.pingEvery > 0
        onTriggered: { root.checkCovered(); win.now = Date.now(); if (!win.live) restart() }
      }

    }
  }
}
