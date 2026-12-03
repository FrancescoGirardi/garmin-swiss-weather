using Toybox.Application;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.Position;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.Timer;

class MeteoSwissService {
    // Provider-specific values stay together. A different data source would
    // also need response mapping below and weather-code mapping in Conditions.
    const API_URL = "https://api.open-meteo.com/v1/forecast";
    const API_DAILY_FIELDS = "temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max,weather_code";
    const API_CURRENT_FIELDS = "temperature_2m";
    const API_HOURLY_FIELDS = "temperature_2m,precipitation_probability,wind_speed_10m,weather_code";
    // Seamless uses the 1 km ICON-CH1 for its first 33 hours, then the 2 km
    // ICON-CH2 out to 120 hours, which covers three full daily forecasts.
    const API_MODEL = "meteoswiss_icon_seamless";
    const FORECAST_DAYS = 3;

    const REFRESH_INTERVAL_SECONDS = 1800;   // 30 minutes
    const LOCATION_FRESH_SECONDS = 900;      // re-check a fix older than 15 minutes
    const MANUAL_LOCATION_SECONDS = 120;     // manual refresh reuses only a very recent fix
    const RETRY_INTERVAL_SECONDS = 300;       // 5 minutes after a failed attempt
    const LOCATION_RETRY_SECONDS = 600;      // 10 minutes after failed GPS, with a saved location
    const LOCATION_TIMEOUT_MS = 60000;       // a cold fix can take well over 25 seconds
    const LOCATION_CHANGE_DEGREES = 0.05;    // approximately 5 km in Switzerland
    const PLACE_REUSE_DEGREES = 0.01;        // keep a town name within about 1 km
    // swisstopo's official index of localities turns a position into a town.
    const PLACE_URL = "https://api3.geo.admin.ch/rest/services/ech/MapServer/identify";
    const PLACE_LAYER = "all:ch.swisstopo-vd.ortschaftenverzeichnis_plz";
    const PLACE_MAX_LENGTH = 22;
    const REFRESH_NONE = 0;
    const REFRESH_WEATHER = 1;
    const REFRESH_LOCATION = 2;

    var changed;
    var weather;
    var hourlyDays;
    var latitude;
    var longitude;
    var lastFetch;
    var lastLocationFix;
    var lastLocationAttempt;
    var lastRequestAttempt;
    var requestLatitude;
    var requestLongitude;
    var locationTimer;
    // True when the forecast on screen is for a different place than the
    // latest position.
    var locationChanged = false;
    var forceFetch = false;
    var lastRequestFailed = false;
    var lastError = null;
    var usingCache = false;
    var cacheLoaded = false;
    var requestInFlight = false;
    var placeInFlight = false;
    var placeLatitude;
    var placeLongitude;
    var locationInFlight = false;
    var status = "Starting…";

    function initialize(changedCallback) {
        changed = changedCallback;
    }

    function start() {
        // Reopening the main view must not overwrite a location or request
        // that changed while its hourly detail page was visible.
        if (!cacheLoaded) {
            loadCache();
            cacheLoaded = true;
        }
        useRecentDeviceLocation();
        announceChange();

        checkForRefresh();
        // A forecast cached without a town name gets one now, unless a new
        // forecast is already on its way (its response looks the name up).
        if (!requestInFlight && !locationInFlight) { fetchPlaceName(); }
    }

    // Run at most one GPS check or forecast request; each callback calls this
    // again, so a location check is followed by the forecast it unlocks.
    function checkForRefresh() {
        var action = refreshAction();
        if (action == REFRESH_WEATHER) {
            fetchWeather();
        } else if (action == REFRESH_LOCATION) {
            acquireLocation();
        } else if (weather != null && !usingCache && !requestInFlight && !locationInFlight) {
            status = "Updated " + ageLabel(lastFetch) + " ago";
            announceChange();
        }
    }

