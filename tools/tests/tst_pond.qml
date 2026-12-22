pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import org.kde.kquickcontrolsaddons as KQuick
import "../../contents/ui"

Item {
    id: scene
    property int clicks: 0
    property int presses: 0
    property int releases: 0
    width: 640
    height: 360

    AsciiView {
        id: view
        anchors.fill: parent
        // Isolate the wake over a static, high-contrast image.
        config: ({
            MediaFile: "", MediaMode: 0, Muted: true, FrameRate: 30,
            CellSize: 6, Ramp: 0, ColorMode: 1, Foreground: "white", Background: "black",
            Sobel: false, DitherMode: 0, DitherStrength: 0, Scanlines: false,
            Gamma: 1, Contrast: 1, Brightness: 0,
            Repulsion: false, Spotlight: false, Ripple: false,
            PushRadius: 100, GlowRadius: 100, RippleRadius: 100,
            PondWake: true, PondStrength: 0.8, PondRadius: 28, PondDuration: 1.2
        })
    }

    MouseArea {
        id: desktop
        anchors.fill: parent
        onClicked: scene.clicks++
    }

    // Folder View is created after the wallpaper, once the desktop is ready.
    Loader {
        id: folder
        anchors.fill: parent
        active: false
        sourceComponent: KQuick.MouseEventListener {
            hoverEnabled: true
            onPressed: scene.presses++
            onReleased: scene.releases++
            onClicked: scene.clicks++
        }
    }

    // The bare water texture: wave crests show up in the red channel.
    Rectangle {
        id: tank
        anchors.fill: parent
        visible: false
        color: "black"
        PondWake {
            id: water
            property int tick: 33
            anchors.fill: parent
            visible: true
            tracking: true
            grid: Qt.size(106, 30)
            viewport: Qt.size(scene.width, scene.height)
            intervalMs: tick
            radius: 26
            duration: 3
        }
    }

    SignalSpy {
        id: solved
        target: water
        signalName: "scheduledUpdateCompleted"
    }

    TestCase {
        name: "PondWake"
        when: windowShown

        // Follow the crest itself: the faint rim around it fades on the way.
        function crestRadius(image) {
            let best = 0
            let radius = 0
            for (let x = scene.width / 2; x < scene.width; ++x) {
                const height = image.red(x, scene.height / 2)
                if (height > best) {
                    best = height
                    radius = x - scene.width / 2
                }
            }
            return radius
        }

        // Rings must travel equally far in equal time at any frame limit.
        function test_waveSpeed_data() {
            return [{ tag: "60 fps", ms: 16 }, { tag: "30 fps", ms: 33 }, { tag: "15 fps", ms: 66 }]
        }

        function test_waveSpeed(data) {
            view.visible = false
            tank.visible = true
            water.tick = data.ms
            wait(30)
            water.drop(Qt.point(scene.width / 2, scene.height / 2))
            const crests = []
            let now = 1e6
            for (const target of [650, 1250]) {
                for (; now <= 1e6 + target; now += data.ms) {
                    solved.clear()
                    water.advance(null, now)
                    if (solved.count === 0)
                        solved.wait(1000)
                    // Nothing displays the glyph offsets here to report back.
                    water.inFlight = false
                }
                crests.push({ radius: crestRadius(grabImage(tank)), time: now })
            }
            water.reset()
            tank.visible = false
            view.visible = true
            const speed = (crests[1].radius - crests[0].radius) * 1000 / (crests[1].time - crests[0].time)
            verify(Math.abs(speed - water.waveSpeed) < water.waveSpeed * 0.2, "speed " + speed)
        }

        // A click drops a stone into the pond and still reaches the desktop.
        function test_droplet() {
            view.paused = false
            folder.active = false
            const clicks = scene.clicks
            mouseMove(view, 320, 180)
            wait(1600)
            const still = grabImage(view)
            mouseClick(view, 320, 180, Qt.LeftButton)
            compare(scene.clicks, clicks + 1)
            tryVerify(() => !still.equals(grabImage(view)), 800)
            tryVerify(() => still.equals(grabImage(view)), 3000)
            compare(view.pondActive, false)
            view.paused = true
        }

        // Uniform full blocks stay white under any UV warp. Only moving
        // individual glyphs away from the stroke can expose the background.
        function test_separation() {
            const original = view.config
            view.config = Object.assign({}, original, {
                Ramp: 2, Brightness: 1, TileFill: 0, CellSize: 5, PondRadius: 24, PondStrength: 0.5
            })
            view.paused = false
            folder.active = true
            mouseMove(view, 60, 180)
            wait(250)
            const still = grabImage(view)
            const x = Math.floor(still.width / 2)
            const y = Math.floor(still.height / 2)
            compare(still.red(x, y), 255)
            mouseMove(view, 580, 180)
            tryVerify(() => grabImage(view).red(x, y) < 10, 550)
            const split = grabImage(view)
            compare(split.red(x, y + Math.floor(still.height / 4)), 255)
            tryVerify(() => still.equals(grabImage(view)), 2000)
            view.paused = true
            view.config = original
        }

        function test_cursorWake_data() {
            return [{ tag: "plain", folderView: false }, { tag: "Folder View", folderView: true }]
        }

        function test_cursorWake(data) {
            view.paused = false
            folder.active = data.folderView
            const initialClicks = scene.clicks
            mouseMove(view, 100, 120)
            wait(400)
            if (data.folderView)
                verify((folder.item as KQuick.MouseEventListener).containsMouse)
            const still = grabImage(view)
            mouseMove(view, 510, 145)
            tryVerify(() => !still.equals(grabImage(view)), 800)
            const moving = grabImage(view)
            wait(150)
            const spreading = grabImage(view)
            verify(!spreading.equals(moving) && !spreading.equals(still))
            mouseClick(view, 510, 145, Qt.LeftButton)
            compare(scene.clicks, initialClicks + 1)
            if (data.folderView) {
                mouseDrag(view, 280, 125, 80, 50)
                compare(scene.presses, 2)
                compare(scene.releases, 2)
            }
            tryVerify(() => still.equals(grabImage(view)), 2000)

            mouseMove(view, 300, 140)
            tryVerify(() => !still.equals(grabImage(view)), 800)
            view.paused = true
            tryVerify(() => still.equals(grabImage(view)), 500)
        }
    }
}
