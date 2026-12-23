import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Services
import qs.Modules.Plugins

// Puts a window under each DMS bar (Bottom layer, or Background on niri) and renders the wallpaper
// behind the bar's shape through a liquid-glass shader. The bar sits on the Top layer, so its
// widgets stay on top.
// Everything is static: the window only repaints when wallpaper, bar geometry or settings change,
// plus briefly while the pointer moves over the bar or the bar shows or hides.
PluginComponent {
    id: root

    // Every setting: its default, and either its range or the values it can have.
    readonly property var settingSpecs: ({
            "refraction": { "def": 70, "min": 0, "max": 100 },
            "rimHighlight": { "def": 70, "min": 0, "max": 100 },
            "frost": { "def": 50, "min": 0, "max": 100 },
            "saturation": { "def": 108, "min": 50, "max": 250 },
            "tintStrength": { "def": 0, "min": 0, "max": 60 },
            "dispersion": { "def": 15, "min": 0, "max": 100 },
            "contrast": { "def": 50, "min": 0, "max": 100 },
            "shadow": { "def": 50, "min": 0, "max": 100 },
            "contentTint": { "def": 30, "min": 0, "max": 100 },
            "liveFps": { "def": "60", "values": ["15", "24", "30", "60"] },
            "tintMode": { "def": "auto", "values": ["auto", "white", "black", "surface", "primary"] },
            "lensMode": { "def": "magnify", "values": ["magnify", "wrap"] },
            "shape": { "def": "capsule", "values": ["capsule", "bar"] },
            "hoverGlow": { "def": true, "values": [true, false] },
            "showHideAnimation": { "def": true, "values": [true, false] },
            "adaptiveForeground": { "def": true, "values": [true, false] },
            "liveVideo": { "def": false, "values": [true, false] }
        })

    // The value as the setting stores it, or undefined if it can't have that value.
    function checkedSetting(key, value) {
        const spec = settingSpecs[key];
        if (spec.values)
            return spec.values.find(v => String(v) === String(value));
        const n = value === "" || value === null || value === undefined ? NaN : Number(value);
        return n >= spec.min && n <= spec.max ? n : undefined;
    }

    function setting(key) {
        return checkedSetting(key, pluginData?.[key]) ?? settingSpecs[key].def;
    }

    readonly property real refraction: setting("refraction") / 100
    readonly property real rimHighlight: setting("rimHighlight") / 100
    readonly property real frost: setting("frost") / 100
    readonly property real saturation: setting("saturation") / 100
    readonly property real tintStrength: setting("tintStrength") / 100
    readonly property real dispersion: setting("dispersion") / 100
    readonly property real scrim: setting("contrast") / 100
    readonly property real shadow: setting("shadow") / 100
    // Average wallpaper colour mixed into the glass, so it picks up its surroundings.
    readonly property real contentTint: setting("contentTint") / 100
    // A soft light that follows the pointer over the bar.
    readonly property bool hoverGlow: setting("hoverGlow")
    // Glass materializes and dematerializes when the bar shows or hides.
    readonly property bool showHideAnimation: setting("showHideAnimation") && motion
    // DMS's own "reduce motion" setting.
    readonly property bool motion: !(Theme.reduceMotion ?? false)
    // Bend the moving picture of a video wallpaper instead of its still frame (decodes it again).
    readonly property bool liveVideo: setting("liveVideo")
    // Highest frame rate of the live video glass (slower videos keep their own): caps both the
    // frames shown and the glass redraws.
    readonly property int liveFps: Number(setting("liveFps"))
    // Re-colour the bar's widgets light or dark to suit what is behind the bar (like the macOS
    // menu bar), independent of the global light/dark mode.
    readonly property bool adaptiveForeground: setting("adaptiveForeground")
    readonly property string tintMode: setting("tintMode")
    readonly property string lensMode: setting("lensMode")
    // "capsule" draws fully rounded ends inside the bar's body; "bar" follows the bar's own corners.
    readonly property string shapeMode: setting("shape")

    // Canvas channels are bytes: share their linear-light values across probes and bars.
    readonly property var linearChannel: {
        const values = [];
        for (let i = 0; i < 256; i++) {
            const v = i / 255;
            values.push(v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
        }
        return values;
    }

    onShapeModeChanged: shapeChanged()
    signal shapeChanged

    // ---- presets ---------------------------------------------------------------------------------

    // The settings a preset decides, and what each preset sets them to where it isn't the default.
    // The rest (shape, lens, motion, text colour, video) is left as it is.
    readonly property var presetKeys: ["frost", "refraction", "dispersion", "shadow", "rimHighlight", "contrast", "contentTint", "saturation", "tintStrength"]
    readonly property var presets: ({
            "clear": { "frost": 10, "refraction": 85, "dispersion": 25, "rimHighlight": 85, "contentTint": 10 },
            "balanced": {},
            "frosted": { "frost": 100, "refraction": 45, "dispersion": 5, "rimHighlight": 55, "contentTint": 50, "saturation": 130 }
        })
    function presetValues(name) {
        const out = {};
        for (const key of presetKeys)
            out[key] = presets[name][key] ?? settingSpecs[key].def;
        return out;
    }
    readonly property var presetSettings: {
        const out = {};
        for (const key of presetKeys)
            out[key] = setting(key);
        return out;
    }
    // The preset in use, or "custom".
    readonly property string preset: Object.keys(presets).find(name => {
        const values = presetValues(name);
        return presetKeys.every(key => values[key] === presetSettings[key]);
    }) ?? "custom"
    // The user's own mix, kept when they pick a preset, so they can go back to it ("custom").
    readonly property var customMix: pluginData?.customMix ?? null

    function applyPreset(name) {
        const values = name === "custom" ? customMix : presets[name] ? presetValues(name) : null;
        if (!values || !pluginService)
            return false;
        if (name === preset)
            return true; // above all, don't bring back an older mix over the current one
        if (preset === "custom")
            pluginService.savePluginData(pluginId, "customMix", presetSettings);
        for (const key of presetKeys) {
            const v = checkedSetting(key, values[key]);
            if (v !== undefined && v !== setting(key))
                pluginService.savePluginData(pluginId, key, v);
        }
        return true;
    }

    // ---- setting the bar up ----------------------------------------------------------------------

    // DMS's settings of the bars the glass goes under.
    readonly property var glassBars: (SettingsData.barConfigs ?? []).filter(c => c && c.enabled !== false && c.island !== true && c.dot !== true)

    // What has to change in a bar's settings for the glass to look as it should: {key: value}.
    function setupChanges(c) {
        const want = {
            // The bar's own background would cover the glass. Its opacity only counts while the bar
            // doesn't follow the interface style.
            "followInterfaceStyle": false,
            "transparency": 0,
            "borderEnabled": false,
            "gothCornersEnabled": false,
            // Floating, with a gap for the shadow and for checking live video's timing.
            "attachToScreenEdge": false,
            "spacing": Math.max(8, c.spacing ?? 4)
        };
        if (c.noBackground !== true) {
            want.widgetFollowInterfaceStyle = false;
            want.widgetTransparency = 0;
        }
        const unset = {
            "borderEnabled": false,
            "gothCornersEnabled": false,
            "attachToScreenEdge": false
        };
        const out = {};
        for (const key in want) {
            if ((c[key] ?? unset[key]) !== want[key])
                out[key] = want[key];
        }
        return out;
    }

    // For the settings page: "frame" while DMS draws its frame around the screen (it takes the bar
    // in, without glass, and clearing the bar would clear the frame), "covered" while a bar's own
    // background hides the glass, "partly" while only the rest of the look is missing, or "ready".
    readonly property string barSetup: {
        if (SettingsData.frameEnabled)
            return "frame";
        if (glassBars.some(c => (SettingsData.barTransparency ? SettingsData.barTransparency(c) : c.transparency ?? 1) > 0))
            return "covered";
        return glassBars.some(c => Object.keys(setupChanges(c)).length > 0) ? "partly" : "ready";
    }

    // What setting up changed, per bar id: {key: {old: the value before, or null if there was none,
    // set: the value it got}}. Kept with the settings, not the plugin state: DMS writes those at
    // once, so there's a way back even if the shell stops right after.
    readonly property var setupBackup: pluginData?.setupBackup ?? ({})
    readonly property bool canUndoSetup: Object.keys(setupBackup).length > 0

    // Returns the number of bars changed.
    function setUpBars() {
        if (!pluginService || barSetup === "frame")
            return 0;
        const backup = JSON.parse(JSON.stringify(setupBackup));
        const todo = glassBars.map(c => ({ "bar": c, "changes": setupChanges(c) })).filter(t => Object.keys(t.changes).length > 0);
        for (const t of todo) {
            const kept = backup[t.bar.id] ?? {};
            for (const key in t.changes) {
                // Set up before, and changed by hand since: undoing goes back to what it was at first.
                kept[key] = {
                    "old": kept[key] ? kept[key].old : t.bar[key] ?? null,
                    "set": t.changes[key]
                };
            }
            backup[t.bar.id] = kept;
        }
        if (todo.length > 0)
            pluginService.savePluginData(pluginId, "setupBackup", backup); // first, so there's always a way back
        for (const t of todo)
            SettingsData.updateBarConfig(t.bar.id, t.changes);
        return todo.length;
    }

    // Puts back what setting up changed, except what was changed by hand since.
    function undoSetup() {
        const backup = setupBackup;
        for (const id in backup) {
            const c = (SettingsData.barConfigs ?? []).find(b => b?.id === id);
            if (!c)
                continue;
            const back = {};
            for (const key in backup[id]) {
                if (c[key] === backup[id][key].set)
                    back[key] = backup[id][key].old ?? undefined;
            }
            if (Object.keys(back).length > 0)
                SettingsData.updateBarConfig(id, back);
        }
        pluginService?.savePluginData(pluginId, "setupBackup", {});
    }

    readonly property color tintColor: {
        switch (tintMode) {
        case "white":
            return "#ffffff";
        case "black":
            return "#000000";
        case "surface":
            return Theme.surface;
        case "primary":
            return Theme.primary;
        default:
            return SessionData.isLightMode ? "#ffffff" : "#101014";
        }
    }

    readonly property var barWindows: {
        const out = [];
        const items = BarWidgetService.dankBarItems;
        for (const id in items) {
            const instances = items[id]?.barVariants?.instances ?? [];
            for (let i = 0; i < instances.length; i++) {
                if (instances[i] && !instances[i].isIsland)
                    out.push(instances[i]);
            }
        }
        return out;
    }

    function barKey(b) {
        return (b?.screen?.name ?? "") + "|" + (b?.barConfig?.id ?? "");
    }

    // DMS rebuilds a bar's window whenever the bar shows or hides. The glass window is keyed by
    // output and bar instead, so it outlives those rebuilds: it keeps its textures and state,
    // follows the new bar window, and can dematerialize in place while the bar goes away.
    readonly property var liveKeys: {
        const keys = [];
        for (const b of barWindows) {
            const k = barKey(b);
            if (keys.indexOf(k) < 0)
                keys.push(k);
        }
        return keys;
    }
    // New bars get a glass window at once; a bar that disappears keeps it a little longer, since
    // during a rebuild DMS briefly has no window for it at all.
    property var barKeys: []
    onLiveKeysChanged: {
        const missing = liveKeys.filter(k => barKeys.indexOf(k) < 0);
        if (missing.length > 0)
            barKeys = barKeys.concat(missing);
        if (barKeys.some(k => liveKeys.indexOf(k) < 0))
            keyPrune.restart();
    }
    Component.onCompleted: {
        barKeys = liveKeys.slice();
        console.info("liquidGlassBar: started");
    }

    // When an output goes away DMS drops its wallpaper window, and its video starts over when the
    // output comes back: forget that output's video clock.
    Connections {
        target: Quickshell
        function onScreensChanged() {
            root.checkStacking();
            const svc = root.pluginService;
            const vars = svc?.globalVars?.[root.pluginId] ?? {};
            const names = Quickshell.screens.map(s => s.name);
            for (const k in vars) {
                const m = /^video(Clock|Seen):(.*)$/.exec(k);
                if (m && vars[k] !== null && names.indexOf(m[2]) < 0)
                    svc.setGlobalVar(root.pluginId, k, null);
            }
        }
    }

    // On niri the glass shares the Background layer with DMS's wallpaper, and within a layer the
    // surface mapped last is drawn on top. The glass normally maps after the wallpaper, but DMS can
    // map its wallpaper window again (for instance when an output comes back), which would hide
    // the glass behind it; at startup it maps the wallpaper only once the picture has loaded, which
    // can also be after the glass. niri lists layer surfaces in mapping order, so after the glass
    // maps or outputs change, check that order a few times (backing off) and map any glass window
    // that ended up below a wallpaper again.
    function checkStacking() {
        if (!CompositorService.isNiri)
            return;
        stackCheck.round = 0;
        stackCheck.interval = 1000;
        stackCheck.restart();
    }
    Timer {
        id: stackCheck
        property int round: 0
        onTriggered: {
            if (stackQuery.running) {
                restart();
                return;
            }
            stackQuery.running = true;
            if (++round < 3) {
                interval *= 4;
                restart();
            }
        }
    }
    Process {
        id: stackQuery
        command: ["niri", "msg", "--json", "layers"]
        stdout: StdioCollector {
            id: stackOut
        }
        onExited: code => {
            if (code !== 0)
                return;
            let layers;
            try {
                layers = JSON.parse(stackOut.text);
            } catch (e) {
                return;
            }
            // Outputs where some wallpaper surface was mapped after the glass.
            const buried = {};
            const glassSeen = {};
            for (const l of layers ?? []) {
                if (l.layer !== "Background")
                    continue;
                if (l.namespace === "dms:liquid-glass")
                    glassSeen[l.output] = true;
                else if (l.namespace === "quickshell" && glassSeen[l.output])
                    buried[l.output] = true;
            }
            for (const w of glassWindows.instances) {
                if (w?.screen && buried[w.screen.name]) {
                    console.info("liquidGlassBar: glass was below the wallpaper on", w.screen.name, "- mapping it again");
                    w.restack();
                }
            }
        }
    }

    // Per output, the bar window checking its video clock right now ({key, at}), so two bars on
    // one output never check (and correct) the same clock at once.
    property var checkOwners: ({})

    // ---- live video clips (cut by VideoStrip.qml) ---------------------------------------------

    readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/dms-liquid-glass-bar"
    // Clip folder each glass window is using, kept when the cache is pruned.
    property var clipsInUse: ({})

    // One clip is cut at a time, and never while the cache is being pruned: two outputs often need
    // the very same clip, and a clip just picked for one output must not be pruned for another.
    property string cutOwner: ""
    signal cutFreed
    function takeCut(who) {
        if (cutOwner !== "" && cutOwner !== who)
            return false;
        cutOwner = who;
        return true;
    }
    function releaseCut(who) {
        if (cutOwner !== who)
            return;
        cutOwner = "";
        cutFreed();
    }
    onCutFreed: {
        if (pruneTimer.waiting)
            pruneTimer.prune();
    }

    function pruneClips() {
        pruneTimer.restart();
    }
    Timer {
        id: pruneTimer
        property bool waiting: false
        interval: 5000
        function prune() {
            waiting = !root.takeCut("prune");
            if (waiting)
                return;
            pruner.keep = Object.values(root.clipsInUse).filter(f => f);
            pruner.running = true;
        }
        onTriggered: prune()
    }
    // Keeps the cache under about 200 MB: the least recently used clips go first, never one in use.
    Process {
        id: pruner
        property var keep: []
        command: ["sh", "-c", [
                'dir=$1; shift',
                '[ $# -gt 0 ] && touch -c "$@"',
                'total=0',
                'ls -1td "$dir"/*/ | grep -v "\\.part/$" | while IFS= read -r f; do',
                '    f=${f%/}',
                '    total=$((total + $(du -sk -- "$f" | cut -f1)))',
                '    [ "$total" -gt 204800 ] || continue',
                '    keep=',
                '    for k in "$@"; do [ "$f" = "$k" ] && keep=1; done',
                '    [ -n "$keep" ] || rm -rf -- "$f"',
                'done'
            ].join("\n"), "sh", root.cacheDir].concat(keep)
        onRunningChanged: {
            if (!running)
                root.releaseCut("prune");
        }
    }

    // What live video glass is doing on each output, for the settings page and `status`: preparing,
    // playing (its timing isn't checked yet), playing-synced, playing-nogap, playing-nogrim or
    // playing-unsure (see liveSync), paused, restart, or one of VideoStrip.qml's problems.
    property var liveStates: ({})
    function setLiveState(screenName, state) {
        if (!screenName || (liveStates[screenName] ?? "") === state)
            return;
        const next = Object.assign({}, liveStates);
        if (state)
            next[screenName] = state;
        else
            delete next[screenName];
        liveStates = next;
        pluginService?.setGlobalVar(pluginId, "liveStates", next);
    }

    Timer {
        id: keyPrune
        interval: 2000
        onTriggered: root.barKeys = root.barKeys.filter(k => root.liveKeys.indexOf(k) >= 0)
    }

    function findBar(key) {
        for (const b of barWindows) {
            if (barKey(b) === key)
                return b;
        }
        return null;
    }

    Variants {
        id: glassWindows
        model: root.barKeys

        delegate: PanelWindow {
            id: win

            required property string modelData
            readonly property var bar: root.findBar(modelData)
            onBarChanged: {
                capturePlacement();
                retryAttach.attempts = 0;
                Qt.callLater(win.attach);
            }
            function capturePlacement() {
                if (!bar)
                    return;
                lastPlacement = {
                    "top": bar.anchors.top,
                    "bottom": bar.anchors.bottom,
                    "left": bar.anchors.left,
                    "right": bar.anchors.right,
                    "mt": bar.margins.top,
                    "mb": bar.margins.bottom,
                    "ml": bar.margins.left,
                    "mr": bar.margins.right,
                    "w": bar.width,
                    "h": bar.height,
                    "vertical": bar.isVertical ?? false,
                    "screen": bar.screen,
                    "screenName": bar.screen?.name ?? ""
                };
            }
            // Where the bar was, so the glass stays put while DMS swaps the bar's window.
            property var lastPlacement: ({
                    "top": false,
                    "bottom": true,
                    "left": true,
                    "right": true,
                    "mt": 0,
                    "mb": 0,
                    "ml": 0,
                    "mr": 0,
                    "w": 1,
                    "h": 1,
                    "vertical": false,
                    "screen": null,
                    "screenName": ""
                })

            // ---- bar shape tracking -------------------------------------------------------

            property Item surf: null
            property Item surfBody: null
            // DBarContent: the item holding every widget of the bar.
            property Item fgTarget: null
            property var geo: ({
                    "valid": false
                })
            property var _watched: []

            function isBarSurface(item) {
                return item.leadingWing !== undefined && item.trailingWing !== undefined && item.shapeTarget !== undefined;
            }

            function isBarContent(item) {
                return item.overflowPlan !== undefined && item.leadingImplicitSize !== undefined && item.leftWidgetsModel !== undefined;
            }

            function findItem(item, depth, pred) {
                if (!item || depth > 14)
                    return null;
                if (pred(item))
                    return item;
                const kids = item.children;
                for (let i = 0; i < kids.length; i++) {
                    const found = findItem(kids[i], depth + 1, pred);
                    if (found)
                        return found;
                }
                return null;
            }

            function watch(sig) {
                if (!sig)
                    return;
                sig.connect(win.scheduleUpdate);
                _watched.push(sig);
            }

            function detach() {
                for (const sig of _watched) {
                    try {
                        sig.disconnect(win.scheduleUpdate);
                    } catch (e) {}
                }
                _watched = [];
                setRemap(false);
                detachHover();
                fgTarget = null;
                surf = null;
                surfBody = null;
            }

            function attach() {
                detach();
                const ci = bar?.contentItem;
                const s = ci ? findItem(ci, 0, isBarSurface) : null;
                let b = null;
                for (let i = 0; s && !b && i < s.children.length; i++) {
                    if (s.children[i].motion !== undefined && s.children[i].topLeftRadius !== undefined)
                        b = s.children[i];
                }
                if (!b) {
                    geo = {
                        "valid": false
                    };
                    setShown(false);
                    retryAttach.again();
                    return;
                }
                retryAttach.attempts = 0;
                surf = s;
                surfBody = b;
                fgTarget = findItem(ci, 0, isBarContent);
                setRemap(remapActive);
                attachHover();

                for (const sig of [b.xChanged, b.yChanged, b.widthChanged, b.heightChanged, b.topLeftRadiusChanged, b.topRightRadiusChanged, b.bottomLeftRadiusChanged, b.bottomRightRadiusChanged, b.visibleChanged])
                    watch(sig);
                for (const w of [s.leadingWing, s.trailingWing]) {
                    for (const sig of [w.xChanged, w.yChanged, w.widthChanged, w.heightChanged, w.visibleChanged, w.cornerChanged])
                        watch(sig);
                }
                // Every ancestor up to the window: position, size, visibility, opacity and slide transforms.
                for (let it = s; it && it !== ci; it = it.parent) {
                    for (const sig of [it.xChanged, it.yChanged, it.widthChanged, it.heightChanged, it.visibleChanged, it.opacityChanged])
                        watch(sig);
                    const tf = it.transform;
                    for (let i = 0; tf && i < tf.length; i++) {
                        watch(tf[i].xChanged);
                        watch(tf[i].yChanged);
                    }
                }
                watch(s.parentChanged);
                updateGeometry();
            }

            // Bar config edits (including show/hide) usually keep the same items; only rebuild the
            // hooks when DMS really replaced them.
            function reattachIfNeeded() {
                const ci = bar?.contentItem;
                if (!surf || findItem(ci, 0, isBarSurface) !== surf || findItem(ci, 0, isBarContent) !== fgTarget)
                    attach();
                else
                    scheduleUpdate();
            }

            // The glass last seen at rest (output coordinates), drawn while it dematerializes after
            // the bar hid; `shown` is whether the bar is on screen and at rest right now.
            property var lastShown: null
            property var ghost: null
            property bool shown: false
            readonly property var drawGeo: {
                if (geo.valid || !ghost || appear <= 0)
                    return geo;
                return {
                    "valid": true,
                    "body": Qt.vector4d(ghost.x - winX, ghost.y - winY, ghost.w, ghost.h),
                    "radii": ghost.radii,
                    "thickness": ghost.thickness,
                    "wingA": null,
                    "wingB": null
                };
            }

            function scheduleUpdate() {
                Qt.callLater(win.updateGeometry);
            }

            // ---- adaptive foreground ------------------------------------------------------

            // Which foreground reads better over the wallpaper behind the text band of the glass:
            // the 10th-percentile contrast of light and of dark text, measured on the CPU from a
            // tiny grab of the wallpaper as the glass lays it out, whenever the wallpaper or the bar
            // geometry changes. Using a low percentile rather than the mean keeps light text off a
            // bar with bright patches.
            readonly property bool needsProbe: root.adaptiveForeground || root.contentTint > 0
            onNeedsProbeChanged: requestProbe()
            property color avgColor: "transparent"
            property real lightScore: -1
            property real darkScore: -1
            property bool wantLightFg: !Theme.isLightMode
            readonly property bool measured: lightScore >= 0
            readonly property bool themeLightFg: (0.2126 * Theme.widgetTextColor.r + 0.7152 * Theme.widgetTextColor.g + 0.0722 * Theme.widgetTextColor.b) > 0.5
            readonly property bool remapActive: root.adaptiveForeground && geo.valid && measured && wantLightFg !== themeLightFg && fgTarget !== null
            readonly property bool fgLight: root.adaptiveForeground && measured ? wantLightFg : themeLightFg

            function chooseForeground(light, dark) {
                const first = lightScore < 0;
                lightScore = light;
                darkScore = dark;
                // Hysteresis: only switch when the other choice is clearly better.
                let want = wantLightFg;
                if (first)
                    want = light > dark;
                else if (wantLightFg && dark > light * 1.2)
                    want = false;
                else if (!wantLightFg && light > dark * 1.2)
                    want = true;
                // Fade only when the wallpaper asks for another colour. When the theme switches
                // between light and dark the text keeps its colour, so that has to be instant.
                _fadeRemap = root.motion;
                wantLightFg = want;
                _fadeRemap = false;
            }
            property bool _fadeRemap: false
            onRemapActiveChanged: setRemap(remapActive)

            // 0..1: how far the bar's widgets are re-coloured.
            property real remapAmount: 0
            NumberAnimation {
                id: remapFade
                target: win
                property: "remapAmount"
                duration: 250
                easing.type: Easing.InOutQuad
                onFinished: {
                    if (win.remapAmount <= 0)
                        win.dropRemap();
                }
            }

            function setRemap(on) {
                const t = fgTarget;
                remapFade.stop();
                if (!t) {
                    remapAmount = 0;
                    return;
                }
                try {
                    if (on) {
                        // Leave the item alone if DMS ever layers it itself.
                        if (t.layer.enabled && t.layer.effect !== remapEffect)
                            return;
                        t.layer.effect = remapEffect;
                        t.layer.enabled = true;
                    } else if (t.layer.effect !== remapEffect) {
                        return;
                    }
                } catch (e) {
                    console.warn("liquidGlassBar: could not re-colour the bar:", e);
                    return;
                }
                if (_fadeRemap && shown) {
                    remapFade.to = on ? 1 : 0;
                    remapFade.start();
                    return;
                }
                remapAmount = on ? 1 : 0;
                if (!on)
                    dropRemap();
            }

            function dropRemap() {
                const t = fgTarget;
                if (t && t.layer.effect === remapEffect) {
                    t.layer.enabled = false;
                    t.layer.effect = null;
                }
            }

            function requestProbe() {
                // A stable callback lets Qt.callLater coalesce requests from the same change.
                if (needsProbe)
                    Qt.callLater(win.probe);
            }

            function vec(c) {
                const q = Qt.color(c);
                return Qt.vector4d(q.r, q.g, q.b, 1);
            }

            // Same roles in the opposite light/dark palette. DMS has none until it has generated the
            // wallpaper's colours, and then gives the current one again: use plain colours then.
            readonly property var otherPalette: {
                const p = Theme.wallpaperThemeData(!Theme.isLightMode);
                const lum = c => 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
                return p?.surfaceText && lum(Qt.color(p.surfaceText)) > 0.5 !== lum(Theme.surfaceText) > 0.5 ? p : ({});
            }
            readonly property color dstTextColor: (SettingsData.widgetColorMode === "colorful" ? otherPalette.primary : otherPalette.surfaceText) ?? (themeLightFg ? "#1b1b1f" : "#e4e1e6")
            readonly property color dstVariantColor: otherPalette.surfaceVariantText ?? dstTextColor
            readonly property color dstPrimaryColor: otherPalette.primary ?? Theme.primary
            readonly property color dstFillColor: otherPalette.surfaceContainer ?? (themeLightFg ? "#f3eff4" : "#1f1f23")

            Component {
                id: remapEffect

                ShaderEffect {
                    property var source: null
                    property vector4d srcText: win.vec(Theme.widgetTextColor)
                    property vector4d srcVariant: win.vec(Theme.surfaceVariantText)
                    property vector4d srcPrimary: win.vec(Theme.primary)
                    property vector4d srcFill: win.vec(Theme.widgetBaseBackgroundColor)
                    property vector4d dstText: win.vec(win.dstTextColor)
                    property vector4d dstVariant: win.vec(win.dstVariantColor)
                    property vector4d dstPrimary: win.vec(win.dstPrimaryColor)
                    property vector4d dstFill: win.vec(win.dstFillColor)
                    property real tolerance: 0.02
                    property real fillAlpha: SettingsData.barWidgetTransparency(win.bar?.barConfig)
                    property real amount: win.remapAmount
                    fragmentShader: Qt.resolvedUrl("shaders/fg_remap.frag.qsb") + "?v=12"
                }
            }

            Timer {
                id: probeSettle
                interval: 400
                onTriggered: {
                    if (win.revealed && win.geo.valid)
                        win.requestProbe();
                }
            }

            // The grab can't start, or comes back empty, while the window or the picture isn't
            // rendering yet: try again a few times.
            Timer {
                id: probeRetry
                property int attempts: 0
                interval: 150
                function again() {
                    if (attempts >= 8)
                        return;
                    attempts++;
                    restart();
                }
                onTriggered: win.probe()
            }

            // With live video glass the picture keeps changing, so the probe looks again every few
            // seconds (never per frame); hysteresis in chooseForeground keeps the text colour from
            // flickering.
            readonly property bool liveProbing: liveVideo.item?.playing === true && shown && needsProbe
            Timer {
                interval: 4000
                repeat: true
                running: win.liveProbing
                onTriggered: win.probe(true)
            }

            // Relative luminance (linear) and WCAG contrast against light and dark text.
            readonly property real lightY: 0.75
            readonly property real darkY: 0.012

            // What was measured last: nothing to do until one of these changes.
            property string probeKey: ""
            property var grabResult: null

            function probe(live) {
                if (!needsProbe)
                    return;
                if (wallpaperIsColor) {
                    const c = Qt.color(wallpaper);
                    const lin = v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
                    const y = 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
                    avgColor = c;
                    probeKey = "";
                    chooseForeground((lightY + 0.05) / (y + 0.05), (y + 0.05) / (darkY + 0.05));
                    return;
                }
                // Only measure the bar at rest on screen, never mid-slide or while hidden, and only
                // once the new wallpaper is more than half faded in (see showPicture).
                if (wallImg.status !== Image.Ready || !geo.valid || !revealed || probeSettle.running || fadePending || oldAmount > 0.5)
                    return;
                const b = geo.body;
                const key = JSON.stringify([pictureUrl, wallImg.fillMode, String(SettingsData.effectiveWallpaperBackgroundColor), wallScroll, screenW, screenH, pxRatio, winX + b.x, winY + b.y, b.z, b.w]);
                if (key === probeKey && live !== true)
                    return;
                const ok = picture.grabToImage(r => {
                    win.probeKey = key;
                    win.grabResult = r;
                }, Qt.size(lumaProbe.width, lumaProbe.height));
                if (!ok)
                    probeRetry.again();
            }

            Image {
                id: grabImg
                width: 1
                height: 1
                opacity: 0
                source: win.grabResult?.url ?? ""
                cache: false
                onStatusChanged: lumaProbe.wanted()
                onSourceChanged: lumaProbe.wanted()
            }

            // Reads the grab's pixels: the whole output, scaled down.
            Canvas {
                id: lumaProbe
                width: 384
                height: Math.max(1, Math.round(384 * win.screenH / Math.max(1, win.screenW)))
                opacity: 0
                renderStrategy: Canvas.Immediate
                renderTarget: Canvas.Image

                function wanted() {
                    if (grabImg.status === Image.Ready)
                        requestPaint();
                }

                onPaint: {
                    const g = win.geo;
                    if (!win.needsProbe || grabImg.status !== Image.Ready || !g.valid || !win.revealed)
                        return;
                    const ctx = getContext("2d");
                    if (!ctx)
                        return;
                    const cw = width, ch = height;
                    ctx.clearRect(0, 0, cw, ch);
                    // Qt's canvas scales item sources by the device pixel ratio; compensate, and fall
                    // back to the plain size if the image then doesn't cover the canvas.
                    ctx.drawImage(grabImg, 0, 0, cw / win.pxRatio, ch / win.pxRatio);
                    if (ctx.getImageData(Math.floor(cw * 0.9), Math.floor(ch * 0.9), 1, 1).data[3] === 0) {
                        ctx.clearRect(0, 0, cw, ch);
                        ctx.drawImage(grabImg, 0, 0, cw, ch);
                    }
                    // The glass body on the canvas, and the text band: its middle 60%.
                    const kx = win.screenW / cw, ky = win.screenH / ch;
                    const row = y => Math.max(0, Math.min(ch - 1, Math.floor(y / ky)));
                    const top = win.winY + g.body.y;
                    const x0 = Math.max(0, Math.min(cw - 1, Math.floor((win.winX + g.body.x) / kx)));
                    const x1 = Math.max(x0 + 1, Math.min(cw, Math.ceil((win.winX + g.body.x + g.body.z) / kx)));
                    const y0 = row(top), y1 = Math.max(y0 + 1, Math.min(ch, Math.ceil((top + g.body.w) / ky)));
                    const t0 = row(top + g.body.w * 0.2), t1 = Math.max(t0 + 1, Math.min(ch, Math.ceil((top + g.body.w * 0.8) / ky)));
                    const w = x1 - x0;
                    const data = ctx.getImageData(x0, y0, w, y1 - y0).data;
                    const linear = root.linearChannel;
                    const luminances = [];
                    // The whole body's average colour is the content tint.
                    let r = 0, gg = 0, bb = 0, n = 0;
                    for (let i = 0; i < data.length; i += 4) {
                        if (data[i + 3] === 0)
                            continue;
                        const lr = linear[data[i]], lg = linear[data[i + 1]], lb = linear[data[i + 2]];
                        r += lr;
                        gg += lg;
                        bb += lb;
                        n++;
                        const y = y0 + Math.floor(i / 4 / w);
                        if (y >= t0 && y < t1)
                            luminances.push(0.2126 * lr + 0.7152 * lg + 0.0722 * lb);
                    }
                    if (luminances.length === 0) {
                        // The canvas sees a fresh image only from the next frame on.
                        win.probeKey = "";
                        probeRetry.again();
                        return;
                    }
                    probeRetry.attempts = 0;
                    const enc = v => v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
                    win.avgColor = Qt.rgba(enc(r / n), enc(gg / n), enc(bb / n), 1);
                    // Dark contrast increases with luminance; light contrast decreases: one sort
                    // gives both 10th percentiles.
                    luminances.sort((a, b) => a - b);
                    const p10 = Math.floor(luminances.length * 0.1);
                    win.chooseForeground((win.lightY + 0.05) / (luminances[luminances.length - 1 - p10] + 0.05), (luminances[p10] + 0.05) / (win.darkY + 0.05));
                }
            }

            function wingGeo(w, ci, body) {
                if (!w || !w.visible || w.width <= 0 || w.height <= 0)
                    return null;
                const q = w.mapToItem(ci, 0, 0);
                const p = Qt.point(q.x + padX, q.y + padY);
                const rx = w.radiusX, ry = w.radiusY;
                let cx = 0, cy = 0;
                switch (w.corner) {
                case "topRight":
                    cx = rx;
                    cy = 0;
                    break;
                case "bottomRight":
                    cx = rx;
                    cy = ry;
                    break;
                case "bottomLeft":
                    cx = 0;
                    cy = ry;
                    break;
                default:
                    cx = 0;
                    cy = 0;
                }
                let r = {
                    "x": p.x,
                    "y": p.y,
                    "w": w.width,
                    "h": w.height
                };
                // Grow the square a little into the body so the union has no seam at the join.
                const ov = 8;
                if (r.y + r.h <= body.y + 0.5)
                    r.h += ov;
                else if (r.y >= body.y + body.h - 0.5) {
                    r.y -= ov;
                    r.h += ov;
                } else if (r.x + r.w <= body.x + 0.5)
                    r.w += ov;
                else if (r.x >= body.x + body.w - 0.5) {
                    r.x -= ov;
                    r.w += ov;
                }
                return {
                    "rect": Qt.vector4d(r.x, r.y, r.w, r.h),
                    "disc": Qt.vector4d(p.x + cx, p.y + cy, Math.max(rx, 0.01), Math.max(ry, 0.01))
                };
            }

            function updateGeometry() {
                capturePlacement();
                const ci = bar?.contentItem;
                const s = surf, b = surfBody;
                if (!ci || !s || !b) {
                    geo = {
                        "valid": false
                    };
                    setShown(false);
                    return;
                }
                let shown = bar.visible && b.visible;
                for (let it = b; shown && it && it !== ci; it = it.parent) {
                    if (!it.visible || it.opacity <= 0)
                        shown = false;
                }
                const p = b.mapToItem(ci, 0, 0);
                const body = {
                    "x": p.x + padX,
                    "y": p.y + padY,
                    "w": b.width,
                    "h": b.height
                };
                const capsule = root.shapeMode === "capsule";
                const cap = Math.min(body.w, body.h) / 2;
                const onScreen = body.w > 0 && body.h > 0 && body.x < ci.width + padX && body.y < ci.height + padY && body.x + body.w > padX && body.y + body.h > padY;
                geo = {
                    "valid": shown && onScreen,
                    "body": Qt.vector4d(body.x, body.y, body.w, body.h),
                    "radii": capsule ? Qt.vector4d(cap, cap, cap, cap) : Qt.vector4d(b.topLeftRadius, b.topRightRadius, b.bottomRightRadius, b.bottomLeftRadius),
                    "thickness": Math.min(body.w, body.h),
                    "wingA": capsule ? null : wingGeo(s.leadingWing, ci, body),
                    "wingB": capsule ? null : wingGeo(s.trailingWing, ci, body)
                };
                setShown(geo.valid && revealed);
                // Not while the bar slides away: it is still visible then, but its last position is
                // off screen, which would leave the live video strip without its fingerprint.
                if (geo.valid && revealed) {
                    const bb = geo.body, r = geo.radii, ls = lastShown;
                    // Only a real change, since the live video strip is worked out from it.
                    if (!ls || ls.x !== winX + bb.x || ls.y !== winY + bb.y || ls.w !== bb.z || ls.h !== bb.w || ls.thickness !== geo.thickness || ls.radii.x !== r.x || ls.radii.y !== r.y || ls.radii.z !== r.z || ls.radii.w !== r.w)
                        lastShown = {
                            "x": winX + bb.x,
                            "y": winY + bb.y,
                            "w": bb.z,
                            "h": bb.w,
                            "radii": r,
                            "thickness": geo.thickness
                        };
                }
                // Measure once the bar has come to rest (not while it slides in or out).
                if (shown && needsProbe)
                    probeSettle.restart();
            }

            // ---- pointer glow ---------------------------------------------------------------

            // A passive HoverHandler on the bar window reports the pointer; it never takes input.
            // Updates are throttled to ~30 per second and stop as soon as the pointer leaves.
            property var hoverHandler: null
            property point hoverPos: Qt.point(0, 0)
            property point _pendingHover: Qt.point(0, 0)
            property real hoverAmount: 0

            Component {
                id: hoverComp
                HoverHandler {}
            }

            function attachHover() {
                detachHover();
                const ci = bar?.contentItem;
                if (!ci || !root.hoverGlow)
                    return;
                try {
                    const h = hoverComp.createObject(ci);
                    h.pointChanged.connect(win.onHoverPoint);
                    h.hoveredChanged.connect(win.onHoverChanged);
                    hoverHandler = h;
                } catch (e) {
                    console.warn("liquidGlassBar: no pointer glow:", e);
                }
            }

            function detachHover() {
                hoverThrottle.stop();
                hoverFade.stop();
                if (hoverHandler) {
                    hoverHandler.destroy();
                    hoverHandler = null;
                }
                hoverAmount = 0;
            }

            function onHoverPoint() {
                const h = hoverHandler;
                if (!h || !h.hovered)
                    return;
                const p = Qt.point(h.point.position.x + padX, h.point.position.y + padY);
                _pendingHover = p;
                if (!hoverThrottle.running && (hoverPos.x !== p.x || hoverPos.y !== p.y)) {
                    hoverPos = _pendingHover;
                    hoverThrottle.start();
                }
            }

            function onHoverChanged() {
                if (!hoverHandler?.hovered)
                    hoverThrottle.stop();
                hoverFade.to = hoverHandler?.hovered ? 1 : 0;
                hoverFade.restart();
            }

            Timer {
                id: hoverThrottle
                interval: 33
                onTriggered: {
                    if (win.hoverHandler?.hovered && (win.hoverPos.x !== win._pendingHover.x || win.hoverPos.y !== win._pendingHover.y)) {
                        win.hoverPos = win._pendingHover;
                        // Keep the cooldown after a trailing update too, so the next pointer event
                        // cannot immediately repaint again. Stops after at most one quiet timeout.
                        hoverThrottle.restart();
                    }
                }
            }

            NumberAnimation {
                id: hoverFade
                target: win
                property: "hoverAmount"
                duration: 220
                easing.type: Easing.OutCubic
            }

            Connections {
                target: root
                function onHoverGlowChanged() {
                    if (root.hoverGlow)
                        win.attachHover();
                    else
                        win.detachHover();
                }
            }

            // ---- materialize ----------------------------------------------------------------

            // 0..1: the glass fades in while its lensing builds up when the bar appears, and fades
            // out in place (drawn from `ghost`) when it goes. Nothing renders once it settles.
            property real appear: 0
            readonly property bool revealed: bar?.barRevealed ?? false

            function setShown(now) {
                if (now === shown)
                    return;
                shown = now;
                if (!root.showHideAnimation) {
                    appearAnim.stop();
                    ghost = null;
                    appear = now ? 1 : 0;
                    return;
                }
                ghost = now ? null : lastShown;
                appearAnim.to = now ? 1 : 0;
                appearAnim.restart();
            }

            NumberAnimation {
                id: appearAnim
                target: win
                property: "appear"
                duration: 300
                easing.type: Easing.OutCubic
                onFinished: {
                    if (win.appear <= 0)
                        win.ghost = null;
                }
            }

            // If DMS's bar doesn't look as expected (still being built, or changed by an update),
            // look again a few times, backing off, then give up until the bar or its config changes.
            Timer {
                id: retryAttach
                property int attempts: 0
                function again() {
                    if (!win.bar || attempts >= 8)
                        return;
                    interval = Math.min(500 * Math.pow(2, attempts), 8000);
                    attempts++;
                    restart();
                }
                onTriggered: win.attach()
            }

            onSurfChanged: {
                // The surface went away under us (bar rebuilt); find the new one.
                if (!surf && _watched.length > 0)
                    Qt.callLater(win.attach);
            }

            Connections {
                target: win.bar
                function onHeightChanged() {
                    win.scheduleUpdate();
                }
                function onWidthChanged() {
                    win.scheduleUpdate();
                }
                function onVisibleChanged() {
                    win.scheduleUpdate();
                }
                function onBarConfigChanged() {
                    retryAttach.attempts = 0;
                    Qt.callLater(win.reattachIfNeeded);
                }
            }

            Connections {
                target: root
                function onShapeChanged() {
                    win.scheduleUpdate();
                }
            }

            Component.onCompleted: {
                syncWallpaper();
                Qt.callLater(updateClock);
                attach();
            }
            Component.onDestruction: {
                detach();
                root.setLiveState(lastPlacement.screenName, "");
                for (const name in root.checkOwners) {
                    if (root.checkOwners[name]?.key === modelData)
                        delete root.checkOwners[name];
                }
            }

            // ---- layer surface ------------------------------------------------------------

            screen: bar ? bar.screen : lastPlacement.screen
            color: "transparent"
            // Stays mapped while the bar exists, so showing the bar again needs no new surface;
            // when the glass is hidden nothing is drawn and nothing re-renders.
            // Unmapping is delayed so a bar rebuild doesn't drop the surface (and its textures).
            readonly property bool wantMapped: (surf !== null && (bar?.visible ?? false)) || ghost !== null
            property bool mapped: false
            onWantMappedChanged: {
                if (wantMapped) {
                    unmapDelay.stop();
                    mapped = true;
                } else {
                    unmapDelay.restart();
                }
            }
            Timer {
                id: unmapDelay
                interval: 1500
                onTriggered: win.mapped = win.wantMapped
            }
            onMappedChanged: {
                if (mapped)
                    root.checkStacking();
            }
            // Briefly unmapped to put the surface back on top of its layer (see checkStacking).
            property bool restacking: false
            function restack() {
                if (!mapped || restacking)
                    return;
                restacking = true;
                Qt.callLater(() => {
                    win.restacking = false;
                });
            }
            // Without a bar the glass only lingers to melt away, which an unplugged output can't
            // show: the compositor would put it on another one.
            readonly property bool screenThere: bar !== null || Quickshell.screens.some(s => s.name === lastPlacement.screenName)
            visible: mapped && !restacking && screenThere
            exclusionMode: ExclusionMode.Ignore
            // niri draws the Bottom layer inside each workspace, so the glass would slide away on a
            // workspace switch and shrink into the overview while the bar stays put. On the
            // Background layer it can join the wallpaper in the overview backdrop
            // (place-within-backdrop), which never moves; without that rule it acts as before.
            WlrLayershell.layer: CompositorService.isNiri ? WlrLayer.Background : WlrLayer.Bottom
            WlrLayershell.namespace: "dms:liquid-glass"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}

            anchors.top: bar ? bar.anchors.top : lastPlacement.top
            anchors.bottom: bar ? bar.anchors.bottom : lastPlacement.bottom
            anchors.left: bar ? bar.anchors.left : lastPlacement.left
            anchors.right: bar ? bar.anchors.right : lastPlacement.right
            margins.top: bar ? bar.margins.top : lastPlacement.mt
            margins.bottom: bar ? bar.margins.bottom : lastPlacement.mb
            margins.left: bar ? bar.margins.left : lastPlacement.ml
            margins.right: bar ? bar.margins.right : lastPlacement.mr
            // The glass window is the bar window plus room for the shadow on the side away from the
            // screen edge; bar coordinates are shifted by (padX, padY) inside it.
            readonly property int shadowRoom: 20
            readonly property bool barVertical: bar ? (bar.isVertical ?? false) : lastPlacement.vertical
            readonly property int padX: barVertical && anchors.right && !anchors.left ? shadowRoom : 0
            readonly property int padY: !barVertical && anchors.bottom && !anchors.top ? shadowRoom : 0
            implicitWidth: Math.max(1, (bar ? bar.width : lastPlacement.w) + (barVertical ? shadowRoom : 0))
            implicitHeight: Math.max(1, (bar ? bar.height : lastPlacement.h) + (barVertical ? 0 : shadowRoom))
            onPadXChanged: scheduleUpdate()
            onPadYChanged: scheduleUpdate()

            readonly property real screenW: screen?.width ?? 0
            readonly property real screenH: screen?.height ?? 0
            readonly property real pxRatio: CompositorService.getScreenScale(screen)
            // Where this window sits on the output, in logical pixels.
            readonly property real winX: anchors.left ? margins.left : anchors.right ? screenW - width - margins.right : Math.round((screenW - width) / 2)
            readonly property real winY: anchors.top ? margins.top : anchors.bottom ? screenH - height - margins.bottom : Math.round((screenH - height) / 2)
            onScreenWChanged: requestProbe()
            onScreenHChanged: requestProbe()
            onPxRatioChanged: requestProbe()
            // `lastShown` is in output coordinates too, and the window may get its real size only after
            // the bar has come to rest: work it out again, or it stays off by that difference.
            onWinXChanged: {
                requestProbe();
                scheduleUpdate();
            }
            onWinYChanged: {
                requestProbe();
                scheduleUpdate();
            }

            // ---- wallpaper, laid out exactly like DMS's WallpaperBackground -----------------

            // The wallpaper as set (which may be a video), and the picture that stands for it: the
            // path itself, or a video's still frame, which DMS may still have to make.
            readonly property string sourcePath: {
                const _deps = [SessionData.wallpaperPath, SessionData.monitorWallpapers, SessionData.isLightMode, SessionData.perMonitorWallpaper];
                return SessionData.getMonitorWallpaper(screen?.name ?? "") || "";
            }
            readonly property string stillPath: VideoWallpaperService.imageFor(sourcePath)
            readonly property bool stillPending: stillIsPending()
            function stillIsPending() {
                return VideoWallpaperService.framePending ? VideoWallpaperService.framePending(sourcePath) : false;
            }
            onStillPathChanged: syncWallpaper()
            onStillPendingChanged: syncWallpaper()

            // The wallpaper shown: like DMS, keeps the previous one until a new video's still frame
            // is there.
            property string wallpaper: ""
            readonly property bool wallpaperIsColor: wallpaper.startsWith("#")
            property string pictureUrl: ""

            function syncWallpaper() {
                if (!stillPath && stillIsPending()) {
                    _lateStill = true;
                    return;
                }
                const late = _lateStill;
                _lateStill = false;
                if (wallpaper === stillPath)
                    return;
                const atOnce = changesAtOnce();
                wallpaper = stillPath;
                showPicture(!wallpaper || wallpaperIsColor ? "" : wallpaper.startsWith("file://") ? wallpaper : "file://" + wallpaper.split('/').map(s => encodeURIComponent(s)).join('/'), atOnce ? 0 : late ? 300 : transitionMs);
                requestProbe();
                Qt.callLater(updateClock);
            }

            // The new video's still frame wasn't there yet: DMS already plays the video by now, so
            // the glass catches up quickly.
            property bool _lateStill: false

            // Whether DMS swaps the wallpaper now without its transition.
            function changesAtOnce() {
                if (SessionData.wallpaperTransition === "none" || (CompositorService.isNiri && SessionData.isSwitchingMode))
                    return true;
                if (typeof ConfigProfileService !== "undefined" && ConfigProfileService.switching)
                    return true;
                // While it scrolls the wallpaper with the workspaces.
                const pos = wallScrolling ? SessionData.monitorScrollPositions?.[screen?.name ?? ""] : null;
                return !!pos && !(pos.scrollX === 50 && pos.scrollY === 50);
            }
            readonly property int transitionMs: SessionData.wallpaperTransitionDuration ?? 1000

            // ---- fading with the wallpaper --------------------------------------------------

            // DMS loads a new picture, then fades it in. The glass does the same at the same time:
            // the old picture (wallOld) stays on top of the new one and fades away. Fading stands in
            // for DMS's other transitions too, where the strip behind the bar changes over about
            // the same time.
            property real oldAmount: 0
            // The new picture is still loading.
            property bool fadePending: false

            function showPicture(url, fadeMs) {
                const old = pictureUrl;
                if (url === old)
                    return;
                endFade();
                if (old && url && fadeMs > 0 && root.motion && shown && wallImg.status === Image.Ready) {
                    // Still in Qt's image cache (wallImg shows it), so it's there at once.
                    wallOld.source = old;
                    if (wallOld.status === Image.Ready) {
                        fade.duration = fadeMs;
                        oldAmount = 1;
                        fadePending = true;
                    }
                }
                pictureUrl = url;
                if (wallImg.status === Image.Ready)
                    pictureLoaded(); // it was in the cache too
            }

            function pictureLoaded() {
                if (!fadePending) {
                    requestProbe();
                    return;
                }
                fadePending = false;
                fade.restart();
            }

            function endFade() {
                fade.stop();
                fadePending = false;
                oldAmount = 0;
                wallOld.source = "";
            }

            NumberAnimation {
                id: fade
                target: win
                property: "oldAmount"
                from: 1
                to: 0
                easing.type: Easing.InOutCubic
                onFinished: win.endFade()
            }
            // Halfway, the new picture takes over: time to pick the text colour for it.
            readonly property bool newPictureLeads: oldAmount <= 0.5
            onNewPictureLeadsChanged: {
                if (newPictureLeads)
                    requestProbe();
            }

            // DMS's "Scrolling" fill mode slides an overflowing wallpaper per workspace. DMS
            // publishes where its slide settled (0 to 100 per axis, exactly 50, 50 when it isn't
            // scrolling), so the copy jumps there once per settle: a glide would only start after
            // DMS's own slide had ended, and would repaint the glass for its whole length. Null
            // keeps today's centred crop: any other mode, 50, 50, a DMS without the hook, or a
            // video, which DMS shows cropped and still over its scrolled still frame.
            readonly property bool wallScrolling: SessionData.getMonitorWallpaperFillMode(screen?.name ?? "") === "Scrolling"
            readonly property var wallScroll: {
                if (!wallScrolling || videoWall)
                    return null;
                const pos = SessionData.monitorScrollPositions?.[screen?.name ?? ""];
                const sx = pos?.scrollX, sy = pos?.scrollY;
                if (typeof sx !== "number" || typeof sy !== "number" || !isFinite(sx) || !isFinite(sy) || (sx === 50 && sy === 50))
                    return null;
                // DMS's imageMetrics and parallaxUV, in the texture pixels it decodes at. wallImg
                // decodes the same file at the same size and fill mode, so its implicit size is
                // DMS's imageMetrics.nativeWidth and nativeHeight.
                const nw = wallImg.implicitWidth, nh = wallImg.implicitHeight;
                const tw = wallImg.sourceSize.width, th = wallImg.sourceSize.height;
                if (nw <= 0 || nh <= 0 || tw <= 0 || th <= 0)
                    return null;
                const screenAspect = tw / th;
                const cw = nw / nh < screenAspect ? tw : th * (nw / nh);
                const ch = nw / nh < screenAspect ? tw / (nw / nh) : th;
                const scale = Math.max(tw / cw, th / ch);
                const uvX = tw / (cw * scale), uvY = th / (ch * scale);
                const rangeX = cw / ch > screenAspect + 0.01 ? 1 - uvX : 0;
                const rangeY = cw / ch < screenAspect - 0.01 ? 1 - uvY : 0;
                if (rangeX === 0 && rangeY === 0)
                    return null;
                // DMS's shader samples the image at uv * uvScale + range * scroll / 100 over the output.
                return {
                    "x": -screenW * rangeX * sx / 100 / uvX,
                    "y": -screenH * rangeY * sy / 100 / uvY,
                    "w": screenW / uvX,
                    "h": screenH / uvY
                };
            }
            onWallScrollChanged: requestProbe()

            // ---- live video glass -----------------------------------------------------------

            // DMS's own video player lives in its wallpaper window, which a plugin can't reach. So
            // the plugin keeps a clock of where that player should be: it runs while DMS's player
            // runs (DMS pauses it when the screen is locked or off, under a fullscreen window and
            // while niri's overview blurs the wallpaper) and restarts when the video changes. The
            // clock lives in a plugin global, so it survives plugin reloads; it costs nothing
            // but a few bindings when live video glass is off.
            readonly property bool videoWall: VideoWallpaperService.isVideo(sourcePath)
            // The same conditions as DMS's WallpaperBackground (videoShouldPlay).
            readonly property bool overviewBlurs: SettingsData.blurWallpaperOnOverview && (CompositorService.overviewActiveOnScreen ? CompositorService.overviewActiveOnScreen(screen) : CompositorService.isNiri && NiriService.inOverview)
            readonly property bool videoPausedOnBattery: videoWall && (SettingsData.pauseVideoWallpaperOnBattery ?? false) && BatteryService.batteryAvailable && !BatteryService.isPluggedIn
            readonly property bool dmsVideoPlays: videoWall && !IdleService.isShellLocked && !IdleService.monitorsOff && !overviewBlurs && !videoPausedOnBattery && !CompositorService.fullscreenToplevelOnScreen(screen)
            onSourcePathChanged: Qt.callLater(updateClock)
            // Deferred, so the bindings above have all caught up.
            onDmsVideoPlaysChanged: Qt.callLater(updateClock)
            onScreenChanged: Qt.callLater(updateClock)

            function clockKey() {
                return "videoClock:" + (screen?.name ?? "");
            }

            // Clock: {src, base: ms played before `since`, since: when it last started running
            // (null while paused), start: when DMS first plays this video, screen: the output
            // object it plays on, checks: clock checks used (see beginClockCheck), lastCheck,
            // verified: whether a check has ever confirmed it, wides: whole-video searches used,
            // refunds: checks given back, checking: whether a check is running, problem: what the
            // last one ran into ("nogrim"), if anything}.
            function updateClock() {
                const svc = root.pluginService;
                if (!svc || !screen)
                    return;
                const old = svc.getGlobalVar(root.pluginId, clockKey(), null);
                // Whether this output's wallpaper was already seen this shell session.
                const seenKey = "videoSeen:" + screen.name;
                const seen = svc.getGlobalVar(root.pluginId, seenKey, null) === true;
                if (!seen)
                    svc.setGlobalVar(root.pluginId, seenKey, true);
                const now = Date.now();
                let c = null;
                if (!videoWall) {
                    if (!old)
                        return;
                } else if (!old || old.src !== sourcePath || (old.screen && old.screen !== screen)) {
                    // (A new output object for the same name: DMS made a new player, which starts over.)
                    // A video that was already playing as the shell started began roughly half a
                    // second before plugins load (measured here: 300-550ms, varying per start; the
                    // clock check in ClockCheck.qml then measures it). That guess is only right at
                    // shell start: when the plugin is first enabled later, the video may be anywhere,
                    // so when the first check finds nothing near the guess, the second searches the
                    // whole video. One we saw DMS switch to starts about a fifth of a second later,
                    // while its still frame fades in underneath (measured with DMS 2.2.1).
                    const start = now + (seen ? 200 : -450);
                    c = {
                        "src": sourcePath,
                        "base": 0,
                        "start": start,
                        "since": dmsVideoPlays ? start : null,
                        "screen": screen,
                        "checks": 0,
                        "lastCheck": 0,
                        "verified": false,
                        "wides": 0,
                        "refunds": 0,
                        "checking": false,
                        "problem": ""
                    };
                } else if (dmsVideoPlays && old.since === null) {
                    // The crossfade runs even while DMS is paused, so it may be over already.
                    // DMS's player doesn't pause and resume exactly with the clock, and drifts a little
                    // each time it loops: allow one more check on resuming, at most once a minute.
                    const recheck = now - (old.lastCheck ?? 0) > 60000;
                    c = Object.assign({}, old, {
                        "since": Math.max(now, old.start),
                        "screen": screen,
                        "checks": recheck ? Math.min(old.checks ?? 0, 1) : (old.checks ?? 0)
                    });
                } else if (!dmsVideoPlays && old.since !== null) {
                    c = Object.assign({}, old, {
                        "base": old.base + Math.max(0, now - old.since),
                        "since": null,
                        "screen": screen
                    });
                } else {
                    return;
                }
                svc.setGlobalVar(root.pluginId, clockKey(), c);
            }

            function currentClock() {
                const c = screen ? root.pluginService?.getGlobalVar(root.pluginId, clockKey(), null) : null;
                return c && c.src === sourcePath ? c : null;
            }

            // Where DMS's player should be now (ms), or null without a clock.
            function position() {
                const c = currentClock();
                if (!c)
                    return null;
                const pos = c.base + (c.since !== null ? Math.max(0, Date.now() - c.since) : 0);
                const d = videoInfo?.ms ?? 0;
                return d > 0 ? pos % d : pos;
            }

            // VideoStrip.qml prepares the clip to show; it only exists while it's needed. It has a
            // folder of its own because Qt lists a folder once: a file that an update adds next to
            // this one can't be loaded until DMS restarts, but a new folder can.
            readonly property bool liveWanted: root.liveVideo && videoWall
            readonly property var videoInfo: videoStrip.item?.info ?? null
            readonly property var clip: videoStrip.item?.ready ? videoStrip.item.clip : null
            Loader {
                id: videoStrip
                active: win.liveWanted
                source: Qt.resolvedUrl("video/VideoStrip.qml") + "?v=3"
                onLoaded: {
                    item.win = win;
                    item.host = root;
                }
            }

            readonly property string liveState: {
                if (!liveWanted)
                    return "";
                // Its file is there but can't be loaded: left over from an update (see videoStrip).
                if (videoStrip.status === Loader.Error)
                    return "restart";
                if (clip)
                    return !livePlaying ? "paused" : liveSync ? "playing-" + liveSync : "playing";
                return videoStrip.item?.problem || (videoPausedOnBattery ? "paused" : "preparing");
            }
            // Deferred: publishing it changes the plugin globals that liveSync reads.
            onLiveStateChanged: Qt.callLater(publishLiveState)
            function publishLiveState() {
                root.setLiveState(screen?.name ?? "", liveState);
            }

            // Whether the glass is known to be in step with DMS's video: "synced" once a clock check
            // confirmed it, "" while that's still to come, or why it can't be told: "nogap" (nowhere
            // to compare them), "nogrim" (no screenshots) or "unsure" (the checks matched nothing).
            readonly property string liveSync: {
                const _dep = root.pluginService?.globalVars;
                const c = currentClock();
                if (!c || !clip)
                    return "";
                if (c.verified)
                    return "synced";
                if (!clip.sig)
                    return videoInfo?.fps > 0 ? "nogap" : "unsure";
                if (c.problem)
                    return c.problem;
                return (c.checks ?? 0) >= 2 && !c.checking ? "unsure" : "";
            }

            // The player only exists while it plays, and for a short while after DMS pauses or the
            // bar hides, so a quick overview or unlock doesn't reload it. On battery DMS leaves the
            // paused frame on screen, so the glass keeps its frame as well (if it ever played).
            readonly property bool livePlaying: dmsVideoPlays && shown
            readonly property bool liveHeld: {
                const _dep = root.pluginService?.globalVars;
                return videoPausedOnBattery && (currentClock()?.base ?? 0) > 0;
            }
            onLivePlayingChanged: {
                if (livePlaying)
                    liveGrace.stop();
                else
                    liveGrace.restart();
            }
            Timer {
                id: liveGrace
                interval: 20000
            }

            // ---- measuring the clock against the screen ----------------------------------------

            // The wallpaper in the gap between the resting glass and the screen edge, away from the
            // glass's rounded ends (output coordinates), or null when there's no usable gap.
            function gapBand() {
                const b = lastShown;
                if (!b)
                    return null;
                const m = 2; // clear of the glass edge and the screen edge
                let r = null;
                if (!barVertical) {
                    const x = b.x + b.h, w = b.w - 2 * b.h;
                    if (anchors.bottom && !anchors.top)
                        r = Qt.rect(x, b.y + b.h + m, w, screenH - 1 - (b.y + b.h + m));
                    else if (anchors.top && !anchors.bottom)
                        r = Qt.rect(x, 1, w, b.y - m - 1);
                } else {
                    const y = b.y + b.w, h = b.h - 2 * b.w;
                    if (anchors.right && !anchors.left)
                        r = Qt.rect(b.x + b.w + m, y, screenW - 1 - (b.x + b.w + m), h);
                    else if (anchors.left && !anchors.right)
                        r = Qt.rect(1, y, b.x - m - 1, h);
                }
                return r && r.width >= 3 && r.height >= 3 ? r : null;
            }

            // The shell-start guess for the clock can be off by a tenth of a second or more. So
            // shortly after the glass starts moving (at most twice per clock, and once more after
            // DMS resumes the video, see updateClock), ClockCheck.qml matches a few screenshots of
            // the gap between the glass and the screen edge against fingerprints of the video, to
            // see which frame DMS really shows, and the clock is corrected.
            readonly property bool clockUnchecked: {
                const _dep = root.pluginService?.globalVars;
                const c = currentClock();
                return c !== null && c.since !== null && (c.checks ?? 0) < 2;
            }
            readonly property bool canCheck: livePlaying && !!clip?.sig
            readonly property bool wantCheck: canCheck && clockUnchecked

            function setClock(c) {
                root.pluginService.setGlobalVar(root.pluginId, clockKey(), c);
            }

            // Starts a check of this output's clock, if it has one to spare and no other bar on
            // this output is checking it. Counted before it runs, so it can never repeat endlessly.
            // Returns what endClockCheck and correctClock need, or null. `wide`: search the whole
            // video, not just around the clock. Only for the last attempt on a clock no check has
            // confirmed yet (its guess may be off by any amount); the first attempt is the cheap one,
            // and a confirmed clock is never searched wide, where a false match could only do harm.
            // At most twice per clock: where the gap's picture never moves no search can match, and
            // each later resume would otherwise go through the whole video again.
            function beginClockCheck() {
                const c = currentClock();
                const name = screen?.name ?? "";
                const owner = root.checkOwners[name];
                const now = Date.now();
                if (!c || c.since === null || c.since > now || (c.checks ?? 0) >= 2)
                    return null;
                if (owner && owner.key !== modelData && now - owner.at < 15000)
                    return null;
                root.checkOwners[name] = {
                    "key": modelData,
                    "at": now
                };
                c.checks = (c.checks ?? 0) + 1;
                c.lastCheck = now;
                c.checking = true;
                const wide = !c.verified && c.checks >= 2 && (c.wides ?? 0) < 2;
                if (wide)
                    c.wides = (c.wides ?? 0) + 1;
                setClock(c);
                return {
                    "screen": name,
                    "src": c.src,
                    "start": c.start,
                    "wide": wide,
                    "verified": c.verified === true
                };
            }

            // `problem`: what the check ran into, or "", if it ran to its end.
            function endClockCheck(t, problem) {
                if (root.checkOwners[t.screen]?.key === modelData)
                    delete root.checkOwners[t.screen];
                const c = currentClock();
                if (!c || c.src !== t.src || c.start !== t.start || screen?.name !== t.screen)
                    return;
                setClock(Object.assign({}, c, {
                    "checking": false,
                    "problem": problem ?? c.problem ?? ""
                }));
            }

            // Gives a check back that was cut short because the bar hid or DMS paused, so a bar that
            // hides by itself still gets its clock checked. A few times per clock at most.
            function refundClockCheck(t) {
                const c = currentClock();
                if (!c || c.src !== t.src || c.start !== t.start || (c.refunds ?? 0) >= 5)
                    return;
                setClock(Object.assign({}, c, {
                    "checks": Math.max(0, c.checks - 1),
                    "wides": Math.max(0, (c.wides ?? 0) - (t.wide ? 1 : 0)),
                    "refunds": (c.refunds ?? 0) + 1
                }));
            }

            // Where the clock was at time `t` (ms since the epoch), or null.
            function clockPositionAt(t) {
                const c = currentClock();
                const d = videoInfo?.ms ?? 0;
                if (!c || c.since === null || d <= 0)
                    return null;
                return (c.base + Math.max(0, t - c.since)) % d;
            }

            // Moves the clock by `delta` ms, and marks it as checked and verified, unless it's another
            // clock by now.
            function correctClock(delta, t) {
                const c = currentClock();
                if (!c || c.since === null || c.src !== t.src || c.start !== t.start || screen?.name !== t.screen)
                    return;
                c.since -= delta;
                c.checks = 2;
                c.verified = true;
                setClock(c);
            }

            Item {
                id: wallRoot
                x: -win.winX
                y: -win.winY
                width: win.screenW
                height: win.screenH

                // The wallpaper as it is now (or will be, once the old one has faded): what the
                // text colour is measured on.
                Item {
                    id: picture
                    anchors.fill: parent

                    Rectangle {
                        anchors.fill: parent
                        color: win.wallpaperIsColor ? win.wallpaper : SettingsData.effectiveWallpaperBackgroundColor
                    }

                    Image {
                        id: wallImg
                        // Not drawn while the video covers all the glass can show of it.
                        visible: !win.liveCovers
                        // In Scrolling mode, the whole image placed like DMS does it (wallScroll). The
                        // fill mode stays put so the decoded size doesn't change, and the image keeps its
                        // own size and is stretched by a transform, because a crop into a box of almost
                        // its shape trims a whole texel off one side.
                        x: win.wallScroll ? win.wallScroll.x : 0
                        y: win.wallScroll ? win.wallScroll.y : 0
                        width: win.wallScroll ? implicitWidth : parent.width
                        height: win.wallScroll ? implicitHeight : parent.height
                        transform: win.wallScroll ? [wallStretch] : []
                        source: win.pictureUrl
                        asynchronous: true
                        retainWhileLoading: true
                        smooth: true
                        mipmap: true
                        cache: true
                        sourceSize: Qt.size(Math.min(Math.round(win.screenW * win.pxRatio), 8192), Math.min(Math.round(win.screenH * win.pxRatio), 8192))
                        fillMode: Theme.getFillMode(SessionData.getMonitorWallpaperFillMode(win.screen?.name ?? ""))
                        onFillModeChanged: win.requestProbe()
                        onStatusChanged: {
                            if (status === Image.Ready)
                                win.pictureLoaded();
                            else if (status === Image.Error)
                                win.endFade();
                        }

                        Scale {
                            id: wallStretch
                            xScale: win.wallScroll ? win.wallScroll.w / wallImg.implicitWidth : 1
                            yScale: win.wallScroll ? win.wallScroll.h / wallImg.implicitHeight : 1
                        }
                    }

                    // The clip of the strip behind the bar, over the still frame.
                    Loader {
                        id: liveVideo
                        readonly property rect area: win.clip?.rect ?? Qt.rect(0, 0, 0, 0)
                        x: area.x
                        y: area.y
                        width: area.width
                        height: area.height
                        active: win.clip !== null && (win.livePlaying || liveGrace.running || win.liveHeld)
                        // Qt caches components by URL for the life of the shell; bump ?v= after editing the file.
                        source: Qt.resolvedUrl("LiveVideoLayer.qml") + "?v=19"
                        onLoaded: item.clock = win

                        Binding {
                            target: liveVideo.item
                            when: liveVideo.item !== null
                            property: "source"
                            value: win.clip
                        }
                        Binding {
                            target: liveVideo.item
                            when: liveVideo.item !== null
                            property: "play"
                            value: win.livePlaying
                        }
                        Binding {
                            target: liveVideo.item
                            when: liveVideo.item !== null
                            property: "maxFps"
                            value: BatteryService.batteryAvailable && !BatteryService.isPluggedIn ? 30 : 1000
                        }
                    }
                }

                // The previous wallpaper, while it fades away.
                Item {
                    anchors.fill: parent
                    visible: win.oldAmount > 0
                    opacity: win.oldAmount
                    // The picture and the colour beside it have to fade as one.
                    layer.enabled: visible && wallImg.fillMode !== Image.PreserveAspectCrop && wallImg.fillMode !== Image.Stretch

                    Rectangle {
                        anchors.fill: parent
                        visible: parent.layer.enabled
                        color: SettingsData.effectiveWallpaperBackgroundColor
                    }

                    // Everything that goes into Qt's cache key has to match wallImg.
                    Image {
                        id: wallOld
                        anchors.fill: parent
                        asynchronous: true
                        smooth: true
                        mipmap: true
                        cache: true
                        sourceSize: wallImg.sourceSize
                        fillMode: wallImg.fillMode
                    }
                }
            }

            // Lives as long as the live video layer; does nothing between checks.
            Loader {
                id: clockCheck
                active: liveVideo.item !== null && !!win.clip?.sig
                source: Qt.resolvedUrl("ClockCheck.qml") + "?v=12"
                onLoaded: item.clock = win

                Binding {
                    target: clockCheck.item
                    when: clockCheck.item !== null
                    property: "folder"
                    value: win.clip?.file ?? ""
                }
                Binding {
                    target: clockCheck.item
                    when: clockCheck.item !== null
                    property: "sig"
                    value: win.clip?.sig ?? null
                }
                Binding {
                    target: clockCheck.item
                    when: clockCheck.item !== null
                    property: "canRun"
                    value: win.canCheck
                }
                Binding {
                    target: clockCheck.item
                    when: clockCheck.item !== null
                    property: "checkWanted"
                    value: win.wantCheck
                }
            }

            // Output-clamped area around the window, in logical output coordinates. On the side with
            // room for the shadow that room counts: the glass itself never reaches into it.
            function areaAround(margin) {
                const free = Math.max(0, margin - shadowRoom);
                const l = padX > 0 ? free : margin, t = padY > 0 ? free : margin;
                const r = barVertical && padX === 0 ? free : margin, b = !barVertical && padY === 0 ? free : margin;
                const x0 = Math.max(0, winX - l), y0 = Math.max(0, winY - t);
                const x1 = Math.min(screenW, winX + width + r), y1 = Math.min(screenH, winY + height + b);
                return Qt.rect(x0, y0, Math.max(1, x1 - x0), Math.max(1, y1 - y0));
            }

            // Wallpaper under and just around the window, one texel per device pixel.
            readonly property rect sharpArea: areaAround(24)
            // Wider, downscaled copy for the frost blur.
            readonly property rect blurArea: areaAround(40)
            // What the glass at rest can show of the wallpaper, which is all a live video clip needs: the
            // body, as far around it as the frost (18 px at most) and, for "wrap", the lens (16) reach,
            // and on to the screen edge, for the bar sliding in and the clock check.
            readonly property rect liveArea: {
                const b = lastShown;
                if (!b || root.shapeMode !== "capsule")
                    return blurArea; // the wings of the bar's own shape reach further
                const m = root.lensMode === "wrap" ? 36 : 20;
                const x0 = barVertical && anchors.left ? 0 : Math.max(0, b.x - m), y0 = !barVertical && anchors.top ? 0 : Math.max(0, b.y - m);
                const x1 = barVertical && anchors.right ? screenW : Math.min(screenW, b.x + b.w + m), y1 = !barVertical && anchors.bottom ? screenH : Math.min(screenH, b.y + b.h + m);
                return Qt.rect(x0, y0, Math.max(1, x1 - x0), Math.max(1, y1 - y0));
            }
            readonly property bool liveCovers: {
                const c = liveVideo.item?.opacity === 1 ? clip?.rect : null, a = liveArea;
                return !!c && c.x <= a.x + 0.5 && c.y <= a.y + 0.5 && c.x + c.width >= a.x + a.width - 0.5 && c.y + c.height >= a.y + a.height - 0.5;
            }
            readonly property size blurSize: Qt.size(Math.max(1, Math.round(blurArea.width / 3)), Math.max(1, Math.round(blurArea.height / 3)))

            ShaderEffectSource {
                id: sharpSrc
                sourceItem: wallRoot
                hideSource: true
                live: true
                smooth: true
                sourceRect: win.sharpArea
                textureSize: Qt.size(Math.max(1, Math.round(win.sharpArea.width * win.pxRatio)), Math.max(1, Math.round(win.sharpArea.height * win.pxRatio)))
                visible: false
            }

            ShaderEffectSource {
                id: smallSrc
                sourceItem: wallRoot
                hideSource: true
                live: true
                smooth: true
                sourceRect: win.blurArea
                textureSize: win.blurSize
                visible: false
            }

            // The blur is a pass of its own, so it only runs when the picture changes.
            ShaderEffect {
                id: blurPass
                width: win.blurSize.width
                height: win.blurSize.height
                blending: false
                property var source: smallSrc
                readonly property real px: 3 + 12 * root.frost
                property vector2d radius: Qt.vector2d(px / win.blurArea.width, px / win.blurArea.height)
                fragmentShader: Qt.resolvedUrl("shaders/blur.frag.qsb") + "?v=1"
            }

            ShaderEffectSource {
                id: blurSrc
                sourceItem: blurPass
                hideSource: true
                live: true
                smooth: true
                textureSize: win.blurSize
                visible: false
            }

            ShaderEffect {
                anchors.fill: parent
                visible: win.drawGeo.valid && win.appear > 0
                blending: true

                property var sharpTex: sharpSrc
                property var blurTex: blurSrc
                property vector2d winSize: Qt.vector2d(win.width, win.height)
                property vector4d body: win.drawGeo.body ?? Qt.vector4d(0, 0, 0, 0)
                property vector4d radii: win.drawGeo.radii ?? Qt.vector4d(0, 0, 0, 0)
                property vector4d wingA: win.drawGeo.wingA?.rect ?? Qt.vector4d(0, 0, 0, 0)
                property vector4d wingAC: win.drawGeo.wingA?.disc ?? Qt.vector4d(0, 0, 1, 1)
                property vector4d wingB: win.drawGeo.wingB?.rect ?? Qt.vector4d(0, 0, 0, 0)
                property vector4d wingBC: win.drawGeo.wingB?.disc ?? Qt.vector4d(0, 0, 1, 1)
                property vector4d sharpRect: Qt.vector4d(win.sharpArea.x - win.winX, win.sharpArea.y - win.winY, win.sharpArea.width, win.sharpArea.height)
                property vector4d blurRect: Qt.vector4d(win.blurArea.x - win.winX, win.blurArea.y - win.winY, win.blurArea.width, win.blurArea.height)
                property vector4d tint: Qt.vector4d(root.tintColor.r, root.tintColor.g, root.tintColor.b, root.tintStrength)
                property real pxRatio: win.pxRatio
                readonly property real thickness: win.drawGeo.thickness ?? 0
                // A narrow rim: under a third of the bar's thickness.
                property real bevel: Math.max(3, Math.min(14, thickness * 0.28))
                property real depth: root.refraction * bevel * 0.8
                property real lensSign: root.lensMode === "wrap" ? -1 : 1
                property real frost: Math.min(1, root.frost * 1.5)
                property real saturation: root.saturation
                property real dispersion: root.dispersion * 0.4
                property real highlight: root.rimHighlight
                property real lift: 0.03
                property real fgLight: win.fgLight ? 1 : 0
                property real scrim: root.scrim
                property real shadow: root.shadow
                property vector4d contentTint: Qt.vector4d(win.avgColor.r, win.avgColor.g, win.avgColor.b, win.avgColor.a > 0 ? root.contentTint * 0.25 : 0)
                property vector2d hoverPos: Qt.vector2d(win.hoverPos.x, win.hoverPos.y)
                property real hover: root.hoverGlow ? win.hoverAmount : 0
                property real appear: win.appear

                // Qt caches shaders by URL for the life of the shell; bump ?v= after recompiling the .qsb.
                fragmentShader: Qt.resolvedUrl("shaders/liquid_glass.frag.qsb") + "?v=14"
            }
        }
    }

    // `dms ipc call liquidGlass set frost 40` (or `default`), `... get`, `... status`,
    // `... preset clear`, `... setup`, `... undoSetup`
    IpcHandler {
        target: "liquidGlass"

        function set(key: string, value: string): string {
            if (!root.pluginService)
                return "ERROR: no plugin service";
            const spec = root.settingSpecs[key];
            if (!spec)
                return "ERROR: no setting " + key + ". Settings: " + Object.keys(root.settingSpecs).join(", ");
            const v = value === "default" ? spec.def : root.checkedSetting(key, value);
            if (v === undefined)
                return "ERROR: " + key + " can be " + (spec.values ? spec.values.join(", ") : spec.min + " to " + spec.max) + ", or default";
            root.pluginService.savePluginData(root.pluginId, key, v);
            return "OK";
        }

        function get(): string {
            const all = Object.assign({}, root.pluginData);
            delete all.setupBackup;
            delete all.customMix;
            for (const key in root.settingSpecs)
                all[key] = root.setting(key);
            return JSON.stringify(all);
        }

        // What live video glass is doing, per output.
        function status(): string {
            return JSON.stringify(root.liveStates);
        }

        // One of the presets, or "custom" for the user's own mix from before; "" tells which is in use.
        function preset(name: string): string {
            if (name === "")
                return root.preset;
            if (root.applyPreset(name))
                return "OK";
            const names = Object.keys(root.presets).concat(root.customMix ? ["custom"] : []);
            return "ERROR: no preset " + name + ". Presets: " + names.join(", ");
        }

        // Sets the bars up for the glass, and puts them back.
        function setup(): string {
            if (root.barSetup === "frame")
                return "ERROR: the glass doesn't work with DMS's frame. Turn the frame off first";
            return root.setUpBars() > 0 ? "OK" : "OK: nothing to change";
        }

        function undoSetup(): string {
            if (!root.canUndoSetup)
                return "OK: nothing to undo";
            root.undoSetup();
            return "OK";
        }
    }

    Component.onDestruction: console.info("liquidGlassBar: stopped")
}