    // Keep this decision separate from the radio calls so the priority is
    // testable without starting GPS or a network request in the simulator.
    // GPS comes first so the forecast is for where the watch is now. After a
    // failed fix, the retry throttle lets the saved coordinate be used.
    function refreshAction() {
        if (requestInFlight || locationInFlight) { return REFRESH_NONE; }
        var locationRetry = hasSavedLocation() ? LOCATION_RETRY_SECONDS : RETRY_INTERVAL_SECONDS;
        if (shouldAcquireLocation() &&
            (lastLocationAttempt == null || now() - lastLocationAttempt >= locationRetry)) {
            return REFRESH_LOCATION;
        }
        if (hasSavedLocation() && shouldFetch() && canRequestNow()) {
            return REFRESH_WEATHER;
        }
        return REFRESH_NONE;
    }

    // Wait before retrying only after a failed request. A manual refresh, or
    // a move noticed after a successful request, can fetch straight away.
    function canRequestNow() {
        if (forceFetch || lastRequestAttempt == null) { return true; }
        if (!lastRequestFailed && locationChanged) { return true; }
        return now() - lastRequestAttempt >= RETRY_INTERVAL_SECONDS;
    }

    // A manual refresh always fetches. It checks the position first unless
    // the watch fixed it moments ago; a failed fix falls back to the saved spot.
    function manualRefresh() {
        if (requestInFlight || locationInFlight) { return; }
        forceFetch = true;
        useRecentDeviceLocation();
        if (lastLocationFix == null || now() - lastLocationFix >= MANUAL_LOCATION_SECONDS) {
            acquireLocation();
        } else {
            fetchWeather();
        }
    }

    function stop() {
        cancelLocationAttempt();
    }

    function hasSavedLocation() {
        return latitude != null && longitude != null;
    }

    // Garmin may already have a recent position from another activity. Read
    // it without starting a new GPS acquisition, and reject old fixes.
    function useRecentDeviceLocation() {
        try {
            var info = Position.getInfo();
            if (info == null || info.position == null || info.when == null ||
                info.accuracy < Position.QUALITY_LAST_KNOWN) { return; }
            var fixTime = info.when.value();
            if (fixTime > now() + 300 || now() - fixTime > LOCATION_FRESH_SECONDS) { return; }
            if (lastLocationFix != null && fixTime <= lastLocationFix) { return; }
            var degrees = info.position.toDegrees();
            lastLocationFix = fixTime;
            setPosition(degrees[0], degrees[1]);
            if (weather != null) { saveCache(); }
        } catch (ex) {
            // Position.getInfo may be unavailable before the first watch fix.
        }
    }

    // Record a new position. The old forecast stays visible until its
    // replacement succeeds; locationChanged marks it as being for elsewhere.
    function setPosition(newLatitude, newLongitude) {
        var moved = isFar(latitude, longitude, newLatitude, newLongitude);
        latitude = newLatitude;
        longitude = newLongitude;
        if (weather != null && weather.hasKey("latitude")) {
            locationChanged = isFar(latitude, longitude, weather["latitude"], weather["longitude"]);
        } else if (moved) {
            // A forecast cached by an older build does not record its place.
            locationChanged = true;
        }
    }

    function isFar(lat1, lon1, lat2, lon2) {
        if (lat1 == null || lon1 == null || lat2 == null || lon2 == null) { return true; }
        return abs(lat1 - lat2) > LOCATION_CHANGE_DEGREES ||
               abs(lon1 - lon2) > LOCATION_CHANGE_DEGREES;
    }

    function cancelLocationAttempt() {
        if (locationTimer != null) {
            locationTimer.stop();
            locationTimer = null;
        }
        if (locationInFlight) {
            locationInFlight = false;
            try {
                Position.enableLocationEvents(Position.LOCATION_DISABLE, null);
            } catch (ex) {
                // The view is closing or the positioning subsystem is unavailable.
            }
        }
    }

    function onLocationTimeout() as Void {
        cancelLocationAttempt();
        onLocationFailed();
    }

