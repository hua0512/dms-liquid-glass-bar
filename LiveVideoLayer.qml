import QtQuick

// The moving picture behind the bar for live video glass: the frames of a small clip cut from the
// video wallpaper (one JPEG per frame), stretched over the area they were cut from. Nothing plays
// by itself: each frame is picked from the plugin's clock of where DMS's own player is, so the glass
// can't drift from that clock. The next few frames are decoded ahead of time, off the UI thread, so
// each one is ready when it's due even while the shell loads other pictures.
// Only exists while live video glass plays, and for a short while after it pauses.
Item {
    id: videoLayer

    // Folder of the clip's frames (0001.jpg, ...), their number and frame rate.
    property string folder: ""
    property int frameCount: 0
    property real fps: 24
    // Advance only while DMS plays its video and the bar is on screen.
    property bool play: false
    // The glass window, whose position() says where DMS's player is now (ms, or null).
    property var clock: null

    // The frame due now, and the picture on show (they differ only while that frame is decoding).
    property int frame: -1
    property Image current: null
    readonly property bool playing: play && frameCount > 0
    readonly property string folderUrl: folder ? "file://" + folder.split('/').map(s => encodeURIComponent(s)).join('/') + "/" : ""
    // Frames kept ready: the one due now and those after it.
    readonly property int ahead: 4

    // Show the frame for the clock's position, get the next ones ready, and wake up when the next
    // one is due.
    function showFrame() {
        const pos = clock ? clock.position() : null;
        if (pos === null || frameCount <= 0 || !folderUrl)
            return;
        const f = Math.round(pos * fps / 1000);
        frame = (f % frameCount + frameCount) % frameCount;
        tick.interval = Math.max(1, Math.ceil((f + 0.5) * 1000 / fps - pos));
        flip();
        load();
    }

    // How many frames ago a picture was due, or -1 if it isn't one of the last few (it's still to
    // come, or belongs to another clip or part of the video).
    function age(img) {
        if (!img || img.frame < 0 || img.folderUrl !== folderUrl)
            return -1;
        const n = (frame - img.frame + frameCount) % frameCount;
        return n === 0 || n <= Math.min(8, frameCount / 2) ? n : -1;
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
        if (current)
            shown = true;
    }

    // Decodes the frames due next into the pictures no longer needed. One that is still decoding is
    // left to finish: dropping it for being late could go on forever on a slow machine.
    function load() {
        const wanted = [];
        for (let i = 0; i < Math.min(ahead, frameCount); i++)
            wanted.push((frame + i) % frameCount);
        const free = [];
        for (let i = 0; i < pictures.count; i++) {
            const img = pictures.itemAt(i);
            if (!img)
                continue;
            const at = img.folderUrl === folderUrl ? wanted.indexOf(img.frame) : -1;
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

    // Deferred: a new clip changes several of these at once.
    onPlayChanged: Qt.callLater(showFrame)
    onClockChanged: Qt.callLater(showFrame)
    onFolderChanged: Qt.callLater(showFrame)
    onFrameCountChanged: Qt.callLater(showFrame)
    onFpsChanged: Qt.callLater(showFrame)

    Timer {
        id: tick
        repeat: true
        running: videoLayer.playing
        onTriggered: videoLayer.showFrame()
    }

    Repeater {
        id: pictures
        // One more than are kept ready, for the picture on show while the frame due is decoding.
        model: videoLayer.ahead + 1

        Image {
            id: picture
            property string folderUrl: ""
            property int frame: -1

            function show(url, n) {
                folderUrl = url;
                frame = n;
                source = url + String(n + 1).padStart(4, "0") + ".jpg";
            }

            anchors.fill: parent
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
