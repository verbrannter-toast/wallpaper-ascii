pragma Singleton

import QtQuick

// State shared between the plugin's service (which samples wallpapers through
// ascii_helper.py) and the desktop widget (which renders the samples). The
// service and the widget are separate component trees - the widget is loaded
// by the shell's background-widget registry, the service by the plugin loader
// - so everything they exchange lives here. A settings change rebuilds the
// plugin, and the widget reads its settings from this store rather than from
// Settings itself, which keeps both sides on the same values.
//
// This file is declared in qmldir, so it must not import qs.* (a qmldir module
// compiles in a strict context where those do not resolve).
QtObject {
    id: root

    // ---- Settings mirror, written by AsciiService on every plugin load ----

    property int columns: 160
    property string fontFamily: ""
    property string ramp: "@%#*+=-:. "
    property bool invertRamp: false
    // "Original" tints each character, "Mono" paints the ramp with one colour,
    // "1-bit" keeps two characters and a brightness cut.
    property string colorMode: "Original"
    property string monoColor: ""
    property int threshold: 50
    property bool hideWallpaper: true

    // ---- Font metrics, measured by AsciiService ----
    // Character width per font pixelSize unit, and line height per character
    // width. The fallbacks match a typical monospace font, so the art still
    // lays out if the probe could not measure the font yet.
    property real cellWidthFactor: 0.6
    property real cellAspect: 2.0

    // ---- Wallpaper each screen shows ----
    // Screen name -> image path, resolved by the service with the shell's own
    // rules (per-screen wallpapers when on, the shared one otherwise). The
    // widget looks its screen up here so both sides sample the same image.
    property var screenWallpapers: ({})

    // ---- Sampled grids ----
    // "<wallpaper>|<cols>|<rows>" -> { w, h, rgb: flat [r,g,b,...] }.
    // keyed by geometry as well as path: a screen resize changes the grid the
    // art needs, and the old sample is pruned once nothing wants it.
    property var grids: ({})
    property int revision: 0

    // ---- Health ----
    // Empty while everything is fine; otherwise a short reason the art is not
    // showing, which the widget displays instead of leaving a blank desktop.
    property string message: ""

    signal refreshRequested()

    function requestRefresh(): void {
        root.refreshRequested();
    }

    function keyFor(path: string, cols: int, rows: int): string {
        return `${path}|${cols}|${rows}`;
    }

    function setGrid(key: string, grid: var): void {
        const next = Object.assign({}, root.grids);
        next[key] = grid;
        root.grids = next;
        root.revision++;
    }

    function setScreenWallpapers(plans: var): void {
        root.screenWallpapers = plans;
    }

    // Drops every grid nothing asks for any more, so changing the wallpaper
    // or the resolution does not pile samples up.
    function prune(keep: var): void {
        const next = {};
        let changed = false;
        for (const key of Object.keys(root.grids)) {
            if (keep.indexOf(key) !== -1) {
                next[key] = root.grids[key];
            } else {
                changed = true;
            }
        }
        if (changed) {
            root.grids = next;
            root.revision++;
        }
    }

    // The grid a screen needs: `columns` wide, as many rows as fit the screen
    // height at the font's own line height. Used by both the service (to know
    // what to sample) and the widget (to know what to render), so they can
    // never disagree about the geometry.
    function gridFor(screen: var): var {
        if (screen === null || screen.width <= 0 || screen.height <= 0)
            return null;
        const cols = Math.max(8, Math.min(600, root.columns));
        const rows = Math.max(1, Math.floor(screen.height * cols / (screen.width * root.cellAspect)));
        return { cols: cols, rows: rows };
    }
}