    // GPS gave no usable fix. Use the saved position or, on first use, the
    // watch's last known position of any age, before giving up.
    function onLocationFailed() {
        if (hasSavedLocation() || useLastKnownLocation()) {
            checkForRefresh();
        } else {
            status = "GPS location unavailable";
            announceChange();
        }
    }

    function useLastKnownLocation() {
        try {
            var info = Position.getInfo();
            if (info == null || info.position == null ||
                info.accuracy < Position.QUALITY_LAST_KNOWN) { return false; }
            var degrees = info.position.toDegrees();
            if (!isValidCoordinate(degrees[0], degrees[1])) { return false; }
            // An old fix is shown as "location Xh old" on the main screen.
            if (info.when != null && info.when.value() <= now() + 300) {
                lastLocationFix = info.when.value();
            }
            setPosition(degrees[0], degrees[1]);
            return true;
        } catch (ex) {
            return false;
        }
    }

    // Rejects the placeholder a watch (or simulator) reports before any fix.
    function isValidCoordinate(lat, lon) {
        if (lat == null || lon == null || abs(lat) > 90 || abs(lon) > 180) { return false; }
        return abs(lat) > 0.0001 || abs(lon) > 0.0001;
    }

    function isRefreshing() {
        // The location check now runs before each forecast update, so show it.
        return requestInFlight || locationInFlight;
    }

    function getWeather() {
        return weather;
    }

    function getHourlyForDay(index) {
        if (hourlyDays == null || index < 0 || index >= hourlyDays.size()) {
            return null;
        }
        return hourlyDays[index];
    }

    // A user may open a day immediately after upgrading from a daily-only
    // build. Fetch its missing detail using the saved position. A running GPS
    // check or request will bring the detail anyway, so leave it alone.
    function ensureHourlyForDay(index) {
        var rows = getHourlyForDay(index);
        if (rows != null && rows.size() > 0) { return; }
        if (requestInFlight || locationInFlight) { return; }
        if (lastRequestAttempt != null &&
            now() - lastRequestAttempt < RETRY_INTERVAL_SECONDS) { return; }
        if (hasSavedLocation()) {
            fetchWeather();
        } else {
            checkForRefresh();
        }
    }

    function getStatus() {
        return status;
    }

    function getLastFetch() {
        return lastFetch;
    }

    function isUsingCachedData() {
        return usingCache;
    }

    function isForecastElsewhere() {
        return weather != null && locationChanged;
    }

    // A short note for the freshness line: where the forecast is for, or why
    // it may not match the watch's current position.
    function getForecastNote() {
        if (weather == null) { return null; }
        if (locationChanged) { return "previous location"; }
        if (usingCache && lastError != null) { return lastError; }
        if (lastLocationFix != null && lastLocationAttempt != null &&
            lastLocationAttempt > lastLocationFix &&
            now() - lastLocationFix >= LOCATION_FRESH_SECONDS) {
            return "location " + shortAge(lastLocationFix) + " old";
        }
        var place = weather.hasKey("place") ? weather["place"] : null;
        if (place != null && place.length() > 0) { return place; }
        return coordinateLabel(); // Until the town is known, or outside Switzerland.
    }

    function coordinateLabel() {
        var lat = weather.hasKey("latitude") ? weather["latitude"] : latitude;
        var lon = weather.hasKey("longitude") ? weather["longitude"] : longitude;
        if (lat == null || lon == null) { return null; }
        var text = abs(lat).format("%.2f") + (lat < 0 ? "S " : "N ") +
                   abs(lon).format("%.2f") + (lon < 0 ? "W" : "E");
        var elevation = weather.hasKey("elevation") ? weather["elevation"] : null;
        if (elevation != null) { text += " " + elevation.format("%.0f") + " m"; }
        return text;
    }

    function shortAge(timestamp) {
        var age = now() - timestamp;
        if (age < 0) { age = 0; }
        if (age >= 86400) { return (age / 86400).format("%.0f") + "d"; }
        if (age >= 3600) { return (age / 3600).format("%.0f") + "h"; }
        return (age / 60).format("%.0f") + "m";
    }

