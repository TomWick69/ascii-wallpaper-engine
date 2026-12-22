pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../contents/ui"

// Regression tests for media loading, capture and frame pacing.
Item {
    id: scene
    width: 640
    height: 360

    readonly property var baseConfig: ({
        MediaFile: "", MediaMode: 0, Muted: true, FrameRate: 30,
        CellSize: 8, Ramp: 2, ColorMode: 0, Foreground: "#ffffff", Background: "#000000",
        Sobel: false, EdgeStrength: 1, DitherMode: 0, DitherStrength: 0, Scanlines: false,
        Gamma: 1, Contrast: 1, Brightness: 0,
        Repulsion: false, Spotlight: false, Ripple: false,
        PushStrength: 0, GlowStrength: 0, RippleStrength: 0,
        PushRadius: 100, GlowRadius: 100, RippleRadius: 100,
        PondWake: false, PondStrength: 0.7, PondRadius: 26, PondDuration: 1.8,
        Transition: true, TransitionStyle: 0, TransitionDuration: 0.45,
        TransitionMode: 0, TransitionNonce: "", TransitionFrom: ""
    })

    Loader {
        id: host
        active: false
        property var cfg: scene.baseConfig
        sourceComponent: AsciiView { config: host.cfg }
    }

    TestCase {
        name: "Media"
        when: windowShown

        function mountView(overrides, w, h) {
            host.active = false
            host.width = w ?? scene.width
            host.height = h ?? scene.height
            host.cfg = Object.assign({}, scene.baseConfig, overrides || {})
            host.active = true
            verify(host.item !== null)
            return host.item
        }

        function findImage(item, source, accept = image => true) {
            if (item.paintedWidth !== undefined && String(item.source).endsWith(source) && accept(item))
                return item
            for (const child of item.children) {
                const found = findImage(child, source, accept)
                if (found)
                    return found
            }
            return null
        }

        function brightest(image) {
            let best = 0
            for (let y = 4; y < scene.height; y += 9)
                for (let x = 4; x < scene.width; x += 9)
                    best = Math.max(best, image.red(x, y))
            return best
        }

        // Plasma may create the wallpaper before it has a size. The first
        // capture request then used to block every later one: a black desktop.
        function test_captureAfterZeroSize() {
            const view = mountView({}, 0, 0)
            wait(60)
            compare(view.hasRenderedMedia, false)
            host.width = scene.width
            host.height = scene.height
            tryVerify(() => view.hasRenderedMedia, 1500)
            tryVerify(() => brightest(grabImage(scene)) > 120, 1500)
        }

        // The picture is decoded for the grid, never enlarged to the screen.
        function test_decodeSize() {
            const view = mountView({})
            tryVerify(() => view.hasRenderedMedia, 1500)
            const image = findImage(view, "dusk.png")
            verify(image !== null)
            tryCompare(image, "status", Image.Ready, 1500)
            verify(image.implicitWidth > 0)
            verify(image.implicitWidth * image.implicitHeight
                   <= view.grid.width * 2 * view.grid.height * 4 * 1.1)
            // Neither too large nor too small. Run with QT_SCALE_FACTOR=2 as well.
            verify(image.implicitWidth >= view.grid.width * 2 * 0.98)
            const glyphs = findImage(view, view.rampName + ".png")
            verify(glyphs !== null)
            compare(glyphs.implicitHeight, Math.round(view.cell * 2 * view.dpr))
        }

        function test_normalPictureFillsTheScreen() {
            const view = mountView({})
            tryVerify(() => view.hasRenderedMedia, 1500)
            host.cfg = Object.assign({}, host.cfg, { TransitionMode: 3, TransitionNonce: String(Date.now()) })
            const isRaw = image => image.implicitWidth >= scene.width * view.dpr * 0.98
                                   && image.implicitHeight >= scene.height * view.dpr * 0.98
            tryVerify(() => findImage(view, "dusk.png", isRaw) !== null, 1500)
        }

        function test_cellsCoverWholePixels() {
            for (const size of [4, 5, 7, 8, 13, 28]) {
                const view = mountView({ CellSize: size })
                const px = view.cell * view.dpr
                compare(px, Math.round(px))
                verify(view.grid.width * view.cell >= view.width - 0.1)
                verify(view.grid.height * view.cell * 2 >= view.height - 0.1)
            }
        }

        function test_framePacing_data() {
            return [
                { tag: "25 of 30", limit: 25, source: 30, expected: 25 },
                { tag: "20 of 30", limit: 20, source: 30, expected: 20 },
                { tag: "25 of 60", limit: 25, source: 60, expected: 25 },
                { tag: "30 of 60", limit: 30, source: 60, expected: 30 },
                { tag: "30 of 24", limit: 30, source: 24, expected: 24 },
                { tag: "uncapped", limit: 0, source: 60, expected: 60 }
            ]
        }

        function test_framePacing(data) {
            const view = mountView({ FrameRate: data.limit })
            const start = 1e6
            view.nextVideoCaptureMs = start
            let captures = 0
            for (let i = 0; i < data.source * 10; ++i) {
                // Up to 3 ms of decoder jitter either way.
                const jitter = 3 * Math.sin(i * 12.9898)
                if (view.captureDue(start + i * 1000 / data.source + jitter))
                    ++captures
            }
            fuzzyCompare(captures / 10, data.expected, 0.4)
        }

        // The animation must reveal the new picture, not the one it replaces.
        function test_transitionWaitsForMedia() {
            const view = mountView({})
            tryVerify(() => view.hasRenderedMedia, 1500)
            wait(60)
            const statuses = []
            const record = () => {
                if (view.transitionAnimating)
                    statuses.push(view.imageStatus)
            }
            view.transitionAnimatingChanged.connect(record)
            host.cfg = Object.assign({}, host.cfg, {
                MediaFile: Qt.resolvedUrl("../../contents/assets/dense.png").toString()
            })
            tryVerify(() => statuses.length > 0, 1500)
            view.transitionAnimatingChanged.disconnect(record)
            compare(statuses[0], Image.Ready)
            tryVerify(() => !view.transitionActive, 1500)
        }

        // A missing file must not freeze the desktop or disable later changes.
        function test_missingFileRecovers() {
            const view = mountView({})
            tryVerify(() => view.hasRenderedMedia, 1500)
            ignoreWarning(/Cannot open/)
            host.cfg = Object.assign({}, host.cfg, { MediaFile: "file:///nonexistent/picture.png" })
            wait(300)
            compare(view.transitionActive, false)
            compare(view.waitingForMedia, false)
            host.cfg = Object.assign({}, host.cfg, { MediaFile: "" })
            tryVerify(() => view.transitionActive, 1500)
            tryVerify(() => !view.transitionActive && view.mediaLoaded, 1500)
        }
    }
}
