import QtQuick

// Stroke icons drawn as geometry rather than a font, so they render identically on
// Windows, macOS and Linux with no extra asset or font dependency.
Item {
    id: root

    property string name: "overview"
    property color color: "#9BAAB9"
    property real strokeWidth: 1.6

    // Icons are authored on a 24x24 grid; scale to whatever size the caller wants.
    property real size: 20
    implicitWidth: size
    implicitHeight: size

    readonly property real s: size / 24
    readonly property var shapes: root.shapesFor(name)

    Canvas {
        id: canvas
        anchors.fill: parent
        antialiasing: true
        renderStrategy: Canvas.Cooperative

        // Repaint when anything that affects the drawing changes.
        Connections {
            target: root
            function onNameChanged() { canvas.requestPaint() }
            function onColorChanged() { canvas.requestPaint() }
            function onSizeChanged() { canvas.requestPaint() }
        }

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, canvas.width, canvas.height)
            ctx.save()
            ctx.scale(canvas.width / 24, canvas.height / 24)
            ctx.strokeStyle = root.color
            ctx.fillStyle = root.color
            ctx.lineWidth = root.strokeWidth
            ctx.lineCap = "round"
            ctx.lineJoin = "round"

            for (let i = 0; i < root.shapes.length; i++) {
                const sh = root.shapes[i]
                if (sh.fill) {
                    ctx.beginPath()
                    root.tracePath(ctx, sh)
                    ctx.fill()
                } else {
                    ctx.beginPath()
                    root.tracePath(ctx, sh)
                    ctx.stroke()
                }
            }
            ctx.restore()
        }
    }

    function tracePath(ctx, sh) {
        if (sh.c) {
            ctx.arc(sh.c[0], sh.c[1], sh.r, 0, Math.PI * 2)
            return
        }
        if (sh.p) {
            ctx.moveTo(sh.p[0], sh.p[1])
            for (let i = 2; i < sh.p.length; i += 2) {
                ctx.lineTo(sh.p[i], sh.p[i + 1])
            }
            if (sh.close) ctx.closePath()
            return
        }
        if (sh.rect) {
            const r = sh.rect
            ctx.rect(r[0], r[1], r[2], r[3])
        }
    }

    // Minimal line set per icon: {p:[x,y,x,y,...]} polyline, {c:[x,y],r} circle, {rect:[...]}
    function shapesFor(n) {
        switch (n) {
        case "overview":
            return [{rect:[3,3,7,7]}, {rect:[14,3,7,7]}, {rect:[3,14,7,7]}, {rect:[14,14,7,7]}]
        case "nodes":
            return [{c:[12,5], r:2.6}, {c:[5,19], r:2.6}, {c:[19,19], r:2.6},
                    {p:[12,7.6,12,12,5,12,5,16.4]}, {p:[12,12,19,12,19,16.4]}]
        case "devices":
            return [{rect:[3,4,13,10]}, {p:[3,18,16,18]}, {p:[8,14,8,18]},
                    {rect:[17,9,4,11]}, {p:[18.5,17.5,19.5,17.5]}]
        case "network":
            return [{p:[2,8.5,6.5,8.5]}, {p:[2,15.5,6.5,15.5]}, {rect:[6.5,5.5,4,4]},
                    {rect:[6.5,14.5,4,4]}, {c:[16,12], r:2.8}, {p:[17.9,14,21,17.5]}]
        case "logs":
            return [{p:[5,3,5,21]}, {p:[9,7,20,7]}, {p:[9,12,20,12]}, {p:[9,17,16,17]}]
        case "security":
            return [{p:[12,2.5,20,6,20,11], close:false},
                    {p:[20,11,12,21.5,4,11,4,6,12,2.5], close:true},
                    {p:[8.5,11.5,11,14,15.5,9]}]
        case "backups":
            return [{p:[4,7,12,3,20,7,20,17,12,21,4,17], close:true},
                    {p:[4,7,12,11,20,7]}, {p:[12,11,12,21]}]
        case "settings":
            return [{c:[12,12], r:3.1},
                    {c:[12,12], r:7.4},
                    {p:[12,2,12,4.6]}, {p:[12,19.4,12,22]},
                    {p:[2,12,4.6,12]}, {p:[19.4,12,22,12]},
                    {p:[5,5,6.9,6.9]}, {p:[17.1,17.1,19,19]},
                    {p:[19,5,17.1,6.9]}, {p:[6.9,17.1,5,19]}]
        case "menu":
            return [{p:[3,6,21,6]}, {p:[3,12,21,12]}, {p:[3,18,21,18]}]
        case "refresh":
            return [{p:[20,12,12,12], close:false},
                    {c:[12,12], r:8},
                    {p:[16.5,15.5,20,12,23.2,15.5]}]
        case "logout":
            return [{p:[9,4,4,4,4,20,9,20]}, {p:[11,12,20,12]}, {p:[16.5,8.5,20,12,16.5,15.5]}]
        case "restart":
            return [{c:[12,12], r:8}, {p:[12,4,12,12,17.5,8]}]
        case "stop":
            return [{c:[12,12], r:8}, {rect:[8.5,8.5,7,7]}]
        case "user":
            return [{c:[12,8], r:3.6}, {p:[4.5,21,5.5,17,8.5,15,15.5,15,18.5,17,19.5,21]}]
        case "lock":
            return [{rect:[4,10.5,16,11]}, {p:[7.5,10.5,7.5,7,9.5,4.5,14.5,4.5,16.5,7,16.5,10.5]}, {c:[12,16], r:1.4}]
        case "close":
            return [{p:[6,6,18,18]}, {p:[18,6,6,18]}]
        case "check":
            return [{p:[4,12.5,9.5,18,20,6]}]
        case "chevron":
            return [{p:[9,5,16,12,9,19]}]
        case "plus":
            return [{p:[12,5,12,19]}, {p:[5,12,19,12]}]
        case "server":
            return [{rect:[3,3,18,7]}, {rect:[3,14,18,7]}, {c:[7,6.5], r:0.9, fill:true}, {c:[7,17.5], r:0.9, fill:true}]
        case "search":
            return [{c:[10.5,10.5], r:6.5}, {p:[15.5,15.5,21,21]}]
        case "shield-alert":
            return [{p:[12,2.5,20,6,20,11,12,21.5,4,11,4,6,12,2.5], close:true},
                    {p:[12,8,12,13]}, {c:[12,16.2], r:0.9, fill:true}]
        case "database":
            return [{c:[12,6], r:0}, {p:[4,6,4,18,12,21,20,18,20,6], close:true},
                    {p:[4,12,12,15,20,12]}]
        case "wifi":
            return [{c:[12,18.5], r:1.2, fill:true}, {p:[7.5,14,9.5,12.5,14.5,12.5,16.5,14]},
                    {p:[4,10.5,7,8,10,7,14,7,17,8,20,10.5]}]
        default:
            return [{rect:[4,4,16,16]}]
        }
    }
}
