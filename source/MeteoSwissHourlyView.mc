using Toybox.Graphics;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.WatchUi;

// Six actual model hours per page. Paging continues into later forecast days,
// while each page stays within one date so the midnight boundary is clear.
// The view reads the service's compact data as it is refreshed.
class MeteoSwissHourlyView extends WatchUi.View {
    const PAGE_SIZE = 6;
    const ROW_TOP = 158;
    const ROW_HEIGHT = 38;

    var service;
    var startDayIndex;
    var dayIndex;
    var icons;
    var page = 0;

    function initialize(weatherService, index, weatherIcons) {
        View.initialize();
        service = weatherService;
        startDayIndex = index;
        dayIndex = index;
        icons = weatherIcons;
    }

    function onShow() {
        service.ensureHourlyForDay(dayIndex);
    }

    function onHide() {
        // Also stop a pending GPS attempt if the app closes from this page.
        service.stop();
    }

    function nextPage() {
        advancePastEmptyDay();
        var rows = service.getHourlyForDay(dayIndex);
        var available = visibleHourCount(dayIndex);
        if (rows != null && available > 0 && page + 1 < pageCount(available)) {
            page += 1;
            WatchUi.requestUpdate();
            return;
        }
        var nextDay = nextDayWithHours(dayIndex);
        if (nextDay != null) {
            dayIndex = nextDay;
            page = 0;
            WatchUi.requestUpdate();
        }
    }

    function previousPage() {
        if (page > 0) {
            page -= 1;
            WatchUi.requestUpdate();
            return;
        }
        var previousDay = previousDayWithHours(dayIndex);
        if (previousDay != null) {
            dayIndex = previousDay;
            page = pageCount(visibleHourCount(dayIndex)) - 1;
            WatchUi.requestUpdate();
        }
    }

