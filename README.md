<p align="center">
  <img src="Docs/AirBar.png" width="108" height="108" alt="">
</p>
<h1 align="center">AirBar</h1>
<p align="center">See your local air quality in the macOS menu bar and compare nearby stations on a map.</p>
<p align="center">
  <strong><a href="https://github.com/Jacoblab1/AirBar/releases/download/v1.5/AirBar-1.5-Apple-Silicon-UNNOTARIZED.dmg">Download AirBar 1.5 for Mac (.dmg)</a></strong>
  · <a href="https://github.com/Jacoblab1/AirBar/releases/tag/v1.5">Release notes and checksum</a>
</p>
<p align="center">Apple silicon (M1 or newer) · macOS 14 or later · 3.4 MB</p>

<p align="center">
  <a href="Docs/Almaty-Dropdown.png?raw=1"><img src="Docs/Almaty-Dropdown.png" width="29%" alt="AirBar dropdown in Almaty showing a neighborhood AQI estimate, a map preview and readings from three nearby sensors"></a>
  <a href="Docs/Almaty-Map.png?raw=1"><img src="Docs/Almaty-Map.png" width="66%" alt="Full map of Almaty with 117 stations in view and color-coded AQI readings across the city"></a>
</p>
<p align="center"><em>Almaty, Kazakhstan · Click either screenshot to view it at full size.</em></p>

## Install

