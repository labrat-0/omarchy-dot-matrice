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

  // Live preview of a hovered color on the wallpaper; "" clears it. Refreshed
  // while the pointer stays, because the wallpaper drops a stale preview.
  property string previewing: ""
  function previewColor(name) {
    if (name === previewing) return
    previewing = name
    send(dotsId, "setPreview", name === "" ? "off" : name)
  }
  Timer {
    interval: 2500; repeat: true; running: root.previewing !== ""
    onTriggered: root.send(root.dotsId, "setPreview", root.previewing)
  }
  onPopupOpenChanged: if (!popupOpen) previewColor("")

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
  // The panel is one fine grid of dots: the letters, meters, frames and the little
  // picture at the top are all dots on the same grid, drawn by one Canvas. Each
  // control is a row with its own label, meter and value. Hover lights a row; scroll
  // over it (a wheel notch or a two-finger swipe, up for more or next, down for less
  // or previous) changes it, and a scroll stays on the row it began on until a pause.
  property bool roundDots: true   // the dot shape: round (the wallpaper's soft dots) or square
  function setShape(round) {
    roundDots = round
    send(dotsId, "setShape", round ? "round" : "block")
    persist()
  }

  readonly property real wantedWidth: Style.space(375)   // the panel's width; the grid scales to whatever the popup really gives
  readonly property int cols: 216
  readonly property int gridRows: 194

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

  function stepKey(k, d) {
    if (!keyReady(k)) return
    stateHoldUntil = Date.now() + 1500
    var n = paletteNames()
    switch (k) {
    case "color":
      var at = n.indexOf(dots.colorName)
      var name = n[(at + d + n.length) % n.length]
      send(dotsId, "setColor", name)
      var c = Object.assign({}, dots); c.colorName = name; dots = c
      break
    case "work": setDotsOption("workspaceColors", "setWorkspaceColors", d > 0); break
    case "space":
      var order = ["fine", "normal", "wide"]
      setDensity(order[clamp(order.indexOf(dots.density) + d, 0, 2)]); break
    case "bright": setDots("brightness", clamp(round2(dots.brightness + d * 0.05), 0.2, 1)); saveSoon.restart(); break
    case "glow": setDots("glowStrength", clamp(round2(dots.glowStrength + d * 0.05), 0, 1)); saveSoon.restart(); break
    case "cursor": setDotsOption("cursor", "setCursor", d > 0); break
    case "ptr": stepCursorColor(d); break
    case "ping": setDotsOption("ping", "setPing", d > 0); break
    case "border":
      var modes = ["normal", "dots", "none"]
      setBorderMode(modes[clamp(modes.indexOf(borderMode) + d, 0, 2)]); break
    case "opac": setRule(clamp(ruleLevel + d * 5, 15, 100)); break
    }
  }
  // A click on a switch flips it.
  function flipKey(k) {
    if (!keyReady(k)) return
    if (k === "work") stepKey(k, dots.workspaceColors ? -1 : 1)
    else if (k === "cursor") stepKey(k, dots.cursor ? -1 : 1)
    else if (k === "ping") stepKey(k, dots.ping !== false ? -1 : 1)
  }
  // A click or drag on a meter sets it straight to that point (0 to 1 along it).
  function meterPick(k, frac) {
    if (!keyReady(k)) return
    stateHoldUntil = Date.now() + 1500
    var n = paletteNames()
    if (k === "color") {
      var name = n[clamp(Math.round(frac * (n.length - 1)), 0, n.length - 1)]
      if (name !== dots.colorName) {
        send(dotsId, "setColor", name)
        var c = Object.assign({}, dots); c.colorName = name; dots = c
      }
    } else if (k === "ptr") {
      var i = clamp(Math.round(frac * n.length), 0, n.length)
      var want = i === 0 ? "" : n[i - 1]
      if (want !== dots.cursorColor) setCursorColor(want)
    } else if (k === "bright") { setDots("brightness", clamp(Math.round((0.2 + 0.8 * frac) * 20) / 20, 0.2, 1)); saveSoon.restart() }
    else if (k === "glow") { setDots("glowStrength", clamp(Math.round(frac * 20) / 20, 0, 1)); saveSoon.restart() }
    else if (k === "opac") setRule(clamp(Math.round((15 + 85 * frac) / 5) * 5, 15, 100))
    else if (k === "space") { var o = ["fine", "normal", "wide"]; setDensity(o[clamp(Math.floor(frac * 3), 0, 2)]) }
    else if (k === "border") { var m = ["normal", "dots", "none"]; setBorderMode(m[clamp(Math.floor(frac * 3), 0, 2)]) }
  }

  // Scrolling: one step per wheel notch (or a long enough swipe), never faster than
  // about 11 steps a second, and a scroll stays on the row it began on until a pause.
  property string hoverRow: ""
  property string lockRow: ""
  property real lockAt: 0
  property real wheelCarry: 0
  property real lastStepAt: 0
  // `pixels` is true for a trackpad (small pixel deltas), false for a wheel notch (120 a notch).
  // A trackpad needs a long swipe per step, its coasting after you lift off is ignored, and
  // steps never come faster than about 6 a second, so a swipe cannot run a dial to its end.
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
    "%":[24,25,2,4,8,19,3],".":[0,0,0,0,0,12,12],"-":[0,0,0,31,0,0,0],"/":[1,1,2,4,8,16,16]
  })

  // Where each control lives on the grid (in cells), and how it is drawn.
  readonly property var rowDefs: [
    { k: "color",  label: "COLOR",   x: 4,   y: 76,  kind: "palette" },
    { k: "space",  label: "SPACING", x: 4,   y: 92,  kind: "detent" },
    { k: "bright", label: "BRIGHT",  x: 4,   y: 108,  kind: "dial" },
    { k: "work",   label: "WORK",    x: 4,   y: 124, kind: "switch" },
    { k: "cursor", label: "CURSOR",  x: 114, y: 76,  kind: "switch" },
    { k: "ptr",    label: "PTR",     x: 114, y: 92,  kind: "palette" },
    { k: "glow",   label: "GLOW",    x: 114, y: 108,  kind: "dial" },
    { k: "ping",   label: "PING",    x: 114, y: 124, kind: "switch" },
    { k: "border", label: "BORDER",  x: 4,   y: 156, kind: "detent" },
    { k: "opac",   label: "OPACITY", x: 114, y: 156, kind: "dial" }
  ]
  readonly property int rowW: 98
  readonly property int rowH: 14
  function rowAt(cx, cy) {
    for (var i = 0; i < rowDefs.length; i++) {
      var r = rowDefs[i]
      if (cx >= r.x - 2 && cx <= r.x + rowW && cy >= r.y - 3 && cy <= r.y + rowH - 3) return r
    }
    return null
  }
  // Where a row's meter starts, in cells from the row's left edge.
  function meterStart(r) { return r.kind === "palette" ? (r.k === "color" ? 38 : 26) : (r.kind === "detent" ? 52 : (r.kind === "dial" ? 46 : 52)) }

  function codeOf(name) { return String(name || "").slice(0, 3).toUpperCase() }
  function valueText(k) {
    if (!keyReady(k)) return "N/A"
    switch (k) {
    case "color": return codeOf(dots.colorName)
    case "ptr": return dots.cursorColor === "" ? "MAT" : codeOf(dots.cursorColor)
    case "space": return { fine: "FINE", normal: "NORM", wide: "WIDE" }[dots.density]
    case "border": return { normal: "NORM", dots: "DOTS", none: "NONE" }[borderMode]
    case "bright": return Math.round(dots.brightness * 100) + "%"
    case "glow": return dots.glowStrength < 0.01 ? "OFF" : Math.round(dots.glowStrength * 100) + "%"
    case "opac": return ruleLevel + "%"
    case "work": return dots.workspaceColors ? "ON" : "OFF"
    case "cursor": return dots.cursor ? "ON" : "OFF"
    case "ping": return dots.ping !== false ? "ON" : "OFF"
    }
    return ""
  }

  property real ptrX: 160     // the picture's pointer, in cells
  property real ptrY: 36
  property real phase: 0
  Timer {
    interval: 80; repeat: true
    running: root.popupOpen && ["ping", "glow", "cursor", "ptr"].indexOf(root.hoverRow) >= 0
    onTriggered: root.phase += 0.09
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    Aurora { anchors.fill: parent; z: -1; running: root.popupOpen }
    contentWidth: popup.fittedContentWidth(root.wantedWidth)
    contentHeight: popup.fittedContentHeight(board.height)

    // The unlit dots are painted once on their own layer; the lit ones are redrawn on top.
    Canvas {
      id: unlit
      width: board.width; height: board.height
      readonly property bool round: root.roundDots
      onRoundChanged: requestPaint()
      onWidthChanged: requestPaint()
      onPaint: {
        var ctx = getContext("2d"), P = board.cell
        ctx.reset()
        ctx.fillStyle = "#0b0b0d"; ctx.fillRect(0, 0, width, height)
        ctx.fillStyle = Qt.rgba(0.54, 0.54, 0.57, 0.14)
        ctx.beginPath()
        var rad = P * 0.45, half = P * 0.4
        for (var y = 0; y < root.gridRows; y++) for (var x = 0; x < root.cols; x++) {
          var cx = (x + 0.5) * P, cy = (y + 0.5) * P
          if (root.roundDots) { ctx.moveTo(cx + rad, cy); ctx.arc(cx, cy, rad, 0, 6.2832) }
          else ctx.rect(cx - half, cy - half, half * 2, half * 2)
        }
        ctx.fill()
      }
    }

    Canvas {
      id: board
      width: parent.width
      readonly property real cell: width / root.cols   // one grid cell, in logical pixels
      height: cell * root.gridRows

      readonly property string sig: JSON.stringify([root.dots, root.ruleLevel, root.borderMode, root.roundDots,
                                                    root.accent.toString(), root.hoverRow, Math.round(root.ptrX), Math.round(root.ptrY),
                                                    Math.round(root.phase * 10), root.fade !== null])
      onSigChanged: requestPaint()
      onWidthChanged: requestPaint()

      onPaint: {
        var ctx = getContext("2d")
        var COLS = root.cols, ROWS = root.gridRows, P = board.cell
        var lvl = new Uint8Array(COLS * ROWS), tone = new Array(COLS * ROWS), litCells = []
        var d = root.dots, acc = root.accent.toString()
        var names = root.paletteNames()
        function pal(i) { return d ? d.palette[names[i]] : acc }

        function put(x, y, l, c) {
          x = Math.floor(x); y = Math.floor(y)
          if (x < 0 || y < 0 || x >= COLS || y >= ROWS) return
          var i = y * COLS + x
          if (l >= lvl[i]) { if (lvl[i] === 0) litCells.push(i); lvl[i] = l; tone[i] = c || null }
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
          for (var j = 0; j < h; j++) { put(x, y + j, l, c); put(x + w - 1, y + j, l, c) }
        }
        function block(x, y, w, h, l, c) { for (var j = 0; j < h; j++) for (var i = 0; i < w; i++) put(x + i, y + j, l, c) }
        function brackets(x, y, w, h, l) {
          for (var i = 0; i < 3; i++) {
            put(x + i, y, l); put(x, y + i, l); put(x + w - 1 - i, y, l); put(x + w - 1, y + i, l)
            put(x + i, y + h - 1, l); put(x, y + h - 1 - i, l); put(x + w - 1 - i, y + h - 1, l); put(x + w - 1, y + h - 1 - i, l)
          }
        }

        function drawRow(r) {
          var hot = root.hoverRow === r.k, ready = root.keyReady(r.k)
          var x = r.x, y = r.y
          text(r.label, x + 2, y, !ready ? 1 : 3)
          var vt = root.valueText(r.k)
          var vtone = null
          if (ready && r.k === "color") vtone = acc
          if (ready && r.k === "ptr" && d.cursorColor !== "") vtone = d.palette[d.cursorColor]
          text(vt, x + 96 - tw(vt), y, ready ? 3 : 1, vtone)
          if (ready) {
            var x0 = x + root.meterStart(r)
            if (r.kind === "palette") {
              var n = r.k === "color" ? names.length : names.length + 1
              var head = r.k === "color" ? names.indexOf(d.colorName) : (d.cursorColor === "" ? 0 : names.indexOf(d.cursorColor) + 1)
              for (var i = 0; i < n; i++) {
                var c = r.k === "color" ? pal(i) : (i === 0 ? null : pal(i - 1))
                var cx = x0 + i * 2
                if (i === head) { block(cx - 1, y + 2, 3, 3, 3, c); put(cx, y + 1, 3, c); put(cx, y + 5, 3, c) }
                else put(cx, y + 3, 2, c)
              }
            } else if (r.kind === "dial") {
              var v = r.k === "bright" ? (d.brightness - 0.2) / 0.8 : (r.k === "glow" ? d.glowStrength : (root.ruleLevel - 15) / 85)
              var hd = Math.round(v * 10), H = [2,2,3,3,4,4,5,5,6,7,7]
              for (var a = 0; a < 11; a++) for (var b = 0; b < H[a]; b++) put(x0 + a * 2, y + 6 - b, a <= hd ? 3 : 1)
            } else if (r.kind === "detent") {
              var at = r.k === "space" ? ["fine", "normal", "wide"].indexOf(d.density) : ["normal", "dots", "none"].indexOf(root.borderMode)
              for (var e = 0; e < 3; e++) block(x0 + e * 6, y + 2, 3, 3, e === at ? 3 : 1)
            } else {
              var on = r.k === "work" ? d.workspaceColors : (r.k === "cursor" ? d.cursor : d.ping !== false)
              block(x0, y + 2, 3, 3, on ? 3 : 1)
            }
          }
          if (hot) brackets(x - 3, y - 4, root.rowW + 4, 14, 3)
        }

        // The picture at the top: the wallpaper in miniature.
        function drawScope() {
          var sx = 4, sy = 14, sw = 208, sh = 45
          if (d) {
            var sp = [3, 4, 6][["fine", "normal", "wide"].indexOf(d.density)] || 4
            var other = pal((names.indexOf(d.colorName) + 4) % names.length)
            var base = d.brightness > 0.75 ? 3 : (d.brightness > 0.4 ? 2 : 1)
            var wx = sx + 10, wy = sy + 8, ww = 84, wh = sh - 16
            var o = root.ruleLevel / 100
            var pc = d.cursorColor !== "" ? d.palette[d.cursorColor] : acc
            for (var j = 2; j < sh - 2; j += sp) for (var i = 2; i < sw - 2; i += sp) {
              var gx = sx + i, gy = sy + j, l = base, c = (d.workspaceColors && i > sw / 2) ? other : acc
              if (gx > wx && gx < wx + ww && gy > wy && gy < wy + wh) l = o > 0.85 ? 0 : (o > 0.55 ? 1 : base)
              if (d.cursor) {
                var dd = Math.sqrt((gx - root.ptrX) * (gx - root.ptrX) + (gy - root.ptrY) * (gy - root.ptrY))
                if (dd < 12) {
                  var ph = d.ping !== false ? Math.sin(6.2832 * (root.phase * 0.7 + ((gx * 12.9 + gy * 78.2) % 1))) : 0.4
                  if (ph > 0.35) l = 3
                }
              }
              if (l) put(gx, gy, l, c)
            }
            if (root.borderMode === "normal") rect(wx, wy, ww, wh, 2, acc)
            if (root.borderMode === "dots") {
              for (var bi = 0; bi <= ww; bi += sp) { put(wx + bi, wy, 3, acc); put(wx + bi, wy + wh, 3, acc) }
              for (var bj = 0; bj <= wh; bj += sp) { put(wx, wy + bj, 3, acc); put(wx + ww, wy + bj, 3, acc) }
            }
            if (d.glowStrength > 0.02) for (var t = 1; t <= 9; t++) {
              var gv = d.glowStrength * (1 - t / 10)
              put(root.ptrX - t * 2 - 3, root.ptrY, gv > 0.5 ? 3 : (gv > 0.25 ? 2 : 1), acc)
            }
            if (d.cursor) {
              block(root.ptrX - 2, root.ptrY - 2, 5, 5, 3, pc)
              for (var k = 4; k <= 9; k += 2) { put(root.ptrX + k, root.ptrY, 3, pc); put(root.ptrX - k, root.ptrY, 3, pc); put(root.ptrX, root.ptrY + k, 3, pc); put(root.ptrX, root.ptrY - k, 3, pc) }
            }
          }
          rect(sx, sy, sw, sh, 1)
        }

        // ---- lay everything out
        text("OMADOTS", 4, 4, 3, acc)
        var styles = [[false, 186], [true, 200]]
        for (var si = 0; si < 2; si++) {
          var round = styles[si][0], sxp = styles[si][1], son = root.roundDots === round
          rect(sxp - 2, 2, 11, 11, son ? 3 : 1, son ? acc : null)
          if (round) {
            var ring = [[2,0],[3,0],[4,0],[1,1],[5,1],[0,2],[6,2],[0,3],[6,3],[0,4],[6,4],[1,5],[5,5],[2,6],[3,6],[4,6]]
            for (var q = 0; q < ring.length; q++) put(sxp + ring[q][0], 3 + ring[q][1], son ? 3 : 2, son ? acc : null)
            block(sxp + 2, 5, 3, 3, son ? 3 : 2, son ? acc : null)
          } else block(sxp + 1, 4, 5, 5, son ? 3 : 2, son ? acc : null)
        }
        drawScope()
        text("DOTS", 4, 62, 3); for (var h1 = 30; h1 < 100; h1 += 2) put(h1, 65, 1)
        text("POINTER", 114, 62, 3); for (var h2 = 146; h2 < 212; h2 += 2) put(h2, 65, 1)
        text("WINDOWS", 4, 142, 3); for (var h3 = 48; h3 < 212; h3 += 2) put(h3, 145, 1)
        for (var ri = 0; ri < root.rowDefs.length; ri++) drawRow(root.rowDefs[ri])
        block(6, 183, 2, 2, 3); text("PWR", 12, 181, 2)
        block(40, 183, 2, 2, 3, "#4ae27a"); text("RDY", 46, 181, 2)
        var plate = "DM-1.2 SER 0017"; text(plate, 212 - tw(plate), 181, 2)
        for (var f = 4; f < 212; f += 2) put(f, 175, 1)

        // ---- paint: one path per brightness and color
        ctx.reset()
        var ALPHA = [0.14, 0.34, 0.75, 1], groups = {}
        for (var li = 0; li < litCells.length; li++) {
          var idx = litCells[li]
          var gl = lvl[idx], gc = tone[idx] || acc, key = gl + gc
          if (!groups[key]) groups[key] = { l: gl, c: gc, cells: [] }
          groups[key].cells.push(idx)
        }
        var rad = P * 0.52, half = P * 0.46
        for (var gk in groups) {
          var grp = groups[gk], col = Qt.color(grp.c)
          ctx.fillStyle = Qt.rgba(col.r, col.g, col.b, ALPHA[grp.l])
          ctx.beginPath()
          for (var m = 0; m < grp.cells.length; m++) {
            var cell = grp.cells[m], cx = (cell % COLS + 0.5) * P, cy = (Math.floor(cell / COLS) + 0.5) * P
            if (root.roundDots) { ctx.moveTo(cx + rad, cy); ctx.arc(cx, cy, rad * (grp.l === 3 ? 1 : 0.9), 0, 6.2832) }
            else ctx.rect(cx - half, cy - half, half * 2, half * 2)
          }
          ctx.fill()
        }
      }

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: root.hoverRow === "" ? Qt.ArrowCursor
          : (root.rowAt(mouseX / board.cell, mouseY / board.cell) && root.rowAt(mouseX / board.cell, mouseY / board.cell).kind === "switch" ? Qt.PointingHandCursor : Qt.SizeVerCursor)
        onPositionChanged: function(m) {
          var cx = m.x / board.cell, cy = m.y / board.cell
          var r = root.rowAt(cx, cy)
          root.hoverRow = r ? r.k : ""
          if (cx >= 4 && cx <= 212 && cy >= 14 && cy <= 59) {
            root.ptrX = root.clamp(cx, 16, 200); root.ptrY = root.clamp(cy, 22, 51)
          }
          // Hovering a color dot previews that color on the wallpaper.
          if (r && r.k === "color" && root.dotsReady) {
            var n = root.paletteNames()
            root.previewColor(n[root.clamp(Math.round((cx - r.x - root.meterStart(r)) / 2), 0, n.length - 1)])
          } else root.previewColor("")
        }
        onExited: { root.hoverRow = ""; root.previewColor("") }
        onWheel: function(wheel) {
          var px = wheel.pixelDelta.y !== 0
          root.wheelGesture(px ? wheel.pixelDelta.y : wheel.angleDelta.y, px, wheel.phase === Qt.ScrollMomentum)
          wheel.accepted = true
        }
        onClicked: function(m) {
          var cx = m.x / board.cell, cy = m.y / board.cell
          if (cy < 14) {   // the dot-shape switch at the top right
            if (cx >= 184 && cx <= 195) root.setShape(false)
            else if (cx >= 198 && cx <= 209) root.setShape(true)
            return
          }
          var r = root.rowAt(cx, cy)
          if (!r) return
          if (r.kind === "switch") root.flipKey(r.k)
          else root.meterPick(r.k, root.clamp((cx - r.x - root.meterStart(r)) / (r.kind === "palette" ? (r.k === "color" ? 26 : 28) : (r.kind === "dial" ? 21 : 17)), 0, 1))
        }
      }
    }
  }
}
