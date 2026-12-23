import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Services

PluginSettings {
    id: root
    pluginId: "liquidGlassBar"

    component Heading: StyledText {
        width: parent?.width ?? 0
        topPadding: Theme.spacingM
        font.pixelSize: Theme.fontSizeLarge
        font.weight: Theme.fontWeightMedium
        color: Theme.primary
    }

    // What live video glass is doing on each output right now, published by the plugin.
    readonly property var liveStates: pluginService?.globalVars?.[pluginId]?.liveStates ?? ({})
    readonly property var liveTexts: ({
            "preparing": "Preparing the video. The glass shows a still frame until it's done.",
            "playing": "Playing. Checking that it's in step with the wallpaper.",
            "playing-synced": "Playing, in step with the wallpaper.",
            "playing-nogap": "Playing, but it may be a little out of step with the wallpaper. Checking that needs a gap between the bar and the screen edge: set Edge spacing in the bar's settings.",
            "playing-nogrim": "Playing, but it may be a little out of step with the wallpaper. Checking that needs grim, which isn't installed.",
            "playing-unsure": "Playing, but it may be a little out of step with the wallpaper. That couldn't be checked with this video, most likely because too little moves at the screen edge.",
            "paused": "Paused, along with the wallpaper or while the bar is hidden.",
            "restart": "Restart DMS (dms restart) to finish updating the plugin.",
            "noffmpeg": "ffmpeg isn't installed, so the glass shows a still frame.",
            "unreadable": "This video can't be read, so the glass shows a still frame.",
            "toolong": "This video is longer than 10 minutes, so the glass shows a still frame.",
            "toobig": "The prepared video would take more than 1 GB, so the glass shows a still frame.",
            "diskfull": "The disk is nearly full, so the glass shows a still frame.",
            "failed": "ffmpeg couldn't prepare this video, so the glass shows a still frame."
        })
    readonly property string liveText: {
        const names = Object.keys(liveStates);
        if (names.length === 0)
            return "The wallpaper isn't a video right now.";
        const line = name => liveTexts[liveStates[name]] ?? "";
        if (names.every(name => liveStates[name] === liveStates[names[0]]))
            return line(names[0]);
        return names.map(name => name + ": " + line(name)).join("\n");
    }

    // The running plugin, which sets the bar up and applies presets; null while it's turned off.
    readonly property var glass: pluginService?.pluginDaemonInstances?.[pluginId] ?? null
    readonly property bool needsSetup: glass?.barSetup === "covered" || glass?.barSetup === "partly"
    readonly property bool canUndoSetup: glass?.canUndoSetup ?? false

    component Hint: StyledText {
        width: parent?.width ?? 0
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    Heading {
        text: "Your bar"
        topPadding: 0
    }

    Hint {
        text: {
            switch (root.glass?.barSetup) {
            case "frame":
                return "The glass doesn't work with DMS's frame around the screen. Turn the frame off to use it.";
            case "covered":
                return "Your bar's own background is covering the glass. Set up my bar makes the bar and its widgets see-through, removes the border and goth corners, and floats the bar off the screen edge.";
            case "partly":
                return "The glass shows. For the full floating look, Set up my bar also makes the widgets see-through, removes the border and goth corners, and floats the bar off the screen edge.";
            case "ready":
                return "Your bar is set up for the glass." + (root.canUndoSetup ? " Undo puts back what Set up my bar changed." : "");
            }
            return "";
        }
    }

    Row {
        spacing: Theme.spacingS
        visible: root.needsSetup || root.canUndoSetup

        DButton {
            visible: root.needsSetup
            text: "Set up my bar"
            iconName: "auto_fix_high"
            onClicked: root.glass?.setUpBars()
        }

        DButton {
            visible: root.canUndoSetup
            variant: "tonal"
            text: "Undo"
            iconName: "undo"
            onClicked: root.glass?.undoSetup()
        }
    }

    // niri needs a few rules of its own, which only the user can add to their config.
    readonly property string niriRules: [
        '// Liquid Glass Bar: no blur of niri\'s own behind the bar, and the glass stays with the wallpaper',
        '// when you switch workspaces or open the overview. The last two also need',
        '// background-color "transparent" in your layout block, which DMS\'s own niri config already has.',
        'layer-rule {',
        '    match namespace="^dms:bar$"',
        '    background-effect {',
        '        blur false',
        '    }',
        '}',
        'layer-rule {',
        '    match namespace="^quickshell$"',
        '    place-within-backdrop true',
        '}',
        'layer-rule {',
        '    match namespace="^dms:liquid-glass$"',
        '    place-within-backdrop true',
        '}'
    ].join("\n") + "\n"
    // Whether niri's config lacks them, as far as we know.
    property bool niriRulesMissing: false

    Process {
        id: niriCheck
        command: ["sh", "-c", 'd="${XDG_CONFIG_HOME:-$HOME/.config}/niri"; [ -d "$d" ] || exit 2; grep -Rqs --include="*.kdl" "liquid-glass" "$d"']
        onExited: code => root.niriRulesMissing = code === 1
    }
    Timer {
        // Again every few seconds while they're missing, so the hint goes away once they're added.
        interval: 3000
        repeat: true
        triggeredOnStart: true
        running: CompositorService.isNiri && root.visible && (root.niriRulesMissing || !checkedOnce)
        property bool checkedOnce: false
        onTriggered: {
            checkedOnce = true;
            niriCheck.running = true;
        }
    }

    Hint {
        visible: root.niriRulesMissing
        text: "niri also needs a few rules, or it blurs the glass and moves it away from the wallpaper when you switch workspaces. Copy them and paste them at the end of ~/.config/niri/config.kdl."
    }

    DButton {
        visible: root.niriRulesMissing
        variant: "tonal"
        text: copied.running ? "Copied" : "Copy niri rules"
        iconName: copied.running ? "check" : "content_copy"
        onClicked: {
            Quickshell.execDetached(["dms", "cl", "copy", root.niriRules]);
            copied.restart();
        }

        Timer {
            id: copied
            interval: 2500
        }
    }

    Heading {
        text: "Preset"
        visible: root.glass !== null
    }

    DButtonGroup {
        id: presetGroup
        visible: root.glass !== null
        // Custom is the user's own mix of the sliders below.
        readonly property var names: ["clear", "balanced", "frosted"].concat(root.glass?.preset === "custom" || root.glass?.customMix ? ["custom"] : [])
        model: names.map(n => n[0].toUpperCase() + n.slice(1))
        currentIndex: names.indexOf(root.glass?.preset ?? "")
        onSelectionChanged: (index, selected) => {
            if (selected && names[index] !== root.glass?.preset)
                root.glass?.applyPreset(names[index]);
        }
    }

    Heading {
        text: "Glass"
    }

    SliderSetting {
        settingKey: "frost"
        label: "Frost"
        description: "Blur of the wallpaper seen through the glass."
        defaultValue: 50
        minimum: 0
        maximum: 100
        unit: "%"
    }

    SliderSetting {
        id: refraction
        settingKey: "refraction"
        label: "Refraction"
        description: "How strongly the narrow rounded rim bends the wallpaper. 0 is flat glass."
        defaultValue: 70
        minimum: 0
        maximum: 100
        unit: "%"
    }

    SelectionSetting {
        visible: refraction.value > 0
        settingKey: "lensMode"
        label: "Edge lensing"
        description: "Magnify bends light like a real convex rim, enlarging what lies just inside the edge. Wrap pulls what lies just beyond the edge into the rim."
        options: [
            {
                "label": "Magnify",
                "value": "magnify"
            },
            {
                "label": "Wrap",
                "value": "wrap"
            }
        ]
        defaultValue: "magnify"
    }

    SliderSetting {
        visible: refraction.value > 0
        settingKey: "dispersion"
        label: "Chromatic fringe"
        description: "Colour separation in the refracted rim."
        defaultValue: 15
        minimum: 0
        maximum: 100
        unit: "%"
    }

    SelectionSetting {
        settingKey: "shape"
        label: "Shape"
        description: "Capsule gives the glass fully rounded ends inside the bar; Bar follows the bar's own corners."
        options: [
            {
                "label": "Capsule",
                "value": "capsule"
            },
            {
                "label": "Bar",
                "value": "bar"
            }
        ]
        defaultValue: "capsule"
    }

    SliderSetting {
        settingKey: "shadow"
        label: "Drop shadow"
        defaultValue: 50
        minimum: 0
        maximum: 100
        unit: "%"
    }

    Heading {
        text: "Light and motion"
    }

    SliderSetting {
        settingKey: "rimHighlight"
        label: "Rim highlight"
        description: "Specular edge light, brightest along the top edge."
        defaultValue: 70
        minimum: 0
        maximum: 100
        unit: "%"
    }

    ToggleSetting {
        settingKey: "hoverGlow"
        label: "Hover glow"
        description: "A soft light follows the pointer across the glass."
        defaultValue: true
    }

    ToggleSetting {
        settingKey: "showHideAnimation"
        label: "Show/hide animation"
        description: "The glass gently forms when the bar appears and melts away when it hides."
        defaultValue: true
    }

    Heading {
        text: "Colour and text"
    }

    ToggleSetting {
        settingKey: "adaptiveForeground"
        label: "Adaptive text colour"
        description: "Like the macOS menu bar: the bar's text, icons and pills turn light over a dark wallpaper and dark over a light one, whatever the light/dark mode."
        defaultValue: true
    }

    SliderSetting {
        settingKey: "contrast"
        label: "Legibility scrim"
        description: "A faint shade (at most about 6%) behind the text, only where the wallpaper fights the text colour."
        defaultValue: 50
        minimum: 0
        maximum: 100
        unit: "%"
    }

    SliderSetting {
        settingKey: "contentTint"
        label: "Wallpaper tint"
        description: "Lets the glass pick up the colours of the wallpaper behind it."
        defaultValue: 30
        minimum: 0
        maximum: 100
        unit: "%"
    }

    SliderSetting {
        settingKey: "saturation"
        label: "Saturation"
        description: "Colour boost of what is seen through the glass. 100 leaves it unchanged."
        defaultValue: 108
        minimum: 50
        maximum: 250
        unit: "%"
    }

    SliderSetting {
        id: tintStrength
        settingKey: "tintStrength"
        label: "Tint strength"
        description: "Colours the glass itself. 0 leaves it clear."
        defaultValue: 0
        minimum: 0
        maximum: 60
        unit: "%"
    }

    SelectionSetting {
        visible: tintStrength.value > 0
        settingKey: "tintMode"
        label: "Tint colour"
        description: "Auto uses white in light mode and near-black in dark mode."
        options: [
            {
                "label": "Auto",
                "value": "auto"
            },
            {
                "label": "White",
                "value": "white"
            },
            {
                "label": "Black",
                "value": "black"
            },
            {
                "label": "Surface",
                "value": "surface"
            },
            {
                "label": "Primary",
                "value": "primary"
            }
        ]
        defaultValue: "auto"
    }

    Heading {
        text: "Video wallpapers"
    }

    ToggleSetting {
        id: liveVideo
        settingKey: "liveVideo"
        label: "Live video glass"
        description: "With a video wallpaper, the glass moves along with the video instead of showing a still frame. Needs ffmpeg. Uses a little more battery: the glass shows frames of a small clip of the video behind the bar."
        defaultValue: false
    }

    StyledText {
        visible: liveVideo.value
        width: parent.width
        text: root.liveText
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.primary
        wrapMode: Text.WordWrap
    }

    SelectionSetting {
        visible: liveVideo.value
        settingKey: "liveFps"
        label: "Live video frame rate"
        description: "The most times a second the moving glass updates; slower videos keep their own rate. 60 keeps up with most videos. Videos longer than 2 minutes, and any video on battery, use 30 at most."
        options: [
            {
                "label": "15",
                "value": "15"
            },
            {
                "label": "24",
                "value": "24"
            },
            {
                "label": "30",
                "value": "30"
            },
            {
                "label": "60",
                "value": "60"
            }
        ]
        defaultValue: "60"
    }
}
