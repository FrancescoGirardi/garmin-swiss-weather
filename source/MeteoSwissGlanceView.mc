using Toybox.Graphics;
using Toybox.Lang;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.WatchUi;

// A cached summary in Garmin's glance list. Opening it runs the full app,
// which owns GPS and network refreshes. No radio work happens here.
(:glance)
class MeteoSwissGlanceView extends WatchUi.GlanceView {
    // Same palette as the full app (MeteoSwissStyle is not loaded in the glance).
    const BACKGROUND = 0x000000;
    const INK = 0xF5F7FA;
    const MUTED = 0xAEAEB2;
    const QUIET = 0x6E6E73;
    const ACCENT = 0x64B5FF;
    const WET_PERCENT = 40;

    var bigFont;
    var smallFont;
    var today;
    var currentTemp;
    var icon;
    var lastFetch;

    function initialize() {
        GlanceView.initialize();
        // Inter subsets holding only the characters drawn here.
        bigFont = WatchUi.loadResource(Rez.Fonts.GlanceBig);
        smallFont = WatchUi.loadResource(Rez.Fonts.GlanceSmall);
    }

    function onShow() {
        today = null;
        currentTemp = null;
        icon = null;
        lastFetch = null;
        var cache = new MeteoSwissCache().read();
        if (cache == null) { return; }
        lastFetch = cache["lastFetch"];
        var weather = cache["weather"] as Lang.Dictionary;
        var item = weather["forecast"][0] as Lang.Dictionary;
        if (item == null || !item["date"].equals(dateKey())) { return; }
        today = item;
        if (weather.hasKey("currentTemp")) {
            currentTemp = weather["currentTemp"];
        }
        var code = item.hasKey("weatherCode") ? item["weatherCode"] : null;
        var iconIds = [
            Rez.Drawables.WeatherSun, Rez.Drawables.WeatherPartCloud,
            Rez.Drawables.WeatherCloud, Rez.Drawables.WeatherRain,
            Rez.Drawables.WeatherSnow, Rez.Drawables.WeatherStorm,
            Rez.Drawables.WeatherFog, Rez.Drawables.WeatherUnknown
        ];
        icon = WatchUi.loadResource(iconIds[MeteoSwissConditions.iconIndex(code)]);
    }

    function onUpdate(dc) {
        var width = dc.getWidth();
        var middle = dc.getHeight() / 2;
        dc.setColor(BACKGROUND, BACKGROUND);
        dc.clear();
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }

        // Three lines around the middle: label, big values, detail.
        var topY = middle - 52;
        var bigY = middle - 16;
        var detailY = middle + 28;
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(10, topY, smallFont, "Today", Graphics.TEXT_JUSTIFY_LEFT);
        if (lastFetch != null) {
            dc.setColor(QUIET, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width - 12, topY, smallFont, ageLabel(), Graphics.TEXT_JUSTIFY_RIGHT);
        }

        if (today == null) {
            dc.setColor(INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(10, bigY + 6, smallFont, "Open to refresh", Graphics.TEXT_JUSTIFY_LEFT);
            return;
        }

        if (icon != null) { dc.drawBitmap(10, bigY, icon); }
        var temp = currentTemp != null ? currentTemp : today["highTemp"];
        dc.setColor(INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(56, bigY, bigFont, temperature(temp), Graphics.TEXT_JUSTIFY_LEFT);

        var rain = today["precipProbability"];
        dc.setColor(rain != null && rain >= WET_PERCENT ? ACCENT : MUTED,
                    Graphics.COLOR_TRANSPARENT);
        dc.drawText(width - 12, bigY, bigFont, formatNumber(rain) + "%", Graphics.TEXT_JUSTIFY_RIGHT);

        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(56, detailY, smallFont,
                    "High " + temperature(today["highTemp"]) + " · Low " +
                    temperature(today["lowTemp"]), Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width - 12, detailY, smallFont, "Rain", Graphics.TEXT_JUSTIFY_RIGHT);
    }

    function dateKey() {
        var current = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return current.year.format("%04d") + "-" +
               current.month.format("%02d") + "-" + current.day.format("%02d");
    }

    function ageLabel() {
        var age = Time.now().value() - lastFetch;
        if (age < 0) { age = 0; }
        if (age < 60) { return "Just updated"; }
        if (age < 3600) { return (age / 60).format("%.0f") + "m old"; }
        if (age < 86400) { return (age / 3600).format("%.0f") + "h old"; }
        return (age / 86400).format("%.0f") + "d old";
    }

    // "4°", "−1°" (a true minus sign) and never "-0°", as in the full app.
    function temperature(value) {
        if (value == null) { return "--"; }
        var text = value.format("%.0f");
        if (text.equals("-0")) { text = "0"; }
        if (text.length() > 1 && text.substring(0, 1).equals("-")) {
            text = "−" + text.substring(1, text.length());
        }
        return text + "°";
    }

    function formatNumber(value) {
        if (value == null) { return "--"; }
        return value.format("%.0f");
    }
}
