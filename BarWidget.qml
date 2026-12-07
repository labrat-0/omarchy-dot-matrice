import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// OmaDots: one panel of dot tiles for how the desktop looks. The dot settings
// live in this plugin's own wallpaper service, which the panel reaches directly
// through the shell (serviceFor its own id): it reads the service's properties
// and changes them through its apply(), so a tap takes effect at once. Window
// opacity belongs to OmaFade, a separate plugin, reached over its IPC target
// (io.github.labrat-0.omafade). The panel's only state is
// the settings, saved in its own bar entry and given back to the service when
// the panel first finds it. A tile whose plugin is missing is dimmed and says so.
BarWidget {
  id: root

  readonly property string dotsId: "io.github.labrat-0.dot-matrice"
  readonly property string fadeId: "io.github.labrat-0.omafade"
  property bool popupOpen: false
  // The shell's own summon/hide (and so a keybinding to open the panel) looks for `opened`.
  readonly property bool opened: popupOpen

  // ------------------------------------------------------------ the wallpaper
  // The service, found through the shell (it may load after this widget, so
  // the lookup repeats until it is there).
  property var svc: null
  function findService() {
    var api = bar && bar.shell
    var s = api && typeof api.serviceFor === "function" ? api.serviceFor(dotsId) : null
    svc = s && typeof s.apply === "function" ? s : null
  }
  Timer { interval: 500; repeat: true; triggeredOnStart: true; running: root.svc === null; onTriggered: root.findService() }
  onSvcChanged: if (svc) restoreSaved()

  // The dot settings as the panel reads them, straight from the service.
  readonly property var dots: svc ? {
    brightness: svc.brightness, glowStrength: svc.glowStrength, density: svc.density, pattern: svc.pattern,
    workspaceColors: svc.workspaceColors, cursor: svc.dotCursor, border: svc.borderMode,
    ping: svc.pingEvery, cursorColor: svc.cursorColor, square: svc.squareDots,
    colorName: svc.colorName, palette: svc.dotPalette, dotColor: svc.dotColor, fullTheme: svc.fullTheme,
    overlayColor: svc.overlayColor, opacity: svc.opacityLevel, opacityHere: svc.opacityHere, enabled: svc.powered
  } : null
  readonly property bool dotsReady: dots !== null
  readonly property bool powered: !dots || dots.enabled

  // The power switch. Off puts the desktop back to normal; with OmaFade owning
  // opacity, its level is remembered and windows go solid until it is back on.
  property int fadeLevelSaved: Number(setting("dotFadeLevel", 0)) || 0
  function setPower(on) {
    if (!svc) return
    if (opacityViaFade) {
      if (!on && ruleLevel < 100) { fadeLevelSaved = ruleLevel; setRule(100) }
      else if (on && fadeLevelSaved > 0) { setRule(fadeLevelSaved); fadeLevelSaved = 0 }
    }
    setDot("enabled", on)
  }
  readonly property bool roundDots: !dots || !dots.square
  readonly property string dotHex: dots ? dots.dotColor : "#f4f4f5"
  function paletteNames() { return dots ? Object.keys(dots.palette) : [] }
  function setDot(key, value) { if (svc) { svc.apply(key, value); persist() } }

  // The saved look lives in this widget's own bar entry (shell.json); the
  // service starts from its defaults, so it is given back once found.
  property bool restored: false
  function restoreSaved() {
    if (restored || !svc) return
    restored = true
    svc.apply("brightness", num(setting("dotBrightness", 0.4), 0.4, 0, 1))
    svc.apply("glowStrength", num(setting("dotGlowStrength", 0.75), 0.75, 0, 1.5))
    svc.apply("density", String(setting("dotDensity", "fine")))
    svc.apply("pattern", String(setting("dotPattern", "honeycomb")))
    svc.apply("workspaceColors", setting("dotWorkspaceColors", false) === true)
    svc.apply("cursor", setting("dotCursor", false) === true)
    // Older saves kept only whether the dot border was on.
    var border = String(setting("dotBorderMode", setting("dotBorder", true) === false ? "line" : "dots"))
    svc.apply("border", border)
    var ping = setting("dotPing", 7)
    svc.apply("ping", ping === true ? 7 : (ping === false ? 0 : String(ping)))
    svc.apply("shape", setting("dotRound", true) !== false ? "round" : "block")
    svc.apply("cursorColor", String(setting("dotCursorColor", "")))
    svc.apply("overlayColor", String(setting("dotOverlayColor", "")))
    svc.apply("enabled", setting("dotEnabled", true) !== false)
    // Windows start at 70% the first time, so the dots show through them.
    svc.apply("opacity", num(setting("dotOpacity", 70), 70, 50, 100))
  }
  // The shell replaces this widget's whole entry on every write, so the full
  // set is always written. Saving makes the whole bar re-read its config, so it
  // waits until the tapping stops, or the panel closes.
  function persist() { saveSoon.restart() }
  Timer { id: saveSoon; interval: 3000; repeat: false; onTriggered: root.persistNow() }
  function persistNow() {
    saveSoon.stop()
    var api = bar && bar.shell
    if (!dots || !api || typeof api.updateEntryInline !== "function") return
    api.updateEntryInline(dotsId, {
      dotBrightness: Math.round(dots.brightness * 100) / 100,
      dotGlowStrength: Math.round(dots.glowStrength * 100) / 100,
      dotDensity: dots.density,
      dotPattern: dots.pattern,
      dotWorkspaceColors: dots.workspaceColors === true,
      dotCursor: dots.cursor === true,
      dotBorderMode: dots.border,
      dotCursorColor: dots.cursorColor,
      dotPing: dots.ping,
      dotRound: roundDots,
      dotOverlayColor: dots.overlayColor,
      dotEnabled: dots.enabled,
      dotFadeLevel: fadeLevelSaved,
      dotOpacity: dots.opacity
    })
  }
  onPopupOpenChanged: if (!popupOpen && saveSoon.running) persistNow()

  function num(v, fallback, lo, hi) {
    var n = Number(v)
    return isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fallback
  }

  // --------------------------------------------------------------- OmaFade
  // Another plugin, so it is reached the way scripts do: its status is read
  // every second while the panel is open, and changes are sent one at a time,
  // only the latest per command, each with a deadline.
  property var fade: null      // { level, defaultLevel }
  readonly property bool fadeReady: fade !== null
  property var outbox: []
  property bool handedOver: false
  property real fadeHoldUntil: 0     // right after a change, a reply already on its way is stale

  function applyFade(text) {
    var raw = String(text || ""), f = null
    if (raw.length <= 16384) { try { f = JSON.parse(raw) } catch (e) { f = null } }
    if (!f || typeof f !== "object") { fade = null; return }
    var next = { level: Math.round(num(f.level, 100, 1, 100)), defaultLevel: Math.round(num(f.defaultLevel, 0, 0, 100)) }
    if (fade && (outbox.length > 0 || sender.running || Date.now() < fadeHoldUntil)) { next.level = fade.level; next.defaultLevel = fade.defaultLevel }
    fade = next
    // Window borders are the wallpaper's now. Earlier versions hid Hyprland's
    // border through OmaFade's toggle; if that is still on, turn it off once, or
    // the two would fight over it.
    if (f.globalBorderless === true && !handedOver) { handedOver = true; send("borderlessall") }
  }
  function send(method, arg) {
    var next = outbox.filter(function(m) { return m.method !== method })
    next.push({ method: method, arg: arg === undefined ? "" : String(arg) })
    outbox = next
    pump()
  }
  function pump() {
    if (sender.running || outbox.length === 0) return
    var m = outbox[0]
    outbox = outbox.slice(1)
    sender.command = ["/usr/bin/omarchy-shell", fadeId, m.method].concat(m.arg !== "" ? [m.arg] : [])
    sender.running = true
  }
  Process { id: fadePoll; command: ["/usr/bin/omarchy-shell", root.fadeId, "status"]
            stdout: StdioCollector { id: fadeOut; waitForEnd: true }
            onExited: function(code) { root.applyFade(code === 0 ? fadeOut.text : "") } }
  Process { id: sender; onExited: root.pump() }

  // Every command has a deadline: SIGTERM after 3 s, SIGKILL 2 s later, then it
  // is given up, so a stuck call can never block later changes.
  component ProcWatch: Timer {
    id: watch
    required property var proc
    property int ticks: 0
    signal abandoned()
    interval: 1000
    repeat: true
    running: proc.running
    onRunningChanged: ticks = 0
    onTriggered: {
      ticks += 1
      if (ticks === 3) proc.signal(15)
      else if (ticks === 5) proc.signal(9)
      else if (ticks >= 7) { proc.running = false; watch.abandoned() }
    }
  }
  ProcWatch { proc: fadePoll }
  ProcWatch { proc: sender; onAbandoned: root.pump() }
  Timer { interval: 1000; repeat: true; triggeredOnStart: true; running: root.popupOpen
          onTriggered: if (!fadePoll.running) fadePoll.running = true }

  // The window opacity is one rule: every open window takes it, and so does
  // every new one. 100% is solid, which clears the rule.
  readonly property int ruleLevel: fade && fade.defaultLevel > 0 ? fade.defaultLevel : 100
  // Window opacity is built in; when OmaFade is installed it owns it instead.
  readonly property bool opacityViaFade: fadeReady && !(dots && dots.opacityHere)
  readonly property int opacityNow: opacityViaFade ? ruleLevel : (dots ? dots.opacity : 100)
  function setRule(v) {
    if (!fade) return
    fadeHoldUntil = Date.now() + 1500
    var c = Object.assign({}, fade)
    if (v < 100) { send("all", v); c.defaultLevel = v; c.level = v }
    else { send("clear"); c.defaultLevel = 0; c.level = 100 }
    fade = c
  }
  // Window borders: "normal" is Hyprland's own line, "dots" the dot border that
  // replaces it, "none" neither. The wallpaper service sets Hyprland's border.
  readonly property string borderMode: dots ? ({ line: "normal", dots: "dots", none: "none" })[dots.border] || "normal" : "normal"
  function setBorderMode(mode) { setDot("border", mode === "normal" ? "line" : mode) }

  // ------------------------------------------------------------- bar button
  readonly property color ink: bar ? bar.foreground : Commons.Color.foreground
  readonly property color barInk: bar ? bar.barForeground : "white"
  readonly property string face: bar ? bar.fontFamily : ""
  readonly property color accent: dotsReady ? dotHex : ink
  // The mark's 5x5 dots, each 0 (none) to 9 (a full dot): biggest in the middle.
  readonly property string logoLevels: "0444046764479744676404440"

  function titleCase(name) {
    return String(name || "").split("-").map(function(w) { return w.charAt(0).toUpperCase() + w.slice(1) }).join(" ")
  }
  readonly property string tooltipText: {
    var parts = []
    if (dotsReady) parts.push(titleCase(dots.colorName) + " dots")
    if (ready("opac")) parts.push(opacityNow >= 100 ? "windows solid" : opacityNow + "% windows")
    if (!powered) return "OmaDots · off"
    return "OmaDots" + (parts.length ? " · " + parts.join(" · ") : "")
  }

  function close() { popupOpen = false }
  function open() { popupOpen = true }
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
          anchors.centerIn: parent
          // Painted at the screen's real resolution, then shown at logical size, so it stays sharp.
          readonly property real ratio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
          width: Math.round(Style.space(17) * ratio); height: width
          scale: 1 / ratio
          readonly property string sig: String(root.dotsReady && root.powered ? root.dotHex : root.barInk) + root.roundDots + root.powered
          onSigChanged: requestPaint()
          onPaint: {
            var ctx = getContext("2d"), n = 5, cell = width / n
            ctx.reset()
            ctx.fillStyle = root.dotsReady && root.powered ? root.dotHex : root.barInk
            ctx.globalAlpha = root.powered ? 1 : 0.55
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

  // ------------------------------------------------------------------ tiles
  // A grid of tiles, one per setting, each a small picture of 13x13 dots. A tap
  // steps a tile to its next value, a right-click or scroll down steps back,
  // and the picture changes to show the value. Each tile is one row of this
  // table: `values` are its steps in order, `mark` how the dots under the
  // picture show where it is ("pick" lights the chosen one, "fill" lights up to
  // the level, starting empty when `empty` is set, "lamp" is one dot for on).
  readonly property var tiles: [
    { k: "color",  name: "Color", label: "COLOR",            mark: "" },
    { k: "space",  name: "Spacing", label: "SPACING",          mark: "pick", values: ["fine", "normal", "wide"] },
    { k: "bright", name: "Brightness", label: "BRIGHT",       mark: "fill", empty: true, values: [0, 0.2, 0.4, 0.6, 0.8, 1] },
    { k: "shape",  name: "Dot shape", label: "SHAPE",        mark: "pick", values: [false, true], labels: ["Round", "Square"] },
    { k: "pattern", name: "Grid pattern", label: "PATTERN",  mark: "pick", values: ["square", "honeycomb", "diamond"], labels: ["Square", "Honeycomb", "Diamond"] },
    { k: "work",   name: "Workspace colors", label: "SPACES", mark: "lamp", values: [false, true] },
    { k: "cursor", name: "Dot pointer", label: "POINTER",      mark: "lamp", values: [false, true] },
    { k: "ptr",    name: "Pointer color", label: "PTR COLOR",    mark: "" },
    // Glow strength runs 0.5 to 1.5 in the shader, shown as 0 to 100%; off is 0.
    { k: "glow",   name: "Glow", label: "GLOW",             mark: "fill", empty: true, values: [0, 0.75, 1, 1.25, 1.5] },
    { k: "ping",   name: "Ping", label: "PING",             mark: "pick", values: [0, 5, 7, 10] },
    { k: "border", name: "Window border", label: "BORDER",    mark: "pick", values: ["normal", "dots", "none"], labels: ["Line", "Dots", "None"] },
    { k: "opac",   name: "Window opacity", label: "OPACITY",   mark: "fill", empty: true, values: [100, 90, 80, 70, 60, 50] }
  ]
  function tileFor(k) { for (var i = 0; i < tiles.length; i++) if (tiles[i].k === k) return tiles[i]; return null }
  function ready(k) { return k === "opac" ? (opacityViaFade || (dotsReady && dots.opacityHere)) : dotsReady }

  // The tile's current value, and where it sits among its steps.
  function current(k) {
    switch (k) {
    case "color": return dots.fullTheme ? dots.colorName : dots.overlayColor
    case "ptr": return dots.cursorColor
    case "space": return dots.density
    case "pattern": return dots.pattern
    case "bright": return dots.brightness
    case "shape": return dots.square
    case "work": return dots.workspaceColors
    case "cursor": return dots.cursor
    case "glow": return dots.glowStrength
    case "ping": return dots.ping
    case "border": return borderMode
    case "opac": return opacityNow
    }
    return null
  }
  function steps(k) {
    if (k === "color") return dots.fullTheme ? paletteNames() : [""].concat(paletteNames())   // "": the theme's accent
    if (k === "ptr") return [""].concat(paletteNames())
    return tileFor(k).values
  }
  function stepIndex(k) {
    if (!ready(k)) return 0
    var list = steps(k), v = current(k)
    if (typeof v !== "number") return Math.max(0, list.indexOf(v))
    var best = 0
    for (var i = 1; i < list.length; i++) if (Math.abs(list[i] - v) < Math.abs(list[best] - v)) best = i
    return best
  }
  function cycle(k, d) {
    if (!ready(k)) return
    var list = steps(k), v = list[(stepIndex(k) + d + list.length) % list.length]
    switch (k) {
    case "color": setDot(dots.fullTheme ? "color" : "overlayColor", v); break
    case "ptr": setDot("cursorColor", v); break
    case "space": setDot("density", v); break
    case "pattern": setDot("pattern", v); break
    case "bright": setDot("brightness", v); break
    case "shape": setDot("shape", v ? "block" : "round"); break
    case "work": setDot("workspaceColors", v); break
    case "cursor": setDot("cursor", v); break
    case "glow": setDot("glowStrength", v); break
    case "ping": setDot("ping", String(v)); break
    case "border": setBorderMode(v); break
    case "opac": if (opacityViaFade) setRule(v); else setDot("opacity", v); break
    }
  }
  function tileOn(k) {   // switches draw their picture in gray when off
    if (!ready(k)) return false
    if (k === "work" || k === "cursor") return current(k) === true
    if (k === "ping" || k === "glow" || k === "bright") return current(k) > 0.01
    return true
  }
  function tileColor(k) { return k === "ptr" && dotsReady && dots.cursorColor !== "" ? dots.palette[dots.cursorColor] : accent }
  function markCount(t) {
    if (t.mark === "lamp") return 1
    if (!t.values) return 0
    return t.mark === "fill" && t.empty ? t.values.length - 1 : t.values.length
  }
  function markLit(t, i) {
    if (!ready(t.k)) return false
    if (t.mark === "lamp") return tileOn(t.k)
    var at = stepIndex(t.k)
    if (t.mark === "pick") return i === at
    return t.empty ? i < at : i <= at
  }
  function valueText(k) {
    if (!ready(k)) return k === "opac" ? "starting" : "starting"
    var t = tileFor(k), v = current(k)
    if (t.labels) return t.labels[stepIndex(k)]
    switch (k) {
    case "color": return v === "" ? "Theme" : titleCase(v)
    case "ptr": return v === "" ? "Match" : titleCase(v)
    case "space": return titleCase(v)
    case "bright": return v < 0.01 ? "Off" : Math.round(v * 100) + "%"
    case "glow": return v < 0.01 ? "Off" : Math.max(0, Math.round((v - 0.5) * 100)) + "%"
    case "opac": return v + "%"
    case "ping": return v > 0 ? "Every " + v + " s" : "Off"
    }
    return v ? "On" : "Off"
  }
  property string hoverKey: ""

  // The picture follows the value, so a tile shows what it is set to.
  readonly property var arts: ({ fine: "#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#.............#.#.#.#.#.#.#", normal: "#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#..........................#..#..#..#..#", wide: "#...#...#...#.......................................#...#...#...#.......................................#...#...#...#.......................................#...#...#...#", sun: "#.....#.....#.#....#....#................................###.........#####....##..#####..##....#####.........###................................#....#....#.#.....#.....#", stack: "....#########....#.......#..#########.#..#.......#.##########.#.##.......#.#.##.......#.#.##.......#.####.......#.#..#.......###..#.......#....#.......#....#########....", arrow: "...#............##...........###..........####.........#####........######.......#######......########.....#########....####.........##.##........#..##............##....", dotptr: "......#............#............#............#................................####..#..####................................#............#............#............#......", trail: ".............................................................###......#####################.....########.........###.....................................................", ping1: ".........................................................###.........#####........#####........#####.........###.........................................................", ping2: "....#####......##.....##...##..###..##..#.##...##.#.#..#.....#..##.#..###..#.##.#..###..#.##.#..###..#.##..#.....#..#.#.##...##.#..##..###..##...##.....##......#####....", line: "##############...........##...........##...........##...........##...........##...........##...........##...........##...........##...........##...........##############", dots: "#.#.#.#.#.#.#.............#...........#.............#...........#.............#...........#.............#...........#.............#...........#.............#.#.#.#.#.#.#", palette: "..............###.###.###..###.###.###..###.###.###...............###.###.###..###.###.###..###.###.###...............###.###.###..###.###.###..###.###.###..............", dots4: "...............###...###...#####.#####..#####.#####..#####.#####...###...###.................###...###...#####.#####..#####.#####..#####.#####...###...###...............", blocks4: "..............#####.#####..#####.#####..#####.#####..#####.#####..#####.#####...............#####.#####..#####.#####..#####.#####..#####.#####..#####.#####..............", ptrcolor: "....#............#............#.....................###.#.###.....................#............#............#...####.........####.........####.........####..............", gridSquare: "..............##..##..##...##..##..##.............................##..##..##...##..##..##.............................##..##..##...##..##..##............................", gridHoney: ".............##..##..##...##..##..##...............................##..##..##...##..##..##...........................##..##..##...##..##..##.............................", gridDiamond: ".##....##.....##....##.....................##....##.....##....##...............##....##.....##....##.....................##....##.....##....##...............##....##....", none: ".........................................................................................................................................................................", win: "#########################################################################################################################################################################" })
  function tileArt(k) {
    if (!ready(k)) return arts.none
    switch (k) {
    case "color": return arts.palette
    case "space": return arts[dots.density] || arts.normal
    case "pattern": return ({ square: arts.gridSquare, honeycomb: arts.gridHoney, diamond: arts.gridDiamond })[dots.pattern] || arts.gridSquare
    case "bright": return arts.sun
    case "shape": return dots.square ? arts.blocks4 : arts.dots4
    case "work": return arts.stack
    case "cursor": return dots.cursor ? arts.dotptr : arts.arrow
    case "ptr": return arts.ptrcolor
    case "glow": return arts.trail
    case "ping": return dots.ping > 0 ? arts.ping2 : arts.ping1
    case "border": return borderMode === "dots" ? arts.dots : arts.line   // NONE: the line, switched off
    case "opac": return arts.win
    }
    return arts.none
  }
  // How bright each lit dot is: brightness, glow and opacity show their level.
  function dotLevel(k, i) {
    if (!ready(k)) return 1
    if (k === "bright") return dots.brightness
    if (k === "glow") return Math.min(1, dots.glowStrength / 1.5) * (0.3 + 0.7 * (i % 13) / 12)
    if (k === "opac") return opacityNow >= 100 ? 1 : ((i * 7 + Math.floor(i / 13) * 3) % 10) < opacityNow / 10 ? 0.9 : 0.12
    if (k === "border" && borderMode === "none") return 0.15
    return 1
  }
  // The color tile is a palette with the current color in the middle; with
  // per-workspace colors on, each stacked screen takes its own color.
  function dotColorAt(k, i, base) {
    if (k === "color" && dotsReady) {
      var pn = paletteNames(), b = Math.floor((i % 13) / 4) + 3 * Math.floor(Math.floor(i / 13) / 4)
      if (b === 4) return dots.dotColor   // the middle swatch is the color in use
      return dots.palette[pn[(pn.indexOf(dots.colorName) + b - 4 + pn.length * 2) % pn.length]]
    }
    if (k !== "work" || !dotsReady || !dots.workspaceColors) return base
    var x = i % 13, y = Math.floor(i / 13)
    var layer = x <= 8 && y >= 4 ? 0 : (x >= 2 && x <= 10 && y >= 2 && y <= 9 ? 1 : 2)
    var n = paletteNames()
    return dots.palette[n[(n.indexOf(dots.colorName) + layer) % n.length]]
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

  readonly property real tileSize: Style.space(52)
  readonly property real labelHeight: Style.space(15)
  readonly property real dotSize: Style.space(3.5)
  readonly property real dotGap: Style.space(1.05)
  readonly property real fineDot: Style.space(2.1)   // a dot in the pictures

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
      // The waves are slow, so 20 frames a second is plenty.
      Timer { interval: 50; repeat: true; running: root.popupOpen; onTriggered: parent.time = (parent.time + 0.05) % 3600 }
    }

    Column {
      id: board
      spacing: Style.space(10)

      // The header: the name, and the power switch.
      Item {
        width: tileGrid.width
        height: Style.space(22)
        Text {
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          font.family: root.face
          font.pixelSize: Style.space(11)
          font.letterSpacing: Style.space(2)
          color: root.ink
          opacity: 0.8
          text: "OMADOTS"
        }
        Row {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)
          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            font.family: root.face
            font.pixelSize: Style.space(10)
            font.letterSpacing: Style.space(1)
            color: root.powered ? root.accent : root.ink
            opacity: root.powered ? 1 : 0.6
            text: root.powered ? "ON" : "OFF"
          }
          // A switch made of dots: a track of small dots and one big dot that slides.
          Item {
            id: power
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(34); height: Style.space(16)
            readonly property color tint: root.powered ? root.accent : root.ink
            Rectangle {
              anchors.fill: parent
              radius: height / 2
              color: "transparent"
              border.width: 1
              border.color: power.tint
              opacity: powerArea.containsMouse ? 0.9 : 0.5
            }
            Row {
              anchors.centerIn: parent
              spacing: Style.space(2.5)
              Repeater {
                model: 5
                Rectangle { width: root.fineDot; height: width; radius: root.roundDots ? width / 2 : 0; color: power.tint; opacity: 0.35 }
              }
            }
            Rectangle {
              width: Style.space(10); height: width
              radius: root.roundDots ? width / 2 : Style.space(2)
              anchors.verticalCenter: parent.verticalCenter
              x: root.powered ? parent.width - width - Style.space(3) : Style.space(3)
              Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
              color: power.tint
              opacity: root.powered ? 1 : 0.55
              layer.enabled: root.powered
              layer.effect: MultiEffect { shadowEnabled: true; shadowColor: root.accent; shadowBlur: 0.6; shadowHorizontalOffset: 0; shadowVerticalOffset: 0 }
            }
            MouseArea {
              id: powerArea
              anchors.fill: parent
              anchors.margins: -Style.space(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setPower(!root.powered)
            }
          }
        }
      }

      Grid {
        id: tileGrid
        opacity: root.powered ? 1 : 0.35
        Behavior on opacity { NumberAnimation { duration: 160 } }
        columns: 4
        columnSpacing: Style.space(9)
        rowSpacing: Style.space(4)
        Repeater {
          model: root.tiles
          Item {
            id: tile
            required property var modelData
            readonly property string k: modelData.k
            readonly property bool ready: root.ready(k)
            readonly property bool on: root.tileOn(k)
            readonly property color ink: root.tileColor(k)
            readonly property string art: root.tileArt(k) || ""
            readonly property bool hot: area.containsMouse && ready
            width: root.tileSize
            height: root.tileSize + root.labelHeight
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
              width: parent.width
              height: root.tileSize
              ink: root.accent
              lit: tile.hot ? 1 : 0.22
              Behavior on lit { NumberAnimation { duration: 140 } }
            }

            // The picture, its lit dots glowing like an LED panel.
            Item {
              anchors.horizontalCenter: parent.horizontalCenter
              y: Style.space(4)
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
              y: root.tileSize - Style.space(3) - root.dotSize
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
            // One word under the tile, so it can be told apart without hovering.
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              y: root.tileSize + Style.space(2)
              width: parent.width + Style.space(8)
              horizontalAlignment: Text.AlignHCenter
              textFormat: Text.PlainText
              font.family: root.face
              font.pixelSize: Style.space(9)
              font.letterSpacing: 0
              color: tile.hot ? root.accent : root.ink
              opacity: tile.hot ? 1 : 0.72
              text: tile.modelData.label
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
        height: Style.space(20)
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
            font.pixelSize: Style.space(12)
            font.letterSpacing: Style.space(1)
            color: root.ink
            opacity: 0.9
            text: parent.parent.name
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            font.family: root.face
            font.pixelSize: Style.space(12)
            font.letterSpacing: Style.space(1)
            color: root.accent
            text: root.hoverKey === "" ? "" : root.valueText(root.hoverKey).toUpperCase()
          }
        }
      }
    }
  }
}