This build is ad-hoc signed and **has not been notarized by Apple**. macOS may block it on first launch. Review [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445) or [build from source](#build-and-verify).

1. Open the DMG, drag **AirBar** into **Applications**, then eject the disk image.
2. Open **AirBar** from Applications. Look for the wind symbol in the menu bar.
3. Allow location access for automatic readings, or click the wind symbol and choose a city or coordinates.

## Read the menu bar

AirBar displays the US Air Quality Index (AQI). Click the wind symbol to see the source, observation time and pollutant details. A dash means no current reading. The ≈ symbol identifies estimates.

The gear opens location, refresh and optional launch-at-login settings. Choose 2, 5, 10 or 15 minutes. The app defaults to five minutes, checks again on wake and supports manual refresh with ⌘R while the panel is open. A check may return the same observation.

## Neighborhood map

The dropdown includes a clickable neighborhood preview under the AQI scale. The preview uses the menu bar location, even if you searched elsewhere in the full map. Automatic Mac location uses twice the zoom of a manually picked city. The preview covers roughly 16 km across in automatic mode and 32 km for a city. It samples individual stations at their actual locations and hides overlapping labels. Its blue dot marks the center. Map snapshots are held in memory, and the preview checks station data while the dropdown is open.

Click the preview to open the full map centered on that location. Click **Map** next to the settings gear to resume an already open map without losing your browsing position. The blue dot marks the starting location or a map search result. You can pan, zoom and search cities or coordinates independently of the menu bar. The crosshair recenters on your search, and the location arrow returns to the menu bar location. If no location is available, the map opens on Almaty.

Each numbered circle is a single station’s US particle AQI estimate using the higher subindex for PM₂.₅ and time-matched PM₁₀ where available. Click one for concentrations, source and age. Zoom in to reveal overlapping stations. The map uses public AirGradient stations, or Kyrgyzhydromet’s latest hourly readings around Bishkek. Individual sensors can be noisy. The menu bar uses the separate selection and corroboration rules below, so its reading may differ. Neither the regional model nor an area-wide AQI is plotted as a station.

While the window is open it follows the configured refresh interval. The map uses Apple Maps for the basemap and requests readings for the displayed region with bounds rounded outward to a coarse grid. Only a selected station’s metadata is requested for its attribution. Closing the map stops map refreshes.

## Reading selection

1. In supported US regions, AirBar looks for an [AirNow](https://docs.airnowapi.org/docs/ReportingAreaFactSheet.pdf) reporting-area center within 40 km. It takes the highest pollutant AQI for the newest eligible hour at the nearest center, ignoring forecasts and observations over two hours old. Reporting areas can cover multiple neighborhoods. AirNow observations are preliminary and usually hourly.
2. For North America without a nearby reporting area, the [AirNow hourly station file](https://s3-us-west-1.amazonaws.com/files.airnowtech.org/airnow/docs/HourlyAQObsFactSheet.pdf) provides the closest active station within 10 km. AirBar uses the highest published ozone, PM₂.₅, PM₁₀ or NO₂ AQI available there. The UTC file hour marks the start of the observation period. AirBar displays the end of that hour and rejects observations more than two hours old. The app uses US AQI even in Canada, where the local AQHI uses a different scale.
3. Near Bishkek, AirBar reads the [Kyrgyzhydromet public map](https://www.meteo.kg/ru/air-quality). These are indicative sensors. AirBar uses the latest synchronized batch of PM₂.₅ and PM₁₀ concentrations from up to five nearest sites within 10 km, with at least three corroborating sites. It calculates each site's [EPA particle NowCast](https://document.airnow.gov/technical-assistance-document-for-the-reporting-of-daily-air-quailty.pdf) from up to 12 hours of history with at least two of the latest three hours. If fewer than three stations have enough history, it labels a single-hour estimate. It takes the median of corroborating concentrations and the higher available US particle subindex. Neither gas concentrations nor the Kyrgyz national index enter this estimate.
4. For other locations or missing local feeds, [AirGradient Map](https://www.airgradient.com/air-quality-api/) supplies outdoor PM₂.₅ and matching PM₁₀ measurements within 10 km. A reference station up to two hours old takes priority. Otherwise AirBar compares up to five distinct sites at least 50 m apart with readings from the past 30 minutes. A lone community reading cannot set the AQI. These short-term particle estimates exclude gases. Hover over a station for details and available license information.
5. When local data is missing or uncorroborated, the [CAMS ENSEMBLE and Open-Meteo](https://open-meteo.com/en/docs/air-quality-api) US AQI estimate provides regional context. The app rejects model timestamps over 90 minutes old. A model timestamp identifies the modeled hour, not when the model last ran.

For particle estimates, AirBar uses [EPA breakpoints](https://aqs.epa.gov/aqsweb/documents/codetables/aqi_breakpoints.html) and screens readings separately for each pollutant. The consistency check is a heuristic. A majority must fall within 50% of the median or 5 µg/m³, whichever is larger. Each accepted reading must also have a peer within 75% of the lower reading or 5 µg/m³. It can miss a highly localized event. A high reading that is corroborated stays high.

A failed refresh keeps a still-current reading with a warning. Expired numbers disappear from the menu bar. These readings are for personal information. Check local authorities for air quality alerts.

## Location and privacy

Automatic mode uses macOS Location Services and Apple reverse geocoding. The Mac periodically requests a new fix and also checks on wake and manual refresh. AirNow and Bishkek map data are matched on the Mac. The Bishkek service receives station IDs for hourly history. AirGradient receives a bounding box around a center rounded to 0.1 degree. Open-Meteo receives a similarly rounded point for fallback or the city query for manual search. Station IDs are used to fetch attribution. Automatic coordinates stay in memory. A manually selected city or coordinate pair is saved locally until you choose automatic mode again.

## Build and verify

With Xcode 26 or newer, run `./build.sh`. This runs offline tests and produces a locally ad-hoc signed `build/AirBar.app` for the build Mac’s architecture. Run `.build/check --live` to check Bishkek, Ottawa, Almaty, Sacramento, the model fallback and city search using public test coordinates. No API keys or third-party packages are required. Keep the app in Applications if you enable launch at login. Rebuilding an ad-hoc signed app can trigger a new permission request.

AirBar uses public data services for personal use. If you plan to redistribute it, check the providers’ terms, licenses and attribution requirements.

## DMG preview

After building the app, run `./package.sh preview` on macOS. The script installs dmgbuild in a project-local Python environment on first use. It packages a copy of the tested app with the drag-to-Applications layout, mounts the result read-only, and checks the app signature, contents, and shortcut. The `UNNOTARIZED.dmg` in `build/` is for local testing. Downloaded copies can trigger macOS security warnings. Preview mode uses an ad-hoc signature and makes no Apple submission.
