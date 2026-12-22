pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../contents/ui"

Item {
    id: scene
    width: 640
    height: 360

    readonly property var baseConfig: ({
        MediaFile: "", MediaMode: 0, Muted: true, FrameRate: 30,
        CellSize: 6, Ramp: 1, ColorMode: 0, Foreground: "#ffffff", Background: "#070914",
        Sobel: false, DitherMode: 0, DitherStrength: 0, Scanlines: false,
        Gamma: 1, Contrast: 1, Brightness: 0,
        Repulsion: false, Spotlight: false, Ripple: false,
        PushRadius: 100, GlowRadius: 100, RippleRadius: 100,
        PondWake: false, PondStrength: 0.7, PondRadius: 26, PondDuration: 1.8,
        Transition: true, TransitionStyle: 0, TransitionDuration: 0.45,
        TransitionMode: 0, TransitionNonce: "", TransitionFrom: ""
    })

    Loader {
        id: host
        anchors.fill: parent
        active: false
        property var cfg: scene.baseConfig
        sourceComponent: AsciiView {
            config: host.cfg
            paused: false
        }
    }

    TestCase {
        name: "AsciiTransition"
        when: windowShown

        function mountView(overrides) {
            host.active = false
            host.cfg = Object.assign({}, scene.baseConfig, overrides || {})
            host.active = true
            verify(host.item !== null)
            return host.item
        }

        function test_staleNonceIgnored() {
            const view = mountView({
                TransitionMode: 1,
                TransitionNonce: "1000"
            })
            wait(120)
            compare(view.transitionActive, false)
            compare(view.holdingRaw, false)
        }

        function test_normalToAsciiAndReverse() {
            const nonce1 = String(Date.now())
            const view = mountView({
                TransitionMode: 1,
                TransitionNonce: nonce1
            })
            tryVerify(() => view.transitionActive && view.transitionAnimating, 600)
            compare(view.transitionReverse, false)
            compare(view.transitionUseRaw, true)
            wait(120)
            const mid = grabImage(view)
            tryVerify(() => !view.transitionActive && !view.transitionAnimating, 1500)
            wait(60)
            const steady = grabImage(view)
            verify(!mid.equals(steady))
            compare(view.holdingRaw, false)

            // Trigger reverse ASCII -> Normal
            const nonce2 = String(Date.now() + 1)
            host.cfg = Object.assign({}, host.cfg, {
                TransitionMode: 3,
                TransitionNonce: nonce2
            })
            tryVerify(() => view.transitionActive && view.transitionReverse, 600)
            tryVerify(() => view.holdingRaw && !view.transitionActive, 1500)
            wait(60)
            const rawStill = grabImage(view)
            verify(!rawStill.equals(steady))

            // Rapid re-toggle back from holdingRaw -> ASCII
            const nonce3 = String(Date.now() + 2)
            host.cfg = Object.assign({}, host.cfg, {
                TransitionMode: 1,
                TransitionNonce: nonce3
            })
            tryVerify(() => view.transitionActive && !view.transitionReverse, 600)
            tryVerify(() => !view.transitionActive && !view.holdingRaw, 1500)
        }

        function test_asciiToAsciiSwitch_data() {
            return [
                { tag: "resolution-build-up", style: 0 },
                { tag: "quadtree-shatter", style: 1 }
            ]
        }

        function test_asciiToAsciiSwitch(data) {
            const view = mountView({ TransitionStyle: data.style })
            tryVerify(() => view.hasRenderedMedia, 800)
            wait(100)
            const before = grabImage(view)
            compare(view.transitionActive, false)

            // Switch to another image bundled in assets
            const imgB = Qt.resolvedUrl("../../contents/assets/dense.png").toString()
            host.cfg = Object.assign({}, host.cfg, { MediaFile: imgB })
            tryVerify(() => view.transitionActive && view.transitionUseFrozen, 800)
            wait(180)
            const mid = grabImage(view)
            tryVerify(() => !view.transitionActive, 1500)
            wait(80)
            const after = grabImage(view)
            verify(!before.equals(after))
            verify(!mid.equals(before))
            verify(!mid.equals(after))
        }

        // The last animated frame must equal the resting picture, or every
        // transition ends with a visible jump.
        function test_lastFrameMatchesRest_data() {
            return [
                { tag: "resolution-build-up", style: 0, mode: 0 },
                { tag: "quadtree-shatter", style: 1, mode: 0 },
                { tag: "monochrome", style: 0, mode: 1 }
            ]
        }

        function test_lastFrameMatchesRest(data) {
            const view = mountView({ TransitionStyle: data.style, ColorMode: data.mode, DitherMode: 1, DitherStrength: 0.8 })
            tryVerify(() => view.hasRenderedMedia, 1500)
            wait(80)
            const rest = grabImage(view)
            view.transitionProgress = 1
            view.transitionActive = true
            wait(80)
            const last = grabImage(view)
            view.transitionActive = false
            let worst = 0
            for (let y = 1; y < scene.height; y += 7) {
                for (let x = 1; x < scene.width; x += 5) {
                    worst = Math.max(worst, Math.abs(rest.red(x, y) - last.red(x, y)),
                                     Math.abs(rest.blue(x, y) - last.blue(x, y)))
                }
            }
            verify(worst <= 3, "difference " + worst)
        }

        readonly property var styles: ["resolution-build-up", "quadtree-shatter", "digital-rain", "burn", "black-hole",
                                       "shockwave", "departure-board", "vhs-glitch", "hexagons", "old-tv"]

        function difference(a, b): real {
            let sum = 0, count = 0
            for (let y = 2; y < scene.height; y += 9) {
                for (let x = 2; x < scene.width; x += 7) {
                    sum += Math.abs(a.red(x, y) - b.red(x, y)) + Math.abs(a.green(x, y) - b.green(x, y))
                            + Math.abs(a.blue(x, y) - b.blue(x, y))
                    count += 3
                }
            }
            return sum / count
        }

        function frameAt(view, progress: real) {
            view.transitionAnimating = false
            view.transitionElapsed = 2 * progress
            view.transitionProgress = progress
            wait(40)
            return grabImage(view)
        }

        // Every style takes off from the old picture and lands on the new one,
        // in both directions, and does something visible in between.
        function test_seamlessInBothDirections_data() {
            return styles.map((tag, style) => ({ tag: tag, style: style }))
        }

        function test_seamlessInBothDirections(data) {
            const view = mountView({ TransitionStyle: data.style, TransitionDuration: 0.3 })
            compare(view.transitionStyle, view.transitionStyles[data.style])
            tryVerify(() => view.hasRenderedMedia, 1500)
            wait(60)
            const ascii = grabImage(view)
            let nonce = Date.now()
            host.cfg = Object.assign({}, host.cfg, { TransitionMode: 3, TransitionNonce: String(nonce) })
            tryVerify(() => view.transitionAnimating, 1500)
            const off = [0.001, 0.4, 0.999].map(at => frameAt(view, at))
            view.transitionAnimating = true
            tryVerify(() => view.holdingRaw && !view.transitionActive, 1500)
            wait(60)
            const normal = grabImage(view)
            host.cfg = Object.assign({}, host.cfg, { TransitionMode: 1, TransitionNonce: String(nonce + 1) })
            tryVerify(() => view.transitionAnimating, 1500)
            const on = [0.001, 0.4, 0.999].map(at => frameAt(view, at))
            verify(difference(ascii, normal) > 5)
            for (const [name, a, b] of [["off starts", off[0], ascii], ["off ends", off[2], normal],
                                        ["on starts", on[0], normal], ["on ends", on[2], ascii]])
                verify(difference(a, b) < 1.5, name + " with a jump of " + difference(a, b).toFixed(1))
            for (const middle of [off[1], on[1]])
                verify(difference(middle, ascii) > 2 && difference(middle, normal) > 2)
        }

        // Switching again half way continues from what is on screen.
        function test_interrupted_data() {
            return styles.map((tag, style) => ({ tag: tag, style: style }))
        }

        function test_interrupted(data) {
            const view = mountView({ TransitionStyle: data.style, TransitionDuration: 5 })
            tryVerify(() => view.hasRenderedMedia, 1500)
            wait(60)
            const show = file => {
                host.cfg = Object.assign({}, host.cfg, {
                    MediaFile: Qt.resolvedUrl("../../contents/assets/" + file + ".png").toString()
                })
                tryVerify(() => view.transitionAnimating, 1500)
            }
            show("dense")
            for (const [at, file] of [[0.2, "classic_ink"], [0.4, "blocks"]]) {
                const last = frameAt(view, at)
                show(file)
                const next = frameAt(view, 0.0001)
                verify(difference(last, next) < 1.5, "jumps by " + difference(last, next).toFixed(1) + " at " + at)
            }
            view.transitionProgress = 0.999
            view.finishTransition()
            compare(view.transitionActive, false)
            compare(view.snapshot, null)
            compare(view.nextSnapshot, null)
        }

        function test_unknownStyleFallsBack() {
            const view = mountView({ TransitionStyle: 99 })
            compare(view.transitionStyle, view.transitionStyles[0])
        }

        function test_startsWithLargeSharpCharacters_data() {
            return [{ tag: "resolution-build-up", style: 0 }, { tag: "quadtree-shatter", style: 1 }]
        }

        // The oversized characters must not be a blurry blow-up of small ones.
        function test_startsWithLargeSharpCharacters(data) {
            const view = mountView({
                TransitionStyle: data.style, CellSize: 4, ColorMode: 1, TileFill: 0,
                TransitionMode: 1, TransitionNonce: String(Date.now()), TransitionDuration: 5
            })
            tryVerify(() => view.transitionAnimating, 1500)
            view.transitionAnimating = false
            view.transitionProgress = data.style ? 0.3 : 0.99 / (view.transitionSteps + 1)
            wait(80)
            const early = grabImage(view)
            let sharp = 0
            for (let y = 1; y < scene.height; y += 3) {
                for (let x = 1; x < scene.width - 1; ++x) {
                    if (Math.abs(early.green(x + 1, y) - early.green(x, y)) > 150)
                        ++sharp
                }
            }
            verify(sharp > 500, "only " + sharp + " sharp edges")
        }

        // Turning ASCII back on while it is still fading out names the previous
        // picture, which then loads in the background.
        function test_startsOncePreviousPictureLoaded() {
            const view = mountView({})
            tryVerify(() => view.hasRenderedMedia, 2000)
            host.cfg = Object.assign({}, host.cfg, {
                TransitionMode: 1, TransitionNonce: String(Date.now()),
                TransitionFrom: Qt.resolvedUrl("../../contents/assets/dense.png").toString()
            })
            tryVerify(() => view.transitionActive, 600)
            tryVerify(() => view.transitionAnimating, 1500)
            tryVerify(() => !view.transitionActive, 1500)
        }

        // Wallpaper switchers swap to the normal wallpaper plugin on a fixed
        // schedule: 0.85 durations after the trigger, plus 140 ms. Keep to it
        // even when a busy desktop makes every frame slow.
        function test_reverseFinishesOnSchedule() {
            const view = mountView({ TransitionDuration: 1.8 })
            tryVerify(() => view.hasRenderedMedia, 2000)
            wait(200)
            const start = Date.now()
            host.cfg = Object.assign({}, host.cfg, { TransitionMode: 3, TransitionNonce: String(start) })
            while (!view.holdingRaw && Date.now() - start < 4000) {
                const frame = Date.now()
                while (Date.now() - frame < 80) {}
                wait(1)
            }
            verify(view.holdingRaw)
            const took = Date.now() - start
            verify(took > 1200 && took < 1530 + 140, "took " + took + " ms")
        }

        function test_disabledTransition() {
            const view = mountView({ Transition: false })
            tryVerify(() => view.hasRenderedMedia, 800)
            wait(80)
            const imgB = Qt.resolvedUrl("../../contents/assets/classic.png").toString()
            host.cfg = Object.assign({}, host.cfg, { MediaFile: imgB })
            wait(150)
            compare(view.transitionActive, false)
        }
    }
}
