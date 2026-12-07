import QtQuick
import qs

// Keeps a Flickable or ListView moving after a touchpad scroll, as GTK and macOS do. Qt follows
// the fingers but stops dead when they lift: it only coasts on ScrollMomentum, which Qt's Wayland
// plugin never sends (QQuickFlickable::wheelEvent, qwaylandinputdevice.cpp, Qt 6.12). So this
// measures the scroll's last moments and flicks on at that speed, with the view's own deceleration.
Connections {
    id: root

    required property Flickable view

    // How far back the speed is measured.
    readonly property int sampleMs: 100
    // Fingers that rested this long before lifting meant to stop there.
    readonly property int restMs: 50
    property var samples: []

    function fling() {
        const s = samples;
        samples = [];
        if (Theme.motion === "off" || view.flicking || s.length < 2)
            return;
        const first = s[0], last = s[s.length - 1];
        const dt = last.t - first.t;
        if (dt <= 0 || Date.now() - last.t > restMs)
            return;
        // px/s, positive towards the end; flick() takes it the other way round.
        const v = (last.y - first.y) * 1000 / dt;
        if ((v < 0 && view.atYBeginning) || (v > 0 && view.atYEnd))
            return;
        view.flick(0, -v);
    }

    target: view

    function onContentYChanged() {
        if (!view.draggingVertically)
            return;
        const now = Date.now();
        samples = samples.filter(p => now - p.t <= sampleMs).concat({ t: now, y: view.contentY });
    }

    function onDragEnded() {
        // dragEnded comes before ScrollEnd's returnToBounds(), which would cancel a flick started now;
        // and before a click-drag's own flick, which `view.flicking` then sees.
        Qt.callLater(fling);
    }
}
