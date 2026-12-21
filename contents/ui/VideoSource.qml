pragma ComponentBehavior: Bound
import QtQuick
import QtMultimedia

// Loaded lazily only when a video media source is active so still-image
// wallpapers do not initialize QtMultimedia, FFmpeg, or hardware decoders.
VideoOutput {
    id: output
    property string mediaSource: ""
    property bool paused: false
    property bool muted: true
    property bool mediaReady: false
    readonly property bool playing: player.playing
    signal frameArrived()

    fillMode: VideoOutput.PreserveAspectCrop

    Loader {
        id: sound
        active: !output.muted
        sourceComponent: AudioOutput {}
    }

    MediaPlayer {
        id: player
        source: output.mediaSource
        loops: MediaPlayer.Infinite
        videoOutput: output
        audioOutput: sound.item as AudioOutput
        // Skip demuxing/decoding audio & subtitle tracks entirely when muted.
        activeAudioTrack: output.muted ? -1 : 0
        activeSubtitleTrack: -1
        onSourceChanged: {
            output.mediaReady = false
            Qt.callLater(output.syncPlayer)
        }
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.LoadedMedia
                    || mediaStatus === MediaPlayer.BufferedMedia
                    || mediaStatus === MediaPlayer.BufferingMedia)
                output.mediaReady = true
        }
        onPlayingChanged: {
            if (player.playing && mediaStatus !== MediaPlayer.LoadingMedia && mediaStatus !== MediaPlayer.NoMedia)
                output.mediaReady = true
        }
        onErrorOccurred: (error, message) => console.warn("ASCII Wallpaper:", message)
    }

    onMediaReadyChanged: {
        if (mediaReady && player.position > 0)
            Qt.callLater(output.frameArrived)
    }

    Connections {
        target: output.videoSink
        function onVideoFrameChanged() {
            if (output.mediaReady && !output.paused)
                output.frameArrived()
        }
    }

    function syncPlayer() {
        if (!mediaSource)
            return
        if (paused)
            player.pause()
        else
            player.play()
    }

    onPausedChanged: Qt.callLater(syncPlayer)
    Component.onCompleted: syncPlayer()
}
