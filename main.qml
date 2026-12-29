import QtQuick
import Quickshell
import "."

// Wallpaper ASCII: samples the current wallpaper into a character grid and
// paints it on the desktop. The service does the sampling and keeps the grids
// in AsciiStore; AsciiWidget.qml - registered as a background widget in
// metadata.json - renders them.
Scope {
    id: root

    AsciiService {
        id: service
    }
}