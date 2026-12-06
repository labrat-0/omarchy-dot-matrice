import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The Dot Matrice panel (formerly OmaDots): one panel for how the desktop
// looks. It drives this plugin's wallpaper service and, when installed,
// OmaFade, both over their IPC targets:
//   Dot Matrice (io.github.labrat-0.dot-matrice)  color, density, brightness,
//                                                 cursor trail, color per workspace
//   OmaFade     (io.github.labrat-0.omafade)      window opacity and borders
// Its only state is the dot settings, saved
// in its own bar entry and pushed to the wallpaper when the panel first hears
// from it. A missing plugin just grays out its section with a hint.
BarWidget {
  id: root

  // The panel talks to the wallpaper service and OmaFade the same way scripts do,
  // through their IPC targets: it polls their state while the panel
  // is open and sends changes, the latest value per command, one at a time.
  readonly property string dotsId: "io.github.labrat-0.dot-matrice"
  readonly property string fadeId: "io.github.labrat-0.omafade"
  property var dots: null      // { brightness, density, workspaceColors, colorName, palette, themeActive }
  property var fade: null      // { level, opaque, globalBorderless, defaultLevel }
  property bool popupOpen: false
  property bool pushedSaved: false
  property var outbox: []      // [{ target, method, arg }], newest per target+method

  function parse(text) {
    var raw = String(text || "")
    if (raw.length > 16384) return null
    try { var v = JSON.parse(raw); return v && typeof v === "object" ? v : null } catch (e) { return null }
  }

  function applyDots(text) {
    var d = parse(text)
    if (!d || !d.palette || typeof d.palette !== "object") { dots = null; return }
    var palette = ({})
    for (var k in d.palette) if (/^[a-z-]{1,24}$/.test(k) && /^#[0-9a-f]{6}$/i.test(String(d.palette[k]))) palette[k] = d.palette[k]
    var next = {
      brightness: num(d.brightness, 1, 0.2, 1),
      glowStrength: num(d.glowStrength, 0.35, 0, 1),
      density: ["fine", "normal", "wide"].indexOf(d.density) >= 0 ? d.density : "normal",
      size: ["small", "medium", "large"].indexOf(d.size) >= 0 ? d.size : "medium",
      workspaceColors: d.workspaceColors === true, cursor: d.cursor === true, border: d.border === true,
      ping: d.ping === true ? 7 : ([0, 5, 7, 10].indexOf(Number(d.ping)) >= 0 ? Number(d.ping) : 0),
      cursorColor: typeof d.cursorColor === "string" && /^[a-z-]{1,24}$/.test(d.cursorColor) && palette[d.cursorColor] ? d.cursorColor : "",
      themeActive: d.themeActive === true,
      colorName: palette[d.color] ? d.color : "white", palette: palette
    }
    // Keep what the user is dragging; the reply may be from before the drag.
    if (dots && pendingFor(dotsId)) { next.brightness = dots.brightness; next.glowStrength = dots.glowStrength; next.density = dots.density; next.size = dots.size }
    // Right after a change, keep what the panel set: a reply that was already on its way is stale.
    if (dots && Date.now() < stateHoldUntil)
      next = Object.assign({}, dots, { themeActive: next.themeActive, palette: next.palette })
    var first = dots === null
    dots = next
    if (first) pushSaved()
  }

  function applyFade(text) {
    var f = parse(text)
    if (!f) { fade = null; return }
    var next = {
      level: Math.round(num(f.level, 100, 1, 100)), opaque: f.opaque === true,
      globalBorderless: f.globalBorderless === true,
      defaultLevel: Math.round(num(f.defaultLevel, 0, 0, 100))
    }
    if (fade && (pendingFor(fadeId) || Date.now() < stateHoldUntil)) { next.level = fade.level; next.opaque = fade.opaque; next.defaultLevel = fade.defaultLevel }
    // BORDERLESS is a toggle on the other side: keep the clicked state for a
    // moment so a reply that was already on its way cannot flip the button back.
    if (fade && Date.now() < borderHoldUntil) next.globalBorderless = fade.globalBorderless
    fade = next
  }

  function num(v, fallback, lo, hi) {
    var n = Number(v)
    return isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fallback
  }

  function pendingFor(target) {
    if (sender.running && sender.target === target) return true
    for (var i = 0; i < outbox.length; i++) if (outbox[i].target === target) return true
    return false
  }

  function send(target, method, arg) {
    var next = outbox.filter(function(m) { return !(m.target === target && m.method === method) })
    next.push({ target: target, method: method, arg: arg === undefined ? "" : String(arg) })
    outbox = next
    pump()
  }
  function pump() {
    if (sender.running || outbox.length === 0) return
    var m = outbox[0]
    outbox = outbox.slice(1)
    sender.target = m.target
    sender.command = ["omarchy-shell", m.target, m.method].concat(m.arg !== "" ? [m.arg] : [])
    sender.running = true
  }

  // Dot settings are changed optimistically so sliders follow the finger.
  function setDots(key, value) {
    if (!dots) return
    var copy = Object.assign({}, dots); copy[key] = value; dots = copy
    var method = key === "brightness" ? "setBrightness" : "setGlowStrength"
    send(dotsId, method, Math.round(value * 100) / 100)
  }
  function setDensity(name) {
    if (!dots || ["fine", "normal", "wide"].indexOf(name) < 0) return
    var copy = Object.assign({}, dots); copy.density = name; dots = copy
    send(dotsId, "setDensity", name)
    persist()
  }
  // Options that are words or switches: applied at once and saved as-is.
  function setDotsOption(key, method, value) {
    if (!dots) return
    var copy = Object.assign({}, dots); copy[key] = value; dots = copy
    var arg = typeof value === "boolean" ? (value ? "on" : "off") : value
    send(dotsId, method, arg)
    persist()
  }
  // Window borders: "normal" is Hyprland's own, "dots" is the dot border
  // (which replaces the native one), "none" has no border at all. The native
  // border is switched through OmaFade; without it only the dots can change.
  readonly property string borderMode: dots && dots.border === true ? "dots"
    : (fade && fade.globalBorderless ? "none" : "normal")
  function setBorderMode(mode) {
    if (!dots || ["normal", "dots", "none"].indexOf(mode) < 0) return
    setDotsOption("border", "setBorder", mode === "dots")
    nativeHidden = mode === "none" || mode === "dots"
    applyNative()
  }
  // The native border is a toggle on the other side, so changes are applied one
  // at a time: if one is still settling, the latest wish waits for it.
  property bool nativeHidden: false
  function applyNative() {
    if (!fade) return
    var wait = borderHoldUntil - Date.now()
    if (wait > 0) { nativeWait.interval = wait + 50; nativeWait.restart(); return }
    if (fade.globalBorderless !== nativeHidden) toggleBorderless()
  }
  Timer { id: nativeWait; repeat: false; onTriggered: root.applyNative() }
  // The dot pointer's picture: the block of 3x3 dots and the crosshair arms, as
  // bin/dot-cursor.py draws them at 32 px (spacing 7.5% of the size).
  readonly property var cursorSprite: {
    var size = 32, c = (size - 1) / 2, sp = size * 0.075, out = []
    for (var gy = -1; gy <= 1; gy++) for (var gx = -1; gx <= 1; gx++)
      out.push({ x: c + gx * sp, y: c + gy * sp, r: Math.max(0.9, size * 0.04), o: 1 })
    var ar = Math.max(0.6, size * 0.028)
    for (var k = 2; k * sp / size <= 0.34; k++) {
      out.push({ x: c + k * sp, y: c, r: ar, o: 0.8 }, { x: c - k * sp, y: c, r: ar, o: 0.8 },
               { x: c, y: c + k * sp, r: ar, o: 0.8 }, { x: c, y: c - k * sp, r: ar, o: 0.8 })
    }
    return out
  }
  // The pointer's color: "" follows the dot color, otherwise a palette color.
  // Clicking the swatch steps forward through "match" and then every color.
  function setCursorColor(name) {
    if (!dots) return
    var copy = Object.assign({}, dots); copy.cursorColor = name; dots = copy
    send(dotsId, "setCursorColor", name === "" ? "match" : name)
    persist()
  }
  function stepCursorColor(delta) {
    if (!dots) return
    var names = [""].concat(Object.keys(dots.palette))
    var at = Math.max(0, names.indexOf(dots.cursorColor))
    setCursorColor(names[(at + delta + names.length) % names.length])
  }
  property real borderHoldUntil: 0
  property real stateHoldUntil: 0
  function toggleBorderless() {
    if (!fade || Date.now() < borderHoldUntil) return   // one toggle at a time
    borderHoldUntil = Date.now() + 2500
    send(fadeId, "borderlessall")
    var copy = Object.assign({}, fade); copy.globalBorderless = !copy.globalBorderless; fade = copy
  }

  // The saved look lives in this widget's own bar entry (shell.json). The
  // wallpaper starts from its defaults, so the saved values are pushed to it
  // whenever the panel first hears from it.
  function savedNumber(key, fallback, lo, hi) { return num(setting(key, fallback), fallback, lo, hi) }
  function pushSaved() {
    if (!dots || pushedSaved) return
    pushedSaved = true
    // Brightness is a 0.2-1 master level; older saves (up to 5) clamp to 1.
    setDots("brightness", savedNumber("dotBrightness", 1, 0.2, 1))
    setDots("glowStrength", savedNumber("dotGlowStrength", 0.5, 0, 1))
    var density = String(setting("dotDensity", "normal"))
    if (density !== "normal") setDensity(density)
    var size = String(setting("dotSize", "medium"))
    if (size === "small" || size === "large") setDotsOption("size", "setDotSize", size)
    if (setting("dotWorkspaceColors", false) === true) setDotsOption("workspaceColors", "setWorkspaceColors", true)
    if (setting("dotCursor", false) === true) setDotsOption("cursor", "setCursor", true)
    if (setting("dotBorder", false) === true) setDotsOption("border", "setBorder", true)
    var savedPing = setting("dotPing", 7)
    savedPing = savedPing === true ? 7 : (savedPing === false ? 0 : Number(savedPing))
    if ([0, 5, 10].indexOf(savedPing) >= 0) setDotsOption("ping", "setPing", String(savedPing))
    setShape(setting("dotRound", true) !== false)
    var savedCursorColor = String(setting("dotCursorColor", ""))
    if (savedCursorColor !== "" && dots.palette[savedCursorColor]) setCursorColor(savedCursorColor)
  }
  // The shell replaces this widget's whole entry on every write, so always
  // write the complete set from the current state, never one key alone.
  // Saving rewrites shell.json, which makes the whole bar re-read its config,
  // so it waits until the clicking stops (or the panel closes).
  function persist() { saveSoon.restart() }
  Timer { id: saveSoon; interval: 3000; repeat: false; onTriggered: root.persistNow() }
  function persistNow() {
    saveSoon.stop()
    var api = bar && bar.shell
    if (!dots || !api || typeof api.updateEntryInline !== "function") return
    api.updateEntryInline("io.github.labrat-0.dot-matrice", {
      dotBrightness: Math.round(dots.brightness * 100) / 100,
      dotGlowStrength: Math.round(dots.glowStrength * 100) / 100,
      dotDensity: dots.density,
      dotSize: dots.size,
      dotWorkspaceColors: dots.workspaceColors === true,
      dotCursor: dots.cursor === true,
      dotBorder: dots.border === true,
      dotCursorColor: dots.cursorColor,
      dotPing: dots.ping,
      dotRound: roundDots
    })
  }

  function refresh() {
    if (!dotsPoll.running) dotsPoll.running = true
    if (!fadePoll.running) fadePoll.running = true
  }

  Process {
    id: dotsPoll
    command: ["omarchy-shell", root.dotsId, "settings"]
    stdout: StdioCollector { id: dotsOut; waitForEnd: true }
    onExited: function(code) { root.applyDots(code === 0 ? dotsOut.text : "") }
  }
  Process {
    id: fadePoll
    command: ["omarchy-shell", root.fadeId, "status"]
    stdout: StdioCollector { id: fadeOut; waitForEnd: true }
    onExited: function(code) { root.applyFade(code === 0 ? fadeOut.text : "") }
  }
  Process {
    id: sender
    property string target: ""
    onExited: { sender.target = ""; root.pump() }
  }

  // Every command the panel runs has a deadline: SIGTERM after `budget`
  // seconds, SIGKILL two seconds later, then it stops waiting and moves on,
  // so a stuck call can never block later changes. The outbox itself holds at
  // most one entry per target and command.
  component ProcWatch: Timer {
    id: watch
    required property var proc
    property int budget: 3
    property int ticks: 0
    signal abandoned()
    interval: 1000
    repeat: true
    running: proc.running
    onRunningChanged: ticks = 0
    onTriggered: {
      ticks += 1
      if (ticks === budget) proc.signal(15)
      else if (ticks === budget + 2) proc.signal(9)
      else if (ticks >= budget + 4) { proc.running = false; watch.abandoned() }
    }
  }
  ProcWatch { proc: dotsPoll }
  ProcWatch { proc: fadePoll }
  ProcWatch { proc: sender; onAbandoned: { sender.target = ""; root.pump() } }
  // Once at start (to push the saved look), then every second while open.
  Timer { interval: 1000; repeat: true; running: true; triggeredOnStart: true
          onTriggered: if (root.popupOpen || !root.pushedSaved) root.refresh() }

  readonly property color ink: bar ? bar.foreground : Commons.Color.foreground
  readonly property color barInk: bar ? bar.barForeground : "white"
  readonly property color dim: Qt.darker(ink, 1.45)
  readonly property string face: bar ? bar.fontFamily : ""
  readonly property bool dotsReady: dots !== null && dots.themeActive === true
  readonly property string dotHex: dots && dots.palette ? (dots.palette[dots.colorName] || "#f4f4f5") : "#f4f4f5"
  readonly property bool fadeReady: fade !== null   // OmaFade is installed and answering

  function titleCase(name) {
    return String(name || "").split("-").map(function(w) { return w.charAt(0).toUpperCase() + w.slice(1) }).join(" ")
  }

  readonly property string tooltipText: {
    var parts = []
    if (dotsReady) parts.push(titleCase(dots.colorName) + " dots")
    if (fadeReady) parts.push(ruleLevel >= 100 ? "windows solid" : ruleLevel + "% windows")
    return "OmaDots" + (parts.length ? " · " + parts.join(" · ") : "")
  }

  onPopupOpenChanged: if (!popupOpen && saveSoon.running) persistNow()
  function close() { popupOpen = false }
  function open() { popupOpen = true; refresh() }
  function toggle() { popupOpen ? close() : open() }

  implicitWidth: vertical ? barSize : button.implicitWidth
  implicitHeight: vertical ? button.implicitHeight : barSize

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    iconComponent: Component {
      Item {
        // The OmaDots mark: a round halftone, one big dot made of dots.
        Canvas {
          id: mark
          anchors.centerIn: parent
          // Painted at the screen's real resolution, then shown at logical size, so it stays sharp.
          readonly property real ratio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
          width: Math.round(Style.space(17) * ratio); height: width
          scale: 1 / ratio
          readonly property string sig: String(root.dotsReady ? root.dotHex : root.barInk) + root.roundDots
          onSigChanged: requestPaint()
          onPaint: {
            var ctx = getContext("2d"), n = 5, cell = width / n
            ctx.reset()
            ctx.fillStyle = root.dotsReady ? root.dotHex : root.barInk
            for (var i = 0; i < n * n; i++) {
              var r = cell * 0.5 * Number(root.logoLevels.charAt(i)) / 9
              if (r <= 0) continue
              var cx = (i % n + 0.5) * cell, cy = (Math.floor(i / n) + 0.5) * cell
              ctx.beginPath()
              if (root.roundDots) ctx.arc(cx, cy, r, 0, 2 * Math.PI)
              else ctx.rect(cx - r, cy - r, 2 * r, 2 * r)
              ctx.fill()
            }
          }
        }
      }
    }
    slotSize: Style.bar.statusSlot
    tooltipText: root.tooltipText
    onPressed: function(buttonCode) { root.toggle() }
  }


  readonly property color accent: dotsReady ? dotHex : ink
  // The mark's 5x5 dots, each 0 (none) to 9 (a full dot): biggest in the middle.
  readonly property string logoLevels: "0444046764479744676404440"

  // ------------------------------------------------------------------ board
  // A grid of tiles, one per setting, each a small picture of 13x13 dots. Click a tile
  // to step it to its next value; right-click steps back. The dots under the
  // picture show where it is. The wallpaper changes at once.
  property bool roundDots: true   // the dot shape, on the panel and the wallpaper
  function setShape(round) {
    if (roundDots === round) return
    roundDots = round
    send(dotsId, "setShape", round ? "round" : "block")
    persist()
  }

  function keyReady(k) { return k === "opac" ? fadeReady : dotsReady }
  function paletteNames() { return dots && dots.palette ? Object.keys(dots.palette) : [] }

  // The window opacity is one rule: every open window takes it, and so does every new one.
  // 100% is solid, which clears the rule.
  readonly property int ruleLevel: fade && fade.defaultLevel > 0 ? fade.defaultLevel : 100
  function setRule(v) {
    if (!fade) return
    var c = Object.assign({}, fade)
    if (v < 100) { send(fadeId, "all", v); c.defaultLevel = v; c.level = v; c.opaque = false }
    else { send(fadeId, "clear"); c.defaultLevel = 0; c.level = 100; c.opaque = false }
    fade = c
  }

  readonly property var levels: ({ bright: [0.2, 0.4, 0.6, 0.8, 1], glow: [0, 0.25, 0.5, 0.75, 1], opac: [100, 90, 80, 70, 60, 50] })
  function levelIndex(k) {
    if (!keyReady(k)) return 0
    var v = k === "bright" ? dots.brightness : (k === "glow" ? dots.glowStrength : ruleLevel)
    var L = levels[k], best = 0
    for (var i = 1; i < L.length; i++) if (Math.abs(L[i] - v) < Math.abs(L[best] - v)) best = i
    return best
  }

  function cycle(k, d) {
    if (!keyReady(k)) return
    stateHoldUntil = Date.now() + 1500
    var n = paletteNames()
    switch (k) {
    case "color":
      var name = n[(n.indexOf(dots.colorName) + d + n.length) % n.length]
      send(dotsId, "setColor", name)
      var c = Object.assign({}, dots); c.colorName = name; dots = c
      break
    case "ptr": stepCursorColor(d); break
    case "space":
      var o = ["fine", "normal", "wide"]
      setDensity(o[(o.indexOf(dots.density) + d + 3) % 3]); break
    case "shape": setShape(!roundDots); break
    case "size":
      var z = ["small", "medium", "large"]
      setDotsOption("size", "setDotSize", z[(z.indexOf(dots.size) + d + 3) % 3]); break
    case "work": setDotsOption("workspaceColors", "setWorkspaceColors", !dots.workspaceColors); break
    case "cursor": setDotsOption("cursor", "setCursor", !dots.cursor); break
    case "ping":
      var every = [0, 5, 7, 10]
      var nextPing = every[(every.indexOf(dots.ping) + d + 4) % 4]
      var pc = Object.assign({}, dots); pc.ping = nextPing; dots = pc
      send(dotsId, "setPing", String(nextPing))
      persist()
      break
    case "border":
      var m = ["normal", "dots", "none"]
      setBorderMode(m[(m.indexOf(borderMode) + d + 3) % 3]); break
    default:
      var L = levels[k], j = (levelIndex(k) + d + L.length) % L.length
      if (k === "bright") setDots("brightness", L[j])
      else if (k === "glow") setDots("glowStrength", L[j])
      else setRule(L[j])
      persist()
    }
  }

  // The tiles. `mark` is how the dots under
  // the picture show the value: "pick" lights the one chosen, "fill" lights
  // up to the level, "lamp" is one dot for on or off.
  readonly property var tiles: [
    { k: "color",  name: "Color",         mark: "",     art: "..###...#####.#####################.#####...###.." },
    { k: "space",  name: "Spacing",       mark: "pick" },
    { k: "bright", name: "Brightness",    mark: "fill" },
    { k: "shape",  name: "Dot shape",     mark: "pick" },
    { k: "size",   name: "Dot size",      mark: "pick" },
    { k: "work",   name: "Workspace colors", mark: "lamp" },
    { k: "cursor", name: "Dot pointer",   mark: "lamp" },
    { k: "ptr",    name: "Pointer color", mark: "",     art: "...#............###..#.###.#..###............#..." },
    { k: "glow",   name: "Glow",          mark: "fill" },
    { k: "ping",   name: "Ping",          mark: "pick" },
    { k: "border", name: "Window border", mark: "pick" },
    { k: "opac",   name: "Window opacity", mark: "fill" }
  ]
  function tileOn(k) {   // switches draw their picture in gray when off
    if (!keyReady(k)) return false
    if (k === "work") return dots.workspaceColors
    if (k === "cursor") return dots.cursor
    if (k === "ping") return dots.ping > 0
    if (k === "glow") return dots.glowStrength > 0.01
    return true
  }
  function tileColor(k) {
    if (k === "ptr" && dotsReady && dots.cursorColor !== "") return dots.palette[dots.cursorColor]
    return accent
  }
  // The dots under a picture: how many, and which are lit.
  function markCount(t) {
    if (t.mark === "lamp") return 1
    if (t.mark === "pick") return t.k === "shape" ? 2 : (t.k === "ping" ? 4 : 3)
    if (t.mark === "fill") return t.k === "bright" ? 5 : (t.k === "glow" ? 4 : 5)
    return 0
  }
  function markLit(t, i) {
    if (!keyReady(t.k)) return false
    if (t.mark === "lamp") return tileOn(t.k)
    if (t.mark === "pick") {
      var at = t.k === "space" ? ["fine", "normal", "wide"].indexOf(dots.density)
        : t.k === "shape" ? (roundDots ? 0 : 1)
        : t.k === "size" ? ["small", "medium", "large"].indexOf(dots.size)
        : t.k === "ping" ? [0, 5, 7, 10].indexOf(dots.ping)
        : ["normal", "dots", "none"].indexOf(borderMode)
      return i === at
    }
    var j = levelIndex(t.k)
    return t.k === "bright" ? i <= j : i < j
  }
  function valueText(k) {
    if (!keyReady(k)) return k === "opac" ? "needs OmaFade" : "theme off"
    switch (k) {
    case "color": return titleCase(dots.colorName)
    case "ptr": return dots.cursorColor === "" ? "Match" : titleCase(dots.cursorColor)
    case "space": return titleCase(dots.density)
    case "shape": return roundDots ? "Round" : "Square"
    case "size": return titleCase(dots.size)
    case "border": return { normal: "Line", dots: "Dots", none: "None" }[borderMode]
    case "bright": return Math.round(dots.brightness * 100) + "%"
    case "glow": return dots.glowStrength < 0.01 ? "Off" : Math.round(dots.glowStrength * 100) + "%"
    case "opac": return ruleLevel + "%"
    case "ping": return dots.ping > 0 ? "Every " + dots.ping + " s" : "Off"
    }
    return tileOn(k) ? "On" : "Off"
  }
  property string hoverKey: ""
  readonly property var arts: ({ circle: ".....###........#######.....#########...###########..###########.#######################################.###########..###########...#########.....#######........###.....", fine: "#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#", normal: "#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#", wide: "#...#...#...#.......................................#...#...#...#.......................................#...#...#...#.......................................#...#...#...#", sun: "#.....#.....#.#....#....#................................###.........#####....##..#####..##....#####.........###................................#....#....#.#.....#.....#", round: ".....###........#######.....#########...###########..###########.#######################################.###########..###########...#########.....#######........###.....", square: "..............###########..###########..###########..###########..###########..###########..###########..###########..###########..###########..###########..............", stack: "....#########....#.......#..#########.#..#.......#.##########.#.##.......#.#.##.......#.#.##.......#.####.......#.#..#.......###..#.......#....#.......#....#########....", arrow: "#............##...........###..........####.........#####........######.......#######......########.....#########....#####........##.###.......#...###...........##......", dotptr: "......#.........................#.....................................###.....#.#..###..#.#.....###.....................................#.........................#......", trail: ".............................................................###......#####################.....########.........###.....................................................", ping1: ".........................................................###.........#####........#####........#####.........###.........................................................", ping2: "....#####......##.....##...##..###..##..#.##...##.#.#..#.....#..##.#..###..#.##.#..###..#.##.#..###..#.##..#.....#..#.#.##...##.#..##..###..##...##.....##......#####....", line: "##############...........##...........##...........##...........##...........##...........##...........##...........##...........##...........##...........##############", dots: "#.#.#.#.#.#.#.............#...........#.............#...........#.............#...........#.............#...........#.............#...........#.............#.#.#.#.#.#.#", sizeSmall: "............................#...#...#...........................................#...#...#...........................................#...#...#............................", sizeMedium: "...............#...#...#...###.###.###...#...#...#.................#...#...#...###.###.###...#...#...#.................#...#...#...###.###.###...#...#...#...............", sizeLarge: "..............###.###.###..###.###.###..###.###.###...............###.###.###..###.###.###..###.###.###...............###.###.###..###.###.###..###.###.###..............", none: ".........................................................................................................................................................................", win: "#########################################################################################################################################################################" })
  // The picture follows the value, so a tile shows what it is set to.
  function tileArt(k) {
    if (!keyReady(k)) return arts.none
    switch (k) {
    case "color": return arts.circle
    case "space": return arts[dots.density] || arts.normal
    case "bright": return arts.sun
    case "shape": return roundDots ? arts.round : arts.square
    case "size": return arts["size" + titleCase(dots.size)] || arts.sizeMedium
    case "work": return arts.stack
    case "cursor": return dots.cursor ? arts.dotptr : arts.arrow
    case "ptr": return arts.dotptr
    case "glow": return arts.trail
    case "ping": return dots.ping > 0 ? arts.ping2 : arts.ping1
    case "border": return borderMode === "normal" ? arts.line : (borderMode === "dots" ? arts.dots : arts.win)
    case "opac": return arts.win
    }
    return arts.none
  }
  // How bright each lit dot is: brightness, glow and opacity show their level.
  function dotLevel(k, i) {
    if (!keyReady(k)) return 1
    if (k === "bright") return dots.brightness
    if (k === "glow") { var col = i % 13; return dots.glowStrength * (0.3 + 0.7 * col / 12) }
    if (k === "opac") return ruleLevel >= 100 ? 1 : ((i * 7 + Math.floor(i / 13) * 3) % 10) < ruleLevel / 10 ? 0.9 : 0.12
    if (k === "border" && borderMode === "none") return 0.15
    return 1
  }
  // Per-workspace colors give each stacked screen its own color.
  function dotColorAt(k, i, base) {
    if (k === "work" && dotsReady && dots.workspaceColors) {
      var x = i % 13, y = Math.floor(i / 13)
      var layer = x <= 8 && y >= 4 ? 0 : (x >= 2 && x <= 10 && y >= 2 && y <= 9 ? 1 : 2)
      var n = paletteNames(), at = n.indexOf(dots.colorName)
      return dots.palette[n[(at + layer) % n.length]]
    }
    return base
  }

  // Scrolling over a tile steps it too: one step per wheel notch or a longer
  // trackpad swipe, never on the coasting after the fingers lift.
  property real wheelCarry: 0
  property real lastStepAt: 0
  function wheelTile(k, delta, pixels, coasting) {
    if (coasting) return
    wheelCarry += delta
    if (Math.abs(wheelCarry) < (pixels ? 90 : 120)) return
    var now = Date.now(), d = wheelCarry > 0 ? 1 : -1
    wheelCarry = 0
    if (now - lastStepAt < (pixels ? 170 : 70)) return
    lastStepAt = now
    cycle(k, d)
  }

  readonly property real tileSize: Style.space(60)
  readonly property real dotSize: Style.space(4)
  readonly property real dotGap: Style.space(1.2)
  readonly property real fineDot: Style.space(2.4)   // a dot in the pictures

  // A fixed pseudo-random number in 0..1 per dot, so a scan has a ragged front.
  function jitter(i) { var x = Math.sin(i * 12.9898 + 4.1) * 43758.5453; return x - Math.floor(x) }

  // HUD corner brackets made of dots, brighter on hover.
  component Corners: Item {
    id: corners
    property color ink: "white"
    property real lit: 0.25
    readonly property real step: root.fineDot + root.dotGap
    readonly property var marks: {
      var out = [], off = [[0, 0], [1, 0], [2, 0], [3, 0], [0, 1], [0, 2], [0, 3]]
      var sides = [[0, 0, 1, 1], [1, 0, -1, 1], [0, 1, 1, -1], [1, 1, -1, -1]]
      for (var c = 0; c < 4; c++) for (var o = 0; o < off.length; o++) {
        var sd = sides[c]
        out.push({ x: sd[0] * (width - root.fineDot) + sd[2] * off[o][0] * step,
                   y: sd[1] * (height - root.fineDot) + sd[3] * off[o][1] * step, corner: o === 0 })
      }
      return out
    }
    Repeater {
      model: corners.marks
      Rectangle {
        required property var modelData
        x: modelData.x; y: modelData.y
        width: root.fineDot; height: width
        radius: root.roundDots ? width / 2 : 0
        color: corners.ink
        opacity: corners.lit * (modelData.corner ? 1 : 0.7)
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(tileGrid.width + popup.padding * 2 + 2)
    contentHeight: popup.fittedContentHeight(board.implicitHeight)

    // A slow dot-wave field behind the tiles, in the dot color. It only runs
    // while the panel is open.
    Aurora {
      anchors.fill: parent
      anchors.margins: -popup.padding
      running: root.popupOpen
      intensity: 0.75
      waves: 0.7
      sway: 0.2
      NumberAnimation on time { from: 0; to: 3600; duration: 3600000; loops: Animation.Infinite; running: root.popupOpen }
    }

    Column {
      id: board
      spacing: Style.space(10)

      Grid {
        id: tileGrid
        columns: 4
        spacing: Style.space(6)
        Repeater {
          model: root.tiles
          Item {
            id: tile
            required property var modelData
            readonly property string k: modelData.k
            readonly property bool ready: root.keyReady(k)
            readonly property bool on: root.tileOn(k)
            readonly property color ink: root.tileColor(k)
            readonly property string art: root.tileArt(k) || ""
            readonly property bool hot: area.containsMouse && ready
            width: root.tileSize
            height: root.tileSize
            opacity: ready ? 1 : 0.3

            // A change rebuilds the picture dot by dot: a scan front sweeps across,
            // old dots behind it give way to new ones. Opening the panel boots
            // every picture up the same way.
            readonly property string sig: art + "|" + root.valueText(k) + "|" + ink + "|" + on
            property string shownArt: ""
            property string oldArt: ""
            property real scan: 1
            function rebuild(from) { oldArt = from; shownArt = art; scanAnim.restart() }
            onSigChanged: if (root.popupOpen) rebuild(shownArt)
            Component.onCompleted: { shownArt = art; oldArt = art }
            Connections {
              target: root
              function onPopupOpenChanged() { if (root.popupOpen) tile.rebuild(root.arts.none) }
            }
            NumberAnimation { id: scanAnim; target: tile; property: "scan"; from: 0; to: 1.1; duration: 260 }

            Corners {
              anchors.fill: parent
              ink: root.accent
              lit: tile.hot ? 1 : 0.22
              Behavior on lit { NumberAnimation { duration: 140 } }
            }

            // The picture, its lit dots glowing like an LED panel.
            Item {
              anchors.horizontalCenter: parent.horizontalCenter
              y: Style.space(8)
              width: dots.width; height: dots.height
              layer.enabled: true
              layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: tile.ink
                shadowBlur: 0.55
                blurMax: 12
                shadowOpacity: tile.on ? (tile.hot ? 1 : 0.75) : 0
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 0
              }
              Grid {
                id: dots
                columns: 13
                spacing: root.dotGap
                Repeater {
                  model: 169
                  Rectangle {
                    required property int index
                    readonly property real order: ((index % 13) + Math.floor(index / 13)) / 24 * 0.85 + root.jitter(index) * 0.15
                    readonly property bool lit: (order <= tile.scan ? tile.shownArt : tile.oldArt).charAt(index) === "#"
                    readonly property bool front: tile.scan < 1.1 && Math.abs(order - tile.scan) < 0.06
                    width: root.fineDot; height: root.fineDot
                    radius: root.roundDots ? width / 2 : 0
                    color: front ? Qt.lighter(tile.ink, 1.5)
                      : (lit && tile.on ? root.dotColorAt(tile.k, index, tile.ink) : root.ink)
                    opacity: front ? 0.9
                      : (lit ? (tile.on ? Math.max(0.12, root.dotLevel(tile.k, index)) : 0.5) : 0.06)
                  }
                }
              }
            }
            Row {
              spacing: Style.space(4)
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              anchors.bottomMargin: Style.space(6)
              Repeater {
                model: root.markCount(tile.modelData)
                Rectangle {
                  required property int index
                  readonly property bool lit: root.markLit(tile.modelData, index)
                  width: root.dotSize; height: root.dotSize
                  radius: root.roundDots ? width / 2 : 0
                  color: lit ? root.accent : root.ink
                  opacity: lit ? 1 : 0.18
                }
              }
            }
            MouseArea {
              id: area
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              cursorShape: tile.ready ? Qt.PointingHandCursor : Qt.ArrowCursor
              onContainsMouseChanged: root.hoverKey = containsMouse ? tile.k : (root.hoverKey === tile.k ? "" : root.hoverKey)
              onPressed: function(m) { root.cycle(tile.k, m.button === Qt.RightButton ? -1 : 1) }
              onWheel: function(w) {
                var px = w.pixelDelta.y !== 0
                root.wheelTile(tile.k, px ? w.pixelDelta.y : w.angleDelta.y, px, w.phase === Qt.ScrollMomentum)
                w.accepted = true
              }
            }
          }
        }
      }

      // The readout: a status dot, then the hovered tile's name and value.
      Item {
        width: tileGrid.width
        height: Style.space(16)
        readonly property string name: {
          for (var i = 0; i < root.tiles.length; i++)
            if (root.tiles[i].k === root.hoverKey) return root.tiles[i].name.toUpperCase()
          return ""
        }
        Row {
          anchors.centerIn: parent
          spacing: Style.space(8)
          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: root.dotSize; height: width
            radius: root.roundDots ? width / 2 : 0
            color: root.accent
            opacity: root.hoverKey === "" ? 0.35 : 1
            layer.enabled: true
            layer.effect: MultiEffect { shadowEnabled: true; shadowColor: root.accent; shadowBlur: 0.6; shadowHorizontalOffset: 0; shadowVerticalOffset: 0 }
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            font.family: root.face
            font.pixelSize: Style.space(11)
            font.letterSpacing: Style.space(1.5)
            color: root.ink
            opacity: 0.6
            text: parent.parent.name
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            font.family: root.face
            font.pixelSize: Style.space(11)
            font.letterSpacing: Style.space(1.5)
            color: root.accent
            text: root.hoverKey === "" ? "" : root.valueText(root.hoverKey).toUpperCase()
          }
        }
      }
    }
  }
}