    function loadCache() {
        var cache = new MeteoSwissCache().read();
        if (cache == null) { return; }
        weather = cache["weather"];
        latitude = cache["latitude"];
        longitude = cache["longitude"];
        lastFetch = cache["lastFetch"];
        lastLocationFix = cache["lastLocationFix"];
        lastLocationAttempt = cache.hasKey("lastLocationAttempt") ? cache["lastLocationAttempt"] : null;
        hourlyDays = new MeteoSwissCache().readHourly(lastFetch);
        // The cache keeps the latest position, which may differ from the
        // forecast's own position if the last update failed after a move.
        locationChanged = weather != null && weather.hasKey("latitude") &&
                          isFar(latitude, longitude, weather["latitude"], weather["longitude"]);
    }

    function saveCache() {
        new MeteoSwissCache().write(weather, latitude, longitude, lastFetch,
                                    lastLocationFix, lastLocationAttempt);
    }

    function shouldAcquireLocation() {
        return !hasSavedLocation() || lastLocationFix == null ||
               now() - lastLocationFix >= LOCATION_FRESH_SECONDS;
    }

    function shouldFetch() {
        return forceFetch || locationChanged || weather == null || lastFetch == null ||
               !hasWeatherCodes() ||
               !weather.hasKey("hourlyAvailable") ||
               !isForecastForToday() ||
               now() - lastFetch >= REFRESH_INTERVAL_SECONDS;
    }

    function hasWeatherCodes() {
        return weather != null && weather["forecast"] != null &&
               weather["forecast"].size() > 0 &&
               weather["forecast"][0].hasKey("weatherCode");
    }

    function isForecastForToday() {
        if (weather == null || weather["forecast"] == null ||
            weather["forecast"].size() == 0) {
            return false;
        }
        var today = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var key = today.year.format("%04d") + "-" +
                  today.month.format("%02d") + "-" + today.day.format("%02d");
        return weather["forecast"][0]["date"].equals(key);
    }

    function acquireLocation() {
        if (locationInFlight) { return; }
        locationInFlight = true;
        lastLocationAttempt = now();
        if (weather != null) { saveCache(); }
        status = "Getting GPS location…";
        announceChange();
        try {
            locationTimer = new Timer.Timer();
            locationTimer.start(method(:onLocationTimeout), LOCATION_TIMEOUT_MS, false);
            Position.enableLocationEvents(Position.LOCATION_ONE_SHOT, method(:onPosition));
        } catch (ex) {
            cancelLocationAttempt();
            onLocationFailed();
        }
    }

    function onPosition(info as Position.Info) as Void {
        if (!locationInFlight) { return; } // A timed-out fix arrived too late.
        cancelLocationAttempt();
        if (info == null || info.position == null || info.accuracy < Position.QUALITY_POOR) {
            onLocationFailed();
            return;
        }
        var degrees = info.position.toDegrees();
        if (!isValidCoordinate(degrees[0], degrees[1])) {
            onLocationFailed();
            return;
        }
        // A one-shot request answers with a new fix, so it is current.
        lastLocationFix = now();
        setPosition(degrees[0], degrees[1]);
        if (weather != null) { saveCache(); }
        if (locationChanged) {
            fetchWeather();
        } else {
            checkForRefresh();
        }
    }

