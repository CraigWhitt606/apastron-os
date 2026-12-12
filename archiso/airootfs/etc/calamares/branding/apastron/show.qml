import QtQuick 2.15
import calamares.slideshow 1.0

Presentation {
    id: presentation
    Timer {
        interval: 9000; running: presentation.activatedInCalamares; repeat: true
        onTriggered: presentation.goToNextSlide()
    }
    function onActivate() {}
    function onLeave() {}

    Slide {
        Text { anchors.centerIn: parent; width: parent.width * 0.8; wrapMode: Text.WordWrap
               horizontalAlignment: Text.AlignHCenter; color: "#e6e6e6"; font.pixelSize: 22
               text: "Installing ApastronOS.\nYour graphics driver is detected and installed automatically." }
    }
    Slide {
        Text { anchors.centerIn: parent; width: parent.width * 0.8; wrapMode: Text.WordWrap
               horizontalAlignment: Text.AlignHCenter; color: "#e6e6e6"; font.pixelSize: 22
               text: "Every update takes a snapshot first.\nIf something breaks, pick an older snapshot in the boot menu." }
    }
    Slide {
        Text { anchors.centerIn: parent; width: parent.width * 0.8; wrapMode: Text.WordWrap
               horizontalAlignment: Text.AlignHCenter; color: "#e6e6e6"; font.pixelSize: 22
               text: "Update with 'sudo apastron-update'.\nOnly snapshots that passed testing are offered." }
    }
}
