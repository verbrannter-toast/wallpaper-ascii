pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import "."

// Desktop background widget: paints a sampled wallpaper grid as monospace
// characters. Registered as a background widget in metadata.json with a low
// z, so it sits above the wallpaper layer and below the desktop icons.
//
// The rendering is deliberately cheap: one Text item per screen (never one
// item per character), a font whose glyph cache holds only the ramp's
// characters, and no image of the wallpaper loaded into the scene at all -
// the sampling happens in a helper process that exits after printing the
// grid, and the grid itself is a few dozen kilobytes of numbers.
Item {
    id: root

    // Context the shell injects when it loads the widget (see Background.qml).
    property var screen
    property var background

    // ---- What to show ------------------------------------------------------

    readonly property string wallpaperPath: AsciiStore.screenWallpapers[root.screen?.name ?? ""] ?? ""
    readonly property var dims: AsciiStore.gridFor(root.screen ?? null)
    readonly property string gridKey: root.dims !== null && root.wallpaperPath !== "" ? AsciiStore.keyFor(root.wallpaperPath, root.dims.cols, root.dims.rows) : ""
    readonly property var grid: {
        // The revision bumps whenever the store's grids change; without it
        // this binding would not re-run when a sample lands.
        AsciiStore.revision;
        root.gridKey === "" ? null : AsciiStore.grids[root.gridKey] ?? null;
    }

    // Font size that makes `cols` characters exactly fill the screen width.
    // The service measured the font's character width per pixelSize unit, so
    // this needs no further measuring; a tenth of a pixel of rounding never
    // shows.
    readonly property real fontSize: root.dims !== null && root.screen !== null && root.screen.width > 0 && AsciiStore.cellWidthFactor > 0 ? Math.round(root.screen.width / (root.dims.cols * AsciiStore.cellWidthFactor) * 10) / 10 : 0

    readonly property string ramp: AsciiStore.ramp.length >= 2 ? AsciiStore.ramp : "@%#*+=-:. "

    readonly property bool hasMonoColor: /^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.test(AsciiStore.monoColor)
    readonly property color monoColor: root.hasMonoColor ? AsciiStore.monoColor : Colours.palette.m3onSurface

    // The shell reveals a new wallpaper behind an animated shape mask; waiting
    // for that to finish keeps the art from popping in half way through.
    property bool settled: false

    readonly property bool previewing: Wallpapers.previewing
    readonly property bool editingIcons: ContextMenuStore.editMode

    readonly property bool shown: root.grid !== null && !root.previewing && !root.editingIcons && root.settled

    onWallpaperPathChanged: {
        root.settled = false;
        settleTimer.restart();
    }
    Component.onCompleted: settleTimer.restart()

    Timer {
        id: settleTimer

        interval: 2600
        onTriggered: root.settled = true
    }

    // A geometry change (resolution switch, hotplug) leaves the old sample
    // keyed under the old grid; ask the service to resample instead of
    // showing nothing for the new geometry.
    onGridChanged: {
        if (root.grid === null && root.wallpaperPath !== "")
            refreshTimer.restart();
    }
    Timer {
        id: refreshTimer

        interval: 600
        onTriggered: AsciiStore.requestRefresh()
    }

    // ---- Building the art --------------------------------------------------

    // One flat list of channel values, row by row, straight from the helper.
    function luminanceAt(rgb: var, index: int): real {
        const p = index * 3;
        return rgb[p] * 0.299 + rgb[p + 1] * 0.587 + rgb[p + 2] * 0.114;
    }

    // The ramp character for a brightness: index 0 is the darkest, the last
    // the lightest. Array.from keeps characters whole even when the ramp
    // contains something outside the basic plane.
    function rampCharAt(lum: real, chars: var): string {
        const last = chars.length - 1;
        let index = Math.round(lum * last / 255);
        if (AsciiStore.invertRamp)
            index = last - index;
        return chars[Math.max(0, Math.min(last, index))];
    }

    readonly property string artText: root.grid === null ? "" : root.buildText()

    function buildText(): string {
        const grid = root.grid;
        const cols = grid.w;
        const rows = grid.h;
        const rgb = grid.rgb;
        const chars = Array.from(root.ramp);
        const last = chars.length - 1;
        const parts = [];

        if (AsciiStore.colorMode === "1-bit") {
            // Two characters: everything at or above the cut is the light one.
            const dark = AsciiStore.invertRamp ? chars[last] : chars[0];
            const light = AsciiStore.invertRamp ? chars[0] : chars[last];
            const cut = AsciiStore.threshold * 2.55;
            for (let row = 0; row < rows; row++) {
                let line = "";
                for (let col = 0; col < cols; col++) {
                    const lum = root.luminanceAt(rgb, row * cols + col);
                    line += lum >= cut ? light : dark;
                }
                parts.push(row < rows - 1 ? line + "\n" : line);
            }
            return parts.join("");
        }

        if (AsciiStore.colorMode === "Mono") {
            // The full ramp, one colour for all of it.
            for (let row = 0; row < rows; row++) {
                let line = "";
                for (let col = 0; col < cols; col++) {
                    const lum = root.luminanceAt(rgb, row * cols + col);
                    line += root.rampCharAt(lum, chars);
                }
                parts.push(row < rows - 1 ? line + "\n" : line);
            }
            return parts.join("");
        }

        // Original: rich text, one colour run per stretch of near-equal
        // colour. A run keeps growing while a cell's colour stays close to
        // the run's (within a small distance per channel), which merges the
        // noise of a photograph into a few dozen runs per screen instead of
        // one tag per character; the drift inside a run is a few shades and
        // invisible at character size. Spaces become &#160; so the monospace
        // grid does not collapse, and the characters that mean something in
        // HTML are escaped.
        const entities = { "&": "&amp;", "<": "&lt;", ">": "&gt;", " ": "&#160;" };
        const tolerance = 24;
        let runR = -1, runG = -1, runB = -1;
        let run = "";
        const flush = () => {
            if (run === "")
                return;
            parts.push(`<font color="#${root.hex2(runR)}${root.hex2(runG)}${root.hex2(runB)}">${run}</font>`);
            run = "";
        };
        for (let row = 0; row < rows; row++) {
            for (let col = 0; col < cols; col++) {
                const index = row * cols + col;
                const p = index * 3;
                const r = rgb[p];
                const g = rgb[p + 1];
                const b = rgb[p + 2];
                const lum = r * 0.299 + g * 0.587 + b * 0.114;
                const ch = root.rampCharAt(lum, chars);
                const escaped = entities[ch] ?? ch;
                const close = runR >= 0 && Math.abs(r - runR) + Math.abs(g - runG) + Math.abs(b - runB) <= tolerance;
                if (close) {
                    run += escaped;
                } else {
                    flush();
                    runR = r;
                    runG = g;
                    runB = b;
                    run = escaped;
                }
            }
            flush();
            parts.push(row < rows - 1 ? "<br/>" : "");
        }
        return parts.join("");
    }

    // Two hex digits of a channel value (the buckets are 4..252).
    function hex2(value: int): string {
        const hex = value.toString(16);
        return hex.length < 2 ? `0${hex}` : hex;
    }

    // ---- Painting ----------------------------------------------------------

    // Opaque backdrop so the real wallpaper does not show through the gaps
    // between characters. Off lets the wallpaper behind the gaps show - the
    // shell's own when it draws one, otherwise whatever the desktop shows.
    Rectangle {
        id: backdrop

        anchors.fill: parent
        visible: root.shown && AsciiStore.hideWallpaper
        color: Colours.palette.m3background
    }

    Text {
        id: art

        anchors.fill: parent
        visible: root.shown
        font.family: AsciiStore.fontFamily !== "" ? AsciiStore.fontFamily : "monospace"
        font.pixelSize: root.fontSize
        // Only the original-colour mode needs rich text; plain text keeps
        // spaces and is the cheaper layout.
        textFormat: AsciiStore.colorMode === "Original" ? Text.RichText : Text.PlainText
        text: root.artText
        wrapMode: Text.NoWrap
        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignTop
        // Used by Mono and 1-bit; Original colours every character itself.
        color: root.monoColor
    }

    // A short reason the art is not showing, so a missing Pillow or an
    // undecodable wallpaper does not leave a silently blank desktop.
    Text {
        id: note

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 48
        visible: !root.previewing && !root.editingIcons && root.grid === null && AsciiStore.message !== ""
        text: AsciiStore.message
        color: Colours.palette.m3onSurfaceVariant
        font.pixelSize: 13
        opacity: 0.85
    }
}