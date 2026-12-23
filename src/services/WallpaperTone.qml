pragma Singleton

import QtQml
import QtQuick
import Quickshell
import Quickshell.Io
import "../components/glass.js" as Glass

// How bright the wallpaper is, per screen: under the menu bar (so the
// transparent bar picks light or dark text, Theme.barTextFor) and overall
// (what glass surfaces show through, Theme.glassBackdrop).
//
// The image the screen shows (Vibes.wallpaperFor) is scaled and cropped the
// way the wallpaper layer does it (fill, around Vibes.focusFor), then ffmpeg averages the
// strip under the bar into 64 columns and the whole screen into a 64x36 grid
// (what a glass surface has behind it, GlassBackdrop). Sampled
// once per (image, screen size) and cached; the gradient fallback is read
// from the theme. No ffmpeg: unknown, and the bar follows the theme.
Singleton {
    id: root

    // Menu bar height the strip is measured for (Bar.qml's barHeight).
    property int barHeight: 30

    // screen name → { top: color, mean: color, topLuminance, meanLuminance, columns: [color],
    //                 grid: { cols, rows, levels: [0..1] } (glass.js level) }
    property var tones: ({})
    // "<path>|<w>x<h>" → the same, so switching back costs nothing.
    property var cache: ({})

    function firstScreen() {
        return Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "";
    }

    function toneOf(screen) {
        return tones[screen || firstScreen()] ?? null;
    }

    // Relative luminance (0..1) of the strip under the bar; -1 = unknown.
    function barLuminance(screen) {
        return toneOf(screen)?.topLuminance ?? -1;
    }

    // Mean color of the whole wallpaper, or null when unknown.
    function meanColor(screen) {
        return toneOf(screen)?.mean ?? null;
    }

    function luminance(c) {
        const lin = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
    }

    function setTone(screen, tone) {
        const t = Object.assign({}, tones);
        t[screen] = tone;
        tones = t;
    }

    function toneFromColors(top, mean, columns, grid) {
        return {
            top: top,
            mean: mean,
            topLuminance: luminance(top),
            meanLuminance: luminance(mean),
            columns: columns,
            grid: grid
        };
    }

    // ── sampling ────────────────────────────────────────────────────────
    property var queue: []
    property var job: null

    // The compositor's blur, in device pixels (glass.js kwinBlur; 0: none).
    // The grid is blurred too, a quarter less to be safe, for what glass
    // really has behind it.
    property real blurSigma: 0
    FileView {
        path: Compositor.session === "kwin" ? `${Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"}/kwinrc` : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.blurSigma = Glass.kwinBlur(text())
        onLoadFailed: root.blurSigma = Compositor.session === "kwin" ? Glass.kwinBlur("") : 0
    }

    function request(screen, path, w, h, focus, sigma) {
        if (w <= 0 || h <= 0)
            return;
        if (!path) {
            // The gradient fallback (background/Wallpaper.qml): top stop
            // under the bar, the middle stop as the overall color.
            const g = Theme.wallpaperGradient;
            const top = Qt.color(g[0] ?? Theme.bg);
            const stops = (g.length > 0 ? g : [Theme.bg]).map(c => Qt.color(c));
            setTone(screen, toneFromColors(top, Qt.color(g[1] ?? g[0] ?? Theme.bg), [top], {
                cols: 1,
                rows: stops.length,
                levels: stops.map(c => Glass.level(c.r, c.g, c.b))
            }));
            return;
        }
        const file = path.startsWith("file://") ? path.slice(7) : path;
        const f = focus ?? [0.5, 0.5];
        // On the 64 column grid.
        const s = (sigma * 64 / w).toFixed(2);
        const key = `${file}|${w}x${h}|${f[0]},${f[1]}|${s}`;
        if (cache[key]) {
            setTone(screen, cache[key]);
            return;
        }
        // The old image's grid says nothing about the new one.
        if (tones[screen]?.grid)
            setTone(screen, Object.assign({}, tones[screen], { grid: null }));
        queue = queue.filter(j => j.screen !== screen).concat([
            {
                screen,
                file,
                key,
                w,
                h,
                fx: f[0],
                fy: f[1],
                sigma: s
            }
        ]);
        next();
    }

    function next() {
        if (job !== null || queue.length === 0)
            return;
        job = queue[0];
        queue = queue.slice(1);
        // A 320 px wide stand-in for the screen keeps it cheap.
        const sw = 320;
        const sh = Math.max(2, Math.round(sw * job.h / job.w));
        const bh = Math.max(1, Math.round(root.barHeight * sw / job.w));
        sampler.command = ["sh", "-c", 'ffmpeg -v error -nostdin -i "$1" -frames:v 1 -filter_complex "[0:v]scale=$2:$3:force_original_aspect_ratio=increase,crop=$2:$3:min(max(in_w*$5-out_w/2\\,0)\\,in_w-out_w):min(max(in_h*$6-out_h/2\\,0)\\,in_h-out_h),split[a][b];[a]crop=$2:$4:0:0,scale=64:1:flags=area[top];[b]scale=64:36:flags=area,format=gbrp,gblur=sigma=$7[all];[top][all]vstack,format=rgb24" -f rawvideo - | od -An -v -tu1', "sh", job.file, String(sw), String(sh), String(bh), String(job.fx), String(job.fy), job.sigma];
        sampler.running = true;
    }

    function finish(text) {
        const j = job;
        job = null;
        const v = text.trim().split(/\s+/).filter(s => s !== "").map(Number);
        if (j && v.length >= 64 * 37 * 3) {
            const px = i => Qt.rgba(v[i * 3] / 255, v[i * 3 + 1] / 255, v[i * 3 + 2] / 255, 1);
            const avg = list => {
                let r = 0, g = 0, b = 0;
                for (const c of list) {
                    r += c.r;
                    g += c.g;
                    b += c.b;
                }
                return Qt.rgba(r / list.length, g / list.length, b / list.length, 1);
            };
            const columns = [], all = [], levels = [];
            for (let i = 0; i < 64; i += 4)
                columns.push(avg([px(i), px(i + 1), px(i + 2), px(i + 3)]));
            for (let i = 64; i < 64 * 37; i++) {
                all.push(px(i));
                levels.push(Glass.level(v[i * 3] / 255, v[i * 3 + 1] / 255, v[i * 3 + 2] / 255));
            }
            const tone = toneFromColors(avg(columns), avg(all), columns, {
                cols: 64,
                rows: 36,
                levels: levels
            });
            const c = Object.assign({}, cache);
            c[j.key] = tone;
            cache = c;
            setTone(j.screen, tone);
        } else if (j) {
            console.warn(`WallpaperTone: could not sample ${j.file}`);
        }
        next();
    }

    Process {
        id: sampler
        stdout: StdioCollector {
            onStreamFinished: root.finish(text)
        }
    }

    // One watcher per screen: re-sample when its wallpaper or size changes.
    Instantiator {
        model: Quickshell.screens
        delegate: QtObject {
            required property ShellScreen modelData
            readonly property string source: Vibes.wallpaperFor(modelData.name)
            readonly property var focus: Vibes.focusFor(source)
            readonly property string key: `${source}|${modelData.width}x${modelData.height}|${Theme.wallpaperGradient}|${focus}|${sigma}`
            // Blur is in device pixels.
            readonly property real sigma: 0.75 * root.blurSigma / Math.max(1, modelData.devicePixelRatio)
            onKeyChanged: root.request(modelData.name, source, modelData.width, modelData.height, focus, sigma)
            Component.onCompleted: root.request(modelData.name, source, modelData.width, modelData.height, focus, sigma)
        }
    }
}
