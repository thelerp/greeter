//@ pragma DropExpensiveFonts
// Minimal fallback greeter UI bundled with the backend so `greeter` can still
// boot and authenticate even if no themed frontend (e.g. mac) is installed.
import QtQuick
import Quickshell
import Quickshell.Wayland
import LerpGreeterBackend

ShellRoot {
    id: root

    GreeterBackend { id: backend }

    Component.onCompleted: {
        if ("watchFiles" in Quickshell) Quickshell.watchFiles = false;
    }

    Repeater {
        model: Quickshell.screens
        delegate: PanelWindow {
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: "#111216"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "lerp-greeter"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            FocusScope {
                anchors.fill: parent
                focus: true

                Column {
                    anchors.centerIn: parent
                    spacing: 12
                    width: 260

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: backend.activeDisplayName || "Sign In"
                        color: "white"
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        width: parent.width
                        height: 36
                        radius: 8
                        color: "#1e2028"
                        border.width: 1
                        border.color: "#3a3d4a"

                        TextInput {
                            anchors.fill: parent
                            anchors.margins: 8
                            color: "white"
                            echoMode: backend.echoInput ? TextInput.Normal : TextInput.Password
                            focus: true
                            text: backend.input
                            onTextEdited: backend.input = text
                            onAccepted: backend.submit()
                            Keys.onEscapePressed: if (backend.preview) backend.exitPreview(); else backend.cancelAuth()
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: backend.errorMessage || (backend.activeSession ? backend.activeSession.name : "")
                        color: backend.errorMessage ? "#ff6961" : "#9ea2b0"
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
