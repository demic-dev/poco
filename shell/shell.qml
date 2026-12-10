import Quickshell
import Quickshell.Wayland
import qs.palette
import qs.settings
import qs.strip

ShellRoot {
    Wallpaper {}
    Toasts {
        top: strip.shown ? 12 + strip.barHeight - 2 : 0
        hidden: strip.panelOpen
        yields: recording.done !== null
    }
    Osd {
        quiet: strip.volumeShown
    }
    // Created before the strip, so it sits under it.
    Tone {}
    Strip {
        id: strip

        held: player.anchored || Menus.from === "strip"
    }
    Card {}
    Identify {}
    PrivacyDot {
        hidden: strip.shown
    }
    Palette {}
    Player {
        id: player
    }
    SessionMenu {}
    ContextMenu {}
    Lock {}
    Auth {}
    Portal {}
    Settings {}
    Undone {}
    Inspector {}
    Capture {}
    Pair {}
    Recording {
        id: recording

        top: strip.shown ? 12 + strip.barHeight - 2 : 0
    }
    NightTint {}

    // strip.mode = "always": windows make room for the strip, 12 px from the edge and 40 high.
    PanelWindow {
        visible: Pocod.config.strip?.mode === "always"
        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: 52
        color: "transparent"
        mask: Region {}
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "poco-strip-space"
    }
}
