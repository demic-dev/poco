pragma Singleton

import QtQuick
import Quickshell

// The token sheet (board HTokens): a key resolves skin.theme → skin → shared.
Singleton {
    id: root

    readonly property string skin: Pocod.config.appearance?.skin ?? "calm"
    readonly property string themeSetting: Pocod.config.appearance?.theme ?? "auto"
    readonly property string accentSetting: Pocod.config.appearance?.accent ?? ""
    // Appearance › Interface font and Monospace font; "" is the skin's own.
    readonly property string fontSetting: Pocod.config.appearance?.font ?? ""
    readonly property string monoSetting: Pocod.config.appearance?.mono ?? ""
    // The Motion setting, or "off" while the machine is busy.
    readonly property string motion: Pocod.busy ? "off" : (Pocod.config.appearance?.motion ?? "full")
    // Keycaps: "pc" names the keys (Super, Alt, Ctrl), "mac" draws their symbols (⌘ ⌥ ⌃).
    readonly property bool macKeys: Pocod.config.appearance?.keys === "mac"
    // Accessibility › Thicker focus ring.
    readonly property bool focusThick: Pocod.config.accessibility?.thick_focus === true
    // Accessibility › Reduce transparency and High contrast.
    readonly property bool solid: Pocod.config.accessibility?.solid === true
    readonly property bool contrast: Pocod.config.accessibility?.contrast === true
    // Appearance › Text size: 1 is the skin's own, 0.9 to 1.2 scales every size.
    readonly property real textScale: Pocod.config.appearance?.text ?? 1
    // Appearance › Density: "compact" takes 8 px off the height of a row.
    readonly property bool compact: Pocod.config.appearance?.density === "compact"

    // "auto" is light from 07:00 to 19:30, as Settings › Appearance says.
    readonly property int minuteOfDay: Clock.hours * 60 + Clock.minutes
    readonly property bool dark: themeSetting === "dark" || (themeSetting === "auto" && (minuteOfDay < 7 * 60 || minuteOfDay >= 19 * 60 + 30))

    readonly property var tok: resolve(skin, dark ? "dark" : "light", accentSetting, fontSetting, monoSetting, {
        frost: Pocod.config.appearance?.frost ?? 0.5,
        corners: Pocod.config.appearance?.corners ?? "soft",
        text: textScale,
        solid: solid,
        contrast: contrast
    })

    // The languages the palette and Settings name: ISO 639-1, ISO 639-3 (FreeDict's) and the name.
    readonly property var languages: [["it", "ita", "Italian"], ["en", "eng", "English"], ["de", "deu", "German"], ["fr", "fra", "French"], ["es", "spa", "Spanish"], ["da", "dan", "Danish"]]

    // The name of a language by either code; the code itself when it isn't listed.
    function languageName(code) {
        return languages.find(l => l[0] === code || l[1] === code)?.[2] ?? code;
    }

    // A duration from HMotion, or 0 with motion off.
    function ms(name) {
        return motion === "off" ? 0 : tok[name];
    }

    // How far a surface moves in, or 0 when motion is reduced to fades.
    function px(distance) {
        return motion === "full" ? distance : 0;
    }

    // A text size in pixels, scaled by Appearance › Text size.
    function fs(n) {
        return Math.round(n * textScale);
    }

    // A row's height, shorter with Appearance › Density on compact.
    function row(n) {
        return compact ? n - 8 : n;
    }

    function rgba(r, g, b, a) {
        return Qt.rgba(r / 255, g / 255, b / 255, a);
    }

    // `looks` are the Appearance and Accessibility settings; a preview of a skin leaves them out.
    function resolve(skin, theme, accent, font, mono, looks = { frost: .5, corners: "soft", text: 1, solid: false, contrast: false }) {
        const shared = {
            fontUi: "Manrope",
            fontMono: "JetBrains Mono",
            sizeBar: 38,
            ccWidth: 440,
            toastWidth: 380,
            osdTrack: 170,
            space: [0, 2, 4, 8, 12, 16, 24, 32],
            peekHoldDelay: 300,
            peekEventHold: 4000,
            toastMaxVisible: 3,
            osdHold: 1200,
            // HMotion: one set of durations (ms) and curves for every surface.
            quick: 100, base: 160, slow: 240, calm: 400,
            curveStandard: [0.2, 0, 0, 1, 1, 1],
            curveEnter: [0, 0, 0, 1, 1, 1],
            curveExit: [0.3, 0, 1, 1, 1, 1],
            rBtn: 10
        };
        const skins = {
            calm: {
                fontSize: 14, fontInput: 18, weightTitle: 500,
                radiusPanel: 24, radiusField: 14, radiusRow: 14, radiusKey: 6, radiusPill: 999,
                borderPanel: 1, inset: 8, rowHeight: 48, inputHeight: 56,
                blur: 24, saturate: 1.1, glassAlpha: 0.84,
                iconTiles: false, accentUse: "focus", selectStyle: "frost + ring",
                meterStyle: "thin bars", rBox: 20
            },
            glass: {
                fontSize: 14, fontInput: 17, weightTitle: 700,
                radiusPanel: 18, radiusField: 12, radiusRow: 12, radiusKey: 6, radiusPill: 999,
                borderPanel: 1, inset: 8, rowHeight: 38, inputHeight: 48,
                blur: 28, saturate: 1.5, blurFallbackAlpha: 0.94, glassAlphaMin: 0.72,
                iconTiles: true, accentUse: "all", selectStyle: "capsule",
                meterStyle: "bars + rim glow", rBox: 16
            }
        };
        // desk is the "blooms" wallpaper: two radial gradients over a base, drawn on a 1152 px wide desk.
        const themes = {
            "calm.dark": {
                surface: rgba(38, 40, 45, .84), lineStrong: rgba(255, 255, 255, .14), onAccent: "#16171A",
                shadow: { y: 12, blur: 40, color: rgba(0, 0, 0, .28) },
                bg: rgba(38, 40, 45, .84), bgField: rgba(255, 255, 255, .045), line: rgba(255, 255, 255, .065),
                fg: "#E9EAEC", fgMuted: "#A9ADB4", fgFaint: "#8E929A", accent: "#AEB9CF",
                selectBg: rgba(255, 255, 255, .07), urgent: "#F0A59B", ok: "#A8CBB0", warn: "#E3CB8A", mic: "#E8B07E",
                desk: { base: "#1B1D21", blooms: [
                    { x: .20, y: .22, rx: 520, ry: 380, color: rgba(110, 120, 140, .30) },
                    { x: .82, y: .78, rx: 520, ry: 420, color: rgba(100, 115, 112, .26) }] }
            },
            "calm.light": {
                surface: rgba(250, 250, 251, .84), lineStrong: rgba(20, 22, 28, .14), onAccent: "#FFFFFF",
                shadow: { y: 10, blur: 36, color: rgba(30, 34, 44, .10) },
                bg: rgba(250, 250, 251, .84), bgField: rgba(20, 22, 28, .04), line: rgba(20, 22, 28, .07),
                fg: "#1F2125", fgMuted: "#50545C", fgFaint: "#62666E", accent: "#5A6680",
                selectBg: rgba(20, 22, 28, .05), urgent: "#B0463C", ok: "#3F7A55", warn: "#8C6A12", mic: "#A85B1E",
                desk: { base: "#E3E4E7", blooms: [
                    { x: .20, y: .22, rx: 520, ry: 380, color: rgba(170, 178, 192, .45) },
                    { x: .82, y: .78, rx: 520, ry: 420, color: rgba(180, 186, 182, .40) }] }
            },
            "glass.dark": {
                surface: rgba(30, 33, 43, .80), lineStrong: rgba(255, 255, 255, .18), onAccent: "#0F1115",
                shadow: { y: 20, blur: 50, color: rgba(0, 0, 0, .45) },
                bg: rgba(30, 33, 43, .76), bgField: rgba(255, 255, 255, .06), line: rgba(255, 255, 255, .10),
                fg: "#F2F3F7", fgMuted: "#B4B8C4", fgFaint: "#9095A3", accent: "#9DB4FF",
                selectAlpha: .22, urgent: "#FF9C8F", ok: "#8FD6A0", warn: "#FFD666", mic: "#FFAA5C",
                desk: { base: "#141720", blooms: [
                    { x: .18, y: .28, rx: 520, ry: 380, color: rgba(84, 110, 168, .55) },
                    { x: .82, y: .72, rx: 520, ry: 420, color: rgba(60, 132, 136, .42) }] }
            },
            "glass.light": {
                surface: rgba(255, 255, 255, .80), lineStrong: rgba(20, 24, 40, .18), onAccent: "#FFFFFF",
                shadow: { y: 20, blur: 50, color: rgba(30, 40, 80, .18) },
                bg: rgba(255, 255, 255, .76), bgField: rgba(20, 24, 40, .05), line: rgba(20, 24, 40, .10),
                fg: "#14161C", fgMuted: "#4A4F5C", fgFaint: "#5F6472", accent: "#3655D4",
                selectAlpha: .14, urgent: "#C0352B", ok: "#2E7D4F", warn: "#A57A00", mic: "#C45F00",
                desk: { base: "#DCE1EA", blooms: [
                    { x: .18, y: .28, rx: 520, ry: 380, color: rgba(150, 175, 230, .65) },
                    { x: .82, y: .72, rx: 520, ry: 420, color: rgba(240, 190, 160, .55) }] }
            }
        };
        const t = Object.assign({}, shared, skins[skin], themes[skin + "." + theme]);
        if (accent !== "")
            t.accent = accent;
        if (font)
            t.fontUi = font;
        if (mono)
            t.fontMono = mono;
        // Glass selects with the accent; Calm never puts colour behind text.
        if (t.selectAlpha !== undefined)
            t.selectBg = Qt.alpha(t.accent, t.selectAlpha);
        // Tiles behind icons: tinted in Glass, none in Calm, where urgency is only a thin border.
        const glass = skin === "glass", light = theme === "light";
        t.tileBg = glass ? (light ? rgba(20, 24, 40, .06) : rgba(255, 255, 255, .08)) : "transparent";
        t.tileSelBg = glass ? Qt.alpha(t.accent, light ? .18 : .28) : "transparent";
        t.urgTile = glass ? Qt.alpha(t.urgent, light ? .14 : .22) : "transparent";
        t.urgBorder = Qt.alpha(t.urgent, glass ? .6 : .35);
        // HBarExpand: the focused row's ring, and a toggle that is on.
        t.selRing = Qt.alpha(t.accent, glass ? .7 : .6);
        t.selFill = glass ? Qt.alpha(t.accent, light ? .14 : .22) : (light ? rgba(20, 22, 28, .07) : rgba(255, 255, 255, .09));
        t.onBg = glass ? Qt.alpha(t.accent, light ? .16 : .24) : (light ? rgba(20, 22, 28, .09) : rgba(255, 255, 255, .11));
        t.rPanel = glass ? 20 : 24;
        // HCapture: the tint under the pointer on anything clickable.
        t.hover = light ? rgba(20, 22, 28, .035) : rgba(255, 255, 255, .04);
        // Under the pointer while the button is held: a click shows before its answer does.
        t.press = light ? rgba(20, 22, 28, .07) : rgba(255, 255, 255, .08);
        // The main button and the Compose key's cap (HEmoji).
        t.goBg = glass ? t.accent : t.fg;
        t.goFg = glass ? t.onAccent : (light ? "#F2F2F3" : "#16171A");
        // The chosen option of a segmented control, in Settings and Controls.
        t.segSel = light ? "#FFFFFF" : rgba(255, 255, 255, .14);
        // The panels' fill: thinner than `surface`, so more of the blur behind shows through.
        // Frost thickens or thins every fill a panel or a window shows the blur through; at .5 it's
        // the skin's own.
        const thin = a => Math.max(.4, Math.min(.98, a + (looks.frost - .5) * .4));
        t.frost = Qt.alpha(t.surface, thin(glass ? .68 : .74));
        t.surface = Qt.alpha(t.surface, thin(t.surface.a));
        // Corners scales these radii, and `corner` is the scale for a radius drawn as a number;
        // Calm is always round.
        t.corner = glass ? (({ square: .4, soft: 1, round: 1.3 })[looks.corners] ?? 1) : 1;
        for (const name of ["radiusPanel", "radiusField", "radiusRow", "rBox", "rPanel", "rBtn"])
            t[name] = Math.round(t[name] * t.corner);
        t.fontSize = Math.round(t.fontSize * looks.text);
        t.fontInput = Math.round(t.fontInput * looks.text);
        if (looks.contrast) {
            const fg = t.fg, muted = t.fgMuted;
            t.fgMuted = fg;
            t.fgFaint = muted;
            t.line = Qt.alpha(t.line, Math.min(.5, t.line.a * 2));
            t.lineStrong = Qt.alpha(t.lineStrong, Math.min(.5, t.lineStrong.a * 2));
            t.frost = Qt.alpha(t.frost, Math.max(t.frost.a, .92));
        }
        if (looks.solid) {
            t.surface = Qt.alpha(t.surface, 1);
            t.bg = Qt.alpha(t.bg, 1);
            t.frost = Qt.alpha(t.frost, 1);
        }
        return t;
    }
}
