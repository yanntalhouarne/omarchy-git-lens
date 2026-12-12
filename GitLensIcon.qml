import QtQuick

// Crisp vector GitLens emblem: branch trunk + forked node graph.
Canvas {
  id: canvas
  property color iconColor: "#e6ecf7"
  property real strokeScale: 1.0

  onIconColorChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()
  onVisibleChanged: if (visible) requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    var w = width
    var h = height
    if (w <= 0 || h <= 0) return

    var u = Math.min(w, h)
    var ox = (w - u) * 0.5
    var oy = (h - u) * 0.5
    var sw = Math.max(1.3, u * 0.115 * strokeScale)
    var r = Math.max(1.7, u * 0.125)

    ctx.strokeStyle = iconColor.toString()
    ctx.fillStyle = iconColor.toString()
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.lineWidth = sw

    var xLeft = ox + u * 0.30
    var xRight = ox + u * 0.72
    var yTop = oy + u * 0.22
    var yBot = oy + u * 0.78

    // Main vertical trunk
    ctx.beginPath()
    ctx.moveTo(xLeft, yTop + r)
    ctx.lineTo(xLeft, yBot - r)
    ctx.stroke()

    // Curved feature branch into trunk
    ctx.beginPath()
    ctx.moveTo(xRight, yTop + r + u * 0.08)
    ctx.bezierCurveTo(xRight, oy + u * 0.62, xLeft, oy + u * 0.48, xLeft, yBot - r)
    ctx.stroke()

    // 3 commit nodes
    var pts = [
      [xLeft, yTop],
      [xLeft, yBot],
      [xRight, yTop + u * 0.08]
    ]
    for (var i = 0; i < pts.length; i++) {
      ctx.beginPath()
      ctx.arc(pts[i][0], pts[i][1], r, 0, Math.PI * 2)
      ctx.fill()
    }
  }
}
