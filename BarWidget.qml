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
  property var fade: null      // { level, opaque, hasWindow, targetIsVideo, globalBorderless, classText }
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
      hasWindow: /^0x[0-9a-f]+$/i.test(String(f.address || "")), targetIsVideo: f.video === true,
      globalBorderless: f.globalBorderless === true,
      defaultLevel: Math.round(num(f.defaultLevel, 0, 0, 100)),
      classText: String(f.className || "").replace(/[\x00-\x1f]/g, "").slice(0, 48)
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
  function setLevel(v) {
    if (!fade) return
    var copy = Object.assign({}, fade); copy.level = Math.round(v); copy.opaque = false; fade = copy
    send(fadeId, "set", Math.round(v))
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
  readonly property bool fadeReady: fade !== null && fade.hasWindow === true
  readonly property bool video: fadeReady && fade.targetIsVideo === true

  function titleCase(name) {
    return String(name || "").split("-").map(function(w) { return w.charAt(0).toUpperCase() + w.slice(1) }).join(" ")
  }

  readonly property string tooltipText: {
    var parts = []
    if (dotsReady) parts.push(titleCase(dots.colorName) + " dots")
    if (fadeReady) parts.push(video ? "video, solid" : (fade.opaque ? "opaque" : fade.level + "% window"))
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
  // The panel is one instrument board: a screen that reads out the selected
  // control, a ruler, and twelve keys in three channels. Hover a key to select
  // it and scroll (wheel, or two fingers up and down) to change it; up is more
  // or next, down is less or previous. Click switches the keys that have a lamp.
  property string selected: "color"
  property bool roundDots: true   // the dot shape: round (the wallpaper's soft dots) or block
  function setShape(round) {
    roundDots = round
    send(dotsId, "setShape", round ? "round" : "block")
    persist()
  }
  onSelectedChanged: wheelCarry = 0
  readonly property var keyDefs: [
    { k: "color",  n: "COLOR",    g: "CH-A  DOTS" }, { k: "work",   n: "WORK" },
    { k: "space",  n: "SPACE" },                      { k: "bright", n: "BRIGHT" },
    { k: "glow",   n: "GLOW",     g: "CH-B  POINTER" }, { k: "cursor", n: "CURSOR" },
    { k: "ptr",    n: "PTR CLR" },                    { k: "ping",   n: "PING" },
    { k: "border", n: "BORDER",   g: "CH-C  WINDOWS" }, { k: "opac",  n: "OPACITY" },
    { k: "newwin", n: "NEW WIN" },                    { k: "solid",  n: "ALL SOLID" }
  ]
  readonly property var toggles: ({ work: 1, cursor: 1, ping: 1, newwin: 1 })
  readonly property var names: ({
    color: "DOT COLOR", work: "WORKSPACE COLORS", space: "DOT SPACING", bright: "BRIGHTNESS",
    glow: "GLOW", cursor: "DOT CURSOR", ptr: "POINTER COLOR", ping: "PING",
    border: "WINDOW BORDER", opac: "WINDOW OPACITY", newwin: "NEW WINDOWS", solid: "ALL WINDOWS SOLID"
  })
  // 7x7 pixel pictures, one string of seven rows per key.
  readonly property var icons: ({
    color:  "0000000010101000000000101010000000001010100000000",
    work:   "0011100001010011111111000001111111110000011111111",
    space:  "1010101000000010101010000000101010100000001010101",
    bright: "0001000100000100111000111110001110010000010001000",
    glow:   "1001001010101000111001111111001110001010101001001",
    cursor: "0001000000100000111001111111001110000010000001000",
    ptr:    "1000000110000011100001111000111000010010000000100",
    ping:   "0011100010001010010011010101100100101000100011100",
    border: "1111111100000110000011000001100000110000011111111",
    opac:   "1010101010101010101010101010101010101010101010101",
    newwin: "1111111100000111111111000001100000110000011111111",
    solid:  "1111111111111111111111111111111111111111111111111"
  })


  function bits(k) { return String(icons[k]).replace(/ /g, "") }
  function isToggle(k) { return toggles[k] === 1 }
  function keyReady(k) {
    if (k === "opac" || k === "newwin" || k === "solid") return fadeReady
    return dotsReady
  }
  function paletteNames() { return dots && dots.palette ? Object.keys(dots.palette) : [] }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
  function round2(v) { return Math.round(v * 100) / 100 }

  function lit(k) {
    if (!keyReady(k)) return false
    if (k === "work") return dots.workspaceColors === true
    if (k === "cursor") return dots.cursor === true
    if (k === "ping") return dots.ping !== false
    if (k === "newwin") return fade.defaultLevel > 0
    return false
  }
  // 0..1: where the selected control sits, for the bars and the ruler.
  function level(k) {
    if (!keyReady(k)) return 0
    var n = paletteNames()
    switch (k) {
    case "color": return (n.indexOf(dots.colorName) + 1) / Math.max(1, n.length)
    case "space": return (["fine", "normal", "wide"].indexOf(dots.density) + 1) / 3
    case "border": return (["normal", "dots", "none"].indexOf(borderMode) + 1) / 3
    case "bright": return dots.brightness
    case "glow": return dots.glowStrength
    case "ptr": return (n.indexOf(dots.cursorColor) + 1) / Math.max(1, n.length + 1)
    case "opac": return fade.opaque ? 1 : fade.level / 100
    default: return lit(k) ? 1 : 0
    }
  }
  function bigText(k) {
    if (!dotsReady && k !== "opac" && k !== "newwin" && k !== "solid") return "N/A"
    if (!fadeReady && (k === "opac" || k === "newwin" || k === "solid")) return "N/A"
    switch (k) {
    case "color": return dots.colorName.replace(/-/g, " ").toUpperCase()
    case "work": return dots.workspaceColors ? "BY SPACE" : "ONE COLOR"
    case "space": return dots.density.toUpperCase()
    case "bright": return Math.round(dots.brightness * 100) + "%"
    case "glow": return dots.glowStrength < 0.01 ? "OFF" : Math.round(dots.glowStrength * 100) + "%"
    case "cursor": return dots.cursor ? "ON" : "OFF"
    case "ptr": return dots.cursorColor === "" ? "MATCH" : dots.cursorColor.replace(/-/g, " ").toUpperCase()
    case "ping": return dots.ping !== false ? "EVERY 7S" : "ONCE"
    case "border": return borderMode.toUpperCase()
    case "opac": return video ? "VIDEO" : (fade.opaque ? "SOLID" : fade.level + "%")
    case "newwin": return fade.defaultLevel > 0 ? "AT " + fade.defaultLevel + "%" : "SOLID"
    case "solid": return "CLEAR"
    }
    return ""
  }
  function rangeText(k) {
    if (!keyReady(k)) return ""
    switch (k) {
    case "color": return paletteNames().length + " COLORS"
    case "ptr": return "MATCH + " + paletteNames().length
    case "space": return "3 STEPS"
    case "border": return "3 MODES"
    case "bright": return "20 - 100%"
    case "glow": return "OFF - 100%"
    case "opac": return "15 - 100%"
    case "cursor": case "ping": case "work": case "newwin": return "ON / OFF"
    }
    return ""
  }
  function hintText(k) {
    if (!keyReady(k)) return k === "opac" || k === "newwin" || k === "solid" ? "NEEDS OMAFADE" : "DOT MATRICE THEME OFF"
    if (k === "solid") return "CLICK: ALL SOLID"
    return isToggle(k) ? "CLICK: SWITCH" : ""
  }

  Timer { id: saveSoon; interval: 500; repeat: false; onTriggered: root.persist() }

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
    case "opac":
      if (!video) setLevel(clamp(fade.level + d * 5, 15, 100)); break
    case "newwin": allWindows(d > 0); break
    }
  }
  // NEW WIN on: every open window and every new one takes the current level; off: solid.
  function allWindows(on) {
    if (!fade) return
    var c = Object.assign({}, fade)
    if (on && !video && fade.level < 100) { send(fadeId, "all", fade.level); c.defaultLevel = fade.level }
    else { send(fadeId, "clear"); c.defaultLevel = 0; c.level = 100 }
    fade = c
  }
  function pressKey(k) {
    if (!keyReady(k)) return
    stateHoldUntil = Date.now() + 1500
    if (k === "solid") allWindows(false)
    else if (isToggle(k)) stepKey(k, lit(k) ? -1 : 1)
  }

  // A click or drag on the meter sets a dial straight to that height, and picks a color dot.
  function meterPick(frac) {
    var k = selected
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
    else if (k === "opac" && !video) setLevel(clamp(Math.round((15 + 85 * frac) / 5) * 5, 15, 100))
  }

  property real wheelCarry: 0
  function wheelStep(deltaY) {
    wheelCarry += deltaY
    while (Math.abs(wheelCarry) >= 60) {   // a wheel notch is 120; a swipe adds up
      var d = wheelCarry > 0 ? 1 : -1
      stepKey(selected, d)
      wheelCarry -= d * 60
    }
  }

  readonly property color bodyColor: "#17171a"
  readonly property color keyColor: "#222226"
  readonly property color keyHover: "#2a2a30"
  readonly property color edgeLight: "#34343b"
  readonly property color edgeDark: "#0c0c0e"

  // 5x7 dot-matrix letters for the screen's big readout, one row per number (5 bits).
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
  // Words wrapped onto at most two lines of six letters.
  function wrapText(text) {
    var words = String(text).split(" "), lines = [""]
    for (var i = 0; i < words.length; i++) {
      var cur = lines[lines.length - 1]
      if (cur === "") lines[lines.length - 1] = words[i]
      else if ((cur + " " + words[i]).length <= 6) lines[lines.length - 1] = cur + " " + words[i]
      else if (lines.length < 2) lines.push(words[i])
    }
    return lines
  }

  readonly property real keyW: Style.space(38)
  readonly property real keyGap: Style.space(6)
  readonly property real screenW: Style.space(120)

  // A faint grid of dots: the wallpaper's look, under the board and its screen.
  component DotGrid: Canvas {
    property real pitch: Style.space(4)
    property real size: 0.7
    property real alpha: 0.1
    property color tone: root.accent
    onPitchChanged: requestPaint()
    onAlphaChanged: requestPaint()
    onToneChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      ctx.fillStyle = Qt.rgba(tone.r, tone.g, tone.b, alpha)
      for (var y = pitch / 2; y < height; y += pitch)
        for (var x = pitch / 2; x < width; x += pitch) {
          if (root.roundDots) { ctx.beginPath(); ctx.arc(x, y, size, 0, 6.2832); ctx.fill() }
          else ctx.fillRect(x - size, y - size, size * 2, size * 2)
        }
    }
    Connections { target: root; function onRoundDotsChanged() { requestPaint() } }
  }

  // Text drawn as a 5x7 dot matrix, in the dot color.
  component DotText: Canvas {
    id: dotText
    property string text: ""
    property real pitch: Style.space(2.2)
    property color tone: root.accent
    readonly property var lines: root.wrapText(text)
    implicitHeight: lines.length * pitch * 8
    onTextChanged: requestPaint()
    onToneChanged: requestPaint()
    onPitchChanged: requestPaint()
    onWidthChanged: requestPaint()
    Connections { target: root; function onRoundDotsChanged() { dotText.requestPaint() } }
    onPaint: {
      var ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      ctx.fillStyle = Qt.rgba(tone.r, tone.g, tone.b, 1)
      var r = pitch * 0.42
      for (var li = 0; li < lines.length; li++) {
        var line = lines[li]
        for (var ci = 0; ci < line.length; ci++) {
          var glyph = root.dotFont[line.charAt(ci)]
          if (!glyph) continue
          for (var row = 0; row < 7; row++)
            for (var col = 0; col < 5; col++)
              if (glyph[row] & (16 >> col)) {
                var x = (ci * 6 + col) * pitch + pitch / 2, y = (li * 8 + row) * pitch + pitch / 2
                if (root.roundDots) { ctx.beginPath(); ctx.arc(x, y, r, 0, 6.2832); ctx.fill() }
                else ctx.fillRect(x - r, y - r, r * 2, r * 2)
              }
        }
      }
    }
  }

  // A small live picture of the wallpaper with the current settings: the grid at its
  // spacing, shape and brightness, a window with its border and opacity, and the pointer
  // with its color, glow trail and twinkle. It is what the selected key changes.
  component Scope: Canvas {
    id: scope
    property real phase: 0
    readonly property string sig: JSON.stringify([root.dots, root.fade ? [root.fade.level, root.fade.opaque] : 0, root.borderMode,
                                                  root.roundDots, root.accent.toString(), Math.round(phase * 10)])
    onSigChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    Timer {
      interval: 90; repeat: true
      running: root.popupOpen && root.dots !== null && ["ping", "glow", "cursor", "ptr"].indexOf(root.selected) >= 0
      onTriggered: scope.phase += 0.09
    }
    function rgba(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
    onPaint: {
      var ctx = getContext("2d"), d = root.dots, w = width, h = height
      ctx.clearRect(0, 0, w, h)
      if (!d || w < 8 || h < 8) return
      var pitch = { fine: 4, normal: 5.5, wide: 7.5 }[d.density] || 5.5
      var tone = root.accent
      var names = Object.keys(d.palette)
      var other = Qt.color(d.palette[names[(names.indexOf(d.colorName) + 4) % names.length]])
      var base = 0.16 + 0.5 * d.brightness
      var wx = w * 0.1, wy = h * 0.16, ww = w * 0.5, wh = h * 0.66
      var px = w * 0.74, py = h * 0.5
      var dotR = Math.max(0.7, pitch * 0.2)
      function dot(x, y, r, c, a) {
        ctx.fillStyle = scope.rgba(c, Math.min(1, a))
        if (root.roundDots) { ctx.beginPath(); ctx.arc(x, y, r, 0, 6.2832); ctx.fill() }
        else ctx.fillRect(x - r, y - r, r * 2, r * 2)
      }
      for (var y = pitch / 2; y < h; y += pitch)
        for (var x = pitch / 2; x < w; x += pitch) {
          var c = d.workspaceColors && x > w / 2 ? other : tone
          var a = base, r = dotR
          var near = Math.max(0, 1 - Math.hypot(x - px, y - py) / (pitch * 5))
          if (d.cursor && near > 0) {
            var tw = d.ping !== false ? Math.max(0, Math.sin(6.2832 * (scope.phase * 0.7 + ((x * 12.9 + y * 78.2) % 1)))) : 0.4
            a += near * tw * (0.3 + d.glowStrength)
            r *= 1 + 0.5 * near * tw
          }
          dot(x, y, r, c, a)
        }
      // glow trail behind the pointer
      if (d.glowStrength > 0.01)
        for (var i = 1; i <= 8; i++) dot(px - i * pitch, py + Math.sin(i + scope.phase) * 0.6, dotR * 1.4, tone, d.glowStrength * (1 - i / 9))
      // the window: opacity hides the grid behind it, then the border
      var level = root.fade ? (root.fade.opaque ? 1 : root.fade.level / 100) : 1
      ctx.fillStyle = Qt.rgba(0.075, 0.08, 0.08, 0.15 + 0.8 * level)
      ctx.fillRect(wx, wy, ww, wh)
      if (root.borderMode === "normal") { ctx.strokeStyle = scope.rgba(tone, 0.7); ctx.lineWidth = 1; ctx.strokeRect(wx + 0.5, wy + 0.5, ww, wh) }
      else if (root.borderMode === "dots") {
        for (var bx = wx; bx <= wx + ww; bx += pitch) { dot(bx, wy, dotR * 1.5, tone, 1); dot(bx, wy + wh, dotR * 1.5, tone, 1) }
        for (var by = wy; by <= wy + wh; by += pitch) { dot(wx, by, dotR * 1.5, tone, 1); dot(wx + ww, by, dotR * 1.5, tone, 1) }
      }
      // the pointer: a block with a crosshair, in its own color
      if (d.cursor) {
        var pc = d.cursorColor !== "" && d.palette[d.cursorColor] ? Qt.color(d.palette[d.cursorColor]) : tone
        var g = pitch * 0.45
        for (var u = -1; u <= 1; u++) for (var v = -1; v <= 1; v++) dot(px + u * g, py + v * g, dotR * 1.3, pc, 1)
        for (var k = 2; k <= 4; k++) { dot(px + k * g, py, dotR, pc, 0.8); dot(px - k * g, py, dotR, pc, 0.8); dot(px, py + k * g, dotR, pc, 0.8); dot(px, py - k * g, dotR, pc, 0.8) }
      }
      // frame
      ctx.strokeStyle = scope.rgba(tone, 0.35); ctx.lineWidth = 1
      ctx.strokeRect(0.5, 0.5, w - 1, h - 1)
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    Aurora { anchors.fill: parent; z: -1; running: root.popupOpen }
    contentWidth: popup.fittedContentWidth(root.keyW * 4 + root.keyGap * 3 + Style.space(8) + root.screenW + Style.space(44))
    contentHeight: popup.fittedContentHeight(board.implicitHeight)

    // The rack: ears on both sides, the unit between them.
    Item {
      id: board
      width: parent.width
      implicitHeight: unit.implicitHeight

      Repeater {
        model: [0, 1]
        Rectangle {
          required property int modelData
          x: modelData === 0 ? 0 : parent.width - width
          width: Style.space(9); height: parent.height
          color: "#1d1d21"
          border.width: 1; border.color: "#000"
          Repeater {
            model: [Style.space(22), unit.implicitHeight - Style.space(34)]
            Rectangle {
              required property real modelData
              x: Style.space(2); y: modelData
              width: Style.space(5); height: Style.space(10)
              radius: root.roundDots ? width / 2 : 0
              color: "#050506"
              border.width: 1; border.color: "#32323a"
            }
          }
        }
      }

      Rectangle {
        id: unit
        x: Style.space(12); width: parent.width - Style.space(24)
        implicitHeight: unitColumn.implicitHeight + Style.space(20)
        color: root.bodyColor
        border.width: 1; border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.4)
        DotGrid { anchors.fill: parent; pitch: Style.space(4); alpha: 0.09 }
        Rectangle { anchors.fill: parent; anchors.margins: 3; color: "transparent"; border.width: 1; border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.12) }

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) { root.wheelStep(event.angleDelta.y) }
        }

        Column {
          id: unitColumn
          x: Style.space(10); y: Style.space(10)
          width: parent.width - Style.space(20)
          spacing: Style.space(7)

          // ---- brand and dot style
          Item {
            width: parent.width; height: Style.space(14)
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "omadots"
              color: root.ink
              font.family: root.face; font.pixelSize: Style.font.caption - 2; font.letterSpacing: 2
            }
            Row {
              anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(4)
              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText; text: "DOT"; color: root.dim
                font.family: root.face; font.pixelSize: Style.font.caption - 3; font.letterSpacing: 1
              }
              Repeater {
                model: [false, true]
                Rectangle {
                  required property bool modelData
                  width: Style.space(14); height: width
                  color: root.keyColor
                  border.width: 1; border.color: root.roundDots === modelData ? root.accent : "#000"
                  Rectangle {
                    anchors.centerIn: parent
                    width: Style.space(6); height: width
                    radius: modelData ? width / 2 : 0
                    color: root.roundDots === modelData ? root.accent : root.dim
                  }
                  MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: root.setShape(modelData)
                  }
                }
              }
            }
          }

          // ---- keys on the left, the screen on the right
          Row {
            id: deck
            spacing: Style.space(8)

            Column {
              id: keysColumn
              spacing: Style.space(8)
              Repeater {
                model: [0, 4, 8]
                Column {
                  id: channel
                  required property int modelData
                  spacing: Style.space(4)
                  Rectangle {   // label tape
                    width: tapeText.implicitWidth + Style.space(10); height: Style.space(11)
                    color: "#0c0c0e"; border.width: 1; border.color: "#3a3a42"
                    Text {
                      id: tapeText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: root.keyDefs[channel.modelData].g
                      color: "#d6d6dc"
                      font.family: root.face; font.pixelSize: Style.font.caption - 3; font.letterSpacing: 1.2
                    }
                  }
                  Row {
                    spacing: root.keyGap
                    Repeater {
                      model: 4
                      Rectangle {
                        id: key
                        required property int index
                        readonly property var def: root.keyDefs[channel.modelData + index]
                        readonly property bool chosen: root.selected === def.k
                        readonly property bool ready: root.keyReady(def.k)
                        readonly property bool on: root.lit(def.k)
                        width: root.keyW; height: Style.space(46)
                        color: chosen ? Qt.tint(root.keyHover, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.1)) : (keyMouse.containsMouse ? root.keyHover : root.keyColor)
                        border.width: chosen ? 2 : 1; border.color: chosen ? root.accent : "#000"
                        opacity: ready ? 1 : 0.4
                        Rectangle {   // a switch's lamp
                          visible: root.isToggle(key.def.k) || key.def.k === "solid"
                          x: parent.width - Style.space(9); y: Style.space(4)
                          width: Style.space(4); height: width
                          radius: root.roundDots ? width / 2 : 0
                          color: key.on ? root.accent : "#000"
                        }
                        Column {   // a dial's level
                          visible: !root.isToggle(key.def.k) && key.def.k !== "solid"
                          x: Style.space(4); y: Style.space(4)
                          spacing: 1
                          Repeater {
                            model: 5
                            Rectangle {
                              required property int index
                              width: Style.space(3); height: Style.space(2)
                              radius: root.roundDots ? height / 2 : 0
                              color: (4 - index) < Math.round(root.level(key.def.k) * 5) ? root.accent : "#000"
                            }
                          }
                        }
                        Grid {
                          anchors.horizontalCenter: parent.horizontalCenter; y: Style.space(10)
                          columns: 7
                          Repeater {
                            model: 49
                            Rectangle {
                              required property int index
                              width: Style.space(2.4); height: width
                              readonly property bool pixel: root.bits(key.def.k).charAt(index) === "1"
                              radius: root.roundDots ? width / 2 : 0
                              scale: 0.9
                              color: pixel ? (key.chosen || key.on ? root.accent : root.ink) : "transparent"
                            }
                          }
                        }
                        Text {
                          anchors.horizontalCenter: parent.horizontalCenter
                          anchors.bottom: parent.bottom; anchors.bottomMargin: Style.space(3)
                          textFormat: Text.PlainText; text: key.def.n
                          color: key.chosen ? root.ink : root.dim
                          font.family: root.face; font.pixelSize: Style.font.caption - 3
                        }
                        MouseArea {
                          id: keyMouse
                          anchors.fill: parent; hoverEnabled: true
                          cursorShape: root.isToggle(key.def.k) || key.def.k === "solid" ? Qt.PointingHandCursor : Qt.SizeVerCursor
                          // Passing over a key only lights it. A click or a scroll picks it, and the screen follows.
                          onClicked: { root.selected = key.def.k; root.pressKey(key.def.k) }
                          onWheel: function(wheel) { root.selected = key.def.k; root.wheelStep(wheel.angleDelta.y); wheel.accepted = true }
                        }
                      }
                    }
                  }
                }
              }
            }

            // ---- the screen: tall, to the right of the keys
            Rectangle {
              id: bezel
              width: root.screenW; height: keysColumn.implicitHeight
              color: "#0b0b0d"
              border.width: 1; border.color: "#26262c"
              Rectangle {
                id: lcd
                anchors.fill: parent; anchors.margins: Style.space(5)
                color: "#060807"
                clip: true
                DotGrid { anchors.fill: parent; pitch: Style.space(3); size: 0.55; alpha: 0.2 }

                // The vertical meter. For a dial it is dots rising to the value; for the two
                // color keys the dots ARE the colors, one per color, and the lit one is the
                // choice. Scroll moves along it; a click or drag on it sets it too.
                Item {
                  id: meter
                  anchors.right: parent.right; anchors.rightMargin: Style.space(6)
                  anchors.top: parent.top; anchors.topMargin: Style.space(8)
                  anchors.bottom: parent.bottom; anchors.bottomMargin: Style.space(8)
                  width: Style.space(12)
                  readonly property bool colors: (root.selected === "color" || root.selected === "ptr") && root.keyReady(root.selected)
                  readonly property var palette: root.paletteNames()
                  // The pointer color has one more stop at the bottom: match the dots.
                  readonly property int count: colors ? palette.length + (root.selected === "ptr" ? 1 : 0) : 22
                  readonly property real value: root.isToggle(root.selected)
                    ? (root.lit(root.selected) ? 1 : 0)
                    : (root.selected === "solid" ? 0 : root.level(root.selected))
                  readonly property int head: colors
                    ? (root.selected === "color" ? palette.indexOf(root.dots.colorName)
                                                 : (root.dots.cursorColor === "" ? 0 : palette.indexOf(root.dots.cursorColor) + 1))
                    : Math.round(value * (count - 1))
                  function toneAt(index) {
                    if (!colors) return root.accent
                    if (root.selected === "ptr") return index === 0 ? root.accent : root.dots.palette[palette[index - 1]]
                    return root.dots.palette[palette[index]]
                  }
                  Repeater {
                    model: meter.count
                    Rectangle {
                      required property int index   // 0 is the bottom dot
                      readonly property bool on: meter.colors ? true : (meter.value > 0.001 && index <= meter.head)
                      readonly property bool isHead: index === meter.head && (meter.colors || on)
                      readonly property bool tick: index % 5 === 0
                      readonly property bool match: meter.colors && root.selected === "ptr" && index === 0
                      width: meter.colors ? (isHead ? Style.space(10) : Style.space(6))
                                          : (isHead ? Style.space(9) : (tick ? Style.space(6) : Style.space(4)))
                      height: width
                      radius: root.roundDots ? width / 2 : 0
                      x: (meter.width - width) / 2
                      y: meter.height - (index + 0.5) * meter.height / meter.count - height / 2
                      color: match ? "transparent" : meter.toneAt(index)
                      border.width: match || (meter.colors && isHead) ? 1 : 0
                      border.color: match ? root.accent : "white"
                      opacity: meter.colors ? (isHead ? 1 : 0.5)
                        : (on ? (isHead ? 1 : 0.35 + 0.5 * index / Math.max(1, meter.head)) : 0.14)
                    }
                  }
                  MouseArea {
                    anchors.fill: parent; anchors.leftMargin: -Style.space(6); anchors.rightMargin: -Style.space(6)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: root.keyReady(root.selected) && !root.isToggle(root.selected) && root.selected !== "solid"
                    function frac(y) { return 1 - Math.max(0, Math.min(1, y / meter.height)) }
                    onPressed: function(m) { root.meterPick(frac(m.y)) }
                    onPositionChanged: function(m) {
                      if (pressed) root.meterPick(frac(m.y))
                      else if (root.selected === "color" && meter.colors)
                        root.previewColor(meter.palette[Math.max(0, Math.min(meter.palette.length - 1, Math.round(frac(m.y) * (meter.palette.length - 1))))])
                    }
                    onExited: root.previewColor("")
                  }
                }

                Item {
                  anchors.left: parent.left; anchors.leftMargin: Style.space(7)
                  anchors.top: parent.top; anchors.topMargin: Style.space(7)
                  anchors.bottom: parent.bottom; anchors.bottomMargin: Style.space(6)
                  anchors.right: meter.left; anchors.rightMargin: Style.space(7)

                  Text {
                    id: nameText
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.names[root.selected]
                    wrapMode: Text.WordWrap; maximumLineCount: 2
                    color: root.accent; opacity: 0.8
                    font.family: root.face; font.pixelSize: Style.font.caption - 3; font.letterSpacing: 1
                  }
                  DotText {
                    id: valueText
                    anchors.top: nameText.bottom; anchors.topMargin: Style.space(6)
                    width: parent.width
                    text: root.bigText(root.selected)
                  }

                  Scope {
                    id: scope
                    anchors.top: valueText.bottom; anchors.topMargin: Style.space(7)
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.bottom: opts.visible ? opts.top : hint.top; anchors.bottomMargin: Style.space(7)
                  }
                  // Options: a short vertical list, the active one filled.
                  Column {
                    id: opts
                    visible: root.keyReady(root.selected) && (root.selected === "space" || root.selected === "border" || root.isToggle(root.selected))
                    anchors.bottom: hint.top; anchors.bottomMargin: Style.space(6)
                    width: parent.width; spacing: Style.space(3)
                    readonly property var labels: root.selected === "space" ? ["FINE", "NORMAL", "WIDE"]
                      : (root.selected === "border" ? ["NORMAL", "DOTS", "NONE"] : ["ON", "OFF"])
                    readonly property int at: root.selected === "space" ? ["fine", "normal", "wide"].indexOf(root.dots ? root.dots.density : "")
                      : (root.selected === "border" ? ["normal", "dots", "none"].indexOf(root.borderMode) : (root.lit(root.selected) ? 0 : 1))
                    Repeater {
                      model: opts.labels
                      Rectangle {
                        required property string modelData
                        required property int index
                        width: opts.width; height: Style.space(14)
                        color: opts.at === index ? root.accent : "transparent"
                        border.width: 1; border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.4)
                        Text {
                          anchors.centerIn: parent
                          textFormat: Text.PlainText; text: modelData
                          color: opts.at === index ? "#000" : root.accent
                          opacity: opts.at === index ? 1 : 0.6
                          font.family: root.face; font.pixelSize: Style.font.caption - 3; font.bold: opts.at === index
                        }
                      }
                    }
                  }

                  Column {
                    id: hint
                    anchors.bottom: parent.bottom; width: parent.width; spacing: Style.space(2)
                    Text {
                      width: parent.width
                      textFormat: Text.PlainText; text: root.rangeText(root.selected)
                      color: root.accent; opacity: 0.8; elide: Text.ElideRight
                      font.family: root.face; font.pixelSize: Style.font.caption - 3; font.letterSpacing: 1
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: {
                        var at = 0
                        for (var i = 0; i < root.keyDefs.length; i++) if (root.keyDefs[i].k === root.selected) at = i + 1
                        return (at < 10 ? "0" : "") + at + "/12  SCROLL ▲▼"
                      }
                      color: root.accent; opacity: 0.55
                      font.family: root.face; font.pixelSize: Style.font.caption - 3
                    }
                    Text {
                      width: parent.width
                      textFormat: Text.PlainText; text: root.hintText(root.selected)
                      visible: text !== ""
                      color: root.accent; opacity: 0.55; elide: Text.ElideRight
                      font.family: root.face; font.pixelSize: Style.font.caption - 3
                    }
                  }
                }

                // Corner brackets, like a targeting display.
                Repeater {
                  model: [[0, 0], [1, 0], [0, 1], [1, 1]]
                  Item {
                    required property var modelData
                    x: modelData[0] === 0 ? Style.space(3) : parent.width - Style.space(3) - width
                    y: modelData[1] === 0 ? Style.space(3) : parent.height - Style.space(3) - height
                    width: Style.space(9); height: width
                    Rectangle { width: parent.width; height: 1; color: root.accent; opacity: 0.8; y: modelData[1] === 0 ? 0 : parent.height - 1 }
                    Rectangle { height: parent.height; width: 1; color: root.accent; opacity: 0.8; x: modelData[0] === 0 ? 0 : parent.width - 1 }
                  }
                }

                // The screen fades dark at the top and bottom.
                Rectangle {
                  anchors.fill: parent
                  gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop { position: 0.0;  color: Qt.rgba(0, 0, 0, 0.5) }
                    GradientStop { position: 0.15; color: "transparent" }
                    GradientStop { position: 0.8;  color: "transparent" }
                    GradientStop { position: 1.0;  color: Qt.rgba(0, 0, 0, 0.55) }
                  }
                }
              }
            }
          }

          // ---- vents, lamps, plate
          Row {
            width: parent.width; spacing: Style.space(3); height: Style.space(8)
            Repeater {
              model: 14
              Rectangle { width: (parent.width - Style.space(3) * 13) / 14; height: parent.height; color: "#050506" }
            }
          }
          Row {
            spacing: Style.space(10)
            Repeater {
              model: [["PWR", "#4ae27a"], ["RDY", "#4ae27a"], ["BUSY", ""], ["ERR", "#0a2a14"]]
              Row {
                required property var modelData
                spacing: Style.space(3)
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(5); height: width
                  radius: root.roundDots ? width / 2 : 0
                  color: modelData[1] === "" ? root.accent : modelData[1]
                }
                Text {
                  textFormat: Text.PlainText; text: modelData[0]; color: root.dim
                  font.family: root.face; font.pixelSize: Style.font.caption - 3
                }
              }
            }
          }
          Item {
            width: parent.width; height: Style.space(10)
            Text { textFormat: Text.PlainText; text: "MODEL DM-1"; color: root.dim; font.family: root.face; font.pixelSize: Style.font.caption - 3 }
            Text { anchors.right: parent.right; textFormat: Text.PlainText; text: "CAL OK"; color: root.dim; font.family: root.face; font.pixelSize: Style.font.caption - 3 }
          }
        }
      }
    }
  }
}
