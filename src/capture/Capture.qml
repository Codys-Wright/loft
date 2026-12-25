pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import "capturemodes.js" as Modes

// Capture and create (docs/FEATURES.md): the ⌘⇧5 selector, screenshots
// (area / window / screen / scrolling), area + screen
// recording (Recorder),
// text from screen (OCR + QR), the color picker, and what follows a capture
// — the floating thumbnail, annotate (satty), pins, GIF export and the
// recording editor (trim + zooms).
//
// Area selection happens on a frozen frame: every output is grabbed with
// loft-kwin shot first, then RegionOverlay shows the frames full-screen with a pixel
// loupe, and the selection is cropped out of the frozen PNG (ffmpeg) — so
// what you select is exactly what you saw.
//
// Settings: <state>/overrides/capture.json (CapturePage).
// Scrolling capture: select an area, then scroll it yourself; `loft capture
// scroll` grabs it a few times a second and stitches the frames by their
// overlap (cli/loft/stitch.py), ScrollCaptureHud shows the growing image
// beside the area with Auto / Cancel / Done. Auto (only when pressed):
// loft-pointer moves the pointer into the area and turns the wheel until the
// content ends; touching the mouse or any key stops it (ScrollCaptureHud).
// Scrolling goes down or sideways (scrollAxis: y | x, "auto" until the
// first scroll decides; the HUD's ↕ / ↔ and Options → Scroll Direction).
//
// IPC: capture toggle|area|screen|window|scrolling|scrollDone|scrollCancel|
//      scrollAuto|scrollStop|scrollAutoState|scrollAxis AXIS|scrollAxisState|
//      recordArea|recordScreen|text|color|annotateLast|pinLast|gifLast|
//      trimLast|editLast|edit PATH|unpinAll
//      camera toggle|on|off
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME")
    readonly property bool dev: Quickshell.env("LOFT_DEV") === "1"
    readonly property string tmp: `${Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"}/loft-capture`

    // ── Settings ────────────────────────────────────────────────────────
    readonly property alias cfg: cfg
    readonly property string screenshotDir: expand(cfg.screenshotDir)
    readonly property string recordingDir: expand(cfg.recordingDir)

    function expand(p) {
        return p.startsWith("~") ? home + p.slice(1) : p;
    }

    function pretty(p) {
        return p.startsWith(home) ? "~" + p.slice(home.length) : p;
    }

    // ── State ───────────────────────────────────────────────────────────
    property bool selectorOpen: false
    // Selector choice: shot | scroll | record | text | color, and
    // its target.
    property string mode: "shot"
    property string target: "area"

    // A countdown (selector timer) is running: seconds left.
    property int countdown: 0
    property var pendingCapture: null

    // Area selection in progress: what it's for (shot | record | text |
    // color) and the frozen frame of each output (name → png path).
    property string selecting: ""
    property var frozen: ({})
    // The output with the keyboard focus: the one the selection started on, or
    // another frozen one once that is unplugged ("": none is left).
    property string selectStart: ""
    readonly property string selectScreen: {
        const left = Quickshell.screens.map(s => s.name).filter(n => frozen[n]);
        return left.includes(selectStart) ? selectStart : left[0] ?? "";
    }
    onSelectScreenChanged: if (selecting !== "" && selectScreen === "")
        cancel()
    // Counts freeze() and cancel(): a grab that is no longer the latest is dropped.
    property int freezeSerial: 0

    // The floating thumbnail: { path, kind: "image" | "video", poster }.
    property var thumbnail: null
    // Pinned captures (always-on-top windows): [{ id, path, screen }].
    property var pins: []
    property int pinSerial: 0
    // A recording in the editor (trim + zooms): { path, duration, width,
    // height }.
    property var trimming: null
    // Its display: where it was opened, another only once that is unplugged.
    readonly property string trimScreen: Quickshell.screens.some(s => s.name === trimming?.screen) ? trimming.screen : Quickshell.screens[0]?.name ?? ""

    // Scrolling capture in progress: { screen, rect (screen-local logical),
    // out } — and what the helper reported: the stitched size, the kept
    // frames and where their rows go ([{path, sy, h, y}], for the preview).
    property var scrolling: null
    // The stitched image's size, and one frame's (the area's pixels).
    property int scrollWidth: 0
    property int scrollHeight: 0
    property int scrollFrameWidth: 0
    property int scrollFrameHeight: 0
    // y (down) | x (sideways) | auto (not decided yet: the first scroll
    // decides); segments are {path, sy, h, y} for y, {path, sx, w, x} for x.
    property string scrollAxis: "y"
    property int scrollFrames: 0
    property var scrollSegments: []
    property bool scrollFinishing: false
    // Auto Scroll: "" | starting | running (the pointer is in place, the
    // HUD guards it) | stopping; why it last stopped (end | stop | pointer |
    // timeout | limit | error | unavailable | done | cancel).
    property string scrollAuto: ""
    property string scrollAutoReason: ""
    // Briefly after the mouse stopped it, Auto ignores clicks: the click
    // was meant for the Stop button that just turned back into Auto.
    property bool scrollAutoCooling: false
    // Long-running post-processing (GIF export, trim) for the UI.
    property string busy: ""

    property bool cameraOn: false
    property string cameraScreen: ""
    onCameraOnChanged: if (cameraOn)
        cameraScreen = screenFocused?.name ?? ""
    // Published by CameraView: unavailable (no QtMultimedia) | none (no
    // device) | starting | live | error; the device and the choices.
    property string cameraState: "unavailable"
    property string cameraName: ""
    property string cameraError: ""
    property var cameraDevices: []

    // Last finished captures, for the IPC follow-ups.
    property string lastImage: ""
    property string lastVideo: ""

    readonly property var screenFocused: Quickshell.screens.find(s => s.name === (Compositor.focusedWorkspace?.output ?? "")) ?? Quickshell.screens[0] ?? null

    property string lastStamp: ""

    function stamp() {
        lastStamp = Modes.nextStamp(Qt.formatDateTime(new Date(), "yyyy-MM-dd_HH-mm-ss"), lastStamp);
        return lastStamp;
    }

    // ── Entry points ────────────────────────────────────────────────────
    function toggleSelector() {
        selectorOpen ? closeSelector() : openSelector();
    }

    function openSelector() {
        if (selecting !== "" || countdown > 0)
            return;
        mode = Modes.saved(cfg.lastMode);
        target = cfg.lastTarget;
        selectorOpen = true;
    }

    function closeSelector() {
        selectorOpen = false;
    }

    // Run the selector's current choice (the Capture button / Enter).
    function captureSelected() {
        cfg.lastMode = mode;
        cfg.lastTarget = target;
        capture(mode, mode === "text" || mode === "color" || mode === "scroll" ? "area" : target, cfg.timer);
    }

    // mode: shot | scroll | record | text | color; target: area |
    // window | screen.
    // Which capture kinds the enabled feature modules allow.
    function allowed(kind) {
        return kind === "color" ? Features.on("colorPicker") : kind === "text" ? Features.on("ocr") : Features.on("capture");
    }

    function capture(kind, where, delay) {
        if (!allowed(kind) || selecting !== "" || scrolling !== null)
            return;
        if (kind === "record" && Recorder.active) {
            Recorder.stop();
            return;
        }
        selectorOpen = false;
        thumbnailHide.restart();
        pendingCapture = {
            kind: kind,
            where: where
        };
        countdown = delay > 0 ? delay : 0;
        if (countdown > 0)
            tick.restart();
        else
            // Let the selector / thumbnail unmap before grabbing the screen.
            settle.restart();
    }

    function cancel() {
        freezeSerial++;
        tick.stop();
        settle.stop();
        countdown = 0;
        pendingCapture = null;
        selecting = "";
        dropFrames(frozen);
        frozen = {};
    }

    Timer {
        id: tick
        interval: 1000
        repeat: true
        onTriggered: {
            root.countdown--;
            if (root.countdown <= 0) {
                stop();
                settle.restart();
            }
        }
    }

    Timer {
        id: settle
        interval: 180
        onTriggered: root.run()
    }

    Timer {
        id: thumbnailHide
        interval: 1
        onTriggered: root.thumbnail = null
    }

    function run() {
        const p = pendingCapture;
        pendingCapture = null;
        if (!p || selecting !== "") // the overlay is up since this was asked
            return;
        if (p.where === "area")
            freeze(p.kind);
        else if (p.kind === "record" && p.where === "window")
            recordWindow();
        else if (p.kind === "record")
            Recorder.start({
                output: screenFocused?.name ?? ""
            });
        else if (p.where === "window")
            shootWindow();
        else
            shootScreen();
    }

    // The focused window on its own (KWin's stream_window,
    // which follows the window as it moves).
    function recordWindow() {
        const w = Compositor.focusedWindow;
        const uuid = w ? KWin.uuid(w.id) : "";
        if (uuid === "") {
            failed("No window to record", "Focus a window first");
            return;
        }
        Recorder.start({
            window: uuid
        });
    }

    // ── Screenshots ─────────────────────────────────────────────────────
    function newShotPath() {
        return `${screenshotDir}/Screenshot_${stamp()}.png`;
    }

    function shootScreen() {
        const out = newShotPath();
        const name = screenFocused?.name ?? "";
        Compositor.shutter();
        // KWin's ScreenShot2, via loft-kwin.
        const argv = KWin.screenshotArgv(name, out, cfg.showPointer);
        exec(argv, (code, _out, err) => code === 0 ? shotDone(out) : failed("Screenshot failed", err));
    }

    function shootWindow() {
        const w = Compositor.focusedWindow;
        if (!w) {
            failed("No window to capture", "Focus a window first");
            return;
        }
        const out = newShotPath();
        Compositor.shutter();
        // The compositor writes the file (and copies it); screenshotTaken(path) follows.
        exec(["mkdir", "-p", screenshotDir], () => Compositor.screenshotWindow(w.id, out, cfg.showPointer, cfg.copyToClipboard));
    }

    // A finished image capture of ours (a window's comes via screenshotTaken).
    function shotDone(path) {
        if (cfg.copyToClipboard)
            exec(["sh", "-c", 'wl-copy --type image/png < "$1"', "sh", path]);
        // The island's shutter flash + our thumbnail listen to this.
        Compositor.screenshotTaken(path);
    }

    Connections {
        target: Compositor
        function onScreenshotTaken(path) {
            if (path === "")
                return;
            root.lastImage = path;
            if (root.cfg.annotateAfter)
                root.annotate(path);
            else if (root.cfg.showThumbnail)
                root.thumbnail = {
                    path: path,
                    kind: "image",
                    poster: path
                };
        }
    }

    // ── Area selection on frozen frames ─────────────────────────────────
    function freeze(kind) {
        const serial = ++freezeSerial;
        const shots = {};
        const cmds = [];
        for (const s of Quickshell.screens) {
            const f = `${tmp}/frozen-${s.name}-${Date.now()}.png`;
            shots[s.name] = f;
            const name = s.name.replace(/'/g, "");
            // Only a picture wants the pointer in it: not colors, text or a preview.
            const pointer = kind === "shot" && cfg.showPointer ? " --pointer" : "";
            cmds.push(`'${KWin.bin}' shot screen '${name}' '${f}'${pointer}`);
        }
        exec(["sh", "-c", `rm -f "$1"/frozen-*.png; mkdir -p "$1" && ${cmds.join(" && ")}`, "sh", tmp], (code, _out, err) => {
            if (serial !== root.freezeSerial || code !== 0)
                root.dropFrames(shots);
            if (serial !== root.freezeSerial)
                return;
            if (code !== 0) {
                failed("Couldn't capture the screen", err);
                return;
            }
            root.frozen = shots;
            root.selectStart = root.screenFocused?.name ?? "";
            root.selecting = kind;
        });
    }

    // The frames are whole screens, in memory (the runtime folder).
    function dropFrames(frames) {
        const files = Object.values(frames);
        if (files.length > 0)
            exec(["rm", "-f"].concat(files));
    }

    // From RegionOverlay: rect in the screen's logical coords, px = the same
    // rect in the frozen image's pixels; color = the picked pixel (#rrggbb).
    function selected(screen, rect, px, color) {
        const kind = selecting;
        const frames = frozen;
        const src = frames[screen.name] ?? "";
        const done = () => dropFrames(frames);
        selecting = "";
        if (kind === "color") {
            pickedColor(color);
        } else if (kind === "record") {
            const geo = `${Math.round(screen.x + rect.x)},${Math.round(screen.y + rect.y)} ${Math.round(rect.width)}x${Math.round(rect.height)}`;
            Recorder.start({
                geometry: geo,
                scale: screen.devicePixelRatio ?? 1
            });
        } else if (kind === "scroll") {
            startScroll(screen, rect);
        } else if (kind === "text") {
            const out = `${tmp}/ocr-${Date.now()}.png`;
            crop(src, px, out, () => recognize(out), done);
        } else {
            const out = newShotPath();
            Compositor.shutter();
            crop(src, px, out, () => root.shotDone(out), done);
        }
        if (["color", "record", "scroll"].includes(kind)) // else once it is cropped
            done();
        frozen = {};
    }

    function crop(src, px, out, then, done) {
        // Even sizes aren't needed for PNG; clamp to at least 1 px.
        const w = Math.max(1, Math.round(px.width)), h = Math.max(1, Math.round(px.height));
        exec(["sh", "-c", 'mkdir -p "$(dirname "$2")" && ffmpeg -v error -y -i "$1" -vf "crop=$3:$4:$5:$6" -frames:v 1 -update 1 "$2"', "sh", src, out, `${w}`, `${h}`, `${Math.round(px.x)}`, `${Math.round(px.y)}`], (code, _o, err) => {
            done();
            if (code === 0)
                then();
            else
                failed("Capture failed", err);
        });
    }

    // ── Scrolling capture ───────────────────────────────────────────────
    function startScroll(screen, rect) {
        const r = Qt.rect(Math.round(rect.x), Math.round(rect.y), Math.round(rect.width), Math.round(rect.height));
        const geo = `${Math.round(screen.x + r.x)},${Math.round(screen.y + r.y)} ${r.width}x${r.height}`;
        scrollWidth = 0;
        scrollHeight = 0;
        scrollFrameWidth = 0;
        scrollFrameHeight = 0;
        scrollAxis = cfg.scrollDirection === "x" || cfg.scrollDirection === "y" ? cfg.scrollDirection : "auto";
        scrollFrames = 0;
        scrollSegments = [];
        scrollFinishing = false;
        scrollAuto = "";
        scrollAutoReason = "";
        scrolling = {
            screen: screen.name,
            rect: r,
            out: newShotPath()
        };
        scrollProc.command = ["loft", "capture", "scroll", "--geometry", geo, "--out", scrolling.out, "--work", `${tmp}/scroll-${Date.now()}`, "--axis", scrollAxis];
        scrollProc.running = true;
    }

    function scrollDone() {
        if (!scrolling || scrollFinishing)
            return;
        scrollFinishing = true;
        scrollProc.write("done\n");
    }

    function scrollCancel() {
        if (!scrolling)
            return;
        if (scrollProc.running)
            scrollProc.write("cancel\n");
        scrolling = null;
        scrollAuto = "";
    }

    // Auto Scroll, from the HUD's Auto button (gx, gy: where the pointer
    // was, global logical — it goes back there afterwards) or IPC.
    function scrollAutoStart(gx, gy) {
        if (!scrolling || scrollFinishing || scrollAuto !== "" || scrollAutoCooling || !scrollProc.running)
            return;
        scrollAuto = "starting";
        scrollAutoReason = "";
        const at = Number.isFinite(gx) && Number.isFinite(gy) ? ` ${Math.round(gx)} ${Math.round(gy)}` : "";
        scrollProc.write(`auto${at}\n`);
    }

    // Scroll direction for this capture (and the next ones): y | x | auto.
    // Anything already stitched the other way starts over from the last
    // frame.
    function scrollSetAxis(axis) {
        if (!scrolling || scrollFinishing || !["y", "x", "auto"].includes(axis))
            return;
        cfg.scrollDirection = axis;
        if (axis === scrollAxis)
            return;
        scrollAxis = axis;
        scrollProc.write(`axis ${axis}\n`);
    }

    // byPointer: the user moved the mouse (leave the pointer there).
    function scrollAutoStop(byPointer) {
        if (scrollAuto !== "starting" && scrollAuto !== "running")
            return;
        scrollAuto = "stopping";
        scrollProc.write(byPointer ? "abort\n" : "stop\n");
    }

    Timer {
        id: autoCooldown
        interval: 1200
        onTriggered: root.scrollAutoCooling = false
    }

    Process {
        id: scrollProc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                let e;
                try {
                    e = JSON.parse(line);
                } catch (_) {
                    return;
                }
                if (e.event === "frame") {
                    root.scrollAxis = e.axis ?? "y";
                    root.scrollWidth = e.width;
                    root.scrollHeight = e.height;
                    root.scrollFrameWidth = e.frameWidth ?? e.width;
                    root.scrollFrameHeight = e.frameHeight;
                    root.scrollFrames = e.frames;
                    root.scrollSegments = e.segments;
                } else if (e.event === "axis") {
                    root.scrollAxis = e.axis;
                } else if (e.event === "auto") {
                    if (e.state === "stopped") {
                        root.scrollAuto = "";
                        root.scrollAutoReason = e.reason ?? "";
                        if (e.reason === "pointer") {
                            root.scrollAutoCooling = true;
                            autoCooldown.restart();
                        }
                        if (e.reason === "error" || e.reason === "unavailable")
                            root.failed("Auto Scroll failed", e.message);
                    } else if (e.state === "stopping" || root.scrollAuto !== "stopping") {
                        root.scrollAuto = e.state;
                    }
                } else if (e.event === "done") {
                    root.scrollAuto = "";
                    root.scrolling = null;
                    root.shotDone(e.path);
                } else if (e.event === "error") {
                    root.scrollAuto = "";
                    root.scrolling = null;
                    root.failed("Scrolling capture failed", e.message);
                }
            }
        }
        stderr: StdioCollector {
            id: scrollErr
        }
        onExited: code => {
            root.scrollAuto = "";
            if (root.scrolling) {
                root.scrolling = null;
                if (code !== 0)
                    root.failed("Scrolling capture failed", scrollErr.text);
            }
        }
    }

    // ── Text from screen (QR first, then OCR) ───────────────────────────
    function recognize(png) {
        exec(["sh", "-c", 'zbarimg -q --raw "$1" 2>/dev/null', "sh", png], (code, out) => {
            const qr = out.trim();
            if (code === 0 && qr !== "") {
                root.copied(qr, "QR code copied", "qr");
                root.exec(["rm", "-f", png]);
                return;
            }
            root.exec(["tesseract", png, "-", "-l", root.cfg.ocrLanguage || "eng"], (c, text, err) => {
                root.exec(["rm", "-f", png]);
                const t = text.replace(/\f/g, "").replace(/\n{3,}/g, "\n\n").trim();
                if (c !== 0)
                    root.failed("Text recognition failed", err);
                else if (t === "")
                    root.failed("No text found", "Try a larger or sharper selection");
                else
                    root.copied(t, "Text copied", "ocr");
            });
        });
    }

    // Last recognized text, for the banner's body and tests.
    property string lastText: ""

    function copied(text, summary, kind) {
        lastText = text;
        exec(["wl-copy", "--", text]);
        Notifications.show({
            appName: kind === "qr" ? "QR Code" : "Text from Screen",
            appIcon: kind === "qr" ? "view-barcode-qr" : "edit-select-text",
            summary: summary,
            body: text.replace(/\s+/g, " "),
            image: "",
            actions: []
        });
    }

    // ── Color picker ────────────────────────────────────────────────────
    readonly property var colorFormats: [
        {
            value: "hex",
            label: "HEX  #7aa2f7"
        },
        {
            value: "rgb",
            label: "RGB  rgb(122, 162, 247)"
        },
        {
            value: "hsl",
            label: "HSL  hsl(221, 89%, 72%)"
        },
        {
            value: "qml",
            label: "QML  Qt.rgba(0.478, …)"
        }
    ]

    function formatColor(hex, fmt) {
        const c = Qt.color(hex);
        const r = Math.round(c.r * 255), g = Math.round(c.g * 255), b = Math.round(c.b * 255);
        switch (fmt) {
        case "rgb":
            return `rgb(${r}, ${g}, ${b})`;
        case "hsl":
            {
                const max = Math.max(c.r, c.g, c.b), min = Math.min(c.r, c.g, c.b);
                const l = (max + min) / 2;
                const d = max - min;
                let h = 0, s = 0;
                if (d > 0) {
                    s = d / (1 - Math.abs(2 * l - 1));
                    if (max === c.r)
                        h = ((c.g - c.b) / d) % 6;
                    else if (max === c.g)
                        h = (c.b - c.r) / d + 2;
                    else
                        h = (c.r - c.g) / d + 4;
                    h = Math.round(h * 60);
                    if (h < 0)
                        h += 360;
                }
                return `hsl(${h}, ${Math.round(s * 100)}%, ${Math.round(l * 100)}%)`;
            }
        case "qml":
            return `Qt.rgba(${c.r.toFixed(3)}, ${c.g.toFixed(3)}, ${c.b.toFixed(3)}, 1)`;
        default:
            return hex.toLowerCase();
        }
    }

    property string lastColor: ""

    function pickedColor(hex) {
        if (!hex)
            return;
        lastColor = hex;
        cfg.recentColors = [hex].concat(cfg.recentColors.filter(c => c !== hex)).slice(0, 10);
        copyColor(hex);
    }

    function copyColor(hex) {
        const text = formatColor(hex, cfg.colorFormat);
        exec(["wl-copy", "--", text]);
        Notifications.show({
            appName: "Color Picker",
            appIcon: "color-select",
            summary: `${text} copied`,
            body: cfg.colorFormat === "hex" ? formatColor(hex, "rgb") : hex,
            image: "",
            actions: []
        });
    }

    // ── Follow-ups ──────────────────────────────────────────────────────
    function annotate(path) {
        thumbnail = null;
        // satty saves over the capture (Ctrl+S) and copies with wl-copy.
        Quickshell.execDetached(["satty", "--filename", path, "--output-filename", path, "--copy-command", "wl-copy", "--early-exit"]);
    }

    function pin(path) {
        thumbnail = null;
        pinSerial++;
        pins = pins.concat([
            {
                id: pinSerial,
                path: path,
                screen: screenFocused?.name ?? ""
            }
        ]);
    }

    function unpin(id) {
        pins = pins.filter(p => p.id !== id);
    }

    function open(path) {
        Quickshell.execDetached(["xdg-open", path]);
    }

    function trash(path) {
        thumbnail = null;
        exec(["sh", "-c", 'gio trash "$1" 2>/dev/null || rm -f "$1"', "sh", path]);
    }

    // A recording finished (Recorder): thumbnail with a poster frame.
    function recordingDone(path) {
        lastVideo = path;
        if (!cfg.showThumbnail)
            return;
        const poster = `${tmp}/poster-${Date.now()}.png`;
        exec(["sh", "-c", 'mkdir -p "$(dirname "$2")" && ffmpeg -v error -y -i "$1" -frames:v 1 -update 1 "$2"', "sh", path, poster], code => {
            root.thumbnail = {
                path: path,
                kind: "video",
                poster: code === 0 ? poster : ""
            };
        });
    }

    Connections {
        target: Recorder
        function onFinished(path, ok) {
            if (ok)
                root.recordingDone(path);
        }
    }

    function exportGif(path) {
        busy = "Exporting GIF…";
        const fps = cfg.gifFps, width = cfg.gifWidth;
        exec(["sh", "-c", Modes.exportScript, "sh", path.replace(/\.[^./]+$/, ""), "gif", "-i", path, "-vf", `fps=${fps},scale='min(${width},iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4`, "-loop", "0"], (code, out, err) => {
            root.busy = "";
            if (code !== 0) {
                root.failed("GIF export failed", err);
                return;
            }
            Notifications.show({
                appName: "Screen Recording",
                appIcon: "image-gif",
                summary: "GIF exported",
                body: root.pretty(out),
                image: "",
                actions: []
            });
        });
    }

    // Open the recording editor (CaptureTrim): trim, and zoom segments.
    function startTrim(path) {
        thumbnail = null;
        exec(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height:format=duration", "-of", "json", path], (code, out) => {
            let d = 0, w = 0, h = 0;
            try {
                const j = JSON.parse(out);
                d = parseFloat(j.format.duration);
                w = j.streams[0]?.width ?? 0;
                h = j.streams[0]?.height ?? 0;
            } catch (_) {}
            if (code !== 0 || !(d > 0)) {
                root.failed("Can't read the recording", path);
                return;
            }
            root.trimming = {
                path: path,
                screen: root.screenFocused?.name ?? "",
                duration: d,
                width: w,
                height: h
            };
        });
    }

    // Auto zoom: segments where the recording shows local activity (the
    // pointer, clicks that change the UI, typing) — `loft capture zoom auto`.
    // cb(segments | null).
    property bool zoomAnalyzing: false
    function autoZoom(path, cb) {
        zoomAnalyzing = true;
        exec(["loft", "capture", "zoom", "auto", path], (code, out, err) => {
            root.zoomAnalyzing = false;
            if (root.trimming?.path !== path)
                return; // closed, or another recording by now
            let segs = null;
            try {
                segs = code === 0 ? JSON.parse(out).segments : null;
            } catch (_) {}
            if (segs === null)
                root.failed("Auto zoom failed", err);
            cb(segs);
        });
    }

    // Export the edit: zoom segments (source seconds) and the trim range go
    // into a new "<name>-zoomed.mp4"; without segments it's a plain trim.
    function exportEdit(path, start, end, duration, segments) {
        if (!segments || segments.length === 0) {
            trim(path, start, end);
            return;
        }
        trimming = null;
        busy = "Exporting zooms…";
        const args = ["loft", "capture", "zoom", "render", path, "--segments", JSON.stringify(segments)];
        if (start > 0.01)
            args.push("--start", start.toFixed(3));
        if (end < duration - 0.01)
            args.push("--end", end.toFixed(3));
        exec(args, (code, out, err) => {
            root.busy = "";
            let r = null;
            try {
                r = code === 0 ? JSON.parse(out) : null;
            } catch (_) {}
            if (!r) {
                root.failed("Export failed", err);
                return;
            }
            root.lastZoomExport = r.path;
            root.recordingDone(r.path);
        });
    }
    property string lastZoomExport: ""

    // Cut [start, end] seconds into "<name>-trimmed.<ext>", -trimmed-2 … for
    // another clip (re-encodes video for a frame-exact start; audio tracks are
    // kept).
    function trim(path, start, end) {
        trimming = null;
        const [, base, ext] = /^(.*?)(?:\.([^./]+))?$/.exec(path);
        busy = "Trimming…";
        exec(["sh", "-c", Modes.exportScript, "sh", `${base}-trimmed`, ext ?? "mp4", "-ss", start.toFixed(3), "-to", end.toFixed(3), "-i", path, "-map", "0", "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-c:a", "copy"], (code, out, err) => {
            root.busy = "";
            if (code !== 0) {
                root.failed("Trim failed", err);
                return;
            }
            root.recordingDone(out);
        });
    }

    function failed(summary, detail) {
        console.warn(`Capture: ${summary}: ${detail ?? ""}`);
        Notifications.show({
            appName: "Capture",
            appIcon: "dialog-warning",
            summary: summary,
            body: (detail ?? "").trim().split("\n").slice(-1)[0] ?? "",
            image: "",
            actions: []
        });
    }

    // ── Process helper ──────────────────────────────────────────────────
    // exec(argv, cb(code, stdout, stderr)) — one Process per job.
    function exec(argv, cb) {
        const job = jobComponent.createObject(root, {
            command: argv,
            callback: cb ?? null
        });
        job.running = true;
    }

    Component {
        id: jobComponent
        Process {
            id: job
            property var callback: null
            stdout: StdioCollector {
                id: out
            }
            stderr: StdioCollector {
                id: err
            }
            onExited: code => {
                if (job.callback)
                    job.callback(code, out.text, err.text);
                job.destroy();
            }
        }
    }

    // ── Recorder + settings plumbing ────────────────────────────────────
    Binding {
        target: Recorder
        property: "dir"
        value: root.recordingDir
    }
    Binding {
        target: Recorder
        property: "audio"
        value: root.cfg.audio
    }

    ConfigFile {
        file: `${Settings.stateDir}/overrides/capture.json`

        JsonAdapter {
            id: cfg

            property string screenshotDir: "~/Pictures/Screenshots"
            property string recordingDir: "~/Videos/Recordings"
            // Selector defaults (remembered).
            property string lastMode: "shot"
            property string lastTarget: "area"
            property int timer: 0 // seconds: 0, 3, 10
            property bool copyToClipboard: true
            property bool showThumbnail: true
            property bool annotateAfter: false
            property bool showPointer: false
            // Recording audio: none | system | mic | both (separate tracks).
            property string audio: "none"
            property int gifFps: 15
            property int gifWidth: 960
            property string ocrLanguage: "eng"
            // Color picker: hex | rgb | hsl | qml.
            property string colorFormat: "hex"
            // Scrolling capture direction: auto (the first scroll decides) |
            // y (down) | x (sideways).
            property string scrollDirection: "auto"
            property list<string> recentColors: []
            // Camera mirror: circle | rounded; size in px; mirrored.
            property string cameraShape: "circle"
            property int cameraSize: 220
            property bool cameraMirror: true
            property string cameraDevice: "" // id; "" = system default
        }
    }

    // ── IPC ─────────────────────────────────────────────────────────────
    IpcHandler {
        target: "capture"

        function toggle(): void {
            if (Features.on("capture"))
                root.toggleSelector();
        }
        function area(): void {
            root.capture("shot", "area", 0);
        }
        function screen(): void {
            root.capture("shot", "screen", 0);
        }
        function window(): void {
            root.capture("shot", "window", 0);
        }
        function scrolling(): void {
            root.capture("scroll", "area", 0);
        }
        function scrollDone(): void {
            root.scrollDone();
        }
        function scrollCancel(): void {
            root.scrollCancel();
        }
        function scrollHeight(): int {
            return root.scrollHeight;
        }
        // Auto Scroll without a place to put the pointer back.
        function scrollAuto(): void {
            root.scrollAutoStart(NaN, NaN);
        }
        function scrollStop(): void {
            root.scrollAutoStop(false);
        }
        function scrollAutoState(): string {
            return `${root.scrollAuto || "off"} ${root.scrollAutoReason}`.trim();
        }
        // y | x | auto, during a scrolling capture.
        function scrollAxis(axis: string): void {
            root.scrollSetAxis(axis);
        }
        function scrollAxisState(): string {
            return root.scrolling ? root.scrollAxis : "";
        }
        function scrollWidth(): int {
            return root.scrollWidth;
        }
        function recordArea(): void {
            root.capture("record", "area", 0);
        }
        function recordScreen(): void {
            root.capture("record", "screen", 0);
        }
        // The focused window.
        function recordWindow(): void {
            root.capture("record", "window", 0);
        }
        function text(): void {
            root.capture("text", "area", 0);
        }
        function color(): void {
            root.capture("color", "area", 0);
        }
        function cancel(): void {
            root.cancel();
            root.scrollCancel();
            root.selectorOpen = false;
        }
        function annotateLast(): void {
            if (root.lastImage)
                root.annotate(root.lastImage);
        }
        function pinLast(): void {
            if (root.lastImage)
                root.pin(root.lastImage);
        }
        function gifLast(): void {
            if (root.lastVideo)
                root.exportGif(root.lastVideo);
        }
        function trimLast(): void {
            if (root.lastVideo)
                root.startTrim(root.lastVideo);
        }
        function editLast(): void {
            if (root.lastVideo)
                root.startTrim(root.lastVideo);
        }
        // Open any video in the recording editor (trim + zooms).
        function edit(path: string): void {
            root.startTrim(path);
        }
        function lastZoomExport(): string {
            return root.lastZoomExport;
        }
        function unpinAll(): void {
            root.pins = [];
        }
        function lastText(): string {
            return root.lastText;
        }
        function lastColor(): string {
            return root.lastColor;
        }

        // Tests (LOFT_DEV=1 only): finish the open area selection with a
        // fixed rect / pick a fixed pixel, since slurp-style dragging needs
        // real pointer input.
        function testSelect(): void {
            if (root.dev)
                root.testRequested("select");
        }
        function testPick(): void {
            if (root.dev)
                root.testRequested("pick");
        }
        function testHover(): void {
            if (root.dev)
                root.testRequested("hover");
        }
    }

    signal testRequested(string what)

    IpcHandler {
        target: "camera"

        function toggle(): void {
            root.cameraOn = !root.cameraOn && Features.on("camera");
        }
        function on(): void {
            root.cameraOn = Features.on("camera");
        }
        function off(): void {
            root.cameraOn = false;
        }
    }
}
