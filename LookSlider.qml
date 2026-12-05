import QtQuick
import qs.Commons
import qs.Commons as Commons

// A dot-meter slider: a row of small dots that light up to the value in the
// accent color, like an LED level meter, brightening toward the current
// value, which is marked by a larger dot and a short tick. Made of the same
// dots as the wallpaper. Drag, scroll, or right-click to reset.
Item {
  id: root

  property color color: Commons.Color.foreground
  property real value: 100
  property real minimum: 0
  property real maximum: 100
  property real step: 1
  property bool integer: true
  property bool dragging: false
  property real liveValue: value

  signal moved(real value)
  signal released(real value)
  signal rightClicked()

  implicitWidth: Style.space(120)
  implicitHeight: Style.space(18)

  readonly property real range: Math.max(0.0001, maximum - minimum)
  readonly property real progress: Math.max(0, Math.min(1, (liveValue - minimum) / range))
  readonly property bool hot: mouseArea.containsMouse || dragging
  readonly property real pitch: Style.space(7)
  readonly property int count: Math.max(2, Math.floor(width / pitch))
  readonly property int litCount: Math.round(progress * (count - 1))

  onValueChanged: if (!dragging) liveValue = value

  function snap(raw) {
    var next = integer ? Math.round(raw) : raw
    var stride = Math.max(1, step)
    if (stride > 1) next = Math.round(next / stride) * stride
    return Math.max(minimum, Math.min(maximum, next))
  }

  Row {
    id: meter
    anchors.verticalCenter: parent.verticalCenter
    anchors.horizontalCenter: parent.horizontalCenter
    Repeater {
      model: root.count
      Item {
        id: cell
        required property int index
        readonly property bool lit: index <= root.litCount && root.progress > 0
        readonly property bool head: index === root.litCount && root.progress > 0
        width: root.width / root.count
        height: root.height
        Rectangle {
          anchors.centerIn: parent
          width: cell.head ? Style.space(5) : Style.space(3)
          height: width
          radius: width / 2
          color: root.color
          // Unlit dots are faint; lit ones ramp up toward the head.
          opacity: !cell.lit ? 0.16
            : Math.min(1, 0.35 + 0.65 * (cell.index + 1) / (root.litCount + 1)) * (root.hot ? 1 : 0.88)
        }
        Rectangle {   // tick marking the value
          visible: cell.head
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.top: parent.top
          width: 1
          height: Style.space(3)
          color: root.color
          opacity: root.hot ? 0.9 : 0.55
        }
      }
    }
  }

  MouseArea {
    id: mouseArea
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    preventStealing: true

    function valueFromX(x) {
      var local = Math.max(0, Math.min(root.width, x))
      return root.snap(root.minimum + local / Math.max(1, root.width) * root.range)
    }

    onPressed: function(mouse) {
      if (mouse.button !== Qt.LeftButton) return
      root.dragging = true
      root.liveValue = valueFromX(mouse.x)
      root.moved(root.liveValue)
    }
    onPositionChanged: function(mouse) {
      if (!root.dragging) return
      root.liveValue = valueFromX(mouse.x)
      root.moved(root.liveValue)
    }
    onReleased: function(mouse) {
      if (mouse.button !== Qt.LeftButton) return
      root.dragging = false
      root.released(root.liveValue)
    }
    onClicked: function(mouse) { if (mouse.button === Qt.RightButton) root.rightClicked() }
    onWheel: function(wheel) {
      if (wheel.angleDelta.y === 0) return
      root.liveValue = root.snap(root.liveValue + (wheel.angleDelta.y > 0 ? root.step : -root.step))
      root.moved(root.liveValue)
      root.released(root.liveValue)
      wheel.accepted = true
    }
  }
}
