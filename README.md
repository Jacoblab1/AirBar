<p align="center">
  <img src="Docs/AirBar.png" width="108" height="108" alt="">
</p>
<h1 align="center">AirBar</h1>
<p align="center">AirBar shows your local Air Quality Index (AQI) in the macOS menu bar.</p>
<p align="center">
  <strong><a href="https://github.com/Jacoblab1/AirBar/releases/download/v1.5/AirBar-1.5-Apple-Silicon-UNNOTARIZED.dmg">Download AirBar 1.5 for Mac (.dmg)</a></strong>
  · <a href="https://github.com/Jacoblab1/AirBar/releases/tag/v1.5">Release notes and checksum</a>
</p>
<p align="center">Apple silicon (M1 or newer) · macOS 14 or later · 3.4 MB</p>

<p align="center">
  <a href="Docs/Almaty-Dropdown.png?raw=1"><img src="Docs/Almaty-Dropdown.png" width="29%" alt="AirBar dropdown in Almaty showing a neighborhood AQI estimate, a map preview and readings from three nearby sensors"></a>
  <a href="Docs/Almaty-Map.png?raw=1"><img src="Docs/Almaty-Map.png" width="66%" alt="Full map of Almaty with 117 stations in view and color-coded AQI readings across the city"></a>
</p>

Click the wind icon to see which pollutants were measured, where the reading came from and how old it is. Open the map to compare air quality across neighborhoods. AirBar checks for updates every five minutes by default.

## Install

1. [Download the DMG](https://github.com/Jacoblab1/AirBar/releases/download/v1.5/AirBar-1.5-Apple-Silicon-UNNOTARIZED.dmg) and open it.
2. Drag **AirBar** into **Applications**, then open it from there.
3. Allow location access or click the wind icon in the menu bar to choose a city.

Apple hasn’t notarized this build, so macOS may block it on first launch. [See Apple’s guidance](https://support.apple.com/en-us/102445).

## Where the data comes from

AirBar uses readings from [AirNow](https://www.airnow.gov/), [AirGradient](https://www.airgradient.com/air-quality-api/) and local monitoring networks. Each map marker shows the estimated AQI at one station.

When reliable local readings are unavailable, AirBar uses a regional estimate from the Copernicus Atmosphere Monitoring Service via [Open-Meteo](https://open-meteo.com/en/docs/air-quality-api). The **≈** symbol marks estimates.
