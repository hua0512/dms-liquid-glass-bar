import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common

// Prepares the clip that live video glass shows. The glass only needs the strip of the video behind
// the bar, so instead of playing the whole video a second time, ffmpeg cuts that strip out once
// (cropped, at the chosen frame rate, about one pixel per screen pixel) into a folder of small JPEG
// frames in ~/.cache, whose frames are then shown in step with the clock. Until it's ready, or
// without ffmpeg, the glass keeps the still frame.
// Only exists while live video glass is on and the wallpaper is a video, so turning either off also
// stops a cut in progress.
Item {
    id: strip
    visible: false

    // The glass window, and the plugin's root (which hands out turns to cut, see takeCut).
    property var win: null
    property var host: null

    // {path, mtime, w, h, ms, fps, rate, colorSpace} of the current video, from ffprobe; w and h are
    // as shown (after rotation), and `rate` is `fps` as ffprobe wrote it (like 24000/1001), to hand
    // back to ffmpeg exactly. `ms` isn't rounded: the clock wraps at it, so a fraction lost here
    // would add up with every loop.
    property var info: null
    // The clip to show: {file, key, path, starts, total, stack, across, fps, rect, sig}, or null (see
    // LiveVideoLayer.qml for how its pictures are laid out).
    property var clip: null
    readonly property bool ready: clip !== null && clip.path === path
    // What went wrong, if anything: noffmpeg, unreadable, toolong, toobig, diskfull or failed.
    property string problem: ""

    // Longer videos keep the still frame: their clip would be far too big.
    readonly property int maxMs: 10 * 60 * 1000
    // Above 30 frames a second only for videos up to this long, to keep the clip's size in check.
    readonly property int maxFastMs: 2 * 60 * 1000
    readonly property string path: win?.sourcePath ?? ""
    readonly property bool onBattery: win?.videoPausedOnBattery ?? false
    // The last cut that failed: not tried again until something changes.
    property string failedKey: ""

    onPathChanged: {
        clip = null;
        info = null;
        failedKey = "";
        problem = "";
        // A cut for the previous wallpaper is no use any more.
        cutter.abort();
        probe.start();
    }
    onHostChanged: noteClip()
    onClipChanged: noteClip()
    Component.onDestruction: {
        if (!host || !win)
            return;
        delete host.clipsInUse[win.modelData];
        host.releaseCut(win.modelData);
    }

    // The clip in use is never pruned.
    function noteClip() {
        if (host && win)
            host.clipsInUse[win.modelData] = clip?.file ?? "";
    }

    function fail(what, message) {
        problem = what;
        console.info("liquidGlassBar:", message + "; the glass keeps the still frame");
    }

    Process {
        id: probe
        property string forPath: ""

        function start() {
            if (running || !strip.path)
                return;
            forPath = strip.path;
            running = true;
        }

        // The first line is the file's mtime, then key=value lines from ffprobe.
        command: ["sh", "-c", 'command -v ffprobe >/dev/null && command -v ffmpeg >/dev/null || exit 127; stat -c %Y -- "$1" && ffprobe -v error -select_streams v:0 -show_entries stream=width,height,r_frame_rate,avg_frame_rate,color_space:stream_side_data=rotation:stream_tags=rotate:format=duration -of default=noprint_wrappers=1 -- "$1"', "sh", forPath]
        stdout: StdioCollector {
            id: probeOut
        }
        onExited: code => {
            if (forPath !== strip.path) {
                Qt.callLater(probe.start); // the wallpaper changed while probing
                return;
            }
            const info = code === 0 ? strip.parseInfo(probeOut.text) : null;
            if (code === 127) {
                strip.fail("noffmpeg", "live video glass needs ffmpeg, which isn't installed");
            } else if (!info) {
                strip.fail("unreadable", "can't read the video wallpaper");
            } else {
                if (info.ms > strip.maxMs)
                    strip.fail("toolong", "the video wallpaper is longer than 10 minutes, too long for the live video glass");
                strip.info = info;
            }
        }
    }

    function parseInfo(text) {
        const lines = text.trim().split("\n");
        // The first value of each key: ffprobe picks the order, and may add more lines.
        const kv = {};
        for (const line of lines.slice(1)) {
            const i = line.indexOf("=");
            const k = line.slice(0, i).trim();
            if (i > 0 && !(k in kv))
                kv[k] = line.slice(i + 1).trim();
        }
        // Only a plain fraction goes back to ffmpeg as the clip's frame rate.
        const rate = s => {
            const m = /^([1-9][0-9]{0,9})\/([1-9][0-9]{0,9})$/.exec(s ?? "");
            const v = m ? Number(m[1]) / Number(m[2]) : 0;
            return v > 0 && v <= 240 ? {
                "fps": v,
                "rate": m[0]
            } : null;
        };
        // The average frame rate: r_frame_rate can be a timebase like 1000/1.
        const r = rate(kv.avg_frame_rate) ?? rate(kv.r_frame_rate);
        const ms = Number(kv.duration) * 1000;
        // Phones store upright video sideways with a rotation. ffmpeg turns the picture before it
        // crops, and so does DMS's player, but ffprobe gives the size from before that.
        const turn = Math.round(Number(kv.rotation ?? kv["TAG:rotate"] ?? 0));
        const sideways = Math.abs(turn) % 180 === 90;
        const w = Number(kv.width), h = Number(kv.height);
        if (!(w > 0 && h > 0))
            return null;
        return {
            "path": path,
            "mtime": lines[0],
            "w": sideways ? h : w,
            "h": sideways ? w : h,
            "fps": r ? r.fps : 0,
            "rate": r ? r.rate : "",
            "ms": ms > 0 ? ms : 0,
            "colorSpace": kv.color_space ?? ""
        };
    }

    // The strip to cut: what the glass can show (win.liveArea), in video pixels, laid out
    // like DMS's video (crop, fit or stretch), snapped to 16 pixels so small geometry changes don't
    // need a new clip.
    readonly property var spec: {
        const v = info;
        // Nothing to cut before the bar has been seen at rest: the fingerprint needs it.
        if (!win || !host || !v || v.path !== path || v.ms > maxMs || !win.lastShown || win.screenW <= 0 || win.screenH <= 0)
            return null;
        const a = win.liveArea, screenW = win.screenW, screenH = win.screenH;
        const mode = SessionData.getMonitorWallpaperFillMode(win.screen?.name ?? "");
        let kx = screenW / v.w, ky = screenH / v.h; // output px per video px
        if (mode === "Fit" || mode === "PreserveAspectFit")
            kx = ky = Math.min(kx, ky);
        else if (mode !== "Stretch")
            kx = ky = Math.max(kx, ky);
        const ox = (screenW - v.w * kx) / 2, oy = (screenH - v.h * ky) / 2;
        const q = 16;
        const x0 = Math.max(0, Math.floor((a.x - ox) / kx / q) * q), y0 = Math.max(0, Math.floor((a.y - oy) / ky / q) * q);
        const x1 = Math.min(v.w, Math.ceil((a.x + a.width - ox) / kx / q) * q), y1 = Math.min(v.h, Math.ceil((a.y + a.height - oy) / ky / q) * q);
        const cw = Math.floor((x1 - x0) / 2) * 2, ch = Math.floor((y1 - y0) / 2) * 2;
        if (cw < 16 || ch < 16)
            return null;
        const scale = Math.min(1, kx * win.pxRatio, ky * win.pxRatio);
        const ow = Math.max(16, Math.round(cw * scale / 2) * 2), oh = Math.max(16, Math.round(ch * scale / 2) * 2);
        // Always an fps filter: without one, ffmpeg writes frames at the stream's nominal rate,
        // repeating frames of a variable-rate video. At the video's own rate it gets the exact
        // fraction from ffprobe, so it and the player agree. It comes before the scale, so frames
        // that are dropped are never scaled.
        const fast = v.fps > 0 && v.ms > 0 && v.ms <= maxFastMs;
        const maxFps = fast ? host.liveFps : Math.min(30, host.liveFps);
        const ownFps = v.fps > 0 && v.fps <= maxFps;
        const fps = ownFps ? v.fps : maxFps;
        const crop = "crop=" + cw + ":" + ch + ":" + x0 + ":" + y0;
        // JPEG decoders assume BT.601 colours, while HD video is usually BT.709. Untagged video gets
        // the matrix Qt's player would assume for it.
        const tagged = v.colorSpace !== "" && v.colorSpace !== "unknown";
        const matrix = (tagged ? "" : ":in_color_matrix=" + (v.h > 576 ? "bt709" : "bt601")) + ":out_color_matrix=bt601";
        // Only frames that look different from the last one kept: where a detail moved by a small
        // fraction of a pixel, or a patch of 8x8 pixels changed by a couple of grey levels. Being
        // compared with the frame on show, slow changes still come through, a small step at a time.
        const changed = "format=yuv420p,mpdecimate=hi=256:lo=128:frac=0.05";
        // Up to eight frames in each picture, as loading one picture for several frames costs less, but
        // at most 1.5 million pixels (6 MB decoded). Stacked along the short side, to stay within the
        // size a texture can have.
        const stack = Math.max(1, Math.min(8, Math.floor(1.5e6 / (ow * oh))));
        const across = oh > ow;
        const picture = "fps=" + (ownFps ? v.rate : fps) + ",scale=" + ow + ":" + oh + matrix + "," + changed + ",split[c][t];[t]scale=16:16[times];[c]tile=" + (across ? stack + "x1" : "1x" + stack);
        const sig = fingerprint(v, kx, ky, ox, oy, x0, y0, cw, ch);
        const filter = sig ? "[0:v]" + crop + ",split[a][b];[a]" + picture + "[clip];[b]" + sig.filter + "[sig]" : "[0:v]" + crop + "," + picture + "[clip]";
        return {
            "key": Qt.md5(JSON.stringify([v.path, v.mtime, filter, 8])),
            "filter": filter,
            "fps": fps,
            "rate": ownFps ? v.rate : fps + "/1",
            "total": Math.round(v.ms * fps / 1000),
            "stack": stack,
            "across": across,
            "rect": Qt.rect(ox + x0 * kx, oy + y0 * ky, cw * kx, ch * ky),
            "sig": sig
        };
    }

    // A tiny greyscale fingerprint of every video frame (at most 30 a second) in the gap between the
    // bar and the screen edge, to find which frame DMS shows (ClockCheck.qml), or null without a
    // usable gap. Along the bar the gap is snapped to 16 video pixels too, so the clip key stays put.
    function fingerprint(v, kx, ky, ox, oy, x0, y0, cw, ch) {
        const band = win.gapBand();
        if (!band || !(v.fps > 0))
            return null;
        const along = !win.barVertical, q = 16;
        let bx0 = Math.max(0, Math.ceil((band.x - ox) / kx) - x0), by0 = Math.max(0, Math.ceil((band.y - oy) / ky) - y0);
        let bx1 = Math.min(cw, Math.floor((band.x + band.width - ox) / kx) - x0), by1 = Math.min(ch, Math.floor((band.y + band.height - oy) / ky) - y0);
        if (along) {
            bx0 = Math.ceil(bx0 / q) * q;
            bx1 = Math.floor(bx1 / q) * q;
        } else {
            by0 = Math.ceil(by0 / q) * q;
            by1 = Math.floor(by1 / q) * q;
        }
        if ((along ? bx1 - bx0 : by1 - by0) < 96 || (along ? by1 - by0 : bx1 - bx0) < 2)
            return null;
        const w = along ? 96 : 2, h = along ? 2 : 96;
        const own = v.fps <= 30;
        const fps = own ? v.fps : 30;
        return {
            "filter": "fps=" + (own ? v.rate : 30) + ",format=gray,crop=" + (bx1 - bx0) + ":" + (by1 - by0) + ":" + bx0 + ":" + by0 + ",scale=" + w + ":" + h + ":flags=area",
            "w": w,
            "h": h,
            "fps": fps,
            // A fingerprint shows the video frame nearest its own start time.
            "phase": 0.5 * fps / v.fps,
            "rect": Qt.rect(ox + (x0 + bx0) * kx, oy + (y0 + by0) * ky, (bx1 - bx0) * kx, (by1 - by0) * ky)
        };
    }

    // The first clip starts soon; later changes (of the bar's size, say) wait until they settle.
    onSpecChanged: {
        debounce.interval = ready ? 1500 : 500;
        debounce.restart();
    }
    // No cutting while DMS holds the video still to save the battery.
    onOnBatteryChanged: debounce.restart()
    Timer {
        id: debounce
        onTriggered: strip.cut()
    }

    property bool waitingTurn: false
    Connections {
        target: strip.host
        function onCutFreed() {
            if (!strip.waitingTurn)
                return;
            strip.waitingTurn = false;
            strip.cut();
        }
    }

    function cut() {
        if (!spec || spec.key === clip?.key || spec.key === failedKey || onBattery)
            return;
        if (cutter.running) {
            if (cutter.spec?.key !== spec.key)
                cutter.abort(); // starts over once it has stopped
            return;
        }
        if (!host.takeCut(win.modelData)) {
            waitingTurn = true;
            return;
        }
        problem = "";
        cutter.spec = spec;
        cutter.forPath = path;
        cutter.aborted = false;
        cutter.running = true;
    }

    Process {
        id: cutter
        property var spec: null
        property string forPath: ""
        // Stopped on purpose (the wallpaper or the strip changed): not a failure.
        property bool aborted: false
        readonly property string out: spec ? strip.host.cacheDir + "/" + spec.key : ""
        // Backstops for a clip that grows too big (unknown duration, a very large strip): the cut
        // stops past this size (KiB, exit 3) or when the disk gets this full (KiB left, exit 4).
        readonly property int maxClipKb: 1024 * 1024
        readonly property int minFreeKb: 512 * 1024

        function abort() {
            if (!running)
                return;
            aborted = true;
            running = false;
        }

        // A few frames in each JPEG, so any frame can be shown almost directly, plus the number of the
        // video frame each one starts at (starts.txt). Reuses a clip already cut. Prints those
        // numbers, then "new" if it was cut just now. ffmpeg stops with this script, even if it is
        // killed outright.
        readonly property string script: [
            'out=$1 src=$2 fc=$3 n=$4 maxk=$5 minfree=$6 rate=$7 dir=${1%/*} made=',
            'mkdir -p "$dir" || exit 1',
            'find "$dir" -maxdepth 1 -name "*.part" -mmin +10 -exec rm -rf {} + 2>/dev/null',
            'if [ ! -d "$out" ]; then',
            '    command -v ffmpeg >/dev/null || exit 127',
            '    tmp="$out.$$.part"',
            '    trap \'rm -rf "$tmp"\' EXIT',
            '    trap \'exit 1\' TERM INT HUP',
            '    mkdir "$tmp" || exit 1',
            '    set -- -map "[clip]" -fps_mode passthrough -q:v 3 "$tmp/%04d.jpg" -map "[times]" -fps_mode passthrough -f framecrc "$tmp/times"',
            '    [ -n "$n" ] && set -- "$@" -map "[sig]" -f rawvideo "$tmp/sig.raw"',
            '    nice -n 10 ffmpeg -nostdin -v error -y -i "$src" -filter_complex "$fc" "$@" &',
            '    pid=$!',
            '    trap \'kill $pid 2>/dev/null; wait $pid; exit 1\' TERM INT HUP',
            // Once a second: stop ffmpeg and clean up if this script is gone, or stop it (leaving the
            // reason in $tmp/stop) if the clip or the disk is getting too full.
            '    (while kill -0 $pid 2>/dev/null; do',
            '        kill -0 $$ 2>/dev/null || { kill $pid; sleep 1; rm -rf "$tmp"; break; }',
            '        why=',
            '        [ "$(du -sk "$tmp" | cut -f1)" -gt "$maxk" ] && why=3',
            '        [ "$(df -Pk "$dir" | { read -r l; read -r a b c d l; echo "$d"; })" -lt "$minfree" ] && why=4',
            '        [ -n "$why" ] && { echo $why > "$tmp/stop"; kill $pid; break; }',
            '        sleep 1',
            '    done) >/dev/null 2>&1 &',
            '    wait $pid',
            '    st=$?',
            '    [ -f "$tmp/stop" ] && { read -r st < "$tmp/stop"; exit "${st:-1}"; }',
            '    [ "$st" -eq 0 ] || exit 1',
            '    if [ -n "$n" ]; then',
            '        od -An -v -tu1 -w"$n" "$tmp/sig.raw" > "$tmp/sig.txt" && rm -f "$tmp/sig.raw" || exit 1',
            '    fi',
            // Each line has a frame's time in units of the time base in the header ("#tb 0: 1/60").
            '    awk -v r="$rate" \'BEGIN { split(r, q, "/") } /^#tb/ { split($3, b, "/"); next } /^#/ { next } { split($0, f, ","); printf "%d ", f[3] * b[1] / b[2] * q[1] / q[2] + 0.5 }\' "$tmp/times" > "$tmp/starts.txt" && [ -s "$tmp/starts.txt" ] && rm -f "$tmp/times" || exit 1',
            '    mv -T "$tmp" "$out" 2>/dev/null || rm -rf "$tmp"',
            '    made=new',
            'fi',
            '[ -d "$out" ] || exit 1',
            'touch -c "$out"',
            'cat "$out/starts.txt" && echo',
            'echo "$made"'
        ].join("\n")
        command: ["sh", "-c", script, "sh", out, forPath, spec?.filter ?? "", spec?.sig ? String(spec.sig.w * spec.sig.h) : "", String(maxClipKb), String(minFreeKb), spec?.rate ?? ""]
        stdout: StdioCollector {
            id: cutterOut
        }
        onExited: code => {
            const stopped = aborted || forPath !== strip.path;
            const lines = cutterOut.text.split("\n");
            const starts = lines[0].trim().split(/\s+/).map(Number);
            aborted = false;
            if (!stopped) {
                if (code === 0 && starts[0] === 0 && starts.every(n => n >= 0)) {
                    strip.clip = {
                        "file": out,
                        "key": spec.key,
                        "path": forPath,
                        "starts": starts,
                        "total": Math.max(spec.total, starts[starts.length - 1] + 1),
                        "stack": spec.stack,
                        "across": spec.across,
                        "fps": spec.fps,
                        "rect": spec.rect,
                        "sig": spec.sig
                    };
                } else {
                    strip.failedKey = spec.key;
                    if (code === 3)
                        strip.fail("toobig", "the live video glass would take more than " + Math.round(maxClipKb / 1024) + " MB of disk");
                    else if (code === 4)
                        strip.fail("diskfull", "the disk is nearly full, so the live video glass stopped preparing");
                    else if (code === 127)
                        strip.fail("noffmpeg", "live video glass needs ffmpeg, which isn't installed");
                    else
                        strip.fail("failed", "ffmpeg couldn't prepare the live video glass");
                }
            }
            strip.host.releaseCut(strip.win.modelData);
            if (!stopped && lines[1] === "new")
                strip.host.pruneClips();
            // Whatever is wanted by now, if it isn't what was just cut.
            debounce.restart();
        }
    }
}