    function fetchWeather() {
        if (requestInFlight || latitude == null || longitude == null) {
            return;
        }
        requestInFlight = true;
        forceFetch = false;
        lastRequestAttempt = now();
        // Remember where this forecast is for; the watch may move meanwhile.
        requestLatitude = latitude;
        requestLongitude = longitude;
        status = "Updating forecast…";
        announceChange();

        var parameters = {
            // Three decimals (about 100 m) is finer than the 1-2 km model
            // grid, so the forecast is the same while less is shared.
            "latitude" => requestLatitude.format("%.3f"),
            "longitude" => requestLongitude.format("%.3f"),
            "daily" => API_DAILY_FIELDS,
            "current" => API_CURRENT_FIELDS,
            "hourly" => API_HOURLY_FIELDS,
            "forecast_days" => FORECAST_DAYS.toString(),
            "timezone" => "auto",
            "models" => API_MODEL
        };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        };
        Communications.makeWebRequest(API_URL, parameters, options, method(:onResponse));
    }

    function onResponse(responseCode as Lang.Number, data as Communications.ContentType?) as Void {
        requestInFlight = false;
        var nextWeather = null;
        var nextHourly = null;
        var failure = null;
        if (responseCode == 200) {
            try {
                var json = data as Lang.Dictionary;
                if (json == null || !isValidResponse(json)) {
                    failure = "Unexpected forecast data";
                } else if (!hasForecastValues(json)) {
                    // The model returns empty values outside its Alpine domain.
                    failure = "Outside MeteoSwiss area";
                } else {
                    nextWeather = compactResponse(json);
                    // Hourly fields are optional; never discard valid daily
                    // data because the detailed feed changed its shape.
                    try {
                        nextHourly = compactHourly(json, nextWeather["forecast"]);
                    } catch (ex) {
                        nextHourly = null;
                    }
                }
            } catch (ex) {
                nextWeather = null;
                failure = "Unexpected forecast data";
            }
        } else {
            failure = errorMessage(responseCode);
        }
        if (nextWeather == null) {
            lastRequestFailed = true;
            lastError = failure;
            usingCache = weather != null;
            status = failure;
            announceChange();
            checkForRefresh();
            return;
        }

        nextWeather["latitude"] = requestLatitude;
        nextWeather["longitude"] = requestLongitude;
        // Refreshing in the same spot keeps its town without another lookup.
        if (weather != null && weather.hasKey("place") && weather.hasKey("latitude") &&
            abs(requestLatitude - weather["latitude"]) <= PLACE_REUSE_DEGREES &&
            abs(requestLongitude - weather["longitude"]) <= PLACE_REUSE_DEGREES) {
            nextWeather["place"] = weather["place"];
        }
        weather = nextWeather;
        hourlyDays = nextHourly;
        lastFetch = now();
        lastRequestFailed = false;
        lastError = null;
        usingCache = false;
        // The watch may have moved while this request was running.
        locationChanged = isFar(latitude, longitude, requestLatitude, requestLongitude);
        weather["hourlyAvailable"] = new MeteoSwissCache().writeHourly(hourlyDays, lastFetch);
        status = "Updated now";
        saveCache();
        announceChange();
        checkForRefresh();
        if (!requestInFlight) { fetchPlaceName(); }
    }

    // Look up the town for the forecast's position. This is optional: until
    // it succeeds, and outside Switzerland, the coordinates are shown.
    function fetchPlaceName() {
        if (placeInFlight || weather == null || weather.hasKey("place") ||
            !weather.hasKey("latitude") || weather["latitude"] == null ||
            weather["longitude"] == null) {
            return;
        }
        placeInFlight = true;
        placeLatitude = weather["latitude"];
        placeLongitude = weather["longitude"];
        var parameters = {
            // x,y order: longitude first. About 100 m, as for the forecast.
            "geometry" => weather["longitude"].format("%.3f") + "," +
                          weather["latitude"].format("%.3f"),
            "geometryType" => "esriGeometryPoint",
            "layers" => PLACE_LAYER,
            "tolerance" => "0",
            "sr" => "4326",
            "returnGeometry" => "false"
        };
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        };
        Communications.makeWebRequest(PLACE_URL, parameters, options, method(:onPlace));
    }

    function onPlace(responseCode as Lang.Number, data as Communications.ContentType?) as Void {
        placeInFlight = false;
        // On a network failure, leave the name unset so a later forecast
        // tries again. A successful empty answer means outside Switzerland.
        if (responseCode != 200 || weather == null || weather.hasKey("place")) { return; }
        // Discard a name for a position the forecast has since moved away from.
        if (!weather.hasKey("latitude") || weather["latitude"] == null ||
            abs(weather["latitude"] - placeLatitude) > PLACE_REUSE_DEGREES ||
            abs(weather["longitude"] - placeLongitude) > PLACE_REUSE_DEGREES) {
            fetchPlaceName();
            return;
        }
        var place = null;
        try {
            place = placeFromResponse(data);
        } catch (ex) {
            place = null;
        }
        weather["place"] = place == null ? "" : place;
        saveCache();
        announceChange();
        // The forecast may have moved on while this lookup ran.
        fetchPlaceName();
    }

    function placeFromResponse(data) {
        if (!(data instanceof Lang.Dictionary) || !data.hasKey("results")) { return null; }
        var results = data["results"];
        if (!(results instanceof Lang.Array) || results.size() == 0) { return null; }
        var first = results[0];
        if (!(first instanceof Lang.Dictionary) || !first.hasKey("attributes")) { return null; }
        var attributes = first["attributes"];
        if (!(attributes instanceof Lang.Dictionary) || !attributes.hasKey("langtext")) { return null; }
        var name = attributes["langtext"];
        if (!(name instanceof Lang.String) || name.length() == 0) { return null; }
        if (name.length() > PLACE_MAX_LENGTH) {
            name = name.substring(0, PLACE_MAX_LENGTH - 1) + "…";
        }
        return name;
    }

    function isValidResponse(data as Lang.Dictionary) as Lang.Boolean {
        if (!data.hasKey("daily") || data["daily"] == null) {
            return false;
        }
        var daily = data["daily"] as Lang.Dictionary;
        var valid = daily != null && daily.hasKey("time") &&
               daily.hasKey("temperature_2m_max") && daily.hasKey("temperature_2m_min") &&
               daily.hasKey("precipitation_probability_max") && daily.hasKey("wind_speed_10m_max") &&
               daily.hasKey("weather_code") &&
               daily["time"] != null && daily["temperature_2m_max"] != null &&
               daily["temperature_2m_min"] != null && daily["precipitation_probability_max"] != null &&
               daily["wind_speed_10m_max"] != null && daily["weather_code"] != null &&
               daily["time"].size() > 0 &&
               daily["time"].size() == daily["temperature_2m_max"].size() &&
               daily["time"].size() == daily["temperature_2m_min"].size() &&
               daily["time"].size() == daily["precipitation_probability_max"].size() &&
               daily["time"].size() == daily["wind_speed_10m_max"].size() &&
               daily["time"].size() == daily["weather_code"].size();
        if (!valid) { return false; }
        var count = daily["time"].size();
        if (count > FORECAST_DAYS) { count = FORECAST_DAYS; }
        for (var i = 0; i < count; i += 1) {
            var date = daily["time"][i];
            if (!(date instanceof Lang.String) || date.length() < 10 ||
                !date.substring(4, 5).equals("-") || !date.substring(7, 8).equals("-")) {
                return false;
            }
        }
        return true;
    }

    // Today's high and low must be real numbers, or there is nothing to show.
    function hasForecastValues(data as Lang.Dictionary) as Lang.Boolean {
        var daily = data["daily"] as Lang.Dictionary;
        return numericOrNull(daily["temperature_2m_max"][0]) != null &&
               numericOrNull(daily["temperature_2m_min"][0]) != null;
    }

    // Connect IQ reports phone and transport failures as negative codes.
    function errorMessage(code) {
        if (code == -104) { return "Phone not connected"; }    // BLE_CONNECTION_UNAVAILABLE
        if (code == -2 || code == -3 || code == -300) {         // BLE host/server, network timeouts
            return "Connection timed out";
        }
        if (code == 429) { return "Weather service busy"; }
        if (code >= 500) { return "Weather service unavailable"; }
        return "Forecast unavailable (" + code + ")";
    }

    function compactResponse(data as Lang.Dictionary) as Lang.Dictionary {
        var daily = data["daily"] as Lang.Dictionary;
        // Current conditions are model values. Keep them optional so a daily
        // forecast remains usable if the provider omits this field.
        var currentTemp = null;
        if (data.hasKey("current")) {
            var current = data["current"] as Lang.Dictionary;
            if (current != null && current.hasKey("temperature_2m")) {
                var value = current["temperature_2m"];
                if (value instanceof Lang.Number || value instanceof Lang.Float ||
                    value instanceof Lang.Double) {
                    currentTemp = value;
                }
            }
        }
        var forecast = [];
        var count = daily["time"].size();
        if (count > FORECAST_DAYS) {
            count = FORECAST_DAYS;
        }
        for (var i = 0; i < count; i += 1) {
            forecast.add({
                // The date is local to the forecast position because timezone=auto.
                "date" => daily["time"][i],
                "highTemp" => numericOrNull(daily["temperature_2m_max"][i]),
                "lowTemp" => numericOrNull(daily["temperature_2m_min"][i]),
                "precipProbability" => numericOrNull(daily["precipitation_probability_max"][i]),
                "windSpeed" => numericOrNull(daily["wind_speed_10m_max"][i]),
                "weatherCode" => numericOrNull(daily["weather_code"][i])
            });
        }
        // Open-Meteo reports the terrain height it used for this point.
        var elevation = data.hasKey("elevation") ? numericOrNull(data["elevation"]) : null;
        return { "forecast" => forecast, "currentTemp" => currentTemp, "elevation" => elevation };
    }

    // Each day contains compact [hour, °C, rain %, wind km/h, WMO code]
    // records. We retain the actual hourly cadence; sparse upstream data can
    // still be shown without inventing intermediate forecasts.
    function compactHourly(data, forecast) {
        if (!data.hasKey("hourly") || data["hourly"] == null) { return null; }
        var hourly = data["hourly"] as Lang.Dictionary;
        if (hourly == null || !hourly.hasKey("time") ||
            !hourly.hasKey("temperature_2m") ||
            !hourly.hasKey("precipitation_probability") ||
            !hourly.hasKey("wind_speed_10m") || !hourly.hasKey("weather_code")) {
            return null;
        }
        var times = hourly["time"];
        var temps = hourly["temperature_2m"];
        var rains = hourly["precipitation_probability"];
        var winds = hourly["wind_speed_10m"];
        var codes = hourly["weather_code"];
        if (times == null || temps == null || rains == null || winds == null || codes == null ||
            times.size() == 0 || times.size() > 96 ||
            times.size() != temps.size() || times.size() != rains.size() ||
            times.size() != winds.size() || times.size() != codes.size()) {
            return null;
        }

        var days = [];
        for (var day = 0; day < forecast.size(); day += 1) { days.add([]); }
        var found = false;
        for (var i = 0; i < times.size(); i += 1) {
            var stamp = times[i];
            if (!(stamp instanceof Lang.String) || stamp.length() < 16 ||
                !stamp.substring(10, 11).equals("T") || !stamp.substring(13, 16).equals(":00")) {
                continue;
            }
            var hour = stamp.substring(11, 13).toNumber();
            if (hour < 0 || hour > 23) { continue; }
            for (var j = 0; j < forecast.size(); j += 1) {
                if (stamp.substring(0, 10).equals(forecast[j]["date"])) {
                    days[j].add([
                        hour, numericOrNull(temps[i]), numericOrNull(rains[i]),
                        numericOrNull(winds[i]), numericOrNull(codes[i])
                    ]);
                    found = true;
                    break;
                }
            }
        }
        return found ? days : null;
    }

    function numericOrNull(value) {
        if (value instanceof Lang.Number || value instanceof Lang.Float ||
            value instanceof Lang.Double) {
            return value;
        }
        return null;
    }

    function ageLabel(timestamp) {
        if (timestamp == null) {
            return "unknown";
        }
        var minutes = (now() - timestamp) / 60;
        if (minutes < 1) {
            return "now";
        }
        return minutes.format("%.0f") + " min";
    }

    function now() {
        return Time.now().value();
    }

    function abs(value) {
        if (value < 0) {
            return -value;
        }
        return value;
    }

    function announceChange() {
        if (changed != null) {
            changed.invoke();
        }
    }
}
