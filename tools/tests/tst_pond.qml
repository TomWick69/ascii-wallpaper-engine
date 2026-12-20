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

    TestCase {
        name: "PondWake"
        when: windowShown

        // Uniform full blocks stay white under any UV warp. Only moving
        // individual glyphs away from the stroke can expose the background.
        function test_separation() {
            const original = view.config
            view.config = Object.assign({}, original, {
                Ramp: 2, Brightness: 1, CellSize: 5, PondRadius: 24, PondStrength: 0.5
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