    function onUpdate(dc) {
        advancePastEmptyDay();
        var width = dc.getWidth();
        MeteoSwissStyle.loadFonts();
        var smallFont = MeteoSwissStyle.smallFont;
        dc.setColor(MeteoSwissStyle.BACKGROUND, MeteoSwissStyle.BACKGROUND);
        dc.clear();
        if (dc has :setAntiAlias) { dc.setAntiAlias(true); }
        var date = selectedDate();
        var rows = service.getHourlyForDay(dayIndex);
        var cadence = "Hourly";
        if (rows != null && rows.size() > 1 && rows[1][0] - rows[0][0] >= 3) {
            cadence = "Every 3 hours";
        }
        dc.setColor(MeteoSwissStyle.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 30, smallFont, cadence, Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(MeteoSwissStyle.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 56, MeteoSwissStyle.rowStrongFont, dateLabel(date),
                    Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawText(76, 72, smallFont, "‹ Back", Graphics.TEXT_JUSTIFY_LEFT);

        if (rows == null || rows.size() == 0) {
            drawEmpty(dc, width, service.isRefreshing() ?
                      service.getStatus() : "No hourly data yet",
                      "Check phone · retrying");
            return;
        }
        var first = firstVisibleIndex(rows, date);
        var available = rows.size() - first;
        if (available <= 0) {
            drawEmpty(dc, width, "No hours left today", "Back to 3-day view");
            return;
        }
        var pages = pageCount(available);
        if (page >= pages) { page = pages - 1; }
        var begin = first + page * PAGE_SIZE;
        var end = begin + PAGE_SIZE;
        if (end > rows.size()) { end = rows.size(); }

        dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 100, smallFont,
                    (page + 1).toString() + " / " + pages.toString(),
                    Graphics.TEXT_JUSTIFY_CENTER);
        dc.drawText(69, 125, smallFont, "Time", Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawText(246, 125, smallFont, "Temp", Graphics.TEXT_JUSTIFY_RIGHT);
        dc.drawText(334, 125, smallFont, "Rain", Graphics.TEXT_JUSTIFY_RIGHT);
        dc.drawText(389, 125, smallFont, "km/h", Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(MeteoSwissStyle.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(65, 153, 389, 153);

        for (var i = begin; i < end; i += 1) {
            drawHour(dc, rows[i], i - begin);
        }
        // The page count sits at the top, so the narrow bottom edge only says
        // where a swipe goes next.
        var footer = null;
        if (page + 1 < pages) {
            footer = "Swipe for more";
        } else {
            var nextDay = nextDayWithHours(dayIndex);
            if (nextDay != null) {
                footer = "Next: " + dateLabel(dateForDay(nextDay)).substring(0, 3);
            }
        }
        if (footer != null) {
            dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width / 2, 394, smallFont, footer, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    function drawHour(dc, hour, row) {
        var y = ROW_TOP + row * ROW_HEIGHT;
        var rowFont = MeteoSwissStyle.rowFont;
        // Text y is the line top; Inter's capitals start 8 px below it.
        var textY = y + 1;
        dc.setColor(MeteoSwissStyle.MUTED, Graphics.COLOR_TRANSPARENT);
        // The smaller font lines up with the others' capitals (cap top y + 9).
        dc.drawText(69, y + 3, MeteoSwissStyle.smallFont,
                    MeteoSwissStyle.hourLabel(hour[0]), Graphics.TEXT_JUSTIFY_LEFT);
        dc.drawBitmap(140, y + 1,
                      icons[MeteoSwissConditions.iconIndex(hour[4])]);
        dc.setColor(MeteoSwissStyle.INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(246, textY, MeteoSwissStyle.rowStrongFont,
                    MeteoSwissStyle.temperature(hour[1]), Graphics.TEXT_JUSTIFY_RIGHT);
        // Likely rain stands out; low chances stay quiet.
        var rain = hour[2];
        dc.setColor(rain != null && rain >= MeteoSwissStyle.WET_PERCENT ?
                    MeteoSwissStyle.ACCENT : MeteoSwissStyle.QUIET,
                    Graphics.COLOR_TRANSPARENT);
        dc.drawText(334, textY, rowFont,
                    MeteoSwissStyle.percent(rain), Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(MeteoSwissStyle.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(389, textY, rowFont,
                    formatNumber(hour[3], ""), Graphics.TEXT_JUSTIFY_RIGHT);
        dc.setColor(MeteoSwissStyle.HAIRLINE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(65, y + ROW_HEIGHT - 1, 389, y + ROW_HEIGHT - 1);
    }

    function drawEmpty(dc, width, message, hint) {
        dc.setColor(MeteoSwissStyle.MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 214, MeteoSwissStyle.rowFont, message, Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(MeteoSwissStyle.QUIET, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, 394, MeteoSwissStyle.smallFont, hint,
                    Graphics.TEXT_JUSTIFY_CENTER);
    }

    function selectedDate() {
        return dateForDay(dayIndex);
    }

    function dateForDay(index) {
        var weather = service.getWeather();
        if (weather == null || weather["forecast"] == null ||
            index < 0 || index >= weather["forecast"].size()) { return null; }
        return weather["forecast"][index]["date"];
    }

    function forecastCount() {
        var weather = service.getWeather();
        if (weather == null || weather["forecast"] == null) { return 0; }
        return weather["forecast"].size();
    }

    function visibleHourCount(index) {
        var rows = service.getHourlyForDay(index);
        if (rows == null) { return 0; }
        return rows.size() - firstVisibleIndex(rows, dateForDay(index));
    }

    function nextDayWithHours(index) {
        for (var day = index + 1; day < forecastCount(); day += 1) {
            if (visibleHourCount(day) > 0) { return day; }
        }
        return null;
    }

    function previousDayWithHours(index) {
        for (var day = index - 1; day >= startDayIndex; day -= 1) {
            if (visibleHourCount(day) > 0) { return day; }
        }
        return null;
    }

    function advancePastEmptyDay() {
        if (visibleHourCount(dayIndex) > 0) { return; }
        var nextDay = nextDayWithHours(dayIndex);
        if (nextDay != null) {
            dayIndex = nextDay;
            page = 0;
        }
    }

    function dateLabel(date) {
        if (date == null || date.length() < 10) { return "Forecast"; }
        var moment = Gregorian.moment({
            :year => date.substring(0, 4).toNumber(),
            :month => date.substring(5, 7).toNumber(),
            :day => date.substring(8, 10).toNumber(),
            :hour => 12
        });
        var weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        var day = Gregorian.info(moment, Time.FORMAT_SHORT);
        return weekdays[day.day_of_week - 1] + " " +
               date.substring(8, 10) + " " + months[date.substring(5, 7).toNumber() - 1];
    }

    function firstVisibleIndex(rows, date) {
        if (date == null || !date.equals(todayKey())) { return 0; }
        var hour = System.getClockTime().hour;
        for (var i = 0; i < rows.size(); i += 1) {
            if (rows[i][0] >= hour) { return i; }
        }
        return rows.size();
    }

    function todayKey() {
        var current = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return current.year.format("%04d") + "-" +
               current.month.format("%02d") + "-" + current.day.format("%02d");
    }

    function pageCount(count) {
        return ((count + PAGE_SIZE - 1) / PAGE_SIZE).toNumber();
    }

    function formatNumber(value, suffix) {
        if (value == null) { return "--"; }
        return value.format("%.0f") + suffix;
    }
}

class MeteoSwissHourlyInputDelegate extends WatchUi.BehaviorDelegate {
    var view;

    function initialize(hourlyView) {
        BehaviorDelegate.initialize();
        view = hourlyView;
    }

    function onNextPage() as Lang.Boolean {
        view.nextPage();
        return true;
    }

    function onPreviousPage() as Lang.Boolean {
        view.previousPage();
        return true;
    }

    function onBack() as Lang.Boolean {
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        return true;
    }

    function onTap(clickEvent as WatchUi.ClickEvent) as Lang.Boolean {
        var point = clickEvent.getCoordinates();
        if (point[0] < 140 && point[1] < 110) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        }
        return true;
    }
}
