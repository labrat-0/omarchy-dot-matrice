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
      dotPing: dots.ping !== false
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


  readonly property real labelWidth: Style.space(52)
  readonly property real valueWidth: Style.space(34)
  readonly property color accent: dotsReady ? dotHex : ink

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    Aurora { anchors.fill: parent; z: -1; running: root.popupOpen }
    contentWidth: popup.fittedContentWidth(Style.space(258))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(7)

      // ---------------------------------------------------------------- head
      Item {
        width: parent.width
        implicitHeight: headTitle.implicitHeight
        Text {
          id: headTitle
          textFormat: Text.PlainText
          text: "OMADOTS"
          color: root.ink
          font.family: root.face
          font.pixelSize: Style.font.caption
          font.bold: true
          font.letterSpacing: 2.5
        }
        Text {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - headTitle.width - Style.space(10)
          horizontalAlignment: Text.AlignRight
          textFormat: Text.PlainText
          text: ((root.dotsReady ? root.dots.colorName.replace(/-/g, " ") : "")
                 + (root.dotsReady && root.fadeReady ? " · " : "")
                 + (root.fadeReady ? (root.video ? "video" : (root.fade.opaque ? "solid" : root.fade.level + "%")) : "")).toUpperCase()
          color: root.accent
          font.family: root.face
          font.pixelSize: Style.font.caption - 1
          font.letterSpacing: 1
          elide: Text.ElideLeft
        }
      }
      GlowLine {}

      // ---------------------------------------------------------------- dots
      SectionHead { title: "DOTS"; index: "01" }
      Caption { text: root.dots ? "SWITCH TO DOT MATRICE TO USE DOTS" : "DOT MATRICE PLUGIN NOT FOUND"; visible: !root.dotsReady }

      Column {
        visible: root.dotsReady
        width: parent.width
        spacing: Style.space(7)

        // Colors as tiny 3x3 dot clusters, a piece of the wallpaper in each
        // color. The selected one is fully lit and underlined; the rest sit
        // dim. Hovering one lights it and previews it on the live wallpaper.
        Row {
          id: swatchRow
          readonly property var names: root.dots && root.dots.palette ? Object.keys(root.dots.palette) : []
          readonly property real cell: names.length ? Math.floor(parent.width / names.length) : 0
          anchors.horizontalCenter: parent.horizontalCenter
          Repeater {
            model: swatchRow.names
            Item {
              id: swatch
              required property string modelData
              readonly property bool current: root.dots && root.dots.colorName === modelData
              readonly property bool hovered: swatchMouse.containsMouse
              readonly property color tone: root.dots ? root.dots.palette[modelData] : "white"
              readonly property real dot: Math.max(2, Math.floor((swatchRow.cell - 6) / 4.2))
              width: swatchRow.cell
              height: dot * 3 + 4 + 5
              Grid {
                id: cluster
                columns: 3
                spacing: Math.max(1, Math.round(swatch.dot * 0.55))
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                opacity: swatch.current ? 1 : (swatch.hovered ? 0.85 : 0.4)
                Repeater {
                  model: 9
                  Rectangle {
                    width: swatch.dot; height: width; radius: width / 2
                    color: swatch.tone
                  }
                }
              }
              Rectangle {   // underline under the selected color
                visible: swatch.current
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: cluster.bottom
                anchors.topMargin: 4
                width: cluster.width
                height: 2
                radius: 1
                color: swatch.tone
              }
              MouseArea {
                id: swatchMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.dots) {
                  root.send(root.dotsId, "setColor", swatch.modelData)
                  var c = Object.assign({}, root.dots); c.colorName = swatch.modelData; root.dots = c
                }
                onEntered: { colorName.hovered = swatch.modelData; root.previewColor(swatch.modelData) }
                onExited: if (colorName.hovered === swatch.modelData) { colorName.hovered = ""; root.previewColor("") }
              }
            }
          }
        }

        Caption { id: colorName; property string hovered: ""; text: (hovered || (root.dots ? root.dots.colorName : "")).replace(/-/g, " ").toUpperCase(); color: root.accent }

        Caption { text: "DOT SPACING"; color: root.dim; topPadding: Style.space(2) }
        Segmented {
          options: ["fine", "normal", "wide"]
          current: root.dots ? root.dots.density : "normal"
          onPicked: function(name) { root.setDensity(name) }
        }

        // A briefcase icon (color per workspace) and the cursor switch; each lights up when on, so no ON/OFF text.
        Row {
          width: parent.width
          spacing: Style.space(4)

          // Color per workspace: a simple briefcase outline, lit when on.
          Rectangle {
            id: workChip
            width: Style.space(40)
            implicitHeight: Style.space(34)
            radius: Style.space(3)
            readonly property bool lit: root.dots && root.dots.workspaceColors === true
            readonly property color line: lit ? root.accent : root.ink
            color: lit ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.13)
              : (workMouse.containsMouse ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.07) : "transparent")
            border.width: 1
            border.color: lit ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
            Item {
              anchors.centerIn: parent
              width: Style.space(20); height: Style.space(16)
              Rectangle {   // handle, its lower edge sits on the body's top edge
                x: Style.space(6); y: 0
                width: Style.space(8); height: Style.space(5)
                radius: Style.space(2); color: "transparent"
                border.width: 1.5; border.color: workChip.line
              }
              Rectangle {   // body
                y: Style.space(4)
                width: parent.width; height: Style.space(12)
                radius: Style.space(2); color: "transparent"
                border.width: 1.5; border.color: workChip.line
              }
              Rectangle {   // seam
                x: 0; y: Style.space(9)
                width: parent.width; height: 1.5
                color: workChip.line
              }
            }
            MouseArea {
              id: workMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (root.dots) root.setDotsOption("workspaceColors", "setWorkspaceColors", !root.dots.workspaceColors)
            }
          }

          // The dot pointer, drawn at its real size: the same block and crosshair
          // that bin/dot-cursor.py makes for a 32 px pointer.
          Rectangle {
            id: cursorChip
            width: parent.width - Style.space(40) - Style.space(34) - Style.space(40) - Style.space(12)
            implicitHeight: Style.space(34)
            radius: Style.space(3)
            readonly property bool lit: root.dots && root.dots.cursor === true
            color: lit ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.13)
              : (cursorMouse.containsMouse ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.07) : "transparent")
            border.width: 1
            border.color: lit ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
            Row {
              anchors.centerIn: parent
              spacing: Style.space(10)
              Item {
                width: Style.space(32); height: Style.space(32)
                anchors.verticalCenter: parent.verticalCenter
                Repeater {
                  model: root.cursorSprite
                  Rectangle {
                    required property var modelData
                    x: modelData.x - modelData.r; y: modelData.y - modelData.r
                    width: modelData.r * 2; height: width; radius: modelData.r
                    color: cursorChip.lit ? root.accent : root.ink
                    opacity: modelData.o
                  }
                }
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "CURSOR"
                color: cursorChip.lit ? root.accent : root.ink
                font.family: root.face
                font.pixelSize: Style.font.caption - 1
                font.letterSpacing: 1
                font.bold: cursorChip.lit
              }
            }
            MouseArea {
              id: cursorMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (root.dots) root.setDotsOption("cursor", "setCursor", !cursorChip.lit)
            }
          }

          // The pointer's color. A ring of dots means "match my dots"; a filled
          // 3x3 cluster is a color picked for the pointer. Click: next color,
          // right-click: previous.
          Rectangle {
            id: curColorChip
            width: Style.space(34)
            implicitHeight: Style.space(34)
            radius: Style.space(3)
            readonly property bool matching: !root.dots || root.dots.cursorColor === ""
            readonly property color tone: matching ? root.accent : root.dots.palette[root.dots.cursorColor]
            color: curColorMouse.containsMouse ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.07) : "transparent"
            border.width: 1
            border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
            Grid {
              anchors.centerIn: parent
              columns: 3
              spacing: Style.space(3)
              Repeater {
                model: 9
                Rectangle {
                  width: Style.space(5); height: width; radius: width / 2
                  color: curColorChip.tone
                  opacity: curColorChip.matching && index === 4 ? 0 : (curColorChip.matching ? 0.75 : 1)
                }
              }
            }
            MouseArea {
              id: curColorMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              onClicked: function(mouse) { root.stepCursorColor(mouse.button === Qt.RightButton ? -1 : 1) }
              // Scroll up for the next color, down for the previous (a wheel notch or a
              // trackpad swipe; swipes arrive in small pieces, so they add up to a step).
              property real carry: 0
              onWheel: function(wheel) {
                carry += wheel.angleDelta.y
                while (Math.abs(carry) >= 120) {
                  root.stepCursorColor(carry > 0 ? 1 : -1)
                  carry -= carry > 0 ? 120 : -120
                }
                wheel.accepted = true
              }
            }
          }

          // Ping: a resting pointer twinkles again every 7 seconds. Lit when on.
          Rectangle {
            id: pingChip
            width: Style.space(40)
            implicitHeight: Style.space(34)
            radius: Style.space(3)
            readonly property bool lit: root.dots && root.dots.ping !== false
            color: lit ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.13)
              : (pingMouse.containsMouse ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.07) : "transparent")
            border.width: 1
            border.color: lit ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
            Text {
              anchors.centerIn: parent
              text: "7s"
              color: pingChip.lit ? root.accent : root.ink
              opacity: pingChip.lit ? 1 : 0.6
              font.family: root.face
              font.pixelSize: Style.font.caption - 1
              font.bold: pingChip.lit
              font.letterSpacing: 1
            }
            MouseArea {
              id: pingMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (root.dots) root.setDotsOption("ping", "setPing", !pingChip.lit)
            }
          }
        }

        // Window borders: Hyprland's own, the dot border, or none at all.
        Segmented {
          options: ["normal", "dots", "none"]
          current: root.borderMode
          onPicked: function(name) { root.setBorderMode(name) }
        }

        SliderRow {
          label: "BRIGHT"
          valueText: Math.round(brightSlider.liveValue) + "%"
          LookSlider {
            id: brightSlider
            anchors.fill: parent
            color: root.accent
            minimum: 20; maximum: 100; step: 5
            value: root.dots ? Math.round(root.dots.brightness * 100) : 100
            onMoved: function(v) { root.setDots("brightness", v / 100) }
            onReleased: function(v) { root.setDots("brightness", v / 100); root.persist() }
            onRightClicked: { root.setDots("brightness", 1); root.persist() }
          }
        }
        SliderRow {
          label: "GLOW"
          valueText: Math.round(glowSlider.liveValue) === 0 ? "OFF" : Math.round(glowSlider.liveValue) + "%"
          LookSlider {
            id: glowSlider
            anchors.fill: parent
            color: root.accent
            minimum: 0; maximum: 100; step: 5
            value: root.dots ? Math.round(root.dots.glowStrength * 100) : 50
            onMoved: function(v) { root.setDots("glowStrength", v / 100) }
            onReleased: function(v) { root.setDots("glowStrength", v / 100); root.persist() }
            onRightClicked: { root.setDots("glowStrength", 0.5); root.persist() }
          }
        }
      }

      GlowLine {}

      // ------------------------------------------------------------- windows
      SectionHead { title: "WINDOW"; index: "02" }
      Caption { text: root.fade ? "FOCUS A WINDOW" : "OMAFADE PLUGIN NOT FOUND"; visible: !root.fadeReady }

      Column {
        visible: root.fadeReady
        width: parent.width
        spacing: Style.space(7)

        SliderRow {
          label: "OPACITY"
          valueText: root.video ? "VIDEO" : (root.fade && root.fade.opaque ? "SOLID"
            : Math.round(opacitySlider.dragging ? opacitySlider.liveValue : (root.fade ? root.fade.level : 100)) + "%")
          LookSlider {
            id: opacitySlider
            anchors.fill: parent
            color: root.ink
            minimum: 15; maximum: 100; step: 1
            value: root.fade ? root.fade.level : 100
            enabled: !root.video
            opacity: root.video || (root.fade && root.fade.opaque) ? 0.4 : 1
            onMoved: function(v) { root.setLevel(v) }
            onReleased: function(v) { root.setLevel(v) }
            onRightClicked: root.send(root.fadeId, "reset")
          }
        }

        Row {
          width: parent.width
          spacing: Style.space(4)
          Repeater {
            model: [100, 80, 70, 60, 40]
            Chip {
              required property int modelData
              width: (parent.width - Style.space(4) * 4) / 5
              text: String(modelData)
              enabled: !root.video
              lit: root.fade && !root.fade.opaque && root.fade.level === modelData
              onClicked: root.setLevel(modelData)
            }
          }
        }

        // What a window that opens next will get: set by ALL, cleared by ALL SOLID.
        Caption {
          text: root.fade && root.fade.defaultLevel > 0
            ? "NEW WINDOWS OPEN AT " + root.fade.defaultLevel + "%"
            : "NEW WINDOWS OPEN SOLID  ·  ALL SETS THEM TOO"
          color: root.fade && root.fade.defaultLevel > 0 ? root.accent : root.dim
        }
        Row {
          width: parent.width
          spacing: Style.space(4)
          Chip {
            width: (parent.width - Style.space(4)) / 2
            // Applies to every open window and to windows opened afterwards.
            text: "ALL " + (root.fade ? root.fade.level : 100)
            lit: root.fade && root.fade.defaultLevel > 0 && root.fade.defaultLevel === root.fade.level
            onClicked: if (root.fade) {
              root.send(root.fadeId, "all", root.fade.level)
              var c = Object.assign({}, root.fade); c.defaultLevel = c.level >= 100 ? 0 : c.level; root.fade = c
            }
          }
          Chip {
            width: (parent.width - Style.space(4)) / 2
            text: "ALL SOLID"
            onClicked: {
              root.send(root.fadeId, "clear")
              if (root.fade) { var c = Object.assign({}, root.fade); c.defaultLevel = 0; c.level = 100; root.fade = c }
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------- components
  // HUD-style section head: spaced caps, a faint index on the right.
  component SectionHead: Item {
    property string title: ""
    property string index: ""
    width: parent ? parent.width : 0
    implicitHeight: headLabel.implicitHeight
    Text {
      id: headLabel
      textFormat: Text.PlainText
      text: parent.title
      color: root.dim
      font.family: root.face
      font.pixelSize: Style.font.caption - 2
      font.letterSpacing: 2.5
    }
    Text {
      anchors.right: parent.right
      anchors.verticalCenter: headLabel.verticalCenter
      textFormat: Text.PlainText
      text: parent.index
      color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55)
      font.family: root.face
      font.pixelSize: Style.font.caption - 2
      font.letterSpacing: 1.5
    }
  }

  // One joined control with a lit segment.
  component Segmented: Rectangle {
    id: seg
    property var options: []
    property string current: ""
    signal picked(string name)
    width: parent ? parent.width : 0
    implicitHeight: Style.space(20)
    radius: Style.space(3)
    color: "transparent"
    border.width: 1
    border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
    Row {
      anchors.fill: parent
      anchors.margins: 1
      Repeater {
        model: seg.options
        Rectangle {
          id: part
          required property string modelData
          required property int index
          readonly property bool lit: seg.current === modelData
          width: (seg.width - 2) / seg.options.length
          height: parent.height
          radius: Style.space(2)
          color: lit ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.16)
            : (partMouse.containsMouse ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.07) : "transparent")
          border.width: lit ? 1 : 0
          border.color: root.accent
          Rectangle {   // hairline divider between unlit neighbors
            visible: part.index > 0 && !part.lit && seg.current !== seg.options[part.index - 1]
            width: 1; height: parent.height * 0.5
            anchors.verticalCenter: parent.verticalCenter
            color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.18)
          }
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: part.modelData.toUpperCase()
            color: part.lit ? root.accent : root.ink
            font.family: root.face
            font.pixelSize: Style.font.caption - 1
            font.letterSpacing: 1
            font.bold: part.lit
          }
          MouseArea {
            id: partMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: seg.picked(part.modelData)
          }
        }
      }
    }
  }

  component Caption: Text {
    width: parent ? parent.width : 0
    textFormat: Text.PlainText
    color: root.dim
    font.family: root.face
    font.pixelSize: Style.font.caption - 1
    font.letterSpacing: 1.5
    elide: Text.ElideRight
  }

  // A hairline that fades out at both ends, in the dot color.
  component GlowLine: Rectangle {
    width: parent ? parent.width : 0
    height: 1
    gradient: Gradient {
      orientation: Gradient.Horizontal
      GradientStop { position: 0.0; color: "transparent" }
      GradientStop { position: 0.5; color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55) }
      GradientStop { position: 1.0; color: "transparent" }
    }
  }

  // label | slider | value, on one line.
  component SliderRow: Item {
    id: sliderRow
    property string label: ""
    property string valueText: ""
    default property alias content: slot.data
    width: parent ? parent.width : 0
    implicitHeight: Style.space(18)
    Text {
      id: rowLabel
      width: root.labelWidth
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: sliderRow.label
      color: root.ink
      font.family: root.face
      font.pixelSize: Style.font.caption - 1
      font.letterSpacing: 1.2
      elide: Text.ElideRight
    }
    Item {
      id: slot
      anchors.left: rowLabel.right
      anchors.right: rowValue.left
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      height: parent.height
    }
    Text {
      id: rowValue
      width: root.valueWidth
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: sliderRow.valueText
      color: root.accent
      font.family: root.face
      font.pixelSize: Style.font.caption - 1
      font.bold: true
    }
  }

  // A small outlined chip: lit outline and text when on, glow on hover.
  component Chip: Rectangle {
    id: chip
    property string text: ""
    property bool lit: false
    signal clicked()
    implicitHeight: Style.space(20)
    radius: Style.space(3)
    color: chip.lit ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.13)
      : (chipMouse.containsMouse && chip.enabled ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.08) : "transparent")
    border.width: 1
    border.color: chip.lit ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, chipMouse.containsMouse ? 0.45 : 0.22)
    opacity: chip.enabled ? 1 : 0.35
    Text {
      anchors.centerIn: parent
      width: parent.width - Style.space(6)
      horizontalAlignment: Text.AlignHCenter
      textFormat: Text.PlainText
      text: chip.text
      color: chip.lit ? root.accent : root.ink
      font.family: root.face
      font.pixelSize: Style.font.caption - 1
      font.letterSpacing: 1
      font.bold: chip.lit
      elide: Text.ElideRight
    }
    MouseArea {
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: chip.enabled
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.clicked()
    }
  }
}
