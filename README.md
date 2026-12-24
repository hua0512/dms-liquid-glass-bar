# ✨ Liquid Glass Bar

**Give your DankMaterialShell bar the macOS Tahoe "Liquid Glass" look.**

![The liquid glass bar floating over a dusk wallpaper](assets/hero.png)

Your bar becomes a clear glass capsule floating just above the edge of the screen. Its curved edges bend and magnify the wallpaper behind it, light catches the rim and follows your pointer, and a soft shadow lifts it off the desktop. It's real refraction, not just blur.

## See it in action

**Follows your wallpaper, and keeps text readable on any of them**

![Switching wallpapers: the glass and text colour follow along](assets/wallpaper-switch.webp)

**Edges that bend the light**: look how the stripes curve into the rim

![Close-up of the glass edge bending striped wallpaper](assets/edge-closeup.png)

**White text over dark wallpapers, dark text over light ones**

![The bar over a dark, a light and a blue wallpaper](assets/adaptive.png)

**The glass melts away and forms again when the bar hides and shows**

![The bar hiding and showing](assets/show-hide.webp)

**Live video glass** (optional): with a video wallpaper, the glass moves in step with it, at up to 60 fps

![Coloured lights of a video wallpaper drifting through the glass](assets/live-video.webp)

**One click sets up your bar, and presets change the look**

![Clicking Set up my bar turns the bar into glass; then the Clear, Frosted and Balanced presets](assets/setup.webp)

## Why you'll like it

- 🫧 **Real glass, not just blur.** The edges bend the wallpaper like a thick pane of glass.
- 🌗 **Always readable.** Like the macOS menu bar, text and icons turn white over dark wallpapers and dark over light ones, in both light and dark mode.
- 🖼️ **Follows your wallpaper.** The glass picks up the wallpaper's colours, fades along when you change the wallpaper, and the text turns light or dark on the way.
- ✨ **Alive, but calm.** A soft light follows your pointer over the bar, and the glass forms and melts away when the bar shows or hides.
- 🎚️ **Make it yours.** Three presets to start from, and sliders for refraction, frost, highlights, tint, shadow and more.
- 🔋 **Battery friendly.** Nothing animates in the background. It only redraws when something changes or while you're pointing at the bar.

## Install

```sh
git clone https://github.com/hua0512/dms-liquid-glass-bar ~/.config/DankMaterialShell/plugins/liquidGlassBar
dms ipc call plugins enable liquidGlassBar
```

Then open **Settings → Plugins → Liquid Glass Bar**:

1. Press **Set up my bar**. It makes the bar and its widgets see-through, removes the border and goth corners, and floats the bar off the screen edge. **Undo** puts everything back.
2. **On niri**, press **Copy niri rules** and paste them at the end of `~/.config/niri/config.kdl`.
3. Pick a **preset**: *Clear*, *Balanced* or *Frosted*. Fine-tune it with the sliders if you like; your own mix stays available as *Custom*.

That's it.

<details>
<summary><b>What setup changes, and the niri rules</b></summary>

**Set up my bar** changes these in **Settings → Bar → Appearance**, for every bar that isn't an island. You can also set them yourself:

- the bar's **transparency** to **0**, its **border** off
- **Placement** to **Floating**, **Edge spacing** to **8** (more is kept) and **Goth corners** off
- under **Widget style → Background**, **Override** on and **Opacity** at **0**, so the widgets sit straight on the glass

**The niri rules:** the first turns off the compositor's own blur for the bar. The other two keep the glass still, together with the wallpaper, so it doesn't slide away when you switch workspaces or shrink into the overview (and fade back in late) when you open and close it:

```kdl
layer-rule {
    match namespace="^dms:bar$"
    background-effect {
        blur false
    }
}
layer-rule {
    match namespace="^quickshell$"
    place-within-backdrop true
}
layer-rule {
    match namespace="^dms:liquid-glass$"
    place-within-backdrop true
}
```

Keep the last two rules together: with only the glass rule, the wallpaper would cover the glass. They also need a transparent workspace background, or niri draws a plain grey over the wallpaper. DMS's own niri config already has this:

```kdl
layout {
    background-color "transparent"
}
```

</details>

## Make it yours

Start from a preset:

![The same bar with the Clear, Balanced and Frosted presets](assets/presets.png)

Then open **Settings → Plugins → Liquid Glass Bar** and adjust:

