using Toybox.Lang;
using Toybox.System;
using Toybox.Test;
using Toybox.Time;
using Toybox.Time.Gregorian;

// Simulator-only checks. Garmin removes :test functions from device builds.
(:test)
function testHourlyCompaction(logger as Test.Logger) as Lang.Boolean {
    var forecast = [{"date" => "2026-11-16"}, {"date" => "2026-11-17"}];
    var data = {
        "hourly" => {
            "time" => ["2026-11-16T09:00", "2026-11-16T12:00", "2026-11-17T00:00"],
            "temperature_2m" => [8.4, 11.8, 4.1],
            "precipitation_probability" => [15, 20, 55],
            "wind_speed_10m" => [12.1, 17.2, 19.3],
            "weather_code" => [2, 2, 61]
        }
    };
    var days = new MeteoSwissService(null).compactHourly(data, forecast);
    Test.assertMessage(days != null, "hourly series should parse");
    Test.assertEqual(2, days.size());
    Test.assertEqual(2, days[0].size());
    Test.assertEqual(1, days[1].size());
    Test.assertEqual(9, days[0][0][0]);
    Test.assertEqual(61, days[1][0][4]);
    return true;
}

(:test)
function testValidDailyResponse(logger as Test.Logger) as Lang.Boolean {
    var data = {
        "daily" => {
            "time" => ["2026-11-16", "2026-11-17", "2026-11-18"],
            "temperature_2m_max" => [12.0, 10.0, 9.0],
            "temperature_2m_min" => [4.0, 3.0, 2.0],
            "precipitation_probability_max" => [20, 45, 10],
            "wind_speed_10m_max" => [18.0, 20.0, 16.0],
            "weather_code" => [2, 61, 0]
        }
    };
    Test.assertMessage(new MeteoSwissService(null).isValidResponse(data),
                       "valid daily dates should parse");
    return true;
}

(:test)
function testMalformedHourlyIsOptional(logger as Test.Logger) as Lang.Boolean {
    var forecast = [{"date" => "2026-11-16"}];
    var data = {
        "hourly" => {
            "time" => ["2026-11-16T09:00", "2026-11-16T12:00"],
            "temperature_2m" => [8.4],
            "precipitation_probability" => [15, 20],
            "wind_speed_10m" => [12.1, 17.2],
            "weather_code" => [2, 2]
        }
    };
    Test.assert(new MeteoSwissService(null).compactHourly(data, forecast) == null);
    return true;
}

(:test)
function testHourlyPagesContinueAcrossMidnight(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    service.weather = {"forecast" => [
        {"date" => "2030-01-01"},
        {"date" => "2030-01-02"},
        {"date" => "2030-01-03"}
    ]};
    service.hourlyDays = [
        [[0], [1], [2], [3], [4], [5], [6]],
        [[0], [1]],
        [[0]]
    ];
    var view = new MeteoSwissHourlyView(service, 0, []);
    view.nextPage();
    Test.assertEqual(0, view.dayIndex);
    Test.assertEqual(1, view.page);
    view.nextPage();
    Test.assertEqual(1, view.dayIndex);
    Test.assertEqual(0, view.page);
    view.nextPage();
    Test.assertEqual(2, view.dayIndex);
    view.nextPage();
    Test.assertEqual(2, view.dayIndex);
    view.previousPage();
    Test.assertEqual(1, view.dayIndex);
    view.previousPage();
    Test.assertEqual(0, view.dayIndex);
    Test.assertEqual(1, view.page);

    var fromTuesday = new MeteoSwissHourlyView(service, 1, []);
    fromTuesday.previousPage();
    Test.assertEqual(1, fromTuesday.dayIndex);
    return true;
}

(:test)
function testPastHoursAdvanceToTomorrow(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    var view = new MeteoSwissHourlyView(service, 0, []);
    service.weather = {"forecast" => [
        {"date" => view.todayKey()},
        {"date" => "2030-01-02"}
    ]};
    var pastHours = [];
    for (var hour = 0; hour < System.getClockTime().hour; hour += 1) {
        pastHours.add([hour]);
    }
    service.hourlyDays = [pastHours, [[0]]];
    view.advancePastEmptyDay();
    Test.assertEqual(1, view.dayIndex);
    return true;
}

