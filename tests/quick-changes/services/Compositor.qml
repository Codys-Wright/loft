pragma Singleton
import QtQuick
import Quickshell

Singleton {
    readonly property bool kde: true
    signal keyboardLayoutsChanged
}
