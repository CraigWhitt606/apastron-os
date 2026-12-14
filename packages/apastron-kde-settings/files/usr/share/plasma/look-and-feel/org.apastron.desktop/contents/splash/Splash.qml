// ApastronOS startup splash: the logo fading in on Nebula purple.
import QtQuick

Rectangle {
    id: root
    color: "#140C26"

    property int stage

    Image {
        id: logo
        anchors.centerIn: parent
        source: "file:///usr/share/icons/hicolor/scalable/apps/apastron.svg"
        sourceSize.width: 160
        sourceSize.height: 160
        opacity: 0

        OpacityAnimator on opacity {
            from: 0
            to: 1
            duration: 700
            easing.type: Easing.InOutQuad
            running: true
        }
    }
}
