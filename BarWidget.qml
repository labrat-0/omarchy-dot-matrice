import QtQuick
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
      workspaceColors: d.workspaceColors === true, cursor: d.cursor === true, border: d.border === true,
      ping: d.ping !== false,
      cursorColor: typeof d.cursorColor === "string" && /^[a-z-]{1,24}$/.test(d.cursorColor) && palette[d.cursorColor] ? d.cursorColor : "",
      themeActive: d.themeActive === true,
      colorName: palette[d.color] ? d.color : "white", palette: palette
    }
    // Keep what the user is dragging; the reply may be from before the drag.
    if (dots && pendingFor(dotsId)) { next.brightness = dots.brightness; next.glowStrength = dots.glowStrength; next.density = dots.density }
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
    if (setting("dotWorkspaceColors", false) === true) setDotsOption("workspaceColors", "setWorkspaceColors", true)
    if (setting("dotCursor", false) === true) setDotsOption("cursor", "setCursor", true)
    if (setting("dotBorder", false) === true) setDotsOption("border", "setBorder", true)
    if (setting("dotPing", true) === false) setDotsOption("ping", "setPing", false)
    setShape(setting("dotRound", true) !== false)
    var savedCursorColor = String(setting("dotCursorColor", ""))
    if (savedCursorColor !== "" && dots.palette[savedCursorColor]) setCursorColor(savedCursorColor)
  }
  // The shell replaces this widget's whole entry on every write, so always
  // write the complete set from the current state, never one key alone.
  function persist() {
    var api = bar && bar.shell
    if (!dots || !api || typeof api.updateEntryInline !== "function") return
    api.updateEntryInline("io.github.labrat-0.dot-matrice", {
      dotBrightness: Math.round(dots.brightness * 100) / 100,
      dotGlowStrength: Math.round(dots.glowStrength * 100) / 100,
      dotDensity: dots.density,
      dotWorkspaceColors: dots.workspaceColors === true,
      dotCursor: dots.cursor === true,
      dotBorder: dots.border === true,
      dotCursorColor: dots.cursorColor,
      dotPing: dots.ping !== false,
      dotRound: roundDots
    })
  }
  function save(key, value) { persist() }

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
        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: "󰏘"
          color: root.dotsReady ? root.dotHex : root.barInk
          font.family: root.face
          font.pixelSize: Style.space(15)
        }
      }
    }
    slotSize: Style.bar.statusSlot
    tooltipText: root.tooltipText
    onPressed: function(buttonCode) { root.toggle() }
  }


  readonly property color accent: dotsReady ? dotHex : ink

  // ------------------------------------------------------------------ board
  // The panel is a fine grid of dots. A small Canvas paints one pixel per grid
  // cell, only when something changes, and a tiny shader draws every cell as a
  // dot, round or square. At the top is a window onto the real wallpaper: the
  // desktop's own shader at its real size, so it shows exactly what you get.
  // Every choice is on show: click an option to pick it, click or drag a meter
  // to set it. Scrolling over a row steps it too (up for the next one or more).
  property bool roundDots: true   // the dot shape, on the panel and the wallpaper
  function setShape(round) {
    if (roundDots === round) return
    roundDots = round
    send(dotsId, "setShape", round ? "round" : "block")
    persist()
  }

  readonly property real wantedWidth: Style.space(375)
  readonly property int cols: 214
  readonly property int gridRows: 276
  readonly property int ctrlX: 64      // where every row's control starts, in cells
  readonly property real dpr: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1

  function keyReady(k) { return k === "opac" ? fadeReady : dotsReady }
  function paletteNames() { return dots && dots.palette ? Object.keys(dots.palette) : [] }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
  function round2(v) { return Math.round(v * 100) / 100 }
  Timer { id: saveSoon; interval: 500; repeat: false; onTriggered: root.persist() }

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

  // The rows, top to bottom. `y` is the row's text line, in cells.
  readonly property var sections: [{ title: "DOTS", y: 72 }, { title: "POINTER", y: 155 }, { title: "WINDOWS", y: 224 }]
  readonly property var rowDefs: [
    { k: "color",  label: "COLOR",     y: 83,  kind: "swatch" },
    { k: "space",  label: "SPACING",   y: 97,  kind: "seg", opts: ["FINE", "NORMAL", "WIDE"] },
    { k: "bright", label: "BRIGHT",    y: 111, kind: "dial" },
    { k: "shape",  label: "SHAPE",     y: 125, kind: "seg", opts: ["ROUND", "SQUARE"] },
    { k: "work",   label: "WS COLORS", y: 139, kind: "seg", opts: ["OFF", "ON"] },
    { k: "cursor", label: "CURSOR",    y: 166, kind: "seg", opts: ["NORMAL", "DOTS"] },
    { k: "ptr",    label: "COLOR",     y: 180, kind: "swatch" },
    { k: "glow",   label: "GLOW",      y: 194, kind: "dial" },
    { k: "ping",   label: "PING",      y: 208, kind: "seg", opts: ["ONCE", "REPEAT"] },
    { k: "border", label: "BORDER",    y: 235, kind: "seg", opts: ["LINE", "DOTS", "NONE"] },
    { k: "opac",   label: "OPACITY",   y: 249, kind: "dial" }
  ]
  readonly property int segW: 46       // a choice box, and the step between boxes
  readonly property int segStep: 50
  readonly property int dialW: 109     // a meter: 37 bars, 3 cells apart

  // Which choice is current, as an index into the row's options.
  function currentIndex(k) {
    if (!dots) return -1
    var n = paletteNames()
    switch (k) {
    case "color": return n.indexOf(dots.colorName)
    case "ptr": return dots.cursorColor === "" ? 0 : n.indexOf(dots.cursorColor) + 1
    case "space": return ["fine", "normal", "wide"].indexOf(dots.density)
    case "shape": return roundDots ? 0 : 1
    case "work": return dots.workspaceColors ? 1 : 0
    case "cursor": return dots.cursor ? 1 : 0
    case "ping": return dots.ping !== false ? 1 : 0
    case "border": return ["normal", "dots", "none"].indexOf(borderMode)
    }
    return -1
  }
  function optionCount(k) {
    var n = paletteNames().length
    return { color: n, ptr: n + 1, space: 3, shape: 2, work: 2, cursor: 2, ping: 2, border: 3 }[k] || 0
  }
  function pick(k, i) {
    if (!keyReady(k) || i < 0 || i >= optionCount(k) || i === currentIndex(k)) return
    stateHoldUntil = Date.now() + 1500
    var n = paletteNames()
    switch (k) {
    case "color":
      send(dotsId, "setColor", n[i])
      var c = Object.assign({}, dots); c.colorName = n[i]; dots = c
      break
    case "ptr": setCursorColor(i === 0 ? "" : n[i - 1]); break
    case "space": setDensity(["fine", "normal", "wide"][i]); break
    case "shape": setShape(i === 0); break
    case "work": setDotsOption("workspaceColors", "setWorkspaceColors", i === 1); break
    case "cursor": setDotsOption("cursor", "setCursor", i === 1); break
    case "ping": setDotsOption("ping", "setPing", i === 1); break
    case "border": setBorderMode(["normal", "dots", "none"][i]); break
    }
  }
  function dialValue(k) {   // 0..1
    if (!keyReady(k)) return 0
    if (k === "bright") return (dots.brightness - 0.2) / 0.8
    if (k === "glow") return dots.glowStrength
    return (ruleLevel - 15) / 85
  }
  function setDial(k, frac) {
    if (!keyReady(k)) return
    stateHoldUntil = Date.now() + 1500
    if (k === "bright") { setDots("brightness", clamp(Math.round((0.2 + 0.8 * frac) * 20) / 20, 0.2, 1)); saveSoon.restart() }
    else if (k === "glow") { setDots("glowStrength", clamp(Math.round(frac * 20) / 20, 0, 1)); saveSoon.restart() }
    else setRule(clamp(Math.round((15 + 85 * frac) / 5) * 5, 15, 100))
  }
  function stepKey(k, d) {
    if (!keyReady(k)) return
    if (k === "bright" || k === "glow" || k === "opac") {
      stateHoldUntil = Date.now() + 1500
      if (k === "bright") { setDots("brightness", clamp(round2(dots.brightness + d * 0.05), 0.2, 1)); saveSoon.restart() }
      else if (k === "glow") { setDots("glowStrength", clamp(round2(dots.glowStrength + d * 0.05), 0, 1)); saveSoon.restart() }
      else setRule(clamp(ruleLevel + d * 5, 15, 100))
      return
    }
    var count = optionCount(k), at = currentIndex(k)
    pick(k, k === "color" || k === "ptr" ? (at + d + count) % count : clamp(at + d, 0, count - 1))
  }
  function dialText(k) {
    if (!keyReady(k)) return ""
    if (k === "glow" && dots.glowStrength < 0.01) return "OFF"
    return Math.round(k === "bright" ? dots.brightness * 100 : (k === "glow" ? dots.glowStrength * 100 : ruleLevel)) + "%"
  }

  // What is under the pointer, in grid cells: { k, i } where i is a choice,
  // -1 for the row's label and -2 for a meter.
  function targetAt(cx, cy) {
    for (var r = 0; r < rowDefs.length; r++) {
      var row = rowDefs[r]
      if (cy < row.y - 3 || cy >= row.y + 11) continue
      if (cx < ctrlX - 2) return { k: row.k, i: -1 }
      var x = cx - ctrlX
      if (row.kind === "dial") return x <= dialW + 2 ? { k: row.k, i: -2 } : { k: row.k, i: -1 }
      if (row.kind === "seg") {
        var si = Math.floor((x + 2) / segStep)
        return { k: row.k, i: si < row.opts.length ? si : -1 }
      }
      var count = optionCount(row.k)
      if (row.k === "color") return { k: row.k, i: x < 142 ? clamp(Math.floor((x - 1) / 10), 0, count - 1) : -1 }
      if (x < 38) return { k: row.k, i: 0 }
      return { k: row.k, i: x < 141 ? 1 + clamp(Math.floor((x - 42) / 7), 0, count - 2) : -1 }
    }
    return null
  }

  readonly property var hints: ({
    space: ["A 5 PX GRID", "A 7 PX GRID", "A 10 PX GRID"],
    shape: ["SOFT ROUND DOTS", "SQUARE DOTS"],
    work: ["ONE COLOR EVERYWHERE", "A COLOR PER WORKSPACE"],
    cursor: ["THE NORMAL POINTER", "A POINTER MADE OF DOTS"],
    ping: ["PING ONCE WHEN IT STOPS", "PING AGAIN EVERY 7 SECONDS"],
    border: ["THE HYPRLAND BORDER", "LIT DOTS AROUND THE WINDOW", "NO BORDER"]
  })
  function hintText() {
    if (!dotsReady) return "TURN ON THE DOT MATRICE THEME"
    var k = hoverRow
    if (k === "") return "CLICK, DRAG OR SCROLL A ROW"
    if (k === "opac") return fadeReady ? "EVERY WINDOW, NEW ONES TOO" : "NEEDS THE OMAFADE PLUGIN"
    if (k === "bright") return "BRIGHTNESS " + dialText(k)
    if (k === "glow") return "TRAIL GLOW " + dialText(k)
    var i = hoverIdx >= 0 ? hoverIdx : currentIndex(k), n = paletteNames()
    if (k === "color") return String(n[i] || "").replace("-", " ").toUpperCase()
    if (k === "ptr") return i === 0 ? "SAME COLOR AS THE DOTS" : String(n[i - 1] || "").replace("-", " ").toUpperCase()
    return hints[k] ? hints[k][i] || "" : ""
  }

  // Scrolling: one step per wheel notch. A trackpad needs a longer swipe per
  // step, its coasting after you lift off is ignored, and a scroll stays on the
  // row it began on until a short pause.
  property string hoverRow: ""
  property int hoverIdx: -1
  property string lockRow: ""
  property real lockAt: 0
  property real wheelCarry: 0
  property real lastStepAt: 0
  function wheelGesture(delta, pixels, coasting) {
    if (coasting) return
    var now = Date.now()
    if (lockRow === "" || now - lockAt > 250) { lockRow = hoverRow; wheelCarry = 0 }
    lockAt = now
    if (lockRow === "") return
    wheelCarry += delta
    if (Math.abs(wheelCarry) < (pixels ? 90 : 120)) return
    if (now - lastStepAt < (pixels ? 170 : 70)) { wheelCarry = 0; return }
    var d = wheelCarry > 0 ? 1 : -1
    wheelCarry = 0
    lastStepAt = now
    stepKey(lockRow, d)
  }

  // 5x7 dot-matrix letters, one row per number (5 bits).
  readonly property var dotFont: ({
    "A":[14,17,17,31,17,17,17],"B":[30,17,17,30,17,17,30],"C":[14,17,16,16,16,17,14],"D":[30,17,17,17,17,17,30],
    "E":[31,16,16,30,16,16,31],"F":[31,16,16,30,16,16,16],"G":[14,17,16,23,17,17,15],"H":[17,17,17,31,17,17,17],
    "I":[14,4,4,4,4,4,14],"J":[7,2,2,2,2,18,12],"K":[17,18,20,24,20,18,17],"L":[16,16,16,16,16,16,31],
    "M":[17,27,21,21,17,17,17],"N":[17,17,25,21,19,17,17],"O":[14,17,17,17,17,17,14],"P":[30,17,17,30,16,16,16],
    "Q":[14,17,17,17,21,18,13],"R":[30,17,17,30,20,18,17],"S":[15,16,16,14,1,1,30],"T":[31,4,4,4,4,4,4],
    "U":[17,17,17,17,17,17,14],"V":[17,17,17,17,17,10,4],"W":[17,17,17,21,21,21,10],"X":[17,17,10,4,10,17,17],
    "Y":[17,17,17,10,4,4,4],"Z":[31,1,2,4,8,16,31],
    "0":[14,17,19,21,25,17,14],"1":[4,12,4,4,4,4,14],"2":[14,17,1,2,4,8,31],"3":[31,2,4,2,1,17,14],
    "4":[2,6,10,18,31,2,2],"5":[31,16,30,1,1,17,14],"6":[6,8,16,30,17,17,14],"7":[31,1,2,4,8,8,8],
    "8":[14,17,17,14,17,17,14],"9":[14,17,17,15,1,2,12],
    "%":[24,25,2,4,8,19,3],".":[0,0,0,0,0,12,12],"-":[0,0,0,31,0,0,0],",":[0,0,0,0,12,4,8]
  })

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(root.wantedWidth)
    contentHeight: popup.fittedContentHeight(board.height)

    Item {
      id: board
      width: parent.width
      readonly property real cell: width / root.cols   // one grid cell, in logical pixels
      height: cell * root.gridRows

      // Each cell is painted as a 2x2 block, so the shader always reads the
      // middle of a solid block whatever the screen scale.
      Canvas {
        id: cells
        width: root.cols * 2
        height: root.gridRows * 2
        readonly property string sig: JSON.stringify([root.dots, root.ruleLevel, root.borderMode, root.roundDots,
                                                      root.accent.toString(), root.hoverRow, root.hoverIdx, root.fade !== null])
        onSigChanged: requestPaint()

        onPaint: {
          var ctx = getContext("2d")
          ctx.reset()
          ctx.scale(2, 2)
          var d = root.dots, acc = root.accent.toString(), ink = "#d8d8de"
          var names = root.paletteNames(), X = root.ctrlX
          var groups = {}
          var ALPHA = [0, 0.32, 0.74, 1]
          function put(x, y, l, c) {
            var key = (c || ink) + "|" + l
            var g = groups[key] || (groups[key] = [])
            g.push(x, y)
          }
          function text(str, x, y, l, c) {
            for (var n = 0; n < str.length; n++) {
              var g = root.dotFont[str.charAt(n)]
              if (g) for (var r = 0; r < 7; r++) for (var k = 0; k < 5; k++) if (g[r] & (16 >> k)) put(x + k, y + r, l, c)
              x += 6
            }
          }
          function tw(s) { return s.length * 6 - 1 }
          function rect(x, y, w, h, l, c) {
            for (var i = 0; i < w; i++) { put(x + i, y, l, c); put(x + i, y + h - 1, l, c) }
            for (var j = 1; j < h - 1; j++) { put(x, y + j, l, c); put(x + w - 1, y + j, l, c) }
          }
          function block(x, y, w, h, l, c) { for (var j = 0; j < h; j++) for (var i = 0; i < w; i++) put(x + i, y + j, l, c) }
          function rule(x0, x1, y) { for (var x = x0; x < x1; x += 2) put(x, y, 1) }

          text("OMADOTS", 4, 3, 3, acc)
          rect(4, 14, 206, 53, 1)
          for (var si = 0; si < root.sections.length; si++) {
            var sec = root.sections[si]
            text(sec.title, 4, sec.y, 2)
            rule(4 + tw(sec.title) + 4, 210, sec.y + 3)
          }
          for (var ri = 0; ri < root.rowDefs.length; ri++) {
            var row = root.rowDefs[ri], y = row.y, k = row.k
            var ready = root.keyReady(k), hot = root.hoverRow === k
            text(row.label, 4, y, !ready ? 1 : (hot ? 3 : 2), hot && ready ? acc : null)
            if (!ready) { text(k === "opac" ? "NEEDS OMAFADE" : "N/A", X, y, 1); continue }
            var at = root.currentIndex(k), hi = hot ? root.hoverIdx : -1
            if (row.kind === "seg") {
              for (var o = 0; o < row.opts.length; o++) {
                var sx = X + o * root.segStep, label = row.opts[o], sel = o === at, over = o === hi
                rect(sx, y - 2, root.segW, 11, sel ? 3 : (over ? 2 : 1), sel ? acc : null)
                text(label, sx + Math.floor((root.segW - tw(label)) / 2), y, sel ? 3 : (over ? 3 : 2), sel ? acc : null)
              }
            } else if (row.kind === "swatch") {
              var isPtr = k === "ptr", start = isPtr ? X + 43 : X + 3, pitch = isPtr ? 7 : 10, size = isPtr ? 5 : 6
              if (isPtr) {
                var mSel = at === 0, mOver = hi === 0
                rect(X, y - 2, 36, 11, mSel ? 3 : (mOver ? 2 : 1), mSel ? acc : null)
                text("MATCH", X + 3, y, mSel ? 3 : (mOver ? 3 : 2), mSel ? acc : null)
              }
              for (var p = 0; p < names.length; p++) {
                var idx = isPtr ? p + 1 : p, px = start + p * pitch, col = d.palette[names[p]]
                var top = y + Math.floor((7 - size) / 2)
                block(px, top, size, size, idx === at ? 3 : 2, col)
                if (idx === at) rect(px - 2, top - 2, size + 4, size + 4, 3)
                else if (idx === hi) rect(px - 2, top - 2, size + 4, size + 4, 1)
              }
            } else {
              var lit = Math.round(root.dialValue(k) * 36)
              for (var b = 0; b < 37; b++) {
                var h = 2 + Math.round(b * 5 / 36)
                for (var j = 0; j < h; j++) put(X + b * 3, y + 6 - j, b <= lit ? 3 : 1, b <= lit ? acc : null)
              }
              var vt = root.dialText(k)
              text(vt, 210 - tw(vt), y, 3, acc)
            }
          }
          rule(4, 210, 263)
          text(root.hintText(), 4, 267, 2)

          for (var key in groups) {
            var parts = key.split("|"), qc = Qt.color(parts[0]), g = groups[key]
            ctx.fillStyle = Qt.rgba(qc.r, qc.g, qc.b, ALPHA[Number(parts[1])])
            for (var q = 0; q < g.length; q += 2) ctx.fillRect(g[q], g[q + 1], 1, 1)
          }
        }
      }
      ShaderEffectSource {
        id: cellsTexture
        sourceItem: cells
        hideSource: true
        smooth: false
      }
      ShaderEffect {
        anchors.fill: parent
        property var source: cellsTexture
        property size grid: Qt.size(root.cols, root.gridRows)
        property size size: Qt.size(width, height)
        property real dpr: root.dpr
        property real squareDots: root.roundDots ? 0 : 1
        property vector4d unlit: Qt.vector4d(0.075, 0.075, 0.08, 0.14)
        property vector4d base: Qt.vector4d(0.043, 0.043, 0.051, 1)
        fragmentShader: Qt.resolvedUrl("shaders/panelgrid.frag.qsb")
      }

      // A window onto the wallpaper, drawn by the desktop's own shader at its
      // real size, with a window on it. Move the pointer over it to try the
      // trail; at rest it pings the way the desktop does.
      Item {
        id: preview
        x: 5 * board.cell
        y: 15 * board.cell
        width: 204 * board.cell
        height: 51 * board.cell
        clip: true

        property real now: Date.now()
        property real lastMove: Date.now()
        property bool inside: false
        property point pointer: restPoint
        readonly property point restPoint: Qt.point(width * 0.74, height * 0.55)
        property var trail: []
        function note(x, y) {
          var t = Date.now()
          pointer = Qt.point(x, y); lastMove = t; now = t
          var last = trail.length ? trail[0] : null
          if (last && Math.abs(last.x - x) + Math.abs(last.y - y) < 8) {
            var head = trail.slice(); head[0] = { x: x, y: y, t: t }; trail = head
          } else trail = [{ x: x, y: y, t: t }].concat(trail).slice(0, 12)
        }
        function leave() { inside = false; pointer = restPoint; trail = []; lastMove = Date.now() }
        Connections {
          target: root
          function onPopupOpenChanged() { if (root.popupOpen) preview.leave() }
        }

        readonly property bool cursorOn: root.dotsReady && root.dots.cursor
        readonly property real restFor: now - lastMove
        readonly property real pingAge: root.dotsReady && root.dots.ping !== false ? (restFor - 700) % 7000 : restFor - 700
        readonly property bool pulsing: cursorOn && restFor > 700 && pingAge < 4000
        readonly property real pulseNow: !pulsing ? 0
          : 0.7 * Math.min(1, pingAge / 300) * Math.min(1, (4000 - pingAge) / 500)
              * (0.5 - 0.5 * Math.cos(2 * Math.PI * pingAge / 1800))
        readonly property bool live: root.popupOpen && root.dotsReady
          && (restFor < 1600 || pulsing || (trail.length > 0 && now - trail[0].t < 420))
        Timer { interval: 33; repeat: true; running: preview.live; onTriggered: preview.now = Date.now() }
        Timer { interval: 250; repeat: true; running: root.popupOpen && root.dotsReady && !preview.live; onTriggered: preview.now = Date.now() }

        readonly property rect win: Qt.rect(Math.round(width * 0.05), Math.round(height * 0.2),
                                            Math.round(width * 0.42), Math.round(height * 0.6))
        ShaderEffect {
          id: field
          anchors.fill: parent
          visible: root.dotsReady
          property real intensity: 7.0
          property real level: root.dotsReady ? root.dots.brightness : 1
          property real dotScale: 1.4
          property real glowStrength: root.dotsReady ? root.dots.glowStrength : 0.5
          property real squareDots: root.roundDots ? 0 : 1
          property real ringK: root.borderMode === "dots" ? 1 : 0
          Behavior on ringK { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
          property vector4d winRect: Qt.vector4d(preview.win.x, preview.win.y, preview.win.width, preview.win.height)
          function tp(i) { var p = preview.trail[i]; return p ? Qt.point(p.x, p.y) : Qt.point(-9999, -9999) }
          function ta(i) { var p = preview.trail[i]; return p ? Math.max(0, Math.min(1, (preview.now - p.t) / 420)) : 1 }
          property vector4d trail01: Qt.vector4d(tp(0).x, tp(0).y, tp(1).x, tp(1).y)
          property vector4d trail23: Qt.vector4d(tp(2).x, tp(2).y, tp(3).x, tp(3).y)
          property vector4d trail45: Qt.vector4d(tp(4).x, tp(4).y, tp(5).x, tp(5).y)
          property vector4d trail67: Qt.vector4d(tp(6).x, tp(6).y, tp(7).x, tp(7).y)
          property vector4d trail89: Qt.vector4d(tp(8).x, tp(8).y, tp(9).x, tp(9).y)
          property vector4d trailAB: Qt.vector4d(tp(10).x, tp(10).y, tp(11).x, tp(11).y)
          property vector4d age0123: Qt.vector4d(ta(0), ta(1), ta(2), ta(3))
          property vector4d age4567: Qt.vector4d(ta(4), ta(5), ta(6), ta(7))
          property vector4d age89AB: Qt.vector4d(ta(8), ta(9), ta(10), ta(11))
          property real spacing: root.dotsReady ? ({ fine: 5, normal: 7, wide: 10 })[root.dots.density] : 7
          property real dpr: root.dpr
          property size size: Qt.size(width, height)
          property point mouse: preview.pointer
          property real mouseK: preview.restFor < 700 ? 1 : 0
          Behavior on mouseK { NumberAnimation { duration: field.mouseK > 0.5 ? 450 : 160; easing.type: Easing.OutCubic } }
          property real pulse: preview.pulseNow
          property real pulseT: preview.pingAge / 1000
          property real heat: preview.restFor > 700 ? 1 : 0
          Behavior on heat { NumberAnimation { duration: field.heat < 0.5 ? 900 : 300; easing.type: Easing.OutCubic } }
          property color tint: root.accent
          fragmentShader: Qt.resolvedUrl("shaders/dotfield.frag.qsb")
        }

        // The window: its body takes the opacity rule; LINE draws Hyprland's border.
        Item {
          x: preview.win.x; y: preview.win.y; width: preview.win.width; height: preview.win.height
          visible: root.dotsReady
          Rectangle {
            anchors.fill: parent
            color: "#141417"
            opacity: root.ruleLevel / 100
            Column {
              x: Style.space(8); y: Style.space(8); spacing: Style.space(5)
              Repeater {
                model: [0.7, 0.45, 0.6, 0.3]
                Rectangle { required property real modelData; width: preview.win.width * modelData; height: Style.space(2); radius: 1; color: root.ink; opacity: 0.35 }
              }
            }
          }
          Rectangle {
            anchors.fill: parent
            visible: root.borderMode === "normal"
            color: "transparent"
            border.width: Math.max(1, Style.space(2))
            border.color: root.ink
            opacity: 0.8
          }
        }

        // The resting dot pointer (when hovering, the real one is right here).
        Item {
          visible: preview.cursorOn && !preview.inside
          readonly property real s: Style.space(22) / 32
          x: preview.restPoint.x - 16 * s; y: preview.restPoint.y - 16 * s
          Repeater {
            model: root.cursorSprite
            Rectangle {
              required property var modelData
              readonly property real s: parent.s
              x: (modelData.x - modelData.r) * s; y: (modelData.y - modelData.r) * s
              width: 2 * modelData.r * s; height: width; radius: width / 2
              opacity: modelData.o
              color: root.dotsReady && root.dots.cursorColor !== "" ? root.dots.palette[root.dots.cursorColor] : root.accent
            }
          }
        }
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        property string dragKey: ""
        function cellOf(m) { return [m.x / board.cell, m.y / board.cell] }
        function track(m) {
          var c = cellOf(m), t = root.targetAt(c[0], c[1])
          root.hoverRow = t ? t.k : ""
          root.hoverIdx = t ? t.i : -1
          var px = m.x - preview.x, py = m.y - preview.y
          if (px >= 0 && py >= 0 && px <= preview.width && py <= preview.height) { preview.inside = true; preview.note(px, py) }
          else if (preview.inside) preview.leave()
          cursorShape = t && t.i !== -1 ? Qt.PointingHandCursor : Qt.ArrowCursor
        }
        onPositionChanged: function(m) {
          track(m)
          if (dragKey !== "") root.setDial(dragKey, root.clamp((m.x / board.cell - root.ctrlX) / root.dialW, 0, 1))
        }
        onPressed: function(m) {
          var c = cellOf(m), t = root.targetAt(c[0], c[1])
          if (!t) return
          if (t.i === -2) { dragKey = t.k; root.setDial(t.k, root.clamp((c[0] - root.ctrlX) / root.dialW, 0, 1)) }
          else if (t.i >= 0) root.pick(t.k, t.i)
        }
        onReleased: dragKey = ""
        onWheel: function(wheel) {
          var px = wheel.pixelDelta.y !== 0
          root.wheelGesture(px ? wheel.pixelDelta.y : wheel.angleDelta.y, px, wheel.phase === Qt.ScrollMomentum)
          wheel.accepted = true
        }
      }
    }
  }
}
