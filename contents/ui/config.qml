pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kquickcontrols as KQuickControls

ColumnLayout {
    id: root

    readonly property var formLayout: [mediaForm, glyphForm, colorForm, pointerForm][tabs.currentIndex]
    property var configDialog
    property var wallpaperConfiguration
    property string cfg_MediaFile
    property alias cfg_MediaMode: mediaMode.currentIndex
    property alias cfg_Muted: muted.checked
    property alias cfg_Ramp: ramp.currentIndex
    property alias cfg_CellSize: cell.value
    property alias cfg_Sobel: sobel.checked
    property alias cfg_EdgeStrength: edge.value
    property alias cfg_DitherMode: dither.currentIndex
    property alias cfg_DitherStrength: amount.value
    property alias cfg_ColorMode: colorMode.currentIndex
    property alias cfg_Theme: theme.currentIndex
    property alias cfg_Foreground: foreground.color
    property alias cfg_Background: paperButton.color
    property alias cfg_TileFill: tileFill.value
    property alias cfg_Contrast: contrast.value
    property alias cfg_Brightness: brightness.value
    property alias cfg_Gamma: gamma.value
    property alias cfg_Scanlines: scanlines.checked
    property alias cfg_PondWake: pond.checked
    property alias cfg_PondRadius: pond.radius
    property alias cfg_PondStrength: pond.strength
    property alias cfg_PondDuration: duration.value
    property alias cfg_Repulsion: push.checked
    property alias cfg_PushRadius: push.radius
    property alias cfg_PushStrength: push.strength
    property alias cfg_Spotlight: glow.checked
    property alias cfg_GlowRadius: glow.radius
    property alias cfg_GlowStrength: glow.strength
    property alias cfg_Ripple: ripple.checked
    property alias cfg_RippleRadius: ripple.radius
    property alias cfg_RippleStrength: ripple.strength
    property alias cfg_AutoPause: pause.checked
    property alias cfg_FrameRate: fps.value
    property alias cfg_Transition: transitionToggle.checked
    property alias cfg_TransitionStyle: transitionStyle.currentIndex
    property alias cfg_TransitionDuration: transitionDuration.value
    property int cfg_TransitionMode
    property string cfg_TransitionNonce
    property string cfg_TransitionFrom

    component Scale: RowLayout {
        id: scaleRow
        property alias value: slider.value
        property alias from: slider.from
        property alias to: slider.to
        property alias step: slider.stepSize
        property string suffix: ""
        property string zeroLabel: ""
        property string caption: ""
        Controls.Label {
            visible: !!scaleRow.caption
            text: scaleRow.caption
            Layout.minimumWidth: Kirigami.Units.gridUnit * 4
        }
        Controls.Slider {
            id: slider
            Layout.fillWidth: true
            Layout.preferredWidth: Kirigami.Units.gridUnit * 11
            stepSize: 0.05
            snapMode: Controls.Slider.SnapAlways
            Accessible.name: scaleRow.caption || scaleRow.Kirigami.FormData.label
        }
        Controls.Label {
            Layout.minimumWidth: Kirigami.Units.gridUnit * 3
            horizontalAlignment: Text.AlignRight
            text: slider.value === 0 && scaleRow.zeroLabel ? scaleRow.zeroLabel
                : slider.value.toFixed(slider.stepSize < 1 ? 2 : 0) + scaleRow.suffix
        }
    }

    component EffectOptions: ColumnLayout {
        id: effect
        property alias title: toggle.text
        property alias checked: toggle.checked
        property alias radius: radiusControl.value
        property alias strength: power.value
        property int minimum: 40
        property int maximum: 500
        property int increment: 10
        spacing: 0
        Controls.CheckBox { id: toggle }
        Scale {
            id: radiusControl
            caption: "Radius"
            suffix: " px"
            from: effect.minimum
            to: effect.maximum
            step: effect.increment
            enabled: toggle.checked
        }
        Scale {
            id: power
            caption: "Strength"
            enabled: toggle.checked
        }
    }

    Controls.TabBar {
        id: tabs
        Layout.fillWidth: true
        Controls.TabButton { text: "Media" }
        Controls.TabButton { text: "Glyphs" }
        Controls.TabButton { text: "Color" }
        Controls.TabButton { text: "Pointer" }
    }

    Kirigami.FormLayout {
        id: mediaForm
        visible: tabs.currentIndex === 0
        Layout.fillWidth: true
        RowLayout {
            Kirigami.FormData.label: "Source:"
            Controls.Button {
                icon.name: "document-open"
                text: "Choose file…"
                onClicked: picker.open()
            }
            Controls.Button {
                enabled: !!root.cfg_MediaFile
                text: "Use demo"
                onClicked: root.cfg_MediaFile = ""
            }
        }
        Controls.Label {
            text: root.cfg_MediaFile ? decodeURIComponent(root.cfg_MediaFile.split("/").pop()) : "Dusk · bundled image"
            elide: Text.ElideMiddle
            Layout.maximumWidth: Kirigami.Units.gridUnit * 16
            Controls.ToolTip.text: root.cfg_MediaFile
            Controls.ToolTip.visible: fileHover.hovered && !!root.cfg_MediaFile
            HoverHandler { id: fileHover }
        }
        Controls.ComboBox {
            id: mediaMode
            Kirigami.FormData.label: "Mode:"
            model: ["Automatic", "Image", "Looping video"]
            enabled: !!root.cfg_MediaFile
        }
        Controls.CheckBox {
            id: muted
            text: "Mute video"
        }
        Kirigami.Separator { Kirigami.FormData.isSection: true }
        Scale {
            id: fps
            Kirigami.FormData.label: "Frame limit:"
            to: 60
            step: 5
            suffix: " fps"
            zeroLabel: "Off"
        }
        Controls.CheckBox {
            id: pause
            text: "Pause for maximized or fullscreen windows"
        }
        Kirigami.Separator { Kirigami.FormData.isSection: true }
        Controls.CheckBox {
            id: transitionToggle
            text: "Animate wallpaper transitions"
        }
        Controls.ComboBox {
            id: transitionStyle
            Kirigami.FormData.label: "Transition style:"
            model: ["Resolution build-up", "Quadtree shatter", "Digital rain", "Burn", "Black hole",
                    "Shockwave", "Departure board", "VHS glitch", "Hexagons", "Old TV"]
            enabled: transitionToggle.checked
        }
        Scale {
            id: transitionDuration
            Kirigami.FormData.label: "Transition time:"
            from: 0.6
            to: 3.5
            step: 0.1
            suffix: " s"
            enabled: transitionToggle.checked
        }
    }
    FileDialog {
        id: picker
        title: "Choose wallpaper media"
        fileMode: FileDialog.OpenFile
        nameFilters: ["Images and videos (*.png *.jpg *.jpeg *.webp *.mp4 *.mkv *.webm *.mov)",
                      "Images (*.png *.jpg *.jpeg *.webp)", "Videos (*.mp4 *.mkv *.webm *.mov)", "All files (*)"]
        onAccepted: root.cfg_MediaFile = selectedFile.toString()
    }

    Kirigami.FormLayout {
        id: glyphForm
        visible: tabs.currentIndex === 1
        Layout.fillWidth: true
        Controls.ComboBox {
            id: ramp
            Kirigami.FormData.label: "Character ramp:"
            model: ["Classic ASCII", "Dense ASCII", "Unicode blocks", "Directional"]
        }
        Scale {
            id: cell
            Kirigami.FormData.label: "Cell width:"
            from: 4
            to: 28
            step: 1
            suffix: " px"
        }
        Controls.CheckBox {
            id: sobel
            text: "Trace edges with Sobel"
        }
        Scale {
            id: edge
            Kirigami.FormData.label: "Edge strength:"
            enabled: sobel.checked
            to: 3
        }
        Controls.ComboBox {
            id: dither
            Kirigami.FormData.label: "Dithering:"
            model: ["Off", "Bayer 4×4", "Bayer 8×8"]
        }
        Scale {
            id: amount
            Kirigami.FormData.label: "Dither strength:"
            enabled: dither.currentIndex > 0
        }
    }

    Kirigami.FormLayout {
        id: colorForm
        visible: tabs.currentIndex === 2
        Layout.fillWidth: true
        Controls.ComboBox {
            id: colorMode
            Kirigami.FormData.label: "Color mode:"
            model: ["Truecolor", "Monochrome / custom tint", "Dual-tone"]
        }
        Controls.ComboBox {
            id: theme
            Kirigami.FormData.label: "Palette:"
            model: ["Custom", "Terminal Green", "Amber CRT", "Gruvbox", "Catppuccin Mocha"]
            onActivated: index => {
                if (!index)
                    return
                const colors = [["#59ff86", "#031009"], ["#ffb547", "#180e03"],
                                ["#fabd2f", "#282828"], ["#cba6f7", "#1e1e2e"]][index - 1]
                foreground.color = colors[0]
                paperButton.color = colors[1]
                if (colorMode.currentIndex === 0)
                    colorMode.currentIndex = 1
            }
        }
        RowLayout {
            Kirigami.FormData.label: "Ink and paper:"
            KQuickControls.ColorButton {
                id: foreground
                dialogTitle: "Glyph color"
                enabled: colorMode.currentIndex !== 0
                showAlphaChannel: false
                onAccepted: theme.currentIndex = 0
            }
            KQuickControls.ColorButton {
                id: paperButton
                dialogTitle: "Background color"
                showAlphaChannel: false
                onAccepted: theme.currentIndex = 0
            }
        }
        Scale {
            id: tileFill
            Kirigami.FormData.label: "Picture behind text:"
            zeroLabel: "Off"
        }
        Scale { id: contrast; Kirigami.FormData.label: "Contrast:"; to: 3 }
        Scale { id: brightness; Kirigami.FormData.label: "Brightness:"; from: -1 }
        Scale { id: gamma; Kirigami.FormData.label: "Gamma:"; from: 0.2; to: 3 }
        Controls.CheckBox { id: scanlines; text: "Subtle scanlines" }
    }

    Kirigami.FormLayout {
        id: pointerForm
        visible: tabs.currentIndex === 3
        Layout.fillWidth: true
        EffectOptions {
            id: pond
            title: "Pond wake"
            minimum: 12
            maximum: 80
            increment: 2
            Scale {
                id: duration
                caption: "Duration"
                suffix: " s"
                from: 0.6
                to: 3
                step: 0.1
                enabled: pond.checked
            }
        }
        EffectOptions { id: push; title: "Pointer repulsion" }
        EffectOptions { id: glow; title: "Cursor spotlight" }
        EffectOptions { id: ripple; title: "Click ripple"; maximum: 1200 }
    }
    Item { Layout.fillHeight: true }
}
