using Toybox.Lang;
using Toybox.System;
using Toybox.WatchUi;

// Colours, fonts and number formatting shared by the full app's two pages.
// The 454 px AMOLED canvas is pure black so unlit pixels stay off.
module MeteoSwissStyle {
    const BACKGROUND = 0x000000;
    const INK = 0xF5F7FA;
    const MUTED = 0xAEAEB2;
    const QUIET = 0x6E6E73;
    const ACCENT = 0x64B5FF;
    const HAIRLINE = 0x1C1C1E;
    const SELECTED = 0x0F1A24;

    // Rain-chance steps for the ring, from dry to likely.
    const RAIN_UNKNOWN = 0x0E0E10;
    const RAIN_NONE = 0x1C1C1E;
    const RAIN_LOW = 0x16406A;
    const RAIN_MID = 0x1F6FB8;
    const RAIN_HIGH = 0x3A9BFF;

    // Chance (%) at which an hour counts as rainy in the summary line.
    const WET_PERCENT = 40;

    // Inter bitmap fonts, made by tools/make-fonts.py. Loaded on first use so
    // both pages share one copy.
    var heroFont = null;
    var rowFont = null;
    var rowStrongFont = null;
    var smallFont = null;

    function loadFonts() {
        if (rowFont != null) { return; }
        heroFont = WatchUi.loadResource(Rez.Fonts.InterHero);
        rowFont = WatchUi.loadResource(Rez.Fonts.InterRow);
        rowStrongFont = WatchUi.loadResource(Rez.Fonts.InterRowStrong);
        smallFont = WatchUi.loadResource(Rez.Fonts.InterSmall);
    }

    function rainColor(chance) {
        if (chance == null) { return RAIN_UNKNOWN; }
        if (chance >= 60) { return RAIN_HIGH; }
        if (chance >= 30) { return RAIN_MID; }
        if (chance >= 10) { return RAIN_LOW; }
        return RAIN_NONE;
    }

    // "4°", "−1°" (a true minus sign) and never "-0°".
    function temperature(value) {
        if (value == null) { return "--"; }
        var text = value.format("%.0f");
        if (text.equals("-0")) { text = "0"; }
        if (text.length() > 1 && text.substring(0, 1).equals("-")) {
            text = "−" + text.substring(1, text.length());
        }
        return text + "°";
    }

    function percent(value) {
        if (value == null) { return "--"; }
        return value.format("%.0f") + "%";
    }

    // "22:00", or "10 PM" when the watch uses 12-hour time.
    function hourLabel(hour) {
        var h = hour % 24;
        if (System.getDeviceSettings().is24Hour) {
            return h.format("%02d") + ":00";
        }
        var shown = h % 12 == 0 ? 12 : h % 12;
        return shown.toString() + (h < 12 ? " AM" : " PM");
    }

    function isSnow(code) {
        if (!(code instanceof Lang.Number)) { return false; }
        var number = code as Lang.Number;
        return (number >= 71 && number <= 77) || number == 85 || number == 86;
    }
}
