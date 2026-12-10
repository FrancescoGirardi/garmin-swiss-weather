using Toybox.Graphics;
using Toybox.Lang;
using Toybox.Math;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.Timer;
using Toybox.WatchUi;

class MeteoSwissView extends WatchUi.View {
    // Fixed 454px round AMOLED canvas. Content stays inside the rain ring.
    const LEFT = 76;
    const RIGHT = 378;
    const ROW_TOP = 190;
    const ROW_HEIGHT = 48;

    // The ring shows the next 24 hours of rain chance, one segment per hour,
    // clockwise from the white marker at the top (now).
    const RING_HOURS = 24;
    const RING_RADIUS = 213;
    const RING_WIDTH = 10;
    const RING_STEP = 15;   // degrees per hour
    const RING_ARC = 9;     // drawn degrees; the rest is the gap
    const HERO_TOP = 92;    // top of the big digits
    const HERO_ICON = 64;

    var service;
    var minuteTimer;
    var shownDate;
    var weatherIcons;
    var heroIconIds;
    var heroIcon;
    var heroIconIndex = -1;
    var selectedDay = -1;
    var detailOpen = false;
    var detailDayIndex;

    function initialize() {
        View.initialize();
        service = new MeteoSwissService(method(:weatherChanged));
        MeteoSwissStyle.loadFonts();
        weatherIcons = [
            WatchUi.loadResource(Rez.Drawables.WeatherSun),
            WatchUi.loadResource(Rez.Drawables.WeatherPartCloud),
            WatchUi.loadResource(Rez.Drawables.WeatherCloud),
            WatchUi.loadResource(Rez.Drawables.WeatherRain),
            WatchUi.loadResource(Rez.Drawables.WeatherSnow),
            WatchUi.loadResource(Rez.Drawables.WeatherStorm),
            WatchUi.loadResource(Rez.Drawables.WeatherFog),
            WatchUi.loadResource(Rez.Drawables.WeatherUnknown)
        ];
        // Same order as MeteoSwissConditions.iconIndex(); loaded one at a time.
        heroIconIds = [
            Rez.Drawables.HeroSun,
            Rez.Drawables.HeroPartCloud,
            Rez.Drawables.HeroCloud,
            Rez.Drawables.HeroRain,
            Rez.Drawables.HeroSnow,
            Rez.Drawables.HeroStorm,
            Rez.Drawables.HeroFog,
            Rez.Drawables.HeroUnknown
        ];
    }

    function onShow() {
        detailOpen = false;
        detailDayIndex = null;
        shownDate = dateKey();
        service.start();
        if (minuteTimer == null) {
            minuteTimer = new Timer.Timer();
            armMinuteTimer();
        }
    }

    function onHide() {
        // Keep the refresh timer alive while an hourly page is stacked over
        // this view; it still updates the visible page once per minute.
        if (!detailOpen && minuteTimer != null) {
            minuteTimer.stop();
            minuteTimer = null;
        }
        if (!detailOpen) { service.stop(); }
    }

    function onMinute() as Void {
        var currentDate = dateKey();
        if (!shownDate.equals(currentDate)) {
            shownDate = currentDate;
            service.start();
        } else {
            service.checkForRefresh();
        }
        if (detailOpen && detailDayIndex != null) {
            service.ensureHourlyForDay(detailDayIndex);
        }
        WatchUi.requestUpdate();
        if (minuteTimer != null) {
            armMinuteTimer();
        }
    }

    function armMinuteTimer() {
        // Wake just after each minute boundary, so the ring moves on to the
        // next hour and the "updated" age stays current.
        var remaining = (60 - System.getClockTime().sec) * 1000 + 100;
        minuteTimer.start(method(:onMinute), remaining, false);
    }

    function weatherChanged() {
        WatchUi.requestUpdate();
    }

    function refresh() {
        service.manualRefresh();
    }

    function selectNextDay() {
        var count = forecastCount();
        if (count == 0) { return; }
        if (selectedDay < count - 1) { selectedDay += 1; }
        WatchUi.requestUpdate();
    }

    function selectPreviousDay() {
        var count = forecastCount();
        if (count == 0) { return; }
        if (selectedDay < 0) { selectedDay = count - 1; }
        else if (selectedDay > 0) { selectedDay -= 1; }
        WatchUi.requestUpdate();
    }

