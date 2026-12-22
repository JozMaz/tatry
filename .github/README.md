<p align="center">
  <img src="../web/public/taternik.png" width="96" alt="Taternik icon" />
</p>

<h1 align="center">Taternik</h1>

<p align="center">
  <b>An iOS map app for the High and Belianske Tatras, on both the Slovak and the Polish side.</b><br>
  🗺️ Every path and peak &nbsp;·&nbsp; 📓 Trip journal &nbsp;·&nbsp; ⛰️ Closures and safety
</p>

<p align="center">
  <a href="https://taternik.app"><img src="https://img.shields.io/badge/Website-taternik.app-2E7D5B" alt="taternik.app" /></a>
  <img src="https://img.shields.io/badge/Status-in_development-F2A93B" alt="In development" />
</p>

<p align="center">
  <img src="../web/public/skyline.png" width="620" alt="Tatras skyline" />
</p>

## ✨ What it does

- 🥾 **Every path and peak** that could be found, marked trails and unmarked ones too
- 🎨 **Official trail colours**, checked against the Slovak and Polish national parks
- 🚧 **Current closures**, winter closures, dog bans, chains and ladders
- 🏔️ **Detailed terrain** from LIDAR: shaded relief, contour lines and slope steepness
- 📈 **Elevation profiles** and climb for every section of a route
- 📓 **Journal** of the peaks, paths and trips you've done, backed up to your account
- 🌍 **Czech, Slovak and Polish**

## 🛠️ How it's built

| Part | Tech |
|---|---|
| 📱 iOS app · `ios` | Swift, SwiftUI, MapLibre |
| 🐍 Data pipeline · `data-pipeline` | Python: OpenStreetMap, LIDAR elevation, national park and government open data |
| ☁️ Backend · `backend` | Cloudflare Workers, D1, e-mails through Resend |
| 🌐 Website · `web` | Next.js, Tailwind CSS |

The pipeline merges more than ten open data sources, splits trails into sections between junctions and checks the result in a report. Section IDs survive data updates, so trips you've logged are remapped automatically.

## 👨‍💻 Development

Data sources, the pipeline and how to run each part are in the [developer README](../README.md) (in Czech).

## 📄 License

© 2026 Jozue Mazur. All rights reserved. The code is public to read, not licensed for reuse. Map and terrain data keep their own licences, listed in the developer README.

<p align="center"><sub>Designed and built by <a href="https://github.com/JozMaz">Jozue Mazur</a></sub></p>