| Setting | What it does |
|---|---|
| **Preset** | *Clear*, *Balanced* (the defaults) or *Frosted*. Sets the look sliders in one go; *Custom* brings your own mix back |
| **Frost** | Clear glass, or soft and milky |
| **Refraction** | How strongly the edges bend the wallpaper |
| **Edge lensing** | *Magnify* (like a lens) or *Wrap* (the edge curls in what's beyond it) |
| **Rim highlight** | How bright the light on the edge is |
| **Shape** | Rounded *capsule*, or follow your bar's own corners |
| **Saturation** | Colour boost of the wallpaper behind the glass |
| **Chromatic fringe** | A subtle rainbow at the very edge |
| **Tint colour / strength** | Tint the glass white, black or in your theme colours |
| **Legibility scrim** | A faint shade behind text over busy wallpapers |
| **Drop shadow** | Lift the bar off the desktop |
| **Wallpaper tint** | How much the glass picks up the wallpaper's colours |
| **Hover glow** | A soft light that follows your pointer over the bar |
| **Show/hide animation** | The glass forms and melts away when the bar shows or hides (off while DMS's *reduce motion* is on) |
| **Adaptive text colour** | Turn off to keep your theme's text colour |
| **Live video glass** | With a video wallpaper, the glass moves along with the video. Off by default. The settings page shows what it's doing, and whether it's in step with the wallpaper |
| **Live video frame rate** | The most times a second the moving glass updates: 15, 24, 30 or 60 (slower videos keep their own rate). Videos longer than 2 minutes, and any video on battery, use 30 at most |

You can also change settings from a script or a keybind:

```sh
dms ipc call liquidGlass set frost 60
dms ipc call liquidGlass set frost default
dms ipc call liquidGlass get      # every setting
dms ipc call liquidGlass status   # what live video glass is doing on each screen
dms ipc call liquidGlass preset frosted   # or clear, balanced, custom
dms ipc call liquidGlass setup    # set the bar up for the glass
dms ipc call liquidGlass undoSetup
```

## Good to know

- **Requirements:** DankMaterialShell / Dux Shell **2.1 or newer** with a normal docked bar (island mode and DMS's frame around the screen aren't supported). Made and tested on **niri**.
- **Only the wallpaper is bent.** A floating window behind the bar shows through clearly instead.
- **Scroll fill mode:** the glass follows the wallpaper's per-workspace position, catching up just after DMS's own slide settles. Video wallpapers stay centred, as DMS plays them.
- **Video wallpapers** show a still frame in the glass, unless you turn on **Live video glass**. It needs **ffmpeg**: the first time you use a video, the plugin spends a few seconds preparing the strip behind the bar, and shows the still frame until that's done (or for good, without ffmpeg). After that it costs a little extra battery, a bit less at a lower frame rate. It pauses whenever DMS pauses its video (on battery too, if you've set DMS to do that) or the bar is hidden. Videos longer than 10 minutes always keep the still frame. The prepared strips live in `~/.cache/dms-liquid-glass-bar`, which is kept to around 200 MB, though the strip in use can take up to about 1 GB. Shortly after the glass starts moving (and again now and then when DMS resumes the video), the plugin takes a few tiny screenshots of the wallpaper between the bar and the screen edge with **grim** to line the glass up with DMS's video, so the two usually stay within a couple of hundredths of a second. That needs grim and a small gap there (a floating bar); without them, or if nothing moves in the gap, the glass can be up to about half a second ahead or behind, or more if you turned the plugin on while the video was already playing. The settings page tells you when that's the case, and why.
- **DMS updates may break it.** The plugin hooks into DMS's bar, so a major DMS update could break it. If that happens, the glass simply doesn't appear and nothing else breaks. Please [open an issue](https://github.com/hua0512/dms-liquid-glass-bar/issues).

## Turn it off

Press **Undo** in the plugin's settings to put your bar back, then turn the plugin off:

```sh
dms ipc call liquidGlass undoSetup
dms ipc call plugins disable liquidGlassBar
```

If you set the bar up by hand, change it back in **Settings → Bar → Appearance**.

<details>
<summary><b>How it works (for the curious)</b></summary>

A desktop shell can't see what's behind it, and niri can only blur. But a docked bar reserves its own strip of the screen, so the only thing behind it is your wallpaper.

So the plugin draws your wallpaper under the bar, lined up pixel for pixel, and runs it through a glass shader. The shader traces the bar's rounded outline and bends the image along the rim. It then adds a little colour dispersion, frost, a tint from the average wallpaper colour, a light ring on the rim and a shadow. The frost is blurred in a small pass of its own that only runs when the picture changes. Another small shader swaps the bar's text and icons to light or dark colours when the wallpaper calls for it, going by a tiny snapshot of the wallpaper behind the bar.

The glass only redraws when something changes: briefly while the wallpaper changes or the bar shows or hides, and at most about 30 times a second while the pointer moves over the bar.

**Live video glass** can't reach DMS's own video player, so it shows its own copy of the picture. ffmpeg cuts out just the strip the glass looks at (cropped the way DMS lays out the video, at the chosen frame rate) once per video and bar position, as small JPEGs with up to eight frames each in `~/.cache/dms-liquid-glass-bar`. Frames that look the same as the last one kept are left out, so where little moves behind the bar, little is decoded and redrawn. Other clips are removed, least recently used first, to keep the cache near 200 MB; the clip in use can be larger, up to about 1 GB (ffmpeg stops if it would grow past that, or if the disk gets nearly full). Videos longer than 10 minutes aren't cut at all and keep the still frame. The plugin keeps a clock of where DMS's player should be: it runs while DMS plays its video and stops when DMS pauses it (lock screen, screen off, fullscreen windows, niri's overview blur, and on battery if you've set that). The glass shows whichever frame that clock points at, so it never drifts from it, and decodes the next few frames ahead of time so each is ready when it's due. To set the clock right, ffmpeg also stores a tiny greyscale fingerprint of the video (up to 30 frames a second) in the gap between the bar and the screen edge; once per video, and again at most once a minute when DMS resumes it, about three seconds of screenshots of that gap are matched against the fingerprints near where the clock is, to see which frame DMS really shows. They are compared by how the picture changes from one to the next, so a little movement in the gap is enough. If nothing matches there (for instance when the plugin was turned on while the video was already playing), the next check, about 15 seconds later, searches the whole video instead. Everything is unloaded 20 seconds after the video pauses, except on battery, where the glass keeps the paused frame like DMS does. While it plays, the glass redraws only when the frame changes, and the text-colour check runs on a small snapshot every few seconds.

**Editing the shaders:** the compiled `.qsb` files are included. After editing a `.frag` (`liquid_glass`, `blur` or `fg_remap`), rebuild it with:

```sh
/usr/lib/qt6/bin/qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o shaders/liquid_glass.frag.qsb shaders/liquid_glass.frag
```

Then bump its `?v=` number in `LiquidGlassDaemon.qml` (Qt caches shaders), or run `dms restart`. The same goes for the `.qml` files it loads.

</details>

## License

[MIT](LICENSE)