    function forecastCount() {
        var weather = service.getWeather();
        if (weather == null || weather["forecast"] == null) { return 0; }
        var count = weather["forecast"].size();
        return count < 3 ? count : 3;
    }

    function selectOrRefresh() {
        if (selectedDay < 0) { refresh(); }
        else { openDay(selectedDay); }
    }

    function tapAt(x, y) {
        if (x >= LEFT - 12 && x <= RIGHT + 12 &&
            y >= ROW_TOP && y < ROW_TOP + 3 * ROW_HEIGHT) {
            openDay(((y - ROW_TOP) / ROW_HEIGHT).toNumber());
        }
    }

    function openDay(index) {
        var weather = service.getWeather();
        if (weather == null || weather["forecast"] == null ||
            index < 0 || index >= weather["forecast"].size()) { return; }
        var detail = new MeteoSwissHourlyView(service, index, weatherIcons);
        detailOpen = true;
        detailDayIndex = index;
        WatchUi.pushView(detail, new MeteoSwissHourlyInputDelegate(detail), WatchUi.SLIDE_LEFT);
    }

    function onUpdate(dc) {
        var width = dc.getWidth();
        dc.setColor(MeteoSwissStyle.BACKGROUND, MeteoSwissStyle.BACKGROUND);
        dc.clear();
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }

        var weather = service.getWeather();
        var hasForecast = weather != null && weather["forecast"] != null &&
                          weather["forecast"].size() > 0;
        var slots = hasForecast ? rainTimeline(weather["forecast"]) : null;
        drawRing(dc, width, slots);

        if (!hasForecast) {
            dc.setColor(MeteoSwissStyle.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width / 2, 236, MeteoSwissStyle.rowFont,
                        service.getStatus(), Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            drawSummary(dc, width, slots);
            drawHero(dc, width, weather, slots);
            drawForecast(dc, weather["forecast"]);
        }
        drawFreshness(dc, width);
        drawBattery(dc, width);
    }

    // Hourly rows [hour, °C, rain %, wind, code] for the next 24 hours, one
    // slot per hour from the current hour. A 3-hourly row fills the hours it
    // covers. Returns null when there is no hourly forecast for today.
    function rainTimeline(forecast) {
        var first = todayIndexIn(forecast);
        if (first < 0) { return null; }
        var nowHour = System.getClockTime().hour;
        var slots = new [RING_HOURS];
        var found = false;
        for (var day = first; day < first + 2 && day < forecast.size(); day += 1) {
            var rows = service.getHourlyForDay(day);
            if (rows == null) { continue; }
            for (var r = 0; r < rows.size(); r += 1) {
                var row = rows[r];
                var next = r + 1 < rows.size() ? rows[r + 1][0] : 24;
                var span = next - row[0];
                if (span < 1) { span = 1; }
                if (span > 3) { span = 3; }
                var start = (day - first) * 24 + row[0] - nowHour;
                for (var k = start; k < start + span; k += 1) {
                    if (k >= 0 && k < RING_HOURS) {
                        slots[k] = row;
                        found = true;
                    }
                }
            }
        }
        return found ? slots : null;
    }

