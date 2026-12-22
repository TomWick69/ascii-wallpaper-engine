# ASCII Wallpaper Engine

A native KDE Plasma 6 wallpaper plugin that turns local images and looping videos into real-time GPU-rendered ASCII art. Built with Qt Quick and compiled QSB shaders so it runs directly inside `plasmashell` on Wayland without any external overlay windows or background daemons.

*(Demo clips coming soon.)*

## Features

- **Images and looping video** — Works with PNG, JPEG, WebP, MP4, MKV, WebM, and MOV using centered aspect-fill cropping. Photos follow their EXIF rotation. Video is muted by default and uses Qt Multimedia's FFmpeg backend (with hardware decoding when available).
- **Four character ramps** — Classic ASCII, Dense ASCII (an 80-character heavy monospace ramp), Unicode blocks, and Directional strokes. Characters are ordered by the ink they actually put on screen.
- **Faithful brightness and color** — Each cell picks the character and color that together give off the same light as the picture underneath, as far as the character's ink allows.
- **Dithering and edge tracing** — Optional Bayer 4×4 or 8×8 ordered dithering (anchored to cell coordinates so it doesn't shimmer across video frames) plus within-cell 2×2 edge tracing that follows sharp boundaries without painting halos around silhouettes.
- **Color modes and palettes** — Truecolor, monochrome/custom tint, and dual-tone, with presets for Terminal Green, Amber CRT, Gruvbox, and Catppuccin Mocha, plus contrast, brightness, gamma, and scanline toggles.
- **Pointer effects** — Optional **Pond wake** simulation: the cursor gently parts the characters and trails a V-shaped wake, left clicks drop round ripples, and every wave catches the light before it fades out. It runs at the same speed at any FPS limit. Cursor repulsion, spotlight glow, and left-click ripples are separate options. Hover and click events pass straight through to Folder View desktop icons.
- **Power aware** — Configurable FPS limit (or uncapped), automatic pause whenever a maximized or fullscreen window covers the screen, and zero background timers when showing a still image at rest. Images are decoded at the size the character grid needs instead of full resolution.

## Requirements (Arch Linux / Plasma 6)

```sh
sudo pacman -S --needed plasma-workspace libplasma kdeclarative kirigami kpackage \
  qt6-declarative qt6-multimedia qt6-multimedia-ffmpeg qt6-imageformats \
  qt6-shadertools ffmpeg python python-pillow fontconfig noto-fonts
```

`qt6-shadertools` is needed to compile the `.frag` shaders into `.qsb`. Python and Pillow are only used for the standalone preview, verification checks, and regenerating font atlases.

## Install

```sh
git clone https://github.com/TomWick69/ascii-wallpaper-engine.git
cd ascii-wallpaper-engine
./scripts/build.sh
./scripts/install.sh
```

This compiles the shaders and copies the package to `~/.local/share/plasma/wallpapers/com.ritvik.asciiwallpaper/`.

To activate it: right-click the desktop, open **Desktop and Wallpaper**, pick **ASCII Wallpaper** under **Wallpaper type**, choose an image or video, and click **Apply**. Leaving the file blank uses the small procedural dusk fallback bundled in `contents/assets/dusk.png`.

When upgrading an already-active install, close System Settings / the wallpaper dialog first and run:

```sh
./scripts/install.sh --reload
```

That restarts `plasma-plasmashell.service` so Plasma picks up updated shaders, atlases, and config schema cleanly.

You can also switch screen 0 directly from the terminal inside a Plasma session:

```sh
gdbus call --session --dest org.kde.plasmashell --object-path /PlasmaShell \
  --method org.kde.PlasmaShell.setWallpaper com.ritvik.asciiwallpaper '{}' 0
```

## Project Layout

```text
.
├── metadata.json                # Plasma 6 KPackage manifest
├── contents/
│   ├── assets/                  # Baked 32×64 glyph atlases, ink tables, procedural fallback
│   ├── config/main.xml          # KConfig settings schema and defaults
│   └── ui/
│       ├── main.qml             # WallpaperItem entry point
│       ├── AsciiView.qml        # Media capture, shader pipeline, pointer input
│       ├── PondWake.qml         # Water waves + damped spring simulation
│       ├── WindowCoverage.qml   # Auto-pause via Plasma's task manager model
│       ├── config.qml           # Desktop and Wallpaper settings UI
│       └── shaders/             # GLSL 440 sources and compiled .qsb binaries
├── scripts/
│   ├── build.sh                 # Compile shaders (and generate missing assets)
│   ├── install.sh               # Install/upgrade user Plasma wallpaper package
│   └── preview.sh               # Launch standalone preview window
└── tools/
    ├── generate_atlas.py        # Bake glyph strips and measure their ink
    ├── generate_landscape.py    # Generate the procedural dusk fallback
    ├── preview.py               # Standalone Qt Quick runner
    ├── Preview.qml              # Preview window host
    ├── verify.py                # End-to-end schema, lint, and render checks
    └── tests/
        ├── tst_media.qml        # Image loading, decode size, video pacing
        ├── tst_pond.qml         # Pond Wake and Folder View input
        └── tst_transition.qml   # Wallpaper transitions
```

## Standalone Preview & Testing

You can test any image or video in a standalone window without touching your desktop wallpaper (press `Esc` to quit):

```sh
./scripts/preview.sh
./scripts/preview.sh /path/to/video.mp4 --set Ramp=1 --set CellSize=5 --set FrameRate=30
./scripts/preview.sh /path/to/image.png --set PondWake=true --set Repulsion=false --set Spotlight=false
./scripts/preview.sh --set ColorMode=1 --set Foreground='#59ff86' --capture /tmp/ascii.png
```

Keys passed to `--set` match the names in `contents/config/main.xml`.

To run the test suite (requires a graphical session with an OpenGL or Vulkan Qt Quick backend):

```sh
python3 tools/verify.py
for test in tools/tests/tst_*.qml; do
  /usr/lib/qt6/bin/qmltestrunner -input "$test"
done
```

## Custom Monospace Fonts

The bundled atlases are baked from `Noto Sans Mono` (`Bold` for Classic, `Black` for Dense/Directional). Unicode block shades are generated procedurally so they don't depend on font coverage. Every atlas comes with a small `*_ink.png` table holding the measured ink of each character, which the shaders use to match brightness, so keep the pair together. You can rebake the atlases with any monospace font:

```sh
python3 tools/generate_atlas.py --font "$(fc-match -f '%{file}' monospace)"
./scripts/build.sh
```

Run `python3 tools/generate_atlas.py` with no arguments to restore the defaults.

## How It Renders

1. Images are decoded at just the size the character grid needs. `ShaderEffectSource` captures the cropped image at 2×4 samples per character (3×6 for video, which is then averaged down).
2. `ascii.frag` runs at grid resolution: it averages each cell in linear light, applies contrast/brightness/gamma, then uses the ink table to choose a character and a color that together match the cell's brightness. Ordered dithering and edge tracing are optional. It packs RGB + glyph index into an unblended RGBA8 texture.
3. When Pond Wake is active, `pond.frag` steps a damped 2D wave equation by the time that really passed, `drift.frag` moves the characters parted by the pointer with an exact damped spring step, and `reach.frag` combines both into one displacement per character. All buffers detach once the wake settles.
4. `glyphs.frag` is the only pass that runs at full screen resolution. It looks up the glyph from the baked atlas, blends it in linear light, and applies color mode, pointer effects, and optional scanlines. `glyphs_pond.frag` replaces it while a wake is moving, shades the waves, and looks at neighboring characters only where one can reach the pixel.
5. `transition.frag` blends between two wallpapers. The full-resolution picture is only loaded while a transition from or to the normal wallpaper needs it.

## Troubleshooting

- **Settings reset or old visuals still show after updating** — Close the wallpaper settings dialog and run `systemctl --user restart plasma-plasmashell.service`.
- **Black screen** — Try the bundled fallback first with `QSG_INFO=1 ./scripts/preview.sh` and confirm Qt Quick is using OpenGL or Vulkan (the software renderer cannot run `ShaderEffect`). Rebuild `.qsb` files after major Qt upgrades.
- **Video won't play or stutters** — Verify `qt6-multimedia-ffmpeg` is installed, check the file with `ffprobe`, and check `vainfo` if you expect VA-API hardware decoding. Plasma logs are in `journalctl --user -u plasma-plasmashell.service -b -n 100`.
- **Uninstall** — Switch to another wallpaper first, then run:
  ```sh
  kpackagetool6 --type Plasma/Wallpaper --remove com.ritvik.asciiwallpaper
  ```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
