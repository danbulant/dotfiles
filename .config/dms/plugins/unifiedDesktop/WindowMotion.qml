import QtQuick

// Moves the way the compositor moves windows, so that what sits beside one stays beside it.
NumberAnimation {
    required property var desk

    duration: desk.windowMotion.duration
    easing.type: Easing.BezierSpline
    easing.bezierCurve: desk.windowMotion.curve
}