(:test)
function testGpsCheckedBeforeFetch(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    service.latitude = 47.3769;
    service.longitude = 8.5417;
    service.lastLocationFix = service.now() - service.LOCATION_FRESH_SECONDS - 1;
    Test.assertEqual(service.REFRESH_LOCATION, service.refreshAction()); // Check position first.

    service.lastLocationAttempt = service.now();
    Test.assertEqual(service.REFRESH_WEATHER, service.refreshAction()); // GPS failed: use saved spot.

    var today = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
    var date = today.year.format("%04d") + "-" +
               today.month.format("%02d") + "-" + today.day.format("%02d");
    service.weather = {
        "forecast" => [{"date" => date, "weatherCode" => 0}],
        "hourlyAvailable" => true
    };
    service.lastFetch = service.now();
    Test.assertEqual(service.REFRESH_NONE, service.refreshAction()); // Fresh forecast, GPS throttled.

    service.forceFetch = true;
    Test.assertEqual(service.REFRESH_WEATHER, service.refreshAction()); // Manual refresh still fetches.
    service.forceFetch = false;

    service.lastLocationAttempt = null;
    service.lastLocationFix = service.now();
    Test.assertEqual(service.REFRESH_NONE, service.refreshAction()); // Fresh fix and forecast.

    service.locationInFlight = true;
    Test.assertEqual(service.REFRESH_NONE, service.refreshAction()); // Only one GPS attempt.
    service.locationInFlight = false;
    service.latitude = null;
    service.longitude = null;
    Test.assertEqual(service.REFRESH_LOCATION, service.refreshAction()); // First use needs GPS.
    return true;
}

(:test)
function testMoveMarksForecastElsewhere(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    service.weather = {
        "forecast" => [{"date" => "2030-01-01"}],
        "latitude" => 47.3769,
        "longitude" => 8.5417
    };
    service.latitude = 47.3769;
    service.longitude = 8.5417;
    service.setPosition(46.0037, 8.9511); // Lugano
    Test.assert(service.isForecastElsewhere());
    Test.assertEqual("previous location", service.getForecastNote());
    service.setPosition(47.3770, 8.5418); // Back within the same forecast area.
    Test.assert(!service.isForecastElsewhere());
    return true;
}

(:test)
function testEmptyModelValuesAreRejected(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    var data = {
        "daily" => {
            "time" => ["2026-11-16"],
            "temperature_2m_max" => [null],
            "temperature_2m_min" => [null],
            "precipitation_probability_max" => [null],
            "wind_speed_10m_max" => [null],
            "weather_code" => [null]
        }
    };
    Test.assert(service.isValidResponse(data));
    Test.assert(!service.hasForecastValues(data)); // Outside the MeteoSwiss area.
    Test.assertEqual("Phone not connected", service.errorMessage(-104));
    return true;
}

(:test)
function testPlaceNameFromSwisstopo(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    var data = {"results" => [{
        "layerBodId" => "ch.swisstopo-vd.ortschaftenverzeichnis_plz",
        "attributes" => {"plz" => 6900, "langtext" => "Lugano"}
    }]};
    Test.assertEqual("Lugano", service.placeFromResponse(data));
    Test.assert(service.placeFromResponse({"results" => []}) == null); // Outside Switzerland.

    service.weather = {"forecast" => [{"date" => "2030-01-01"}],
                       "latitude" => 46.0037, "longitude" => 8.9511, "place" => "Lugano"};
    service.latitude = 46.0037;
    service.longitude = 8.9511;
    Test.assertEqual("Lugano", service.getForecastNote());
    return true;
}

(:test)
function testCoordinateValidation(logger as Test.Logger) as Lang.Boolean {
    var service = new MeteoSwissService(null);
    Test.assert(service.isValidCoordinate(46.0037, 8.9511));
    Test.assert(!service.isValidCoordinate(0.0, 0.0));     // No fix yet.
    Test.assert(!service.isValidCoordinate(180.0, 180.0)); // Invalid placeholder.
    return true;
}
