import QtQuick
import Quickshell
import Quickshell.Io

// Checks the live video glass clock against the screen. The guess the clock starts from can be
// off by a tenth of a second or more, because a plugin can't see when DMS's own player starts.
//
// The screenshots are taken by `grim`, in its own process. Quickshell's ScreencopyView can't be
// used here: on niri every screen copy binds the output a second time, niri then reports each of
// the shell's windows as entering that binding, and Qt takes it for a screen of its own. That
// left dangling screens in every window of the shell and crashed it now and then.
Item {
    id: check
    visible: false

    // The glass window: beginClockCheck(), endClockCheck(), refundClockCheck(), clockPositionAt(t),
    // correctClock(), videoInfo, screen, modelData.
    property var clock: null
    // Folder of the current clip, which holds the fingerprints.
    property string folder: ""

    // The clip folder has a tiny greyscale fingerprint of the video (sig.txt: one line per frame,
    // at up to 30 frames a second) for the wallpaper in the gap between the glass and the screen
    // edge. A few screenshots of that gap, matched against the fingerprints, tell which frame DMS
    // really shows, and so how far off the clock is.
    // {w, h, fps, phase, rect}: fingerprint size, frame rate, where in its frame a fingerprint
    // was taken (in frames), and the gap on the output.
    property var sig: null
    // Whether the glass is playing this clip right now; a running check stops when it isn't.
    property bool canRun: false
    // Whether the clock wants a check (it has one to spare); never stops a running check.
    property bool checkWanted: false

    onCheckWantedChanged: {
        if (checkWanted)
            checkDelay.start(1500);
        else
            checkDelay.stop();
    }
    onCanRunChanged: {
        if (!canRun)
            stopCheck(0, true);
    }
    // A new clip: measure against its fingerprints instead.
    onFolderChanged: stopCheck(2500)
    onSigChanged: stopCheck(2500)
    Component.onDestruction: stopCheck(0)

    Timer {
        id: checkDelay
        function start(ms) {
            interval = ms;
            restart();
        }
        onTriggered: check.startCheck()
    }

    // The check in progress: {src, start, screen, wide, verified} of the clock it measures, and the fingerprint spec.
    property var token: null
    property var checkSig: null
    // How far from the clock it searches (ms).
    property real reach: 0

    function startCheck() {
        if (!checkWanted || !canRun || !sig || token || !clock)
            return;
        if (shooter.running) {
            checkDelay.start(1000); // the last one is still being stopped
            return;
        }
        const t = clock.beginClockCheck();
        if (!t) {
            // Another bar on this output is checking, or the clock hasn't started yet.
            checkDelay.start(3000);
            return;
        }
        const scr = clock.screen;
        const pos = clock.clockPositionAt(Date.now());
        if (!scr || pos === null) {
            clock.endClockCheck(t);
            return;
        }
        token = t;
        checkSig = sig;
        const r = sig.rect;
        // Only the fingerprints around where the clock says the video is are read back, so long
        // videos cost no more than short ones: 30s either side of the screenshots, or 3s once a
        // check has confirmed the clock, which then can't be far off.
        // A wide check reads them all (the script prints every row when there are no more than
        // `count`): its clock was only guessed, and the guess may be off by any amount. Capped at
        // about eleven minutes of video, which bounds the text read back to about 15MB.
        reach = t.wide ? Infinity : t.verified ? 3000 : 30000;
        const first = t.wide ? 0 : Math.floor((pos - reach) * sig.fps / 1000);
        const count = t.wide ? 20000 : Math.ceil((2 * reach + 4000) * sig.fps / 1000);
        const dir = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/dms-liquid-glass-bar-check-" + Qt.md5(String(clock.modelData)).slice(0, 12);
        shooter.command = ["bash", "-c", shooter.script, "bash", dir,
            Math.round(scr.x + r.x) + "," + Math.round(scr.y + r.y) + " " + Math.max(1, Math.round(r.width)) + "x" + Math.max(1, Math.round(r.height)),
            folder + "/sig.txt", String(first), String(count), String(sig.w), String(sig.h)];
        shooter.aborted = false;
        shooter.running = true;
        watchdog.restart();
    }

    // Stops the check in progress, if any, and tries again after `retryMs` if still wanted.
    // `refund`: it wasn't the check's fault, so it doesn't count.
    function stopCheck(retryMs, refund) {
        if (!token)
            return;
        const t = token;
        watchdog.stop();
        if (shooter.running) {
            shooter.aborted = true;
            shooter.running = false;
        }
        work.stop();
        job = null;
        release();
        if (refund)
            clock.refundClockCheck(t);
        if (retryMs > 0 && checkWanted)
            checkDelay.start(retryMs);
    }

    // `problem`: what a check that ran to its end ran into ("nogrim" or ""); left out for one cut short.
    function release(problem) {
        if (token && clock) {
            try {
                clock.endClockCheck(token, problem);
            } catch (e) {}
        }
        token = null;
        checkSig = null;
    }

    // Never let a check hang around.
    Timer {
        id: watchdog
        interval: 12000
        onTriggered: check.stopCheck(15000)
    }

    // Twelve screenshots of the gap, 200ms apart, then the fingerprints near the clock's position
    // and the screenshots shrunk to fingerprint size by ffmpeg (as the fingerprints were made).
    // Prints "T start end" (µs since the epoch) per screenshot, "N frames", "R index values..."
    // per fingerprint and "F values..." per screenshot.
    Process {
        id: shooter
        property bool aborted: false
        readonly property string script: [
            't=$1 n=$(($6 * $7))',
            'command -v grim >/dev/null || exit 127',
            'command -v ffmpeg >/dev/null || exit 1',
            'rm -rf "$t"; mkdir -p "$t" || exit 1',
            'trap \'rm -rf "$t"\' EXIT',
            'trap \'exit 1\' TERM INT HUP',
            'k=0',
            'for i in 1 2 3 4 5 6 7 8 9 10 11 12; do',
            '    [ $i -gt 1 ] && sleep 0.2',
            '    t0=$EPOCHREALTIME',
            '    timeout 1 grim -g "$2" -s 1 -t ppm "$t/$((k + 1)).ppm" 2>/dev/null || continue',
            '    t1=$EPOCHREALTIME',
            '    k=$((k + 1))',
            '    echo "T ${t0/,/.} ${t1/,/.}"',
            'done',
            '[ $k -gt 0 ] || exit 1',
            'rows=$(wc -l < "$3") && [ "$rows" -gt 0 ] || exit 1',
            'echo "N $rows"',
            'awk -v a="$4" -v c="$5" -v n="$rows" \'{ i = NR - 1; d = ((i - a) % n + n) % n; if (n <= c || d < c) print "R", i, $0 }\' "$3"',
            'timeout 5 ffmpeg -nostdin -v error -i "$t/%d.ppm" -vf "format=gray,scale=$6:$7:flags=area" -f rawvideo - | od -An -v -tu1 -w"$n" | sed "s/^/F/"'
        ].join("\n")
        stdout: StdioCollector {
            id: shooterOut
        }
        onExited: code => {
            watchdog.stop();
            if (aborted) {
                aborted = false;
                return;
            }
            if (code === 0 && check.checkSig) {
                check.job = check.newJob(shooterOut.text, check.checkSig, check.reach);
                work.start();
            } else {
                check.finishCheck(null, code === 127 ? "nogrim" : "");
            }
        }
    }

    // The matching in progress (see newJob), or null. It runs a few milliseconds at a time, so the
    // shell stays smooth even while a wide check goes through a long video's fingerprints.
    property var job: null

    Timer {
        id: work
        interval: 10
        repeat: true
        onTriggered: {
            const j = check.job;
            if (!j) {
                stop();
                return;
            }
            if (!check.stepJob(j, 4))
                return;
            stop();
            check.job = null;
            check.finishCheck(j.result);
        }
    }

    // Matching the shooter's output, in steps (stepJob): reading it a line at a time, then each
    // fingerprint against every screenshot, then every offset the clock could be off by. A wide
    // check is 30 rows of 192 values per second of video, about 14MB of text for ten minutes.
    //
    // An offset is judged by all screenshots together: they and the fingerprints it says they show
    // must change in the same way from one to the next. What doesn't change (the still parts of the
    // picture, the glass's shadow, small differences in colour) drops out, so this works even where
    // little moves. `reach`: the largest offset to try (ms).
    function newJob(text, sg, reach) {
        return {
            "text": text,
            "at": 0,
            "sg": sg,
            "len": sg.w * sg.h,
            "reach": reach,
            "stage": 0,
            "times": [],
            "shots": [],
            "total": 0,
            // The fingerprints in the order read: their index in the video, their values, and
            // where in `ids` each index is (a plain array: Qt's Map gets slow with thousands of keys).
            "ids": [],
            "rows": [],
            "slots": [],
            "k": 0,
            // Where the clock was at each screenshot, and the video's length (ms).
            "pos": null,
            "ms": 0,
            // Each fingerprint times each screenshot, and times itself.
            "cross": null,
            "energy": null,
            // Three sets of screenshots: all of them, the even ones and the odd ones. Each has its
            // mean, how much it changes, and its best score and offset.
            "means": null,
            "changes": null,
            "best": [-2, -2, -2],
            "offsets": [0, 0, 0],
            "scores": [0, 0, 0],
            "sums": null,
            "result": null
        };
    }

    // "R index values..." into `f`; the index, or -1 unless it holds exactly `f.length` values.
    // Read by hand: splitting with a regular expression takes about three times as long in Qt's
    // engine.
    function parseRow(line, f) {
        const len = f.length, end = line.length;
        let i = -1, n = -1, x = -1;
        for (let k = 1; k <= end; k++) {
            const ch = k < end ? line.charCodeAt(k) : 32;
            if (ch >= 48 && ch <= 57) {
                x = (x < 0 ? 0 : x * 10) + ch - 48;
            } else if (x >= 0) {
                if (n >= len)
                    return -1;
                if (n < 0)
                    i = x;
                else
                    f[n] = x;
                n++;
                x = -1;
            } else if (ch !== 32 && ch !== 9 && ch !== 13) {
                return -1;
            }
        }
        return n === len ? i : -1;
    }

    function readLine(j, line) {
        if (line[0] === "R") {
            const f = new Float32Array(j.len), i = parseRow(line, f);
            if (i < 0)
                return;
            const k = j.slots[i];
            if (k !== undefined) {
                j.rows[k] = f;
            } else {
                j.slots[i] = j.ids.length;
                j.ids.push(i);
                j.rows.push(f);
            }
            return;
        }
        const v = line.slice(1).trim().split(/\s+/).map(Number);
        switch (line[0]) {
        case "T":
            // The copy is made just before grim gets it back, and is then about as old as the
            // frame the glass would show: take the end of each run, a little earlier.
            j.times.push(v[1] * 1000 - 5);
            break;
        case "N":
            j.total = v[0];
            break;
        case "F":
            if (v.length === j.len)
                j.shots.push(v);
            break;
        }
    }

    function dot(a, b) {
        const len = a.length;
        let d = 0;
        for (let i = 0; i < len; i++)
            d += a[i] * b[i];
        return d;
    }

    // Everything is read: gets the screenshots ready to compare. False if they can't be.
    function prepare(j) {
        const n = j.ids.length, count = j.shots.length, len = j.len;
        if (n === 0 || j.total <= 0 || count < 6 || count !== j.times.length)
            return false;
        j.pos = j.times.map(t => clock.clockPositionAt(t));
        j.ms = clock.videoInfo?.ms ?? 0;
        if (j.pos.indexOf(null) >= 0 || !(j.ms > 0))
            return false;
        j.cross = new Float64Array(count * n);
        j.energy = new Float64Array(n);
        j.sums = [new Array(len).fill(0), new Array(len).fill(0)];
        j.means = [];
        j.changes = [];
        for (const set of [j.shots, j.shots.filter((s, i) => i % 2 === 0), j.shots.filter((s, i) => i % 2 === 1)]) {
            const mean = new Array(len).fill(0);
            let e = 0;
            for (const s of set) {
                for (let i = 0; i < len; i++)
                    mean[i] += s[i] / set.length;
                e += dot(s, s);
            }
            j.means.push(mean);
            j.changes.push(e - set.length * dot(mean, mean));
        }
        return true;
    }

    // Fingerprint `k` times every screenshot.
    function multiplyRow(j, k) {
        const n = j.ids.length;
        // As a plain array, which Qt's engine reads about twice as fast as a typed one.
        const f = Array.from(j.rows[k]);
        for (let s = 0; s < j.shots.length; s++)
            j.cross[s * n + k] = dot(j.shots[s], f);
        j.energy[k] = dot(f, f);
        j.rows[k] = f;
    }

    // How alike the changes are, from -1 to 1, for each set of screenshots, if the clock is `off` ms
    // behind; into j.scores. False if a fingerprint it needs wasn't read.
    function scoreOffset(j, off) {
        const sg = j.sg, n = j.ids.length, len = j.len, count = j.shots.length, a = j.sums[0], b = j.sums[1];
        for (let i = 0; i < len; i++)
            a[i] = b[i] = 0;
        let xa = 0, xb = 0, ea = 0, eb = 0;
        for (let s = 0; s < count; s++) {
            const at = ((j.pos[s] + off) % j.ms + j.ms) % j.ms;
            const k = j.slots[(Math.round(at * sg.fps / 1000 - sg.phase) + j.total) % j.total];
            if (k === undefined)
                return false;
            const f = j.rows[k], odd = s % 2 === 1, sum = odd ? b : a;
            for (let i = 0; i < len; i++)
                sum[i] += f[i];
            if (odd) {
                xb += j.cross[s * n + k];
                eb += j.energy[k];
            } else {
                xa += j.cross[s * n + k];
                ea += j.energy[k];
            }
        }
        const all = j.means[0], even = j.means[1], odd = j.means[2];
        let ma = 0, mb = 0, mc = 0, na = 0, nb = 0, nc = 0;
        for (let i = 0; i < len; i++) {
            const x = a[i], y = b[i], z = x + y;
            ma += even[i] * x;
            mb += odd[i] * y;
            mc += all[i] * z;
            na += x * x;
            nb += y * y;
            nc += z * z;
        }
        const half = Math.ceil(count / 2);
        const ratio = (x, e, c) => e > 1e-3 && c > 1e-3 ? x / Math.sqrt(e * c) : 0;
        j.scores[0] = ratio(xa + xb - mc, ea + eb - nc / count, j.changes[0]);
        j.scores[1] = ratio(xa - ma, ea - na / half, j.changes[1]);
        j.scores[2] = ratio(xb - mb, eb - nb / (count - half), j.changes[2]);
        return true;
    }

    // The offset of set `c` more finely than a fingerprint frame: the middle of the best stretch
    // around the one found.
    function refine(j, c) {
        const step = 1000 / j.sg.fps, found = [];
        let top = -2;
        for (let o = j.offsets[c] - 1.5 * step; o <= j.offsets[c] + 1.5 * step; o += 4) {
            if (!scoreOffset(j, o))
                continue;
            found.push([o, j.scores[c]]);
            top = Math.max(top, j.scores[c]);
        }
        const near = found.filter(f => f[1] >= top - 0.01);
        j.best[c] = top;
        if (near.length > 0)
            j.offsets[c] = near.reduce((x, f) => x + f[0], 0) / near.length;
    }

    // Works on the job for about `ms` milliseconds; true once it is done.
    function stepJob(j, ms) {
        const end = Date.now() + ms;
        do {
            if (j.stage === 0) {
                if (j.at < j.text.length) {
                    let e = j.text.indexOf("\n", j.at);
                    if (e < 0)
                        e = j.text.length;
                    readLine(j, j.text.slice(j.at, e));
                    j.at = e + 1;
                    continue;
                }
                j.text = "";
                if (!prepare(j))
                    return true;
                j.stage = 1;
            } else if (j.stage === 1) {
                multiplyRow(j, j.k);
                if (++j.k < j.ids.length)
                    continue;
                j.k = 0;
                j.stage = 2;
            } else if (j.stage === 2) {
                // Nearest offsets first, so of two equal matches the one closer to the clock wins.
                const off = (j.k % 2 === 1 ? 1 : -1) * Math.ceil(j.k / 2) * 1000 / j.sg.fps;
                if (Math.abs(off) <= Math.min(j.reach, j.ms / 2)) {
                    j.k++;
                    if (!scoreOffset(j, off))
                        continue;
                    for (let c = 0; c < 3; c++) {
                        if (j.scores[c] > j.best[c]) {
                            j.best[c] = j.scores[c];
                            j.offsets[c] = off;
                        }
                    }
                    continue;
                }
                j.k = 0;
                j.stage = 3;
            } else {
                refine(j, j.k);
                if (++j.k < 3)
                    continue;
                // How far apart the best offsets of the two halves are, and how much worse than its best
                // a half does at the offset found for all.
                const d = j.ms, apart = Math.abs(((j.offsets[1] - j.offsets[2]) % d + 1.5 * d) % d - d / 2);
                const read = scoreOffset(j, j.offsets[0]);
                j.result = {
                    "offset": j.offsets[0],
                    "score": j.best[0],
                    "apart": apart,
                    "loss": read ? Math.max(j.best[1] - j.scores[1], j.best[2] - j.scores[2]) : 1
                };
                j.rows = null;
                return true;
            }
        } while (Date.now() < end)
        return false;
    }

    // `r`: what the job found, or null. `problem`: why it couldn't run ("nogrim"), if it couldn't.
    function finishCheck(r, problem) {
        const t = token;
        release(problem ?? "");
        // A chance match hardly ever looks this good, and then the even and the odd screenshots
        // don't agree on it. (Matches against the wrong video scored 0.1 at most, right ones 0.6 and
        // up, with the two halves mostly within 40ms of each other. Where a video holds still for a
        // while, a half can fit a range of moments: then it has to fit the common one just as well.)
        if (t && r && r.score >= 0.6 && (r.apart <= 50 || r.loss <= 0.02))
            clock.correctClock(r.offset, t);
        else if (checkWanted)
            checkDelay.start(6000); // no clear match: keep the clock, and try once more later
    }
}
