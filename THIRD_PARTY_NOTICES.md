# Third-party data and services

OmaEarth's code is MIT (see `LICENSE`). The data below is **not** covered by
that license.

## Bundled in `data/` (baked offline)

| Data | Source | License / terms |
|---|---|---|
| Land, lakes, borders, states, rivers, regions, marine areas, minor islands, reefs, urban areas, time zones, airports, ports | [Natural Earth](https://www.naturalearthdata.com/) 10m | Public domain |
| Cities (`places.json`) | [GeoNames](https://www.geonames.org/) `cities1000`, `countryInfo`, `admin1CodesASCII` | CC BY 4.0, attribution required: "GeoNames, https://www.geonames.org, CC BY 4.0" |
| Relief / bathymetry rasters (`terrain.png`, `vector.png`, `ident.png`) | NASA Earth Observatory rendering of GEBCO_08 | NASA imagery is public domain; GEBCO asks for attribution: "Imagery reproduced from the GEBCO_08 Grid, version 20081212, http://www.gebco.net" |
| Tectonic plate boundaries (`overlays.json`) | PB2002, Bird (2003) | CC BY, cite: Bird, P. (2003), *An updated digital model of plate boundaries*, Geochem. Geophys. Geosyst., 4(3), 1027 |
| Submarine cables (`overlays.json`) | © TeleGeography, [submarinecablemap.com](https://www.submarinecablemap.com/) | **CC BY-NC-SA 3.0 (non-commercial, share-alike).** Attribution required. This bundled layer is not covered by the MIT license on the code. |
| Cloud deck (R channel of `clouds.png`) | 8K Earth clouds texture used in the author's SingularityCity project | Confirmed by the author as free to use for any purpose |

## Fetched on demand (never bundled)

Requests go straight from your machine to these services, only while the globe
is open and the matching feature is in use. Each service's own terms apply.

| Feature | Service |
|---|---|
| Basemaps: Theme HD, Satellite, Topographic, Ocean | Esri ArcGIS Online tiles (Canvas/World_Dark_Gray_Base, World_Imagery, World_Topo_Map, Ocean/World_Ocean_Base). Attribution: "Sources: Esri, DigitalGlobe, GeoEye, i-cubed, USDA FSA, USGS, AEX, Getmapping, Aerogrid, IGN, IGP, swisstopo, and the GIS User Community" |
| Basemap: Street | OpenStreetMap tile servers, © OpenStreetMap contributors (ODbL). Subject to the OSM tile usage policy; OmaEarth caps concurrent requests at 2 and caches locally |
| Place search, What's Here | OpenStreetMap Nominatim (usage policy: max 1 request/second, identify your app) |
| Wikipedia cards and thumbnails | Wikipedia / Wikimedia REST APIs |
| Weather, air quality, elevation, marine | Open-Meteo (free for non-commercial use, CC BY 4.0 data) |
| Earthquakes | USGS Earthquake Hazards Program (public domain) |
| Natural events: wildfires, volcanoes, storms, floods | NASA EONET (public domain) and GDACS |
| Aurora | NOAA SWPC (public domain) |
| Spacecraft (ISS, Tiangong, Hubble) | CelesTrak, wheretheiss.at |
| Flights | adsb.lol (ODbL) and OpenSky Network (non-commercial research terms) |
| Conflict events | GDELT 2.0 |