    function drawRing(dc, width, slots) {
        var centre = width / 2;
        var capRadius = RING_WIDTH / 2;
        dc.setPenWidth(RING_WIDTH);
        for (var k = 0; k < RING_HOURS; k += 1) {
            var chance = null;
            if (slots != null && slots[k] != null) { chance = slots[k][2]; }
            dc.setColor(MeteoSwissStyle.rainColor(chance), Graphics.COLOR_TRANSPARENT);
            // Degrees run anticlockwise from 3 o'clock; hour k starts at 12
            // o'clock and moves clockwise.
            var from = 90 - k * RING_STEP - (RING_STEP - RING_ARC) / 2;
            var to = from - RING_ARC;
            dc.drawArc(centre, centre, RING_RADIUS, Graphics.ARC_CLOCKWISE, from, to);
            // Round the ends of each segment.
            fillAt(dc, centre, from, capRadius);
            fillAt(dc, centre, to, capRadius);
        }
        dc.setPenWidth(1);
        // "Now" marker, cut out from the ring with a black edge.
        dc.setColor(MeteoSwissStyle.BACKGROUND, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(centre, centre - RING_RADIUS, 10);
        dc.setColor(MeteoSwissStyle.INK, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(centre, centre - RING_RADIUS, 7);
    }

    function fillAt(dc, centre, degrees, radius) {
        var angle = degrees * Math.PI / 180.0;
        dc.fillCircle(centre + RING_RADIUS * Math.cos(angle),
                      centre - RING_RADIUS * Math.sin(angle), radius);
    }

    // "Rain until 22:00", "Snow from 15:00", "Dry next 24 h"...
    function drawSummary(dc, width, slots) {
        var text = rainSummary(slots);
        if (text == null) { return; }
        dc.setColor(MeteoSwissStyle.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 50, MeteoSwissStyle.smallFont, text, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function rainSummary(slots) {
        if (slots == null) { return null; }
        var wetNow = isWet(slots[0]);
        var change = -1;
        for (var k = 1; k < RING_HOURS; k += 1) {
            if (slots[k] != null && isWet(slots[k]) != wetNow) {
                change = k;
                break;
            }
        }
        if (wetNow) {
            var kind = MeteoSwissStyle.isSnow(slots[0][4]) ? "Snow" : "Rain";
            if (change < 0) { return kind + " next 24 h"; }
            return kind + " until " + whenLabel(change);
        }
        if (change < 0) { return "Dry next 24 h"; }
        var later = MeteoSwissStyle.isSnow(slots[change][4]) ? "Snow" : "Rain";
        return later + " from " + whenLabel(change);
    }

    // "22:00" today; "Fri 13:00" after midnight, so it is not read as today.
    function whenLabel(hoursAhead) {
        var hour = System.getClockTime().hour + hoursAhead;
        var label = MeteoSwissStyle.hourLabel(hour);
        if (hour < 24) { return label; }
        var tomorrow = Gregorian.info(Time.now().add(new Time.Duration(86400)),
                                      Time.FORMAT_SHORT);
        var names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        return names[tomorrow.day_of_week - 1] + " " + label;
    }

    function isWet(row) {
        return row != null && row[2] != null && row[2] >= MeteoSwissStyle.WET_PERCENT;
    }

    // Icon and temperature for now: the model's current value while the
    // forecast is fresh, then this hour's forecast, then today's high.
    function drawHero(dc, width, weather, slots) {
        var forecast = weather["forecast"];
        var todayIndex = todayIndexIn(forecast);
        var day = forecast[todayIndex < 0 ? 0 : todayIndex];
        var temp = day["highTemp"];
        var code = day.hasKey("weatherCode") ? day["weatherCode"] : null;
        if (slots != null && slots[0] != null) {
            if (slots[0][1] != null) { temp = slots[0][1]; }
            if (slots[0][4] != null) { code = slots[0][4]; }
        }
        var lastFetch = service.getLastFetch();
        if (todayIndex >= 0 && weather.hasKey("currentTemp") &&
            weather["currentTemp"] != null && lastFetch != null &&
            Time.now().value() - lastFetch < 3600) {
            temp = weather["currentTemp"];
        }

        var text = MeteoSwissStyle.temperature(temp);
        var font = MeteoSwissStyle.heroFont;
        var gap = 14;
        var groupWidth = HERO_ICON + gap + dc.getTextWidthInPixels(text, font);
        var x = (width - groupWidth) / 2;
        dc.drawBitmap(x, HERO_TOP + 2, heroBitmap(MeteoSwissConditions.iconIndex(code)));
        dc.setColor(MeteoSwissStyle.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + HERO_ICON + gap, HERO_TOP, font, text, Graphics.TEXT_JUSTIFY_LEFT);
    }

    function heroBitmap(index) {
        if (index != heroIconIndex) {
            heroIcon = WatchUi.loadResource(heroIconIds[index]);
            heroIconIndex = index;
        }
        return heroIcon;
    }

    function drawForecast(dc, forecast) {
        var rowFont = MeteoSwissStyle.rowFont;
        var strongFont = MeteoSwissStyle.rowStrongFont;
        for (var i = 0; i < forecast.size() && i < 3; i += 1) {
            var item = forecast[i];
            var y = ROW_TOP + i * ROW_HEIGHT;
            if (i == selectedDay) {
                dc.setColor(MeteoSwissStyle.SELECTED, MeteoSwissStyle.SELECTED);
                dc.fillRoundedRectangle(LEFT - 10, y + 3, RIGHT - LEFT + 20, ROW_HEIGHT - 6, 14);
            }
            dc.setColor(MeteoSwissStyle.HAIRLINE, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(LEFT, y, RIGHT, y);

            // Text y is the line top; Inter's capitals start 8 px below it.
            var textY = y + 6;
            dc.setColor(i == 0 ? MeteoSwissStyle.ACCENT : MeteoSwissStyle.MUTED,
                        Graphics.COLOR_TRANSPARENT);
            dc.drawText(LEFT, textY, rowFont, weekdayLabel(item["date"]), Graphics.TEXT_JUSTIFY_LEFT);

            var weatherCode = item.hasKey("weatherCode") ? item["weatherCode"] : null;
            dc.drawBitmap(LEFT + 62, y + 6,
                          weatherIcons[MeteoSwissConditions.iconIndex(weatherCode)]);

            var high = MeteoSwissStyle.temperature(item["highTemp"]);
            var tempX = LEFT + 116;
            dc.setColor(MeteoSwissStyle.INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tempX, textY, strongFont, high, Graphics.TEXT_JUSTIFY_LEFT);
            dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tempX + dc.getTextWidthInPixels(high, strongFont) + 10, textY, rowFont,
                        MeteoSwissStyle.temperature(item["lowTemp"]), Graphics.TEXT_JUSTIFY_LEFT);

            dc.setColor(MeteoSwissStyle.ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(RIGHT, textY, rowFont,
                        MeteoSwissStyle.percent(item["precipProbability"]), Graphics.TEXT_JUSTIFY_RIGHT);
        }
    }

    function drawFreshness(dc, width) {
        var font = MeteoSwissStyle.smallFont;
        if (service.isRefreshing()) {
            dc.setColor(MeteoSwissStyle.ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width / 2, 346, font, service.getStatus(), Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }
        var lastFetch = service.getLastFetch();
        if (lastFetch == null) { return; }
        var age = Time.now().value() - lastFetch;
        if (age < 0) { age = 0; }
        var ageText = "now";
        if (age >= 86400) {
            ageText = (age / 86400).format("%.0f") + "d ago";
        } else if (age >= 3600) {
            ageText = (age / 3600).format("%.0f") + "h ago";
        } else if (age >= 60) {
            ageText = (age / 60).format("%.0f") + "m ago";
        }
        var prefix = service.isUsingCachedData() ? "Cached" : "Updated";
        var text = prefix + " " + ageText;
        // Say where the forecast is for, or why it may not match this spot.
        var note = service.getForecastNote();
        if (note != null) {
            var full = text + " · " + note;
            // Keep the line inside the ring; the note matters more than "Updated".
            text = dc.getTextWidthInPixels(full, font) <= 316 ? full : ageText + " · " + note;
        }
        var warning = service.isForecastElsewhere() || service.isUsingCachedData();
        dc.setColor(warning ? MeteoSwissStyle.ACCENT : MeteoSwissStyle.QUIET,
                    Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 346, font, text, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function drawBattery(dc, width) {
        var font = MeteoSwissStyle.smallFont;
        var battery = System.getSystemStats().battery;
        var text = battery.format("%.0f") + "%";
        var groupWidth = 29 + dc.getTextWidthInPixels(text, font);
        var x = (width - groupWidth) / 2;
        var fill = (battery * 16 / 100).toNumber();
        dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, 386, 21, 11, 2);
        dc.fillRectangle(x + 22, 389, 2, 5);
        if (fill > 0) {
            dc.setColor(MeteoSwissStyle.MUTED, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x + 2, 388, fill, 7);
        }
        dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + 29, 377, font, text, Graphics.TEXT_JUSTIFY_LEFT);
    }

    function todayIndexIn(forecast) {
        var today = dateKey();
        for (var i = 0; i < forecast.size(); i += 1) {
            if (today.equals(forecast[i]["date"])) { return i; }
        }
        return -1;
    }

    function weekdayLabel(value) {
        if (value == null || value.length() < 10) {
            return "---";
        }
        // The API date is local to the forecast position. Noon UTC keeps the
        // calendar day stable when Gregorian.info applies the watch timezone.
        var day = Gregorian.moment({
            :year => value.substring(0, 4).toNumber(),
            :month => value.substring(5, 7).toNumber(),
            :day => value.substring(8, 10).toNumber(),
            :hour => 12
        });
        var names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        return names[Gregorian.info(day, Time.FORMAT_SHORT).day_of_week - 1];
    }

    function dateKey() {
        var today = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return today.year.format("%04d") + "-" +
               today.month.format("%02d") + "-" + today.day.format("%02d");
    }
}
