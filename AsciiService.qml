import QtQuick
import QtCore
import Quickshell
import Quickshell.Io
import Caelestia.Config
import qs.services
import qs.utils
import "."

// Samples the current wallpaper into a small RGB grid by running
// ascii_helper.py once per wallpaper, and stores the samples in AsciiStore
// for the desktop widget (AsciiWidget.qml) to render. Jobs run one at a time;
// a newer wallpaper or screen geometry replaces anything still queued.
Item {
    id: root

    readonly property string helperPath: Qt.resolvedUrl("ascii_helper.py").toString().replace("file://", "")

    Settings {
        id: cfg

        category: "Plugin_wallpaper-ascii"
    }

    // ---- Settings ----------------------------------------------------------
    // Read by id; the Plugins page rebuilds the plugin when they change, so
    // these are fresh on every load and mirrored into the store for the widget.

    function intSetting(key: string, fallback: int, minimum: int, maximum: int): int {
        const number = Number(cfg.value(key, fallback));
        if (!isFinite(number))
            return fallback;
        return Math.max(minimum, Math.min(maximum, Math.round(number)));
    }

    function boolSetting(key: string, fallback: bool): bool {
        return String(cfg.value(key, fallback)) !== "false";
    }

    function mirrorSettings(): void {
        AsciiStore.columns = root.intSetting("columns", 160, 40, 400);
        AsciiStore.fontFamily = String(cfg.value("font_family", ""));
        let ramp = String(cfg.value("ramp", "@%#*+=-:. "));
        ramp = ramp.replace(/[\r\n\t]/g, "");
        if (ramp.length < 2)
            ramp = "@%#*+=-:. ";
        AsciiStore.ramp = ramp;
        AsciiStore.invertRamp = root.boolSetting("invert_ramp", false);
        const mode = String(cfg.value("color_mode", "Original"));
        AsciiStore.colorMode = ["Original", "Mono", "1-bit"].includes(mode) ? mode : "Original";
        AsciiStore.monoColor = String(cfg.value("mono_color", ""));
        AsciiStore.threshold = root.intSetting("threshold", 50, 0, 100);
        AsciiStore.hideWallpaper = root.boolSetting("hide_wallpaper", true);
        // Font metrics, measured below; the probe's bindings are live by the
        // time this runs, and fall back to typical values if not.
        AsciiStore.cellWidthFactor = root.cellWidthFactor;
        AsciiStore.cellAspect = root.cellAspect;
    }

    // ---- Font metrics ------------------------------------------------------
    // Two rows of twenty characters at pixelSize 100. Font metrics scale
    // linearly with pixelSize, so the character width and the line height at
    // any size - and the row count for any screen - follow from these two
    // numbers alone, with no per-screen measuring.

    Text {
        id: probe

        font.family: root.fontFamilyName
        font.pixelSize: 100
        text: "00000000000000000000\n00000000000000000000"
        wrapMode: Text.NoWrap
    }

    readonly property string fontFamilyName: String(AsciiStore.fontFamily) !== "" ? AsciiStore.fontFamily : "monospace"
    readonly property real cellWidthFactor: probe.implicitWidth > 0 ? probe.implicitWidth / 2000 : 0.6
    readonly property real cellAspect: probe.implicitWidth > 0 && probe.implicitHeight > 0 ? probe.implicitHeight * 10 / probe.implicitWidth : 2.0

    // ---- Wallpaper ---------------------------------------------------------

    // Which image this screen shows: its own when per-screen wallpapers are
    // on and it has one, the shared wallpaper otherwise. Videos and animated
    // images have no stable frame to sample, so they are left alone; SVG is
    // left alone because the helper cannot decode it.
    function wallpaperFor(screen: var): string {
        if (Config.background.perScreenWallpapers && screen !== null) {
            const paths = Wallpapers.screenPaths;
            const own = paths ? paths[screen.name] ?? "" : "";
            if (own !== "")
                return own;
        }
        return Wallpapers.actualCurrent || "";
    }

    function sampleable(path: string): bool {
        if (path === "")
            return false;
        if (Images.isVideo(path) || Images.isAnimated(path))
            return false;
        const ext = path.split(".").pop().toLowerCase();
        return ["jpg", "jpeg", "png", "webp", "tif", "tiff", "bmp"].includes(ext);
    }

    // Screens the shell draws a desktop for, in the shell's own order - the
    // same filter the desktop background itself uses.
    function sampledScreens(): var {
        return Screens.screens.filter(screen => GlobalConfig.forScreen(screen.name).background.enabled);
    }

    // ---- Job queue ---------------------------------------------------------
    // Mirrors wallpaper-depth's service: one process at a time, newer jobs
    // for the same grid replace queued ones, a watchdog settles jobs that
    // Quickshell does not report an exit for.

    property var queue: []
    property var active: null
    // Grids a sampler run failed for. Retrying a failing job in a loop would
    // spawn processes forever; a new wallpaper or a settings change produces
    // a new key and gets a fresh attempt.
    property var failed: ({})
    property bool timedOut: false

    function lastLine(text: string): string {
        const lines = String(text || "").split("\n").map(line => line.trim()).filter(line => line.length > 0);
        return lines.length > 0 ? lines[lines.length - 1].slice(0, 300) : "";
    }

    // Works out what every screen needs right now, queues whatever is missing,
    // mirrors the wallpaper plan for the widget, and prunes samples nothing
    // wants any more. Called on load, on wallpaper changes, on screen changes
    // and after every job settles, so it is the only convergence point.
    function sync(): void {
        // The font probe is live; if it resolved after the first mirror, the
        // store carries fallback metrics until the next sync refreshes them.
        AsciiStore.cellWidthFactor = root.cellWidthFactor;
        AsciiStore.cellAspect = root.cellAspect;

        const plans = {};
        const desired = [];
        for (const screen of root.sampledScreens()) {
            const path = root.wallpaperFor(screen);
            if (!root.sampleable(path))
                continue;
            const dims = AsciiStore.gridFor(screen);
            if (dims === null)
                continue;
            plans[screen.name] = path;
            const key = AsciiStore.keyFor(path, dims.cols, dims.rows);
            if (!desired.some(job => job.key === key))
                desired.push({ key: key, path: path, cols: dims.cols, rows: dims.rows });
        }
        AsciiStore.setScreenWallpapers(plans);

        const keep = [];
        for (const job of desired) {
            keep.push(job.key);
            const inFlight = root.queue.some(item => item.key === job.key) || (root.active !== null && root.active.key === job.key);
            if (!inFlight && AsciiStore.grids[job.key] === undefined && root.failed[job.key] === undefined)
                root.enqueue(job);
        }
        AsciiStore.prune(keep.concat(root.active !== null ? [root.active.key] : []));
        root.pump();
    }

    function enqueue(job: var): void {
        const next = [];
        for (const item of root.queue) {
            if (item.key === job.key)
                continue;
            next.push(item);
        }
        next.push(job);
        root.queue = next;
        root.pump();
    }

    function pump(): void {
        if (root.active !== null || root.queue.length === 0)
            return;

        const job = root.queue[0];
        root.queue = root.queue.slice(1);
        root.active = job;
        root.timedOut = false;

        proc.command = ["python3", root.helperPath, "--wallpaper", job.path, "--cols", String(job.cols), "--rows", String(job.rows)];
        watchdog.interval = 30000;
        watchdog.restart();
        proc.running = true;
    }

    function finish(code: int, output: string, error: string): void {
        watchdog.stop();

        const job = root.active;
        root.active = null;
        if (!job || job.settled)
            return;

        job.settled = true;
        const exitCode = root.timedOut ? -1 : code;

        if (exitCode === 0) {
            let grid = null;
            try {
                grid = JSON.parse(output);
            } catch (parseError) {
                grid = null;
            }
            if (grid !== null && grid.w === job.cols && grid.h === job.rows && Array.isArray(grid.rgb) && grid.rgb.length === job.cols * job.rows * 3) {
                AsciiStore.setGrid(job.key, { w: grid.w, h: grid.h, rgb: grid.rgb });
                AsciiStore.message = "";
            } else {
                AsciiStore.message = qsTr("The wallpaper sampler returned an unexpected result.");
                root.failed[job.key] = true;
            }
        } else if (exitCode === 3) {
            AsciiStore.message = qsTr("Wallpaper ASCII needs python3 with Pillow installed.");
            root.failed[job.key] = true;
        } else {
            AsciiStore.message = root.lastLine(error) || root.lastLine(output) || qsTr("The wallpaper sampler failed.");
            root.failed[job.key] = true;
        }

        root.sync();
    }

    // A screen whose geometry changed wants a different grid; the widget
    // asks for a resample through the store instead of the service watching
    // every screen object for size changes.
    Connections {
        target: AsciiStore

        function onRefreshRequested(): void {
            refreshDebounce.restart();
        }
    }

    Connections {
        target: Wallpapers

        function onActualCurrentChanged(): void {
            wallpaperDebounce.restart();
        }

        function onScreenPathsChanged(): void {
            wallpaperDebounce.restart();
        }
    }

    Connections {
        target: Screens

        function onScreensChanged(): void {
            root.sync();
        }
    }

    Timer {
        id: wallpaperDebounce

        interval: 900
        onTriggered: root.sync()
    }

    Timer {
        id: refreshDebounce

        interval: 600
        onTriggered: root.sync()
    }

    Timer {
        id: watchdog

        onTriggered: {
            if (root.active === null)
                return;
            root.timedOut = true;
            proc.running = false;
            settleTimer.restart();
        }
    }

    // Quickshell does not always emit `exited` for a process we terminated, so
    // a killed job is settled here instead of leaving the queue stalled.
    Timer {
        id: settleTimer

        interval: 1500
        onTriggered: {
            if (root.active !== null)
                root.finish(-1, "", "");
        }
    }

    Process {
        id: proc

        stderr: StdioCollector {
            id: procError
        }
        stdout: StdioCollector {
            id: procOutput
        }

        onExited: (code) => root.finish(code, procOutput.text, procError.text)
    }

    Component.onCompleted: {
        root.failed = ({});
        root.mirrorSettings();
        root.sync();
    }
}