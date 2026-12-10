# Development

These instructions are for building and testing the Connect IQ app from source. The [README](README.md) covers use and installation on the watch.

## Prerequisites

- Install the [Garmin Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) and the device bundle labelled **fēnix 8 47mm / 51mm / tactix 8 47mm / 51mm / quatix 8 47mm / 51mm**. The project uses the shared `fenix847mm` target.
- Keep a Garmin developer signing key outside this repository. Set `DEVELOPER_KEY` to the absolute path of its `.der` file. Do not publish either the `.der` or `.pem` private key. Keep the same key for updates to an installed app.
- Set `CONNECT_IQ_SDK_HOME` to your installed SDK directory. Install `jq` to run the response contract check.

To make a new signing key if you do not already have one:

```bash
mkdir -p "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8"
chmod 700 "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8"
openssl genrsa -out "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8/developer_key.pem" 4096
openssl pkcs8 -topk8 -inform PEM -outform DER \
  -in "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8/developer_key.pem" \
  -out "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8/developer_key.der" -nocrypt
chmod 600 "$HOME/.config/garmin-connectiq/meteo-swiss-quatix8"/developer_key.*
```

## Build

From the project directory:

```bash
export CONNECT_IQ_SDK_HOME="/path/to/connectiq-sdk"
export DEVELOPER_KEY="$HOME/.config/garmin-connectiq/meteo-swiss-quatix8/developer_key.der"
./build.sh
./build-device.sh
```

The simulator build is `bin/MeteoSwissWeather.prg`. The signed release build for direct watch installation is `bin/MeteoSwissWeather-device.prg`. Build outputs stay out of Git.

## Simulator

```bash
open "$CONNECT_IQ_SDK_HOME/bin/ConnectIQ.app"
"$CONNECT_IQ_SDK_HOME/bin/monkeydo" bin/MeteoSwissWeather.prg fenix847mm
```

Set a simulated location (**Settings → Set Position**) and allow Communications and Positioning. The app's GPS request only gets an answer while **Simulation → Activity Data** is playing (press the play button); otherwise it waits 60 seconds and then uses the last known position. `./simulator-check.sh` builds the app and tests, runs the tests, and launches the app, logging to `bin/simulator-check.log`. To preview the glance, turn on **Settings → Glance Launch Mode** in the simulator before loading the app.

## Tests

Check the bundled response fixture:

```bash
bash tests/check-contract.sh
```

Run the Monkey C tests in the simulator:

```bash
"$CONNECT_IQ_SDK_HOME/bin/monkeyc" -f monkey.jungle -d fenix847mm \
  -o bin/MeteoSwissWeather-test.prg -y "$DEVELOPER_KEY" -t
"$CONNECT_IQ_SDK_HOME/bin/monkeydo" bin/MeteoSwissWeather-test.prg fenix847mm -t
```

To check a current Open-Meteo response, fetch the same fields used by the app and pass the saved JSON to `tests/check-contract.sh`.

## Project notes

- `source/MeteoSwissService.mc` handles location, forecast requests, and response mapping. `source/MeteoSwissCache.mc` stores daily and hourly forecasts separately. The views render the watch app, hourly detail, and glance.
- The app requests Open-Meteo's `meteoswiss_icon_seamless` model: ICON-CH1 (1 km) for the first 33 hours, then ICON-CH2 (2 km) to 120 hours. Outside the model's Alpine domain the values come back empty, and the app reports "Outside MeteoSwiss area". After each new forecast position, the app asks geo.admin.ch's `identify` service (layer `ch.swisstopo-vd.ortschaftenverzeichnis_plz`, attribute `langtext`) for the town name; a refresh within about 1 km reuses the saved name. MeteoSwiss's bulk forecast files are too large for a direct watch request. A future MeteoSwiss point-query API will need its own response mapping and careful checks of units, time periods, and symbol codes.
- Text uses Inter (SIL Open Font License 1.1, `licenses/Inter-OFL.txt`) as bitmap fonts in `resources/fonts`. To change a size or add characters, edit `tools/make-fonts.py` and run `python3 tools/make-fonts.py /path/to/Inter/otf/folder` (needs Pillow). `resources/icons-large` holds 64 px copies of the weather symbols for the main page, rendered from the SVGs in `resources/icons`.
- The weather symbols in `resources/icons` are original. MeteoSwiss's own graphics are not included.
- Keep the forecast attribution in public descriptions: **MeteoSwiss ICON-CH1 and ICON-CH2 via Open-Meteo**. Review the providers' terms before distributing the app, particularly if the app becomes commercial or attracts many users.

## Publish on GitHub

This project already has a local Git commit. The `.gitignore` excludes signing keys, build outputs, and local files. Check the tracked files before publishing:

```bash
git status --short
git ls-files
```

Create an **empty** repository on GitHub, without adding another README, license, or `.gitignore`. Then connect and push this project, replacing `YOUR_USERNAME` with your GitHub username:

```bash
git remote add origin "https://github.com/YOUR_USERNAME/garmin-swiss-weather.git"
git push -u origin main
```

Do not upload the whole local folder through a file browser: it may include ignored local files such as `bin/`.
