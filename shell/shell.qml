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
    }
    Osd {
        quiet: strip.volumeShown
    }
    Strip {
        id: strip

        held: player.anchored || Menus.from === "strip"
    }
    Card {}
    Landed {
        quiet: strip.pointed
    }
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
    Settings {}
    Undone {}
    Capture {}
    Pair {}
    Recording {
        top: strip.shown ? 12 + strip.barHeight - 2 : 0
    }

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
