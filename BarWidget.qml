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
    if (fade && pendingFor(fadeId)) next.level = fade.level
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
    roundDots = setting("dotRound", false) === true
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
  property bool roundDots: false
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
  function hintText(k) {
    if (!keyReady(k)) return k === "opac" || k === "newwin" || k === "solid" ? "NEEDS OMAFADE" : "DOT MATRICE THEME OFF"
    if (k === "solid") return "CLICK: ALL SOLID"
    return isToggle(k) ? "CLICK: SWITCH" : ""
  }

  Timer { id: saveSoon; interval: 500; repeat: false; onTriggered: root.persist() }

  function stepKey(k, d) {
    if (!keyReady(k)) return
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
    if (k === "solid") allWindows(false)
    else if (isToggle(k)) stepKey(k, lit(k) ? -1 : 1)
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

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    Aurora { anchors.fill: parent; z: -1; running: root.popupOpen }
    contentWidth: popup.fittedContentWidth(Style.space(284))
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
        border.width: 1; border.color: "#000"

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
                    onClicked: { root.roundDots = modelData; root.persist() }
                  }
                }
              }
            }
          }

          // ---- the screen
          Rectangle {
            id: bezel
            width: parent.width; height: Style.space(112)
            color: "#0b0b0d"
            border.width: 1; border.color: "#26262c"
            Rectangle {
              id: lcd
              anchors.fill: parent; anchors.margins: Style.space(5)
              color: "#060807"
              clip: true

              Item {
                anchors.fill: parent; anchors.margins: Style.space(7)
                Text {   // name, and which key of twelve
                  textFormat: Text.PlainText
                  text: root.names[root.selected]
                  color: root.accent; opacity: 0.8
                  font.family: root.face; font.pixelSize: Style.font.caption - 2; font.letterSpacing: 1.2
                }
                Text {
                  anchors.right: parent.right
                  textFormat: Text.PlainText
                  text: {
                    var at = 0
                    for (var i = 0; i < root.keyDefs.length; i++) if (root.keyDefs[i].k === root.selected) at = i + 1
                    return (at < 10 ? "0" : "") + at + "/12"
                  }
                  color: root.accent; opacity: 0.8
                  font.family: root.face; font.pixelSize: Style.font.caption - 2
                }
                Text {   // the value, big
                  y: Style.space(14)
                  width: parent.width
                  textFormat: Text.PlainText
                  text: root.bigText(root.selected)
                  color: root.accent
                  font.family: root.face; font.pixelSize: Style.space(20); font.bold: true
                  elide: Text.ElideRight
                }

                // Dials read as a rising bar of vertical columns.
                Row {
                  id: columns
                  visible: ["bright", "glow", "opac"].indexOf(root.selected) >= 0 && root.keyReady(root.selected)
                  anchors.bottom: hint.top; anchors.bottomMargin: Style.space(4)
                  width: parent.width; height: Style.space(30)
                  spacing: Style.space(2)
                  Repeater {
                    model: 16
                    Item {
                      required property int index
                      width: (columns.width - Style.space(2) * 15) / 16; height: columns.height
                      readonly property bool on: index < Math.round(root.level(root.selected) * 16)
                      Rectangle {
                        anchors.bottom: parent.bottom; width: parent.width
                        height: parent.height * (0.2 + index * 0.05)
                        radius: root.roundDots ? width / 2 : 0
                        color: root.accent; opacity: parent.on ? 1 : 0.14
                      }
                    }
                  }
                }
                // Colors: a strip of chips, click one to pick it.
                Row {
                  id: chips
                  visible: (root.selected === "color" || root.selected === "ptr") && root.keyReady(root.selected)
                  anchors.bottom: hint.top; anchors.bottomMargin: Style.space(8)
                  width: parent.width; spacing: Style.space(2)
                  Repeater {
                    model: root.paletteNames()
                    Rectangle {
                      id: chip
                      required property string modelData
                      readonly property bool current: root.selected === "color"
                        ? (root.dots && root.dots.colorName === modelData)
                        : (root.dots && root.dots.cursorColor === modelData)
                      width: (chips.width - Style.space(2) * (root.paletteNames().length - 1)) / root.paletteNames().length
                      height: Style.space(10)
                      radius: root.roundDots ? width / 2 : 0
                      color: root.dots ? root.dots.palette[modelData] : "white"
                      opacity: current ? 1 : 0.55
                      border.width: current ? 1 : 0; border.color: "white"
                      MouseArea {
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.selected === "color") {
                          root.send(root.dotsId, "setColor", chip.modelData)
                          var c = Object.assign({}, root.dots); c.colorName = chip.modelData; root.dots = c
                        } else root.setCursorColor(chip.modelData)
                        onEntered: if (root.selected === "color") root.previewColor(chip.modelData)
                        onExited: root.previewColor("")
                      }
                    }
                  }
                }
                // Options: the active one filled.
                Row {
                  id: opts
                  visible: root.keyReady(root.selected) && (root.selected === "space" || root.selected === "border" || root.isToggle(root.selected))
                  anchors.bottom: hint.top; anchors.bottomMargin: Style.space(5)
                  width: parent.width; spacing: Style.space(4)
                  readonly property var labels: root.selected === "space" ? ["FINE", "NORMAL", "WIDE"]
                    : (root.selected === "border" ? ["NORMAL", "DOTS", "NONE"] : ["OFF", "ON"])
                  readonly property int at: root.selected === "space" ? ["fine", "normal", "wide"].indexOf(root.dots ? root.dots.density : "")
                    : (root.selected === "border" ? ["normal", "dots", "none"].indexOf(root.borderMode) : (root.lit(root.selected) ? 1 : 0))
                  Repeater {
                    model: opts.labels
                    Rectangle {
                      required property string modelData
                      required property int index
                      width: (opts.width - Style.space(4) * (opts.labels.length - 1)) / opts.labels.length
                      height: Style.space(16)
                      color: opts.at === index ? root.accent : "transparent"
                      border.width: 1; border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.4)
                      Text {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText; text: modelData
                        color: opts.at === index ? "#000" : root.accent
                        opacity: opts.at === index ? 1 : 0.6
                        font.family: root.face; font.pixelSize: Style.font.caption - 2; font.bold: opts.at === index
                      }
                    }
                  }
                }

                Item {
                  id: hint
                  anchors.bottom: parent.bottom; width: parent.width; height: Style.space(8)
                  Text {
                    textFormat: Text.PlainText; text: "SCROLL ▲▼"
                    color: root.accent; opacity: 0.55
                    font.family: root.face; font.pixelSize: Style.font.caption - 3
                  }
                  Text {
                    anchors.right: parent.right
                    textFormat: Text.PlainText; text: root.hintText(root.selected)
                    color: root.accent; opacity: 0.55
                    font.family: root.face; font.pixelSize: Style.font.caption - 3
                  }
                }
              }

              // Vertical scan lines, and a fade that darkens the top and bottom.
              Canvas {
                anchors.fill: parent
                onPaint: {
                  var ctx = getContext("2d")
                  ctx.clearRect(0, 0, width, height)
                  ctx.fillStyle = "rgba(0,0,0,0.38)"
                  for (var x = 0; x < width; x += 2) ctx.fillRect(x, 0, 1, height)
                }
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
              }
              Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                  orientation: Gradient.Vertical
                  GradientStop { position: 0.0;  color: Qt.rgba(0, 0, 0, 0.55) }
                  GradientStop { position: 0.22; color: "transparent" }
                  GradientStop { position: 0.7;  color: "transparent" }
                  GradientStop { position: 1.0;  color: Qt.rgba(0, 0, 0, 0.6) }
                }
              }
            }
          }

          // ---- ruler: where the selected value sits
          Item {
            width: parent.width; height: Style.space(12)
            Canvas {
              anchors.fill: parent
              onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                ctx.fillStyle = "rgba(160,160,170,0.55)"
                for (var i = 0; i <= 20; i++) ctx.fillRect(Math.round(i * (width - 1) / 20), 0, 1, i % 5 === 0 ? 7 : 4)
              }
              onWidthChanged: requestPaint()
            }
            Rectangle {
              x: (parent.width - width) * (root.isToggle(root.selected) ? (root.lit(root.selected) ? 1 : 0) : root.level(root.selected))
              y: -Style.space(1); width: Style.space(3); height: Style.space(10)
              color: root.accent
              Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }
          }

          // ---- keys, in three channels
          Column {
            width: parent.width
            spacing: Style.space(6)
            Repeater {
              model: [0, 4, 8]
              Column {
                id: channel
                required property int modelData
                width: parent.width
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
                  spacing: Style.space(5)
                  Repeater {
                    model: 4
                    Rectangle {
                      id: key
                      required property int index
                      readonly property var def: root.keyDefs[channel.modelData + index]
                      readonly property bool chosen: root.selected === def.k
                      readonly property bool ready: root.keyReady(def.k)
                      readonly property bool on: root.lit(def.k)
                      width: (unitColumn.width - Style.space(5) * 3) / 4; height: Style.space(48)
                      color: keyMouse.containsMouse || chosen ? root.keyHover : root.keyColor
                      border.width: chosen ? 2 : 1; border.color: chosen ? root.accent : "#000"
                      opacity: ready ? 1 : 0.4
                      Item {   // a dial's level, or a switch's lamp
                        anchors.left: parent.left; anchors.top: parent.top; anchors.margins: Style.space(4)
                        Rectangle {
                          visible: root.isToggle(key.def.k) || key.def.k === "solid"
                          x: parent.parent.width - Style.space(12)
                          width: Style.space(4); height: width
                          radius: root.roundDots ? width / 2 : 0
                          color: key.on ? root.accent : "#000"
                        }
                        Column {
                          visible: !root.isToggle(key.def.k) && key.def.k !== "solid"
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
                      }
                      Grid {
                        anchors.horizontalCenter: parent.horizontalCenter; y: Style.space(8)
                        columns: 7
                        Repeater {
                          model: 49
                          Rectangle {
                            required property int index
                            width: Style.space(3); height: width
                            readonly property bool pixel: root.bits(key.def.k).charAt(index) === "1"
                            radius: root.roundDots ? width / 2 : 0
                            scale: 0.86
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
                        onEntered: { root.selected = key.def.k; root.wheelCarry = 0 }
                        onClicked: { root.selected = key.def.k; root.pressKey(key.def.k) }
                      }
                    }
                  }
                }
              }
            }
          }

          // ---- vents, lamps, plate
          Row {
            width: parent.width; spacing: Style.space(3); height: Style.space(8)
            Repeater {
              model: 12
              Rectangle { width: (parent.width - Style.space(3) * 11) / 12; height: parent.height; color: "#050506" }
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
          Rectangle {   // hazard stripe in the dot color
            width: parent.width; height: Style.space(4); color: "#0c0c0e"; clip: true
            Row {
              spacing: Style.space(4)
              Repeater {
                model: 40
                Rectangle { width: Style.space(4); height: Style.space(4); color: root.accent; opacity: index % 2 === 0 ? 0.75 : 0 }
              }
            }
          }
        }
      }
    }
  }
}
