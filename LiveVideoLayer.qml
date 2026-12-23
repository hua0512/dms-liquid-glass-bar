import QtQuick

// The moving picture behind the bar for live video glass: a small clip cut from the video wallpaper
// (see VideoStrip.qml), stretched over the area it was cut from. Nothing plays by itself: each frame
// is picked from the plugin's clock of where DMS's own player is, so the glass can't drift from that
// clock. The clip only has the frames that look different from the one before, so where little moves
// little is redrawn. The next frames are decoded ahead of time, off the UI thread, so each one is
// ready when it's due even while the shell loads other pictures.
// Only exists while live video glass plays, and for a short while after it pauses.
Item {
    id: videoLayer
    clip: true

    // The clip to show, or null: {file: folder of its pictures (0001.jpg, ...), stack: frames in each
    // picture, across: whether they lie side by side instead of below each other, starts: the video
    // frame each clip frame is shown from, total: the video's length in frames, fps: of the video
    // frames counted here}.
    property var source: null
    // Advance only while DMS plays its video and the bar is on screen.
    property bool play: false
    // Most frames to show in a second.
    property real maxFps: 1000
    // The glass window, whose position() says where DMS's player is now (ms, or null).
    property var clock: null

    readonly property var starts: source?.starts ?? []
    readonly property int stack: source?.stack ?? 1
    readonly property int pictureCount: Math.ceil(starts.length / stack)
    readonly property bool playing: play && starts.length > 0
    readonly property string folderUrl: source ? "file://" + source.file.split('/').map(s => encodeURIComponent(s)).join('/') + "/" : ""
    // Pictures kept ready: the one with the frame due now and those after it.
    readonly property int ahead: stack > 1 ? 2 : 4

    // The clip frame due now, the picture on show, and which of its frames (the last two only fall
    // behind while the picture due is decoding).
    property int frame: -1
    property Image current: null
    property int row: 0

    // The last clip frame that starts at or before video frame `f`.
    function frameAt(f) {
        let lo = 0, hi = starts.length - 1;
        while (lo < hi) {
            const mid = (lo + hi + 1) >> 1;
            if (starts[mid] <= f)
                lo = mid;
            else
                hi = mid - 1;
        }
        return lo;
    }

    // Show the frame for the clock's position, get the next ones ready, and wake up when the next
    // one is due.
    function showFrame() {
        const pos = clock ? clock.position() : null;
        if (pos === null || starts.length === 0)
            return;
        const total = source.total, step = Math.max(1, Math.ceil(source.fps / maxFps - 0.01));
        const at = Math.round(pos * source.fps / 1000 / step) * step;
        const f = (at % total + total) % total;
        frame = frameAt(f);
        const next = frame + 1 < starts.length ? Math.ceil(starts[frame + 1] / step) * step : total;
        // At least every quarter of a second, as the clock can be corrected at any time.
        tick.interval = Math.max(1, Math.min(250, Math.ceil((at - f + next - step / 2) * 1000 / source.fps - pos)));
        flip();
        load();
    }

    // How many pictures ago this one was due, or -1 if it isn't one of the last few (it's still to
    // come, or belongs to another clip or part of the video).
    function age(img) {
        if (!img || img.number < 0 || img.folderUrl !== folderUrl)
            return -1;
        const n = (Math.floor(frame / stack) - img.number + pictureCount) % pictureCount;
        return n === 0 || n <= Math.min(8, pictureCount / 2) ? n : -1;
    }

    // Shows the newest decoded frame that is due. That can be a slightly late one, so the glass
    // keeps moving when decoding can't keep up.
    function flip() {
        let best = current, bestAge = age(current);
        for (let i = 0; i < pictures.count; i++) {
            const img = pictures.itemAt(i);
            if (img?.status !== Image.Ready)
                continue;
            const a = age(img);
            if (a >= 0 && (bestAge < 0 || a < bestAge)) {
                best = img;
                bestAge = a;
            }
        }
        if (best !== current)
            current = best;
        if (bestAge >= 0)
            row = bestAge === 0 ? frame % stack : stack - 1;
        if (current)
            shown = true;
    }

    // Decodes the pictures due next into the ones no longer needed. One that is still decoding is
    // left to finish: dropping it for being late could go on forever on a slow machine.
    function load() {
        const wanted = [];
        for (let i = 0; i < Math.min(ahead, pictureCount); i++)
            wanted.push((Math.floor(frame / stack) + i) % pictureCount);
        const free = [];
        for (let i = 0; i < pictures.count; i++) {
            const img = pictures.itemAt(i);
            if (!img)
                continue;
            const at = img.folderUrl === folderUrl ? wanted.indexOf(img.number) : -1;
            if (at >= 0)
                wanted.splice(at, 1);
            else if (img !== current && img.status !== Image.Loading)
                free.push(img);
        }
        for (let i = 0; i < wanted.length && i < free.length; i++)
            free[i].show(folderUrl, wanted[i]);
    }

    // Fades in over the still frame once there's a frame to show, like DMS's own video does.
    opacity: shown ? 1 : 0
    property bool shown: false
    Behavior on opacity {
        NumberAnimation {
            duration: 300
            easing.type: Easing.OutCubic
        }
    }

    onPlayChanged: Qt.callLater(showFrame)
    onClockChanged: Qt.callLater(showFrame)
    onSourceChanged: Qt.callLater(showFrame)
    onMaxFpsChanged: Qt.callLater(showFrame)

    Timer {
        id: tick
        repeat: true
        running: videoLayer.playing
        onTriggered: videoLayer.showFrame()
    }

    Repeater {
        id: pictures
        // One more than are kept ready, for the picture on show while the one due is decoding.
        model: videoLayer.ahead + 1

        Image {
            id: picture
            property string folderUrl: ""
            property int number: -1
            // As when it was loaded: a new clip can lay its pictures out differently.
            property int stack: 1
            property bool across: false

            function show(url, n) {
                folderUrl = url;
                number = n;
                stack = videoLayer.stack;
                across = videoLayer.source.across;
                source = url + String(n + 1).padStart(4, "0") + ".jpg";
            }

            width: videoLayer.width * (across ? stack : 1)
            height: videoLayer.height * (across ? 1 : stack)
            x: across ? -Math.min(videoLayer.row, stack - 1) * videoLayer.width : 0
            y: across ? 0 : -Math.min(videoLayer.row, stack - 1) * videoLayer.height
            visible: videoLayer.current === picture
            asynchronous: true
            cache: false
            smooth: true
            onStatusChanged: {
                if (status === Image.Ready)
                    videoLayer.flip();
            }
        }
    }
}
