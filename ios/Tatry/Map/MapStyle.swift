import UIKit
@preconcurrency import MapLibre

/// The map style: our own base map (TatryStyle.json – terrain, landcover, water, roads, villages)
/// + runtime layers for contours, trail segments and POIs.
enum MapStyle {
    static let segmentLayerIDs: Set<String> = ["seg-track", "seg-unmarked", "seg-restricted", "seg-ferrata", "seg-marked-0", "seg-marked-1", "seg-marked-2", "seg-hit",
                                               "aid-chains", "aid-cairns", "aid-hazard", "aid-closed", "aid-closedNow", "aid-noEntry", "aid-extreme",
                                               "seg-climb", "seg-abandoned", "seg-faint"]
    static let poiLayerIDs: Set<String> = ["poi-peak", "poi-peak-a", "poi-peak-b", "poi-saddle", "poi-lake", "poi-hut", "poi-misc", "poi-guidepost", "poi-spring", "poi-rescue"]
    /// gullies that have an area in terrain_areas.geojson (read when the style is built)
    static var areaIDs: Set<String> = []
    /// labels of named terrain that can be tapped: the gullies' (poi-names-2 also holds meadows and rocks –
    /// the tap handler keeps only `POIType.isSelectable`)
    static let nameTapLayerIDs: Set<String> = ["poi-names-2", "name-line-gully"]
    static var poiTapLayerIDs: Set<String> { poiLayerIDs.union(nameTapLayerIDs) }

    /// The bundled style with its glyph URL pointed at the fonts shipped inside the app
    /// (offline labels + our own typeface for peaks).
    static func baseStyleURL() -> URL {
        let bundled = Bundle.main.url(forResource: "TatryStyle", withExtension: "json")!
        guard let glyphDir = Bundle.main.url(forResource: "glyphs", withExtension: nil),
              let data = try? Data(contentsOf: bundled),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return bundled }
        var dir = glyphDir.absoluteString
        if !dir.hasSuffix("/") { dir += "/" }
        json["glyphs"] = dir + "{fontstack}/{range}.pbf"
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("tatry-style.json")
        guard let d = try? JSONSerialization.data(withJSONObject: json), (try? d.write(to: out)) != nil else { return bundled }
        return out
    }

    // MARK: Base map

    /// Our own map vs. satellite imagery: just toggles layer groups inside one style.
    /// Satellite = national orthophotos: Polish GUGiK WMS underneath (opaque, black/white outside
    /// Poland), Slovak ZBGIS tile cache on top (transparent outside Slovakia). Esri World Imagery
    /// was a patchwork of differently lit flights with very dark blocks over the Tatras.
    static func setBaseMap(_ base: BaseMap, in style: MLNStyle) {
        let own = base == .tatry
        for layer in style.layers {
            let id = layer.identifier
            if id.hasPrefix("base-") || id.hasPrefix("contour-") {
                layer.isVisible = own
            } else if id.hasPrefix("satellite") {
                layer.isVisible = !own
            }
        }
    }

    // MARK: Data layers

    static func installDataLayers(in style: MLNStyle) {
        guard let segURL = Bundle.main.url(forResource: "segments", withExtension: "geojson"),
              let poiURL = Bundle.main.url(forResource: "pois", withExtension: "geojson") else { return }
        // labels / icons fade in over this time after the map stops (default 300 ms): a shorter fade
        // makes the details appear right away
        style.transition = MLNTransition(duration: 0.15, delay: 0)
        // sub-pixel simplification per zoom and tiles only up to z16 (overzoomed above): far less geometry
        // to cut and upload while moving – the occasional stutter came from these two big GeoJSON sources
        let segs = MLNShapeSource(identifier: "segments", url: segURL, options: [.simplificationTolerance: 0.6, .buffer: 64, .maximumZoomLevel: 16])
        let pois = MLNShapeSource(identifier: "pois", url: poiURL, options: [.maximumZoomLevel: 16])
        style.addSource(segs)
        style.addSource(pois)

        // Lines go below the village labels of the base style; POI symbols go on top of everything.
        let anchor = style.layer(withIdentifier: "label-place")
        func addBelowLabels(_ l: MLNStyleLayer) {
            if let anchor { style.insertLayer(l, below: anchor) } else { style.addLayer(l) }
        }

        // Terrain emphasis computed from the DEM: slope shade (part of our base map) and
        // optional avalanche-style slope classes. Both sit right above the hillshade.
        if let quad = slopeQuad() {
            var below: MLNStyleLayer? = style.layer(withIdentifier: "base-hillshade")
            for (id, file, opacity) in [("base-slope-shade", "slope_shade", 0.85), ("slope-classes", "slope_classes", 0.62)] {
                guard let url = Bundle.main.url(forResource: file, withExtension: "png") else { continue }
                let src = MLNImageSource(identifier: id, coordinateQuad: quad, url: url)
                style.addSource(src)
                let l = MLNRasterStyleLayer(identifier: id, source: src)
                l.rasterOpacity = NSExpression(forConstantValue: opacity)
                l.rasterFadeDuration = NSExpression(forConstantValue: 0)
                if id == "slope-classes" { l.isVisible = false }
                if let b = below { style.insertLayer(l, above: b) } else { addBelowLabels(l) }
                below = l
            }
        }

        // High-resolution relief rendered from national LIDAR terrain models (5 m) – crisp and
        // contrasty from zoom 11 up. Below that the coarse global hillshade + slope shade are used.
        if let reliefDir = Bundle.main.url(forResource: "relief", withExtension: nil) {
            var dir = reliefDir.absoluteString
            if !dir.hasSuffix("/") { dir += "/" }
            let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: 49.07, longitude: 19.52),
                                             ne: CLLocationCoordinate2D(latitude: 49.34, longitude: 20.38))
            let src = MLNRasterTileSource(identifier: "relief", tileURLTemplates: [dir + "{z}/{x}/{y}.webp"], options: [
                .minimumZoomLevel: 11, .maximumZoomLevel: 15, .tileSize: 256,
                .coordinateBounds: NSValue(mlnCoordinateBounds: bounds),
                .attributionHTMLString: String(localized: "Reliéf: <a href=\"https://www.geoportal.sk\">© ÚGKK SR (DMR 5.0)</a>, <a href=\"https://www.geoportal.gov.pl\">© GUGiK (NMT)</a>"),
            ])
            style.addSource(src)
            let relief = MLNRasterStyleLayer(identifier: "base-relief", source: src)
            relief.minimumZoomLevel = 10.4
            relief.rasterFadeDuration = NSExpression(forConstantValue: 0)   // bundled tiles: show at once
            // fades a bit when zoomed in, so the crisp terrain shapes below take over
            relief.rasterOpacity = interp([(10.4, 0), (11, 1), (13.5, 1), (15.5, 0.75)])
            if let hs = style.layer(withIdentifier: "base-hillshade") {
                style.insertLayer(relief, above: hs)
                (hs as? MLNHillshadeStyleLayer)?.hillshadeExaggeration = interp([(9, 0.75), (10.4, 0.7), (11, 0)])
                hs.maximumZoomLevel = 11   // invisible above – no global DEM tiles needed there (online or offline)
            } else {
                addBelowLabels(relief)
            }
            if let ss = style.layer(withIdentifier: "base-slope-shade") as? MLNRasterStyleLayer {
                ss.rasterOpacity = interp([(9, 0.85), (10.4, 0.85), (11, 0)])
            }
        }

        // Crisp alpine terrain: granite "grain" texture in rock/scree + sharp-edged shadow shapes
        // (vector tiles from the LIDAR model – they stay sharp at any zoom).
        var terrainAnchor: MLNStyleLayer? = style.layer(withIdentifier: "base-relief") ?? style.layer(withIdentifier: "base-hillshade")
        func addTerrain(_ l: MLNStyleLayer) {
            if let a = terrainAnchor { style.insertLayer(l, above: a) } else { addBelowLabels(l) }
            terrainAnchor = l
        }
        if let terrainDir = Bundle.main.url(forResource: "terrain", withExtension: nil) {
            var dir = terrainDir.absoluteString
            if !dir.hasSuffix("/") { dir += "/" }
            let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: 49.07, longitude: 19.52),
                                             ne: CLLocationCoordinate2D(latitude: 49.34, longitude: 20.38))
            let src = MLNVectorTileSource(identifier: "terrain", tileURLTemplates: [dir + "{z}/{x}/{y}.pbf"], options: [
                .minimumZoomLevel: 11, .maximumZoomLevel: 15, .coordinateBounds: NSValue(mlnCoordinateBounds: bounds),
            ])
            style.addSource(src)
            for (id, level, color, opacity) in [("base-patch-1", 1, UIColor(0x8E93A1), 0.5), ("base-patch-2", 2, UIColor(0x666B7E), 0.6)] {
                let l = MLNFillStyleLayer(identifier: id, source: src)
                l.sourceLayerIdentifier = "terrain"
                l.predicate = NSPredicate(format: "l == %d", level)
                l.fillColor = NSExpression(forConstantValue: color)
                l.fillAntialiased = NSExpression(forConstantValue: true)
                l.minimumZoomLevel = 11.5
                l.fillOpacity = interp([(11.5, 0), (12.5, opacity)])
                addTerrain(l)
            }
            // rock "flecks": small irregular spots from the LIDAR micro-relief, anchored in the terrain
            let flecks = MLNFillStyleLayer(identifier: "base-flecks", source: src)
            flecks.sourceLayerIdentifier = "flecks"
            flecks.minimumZoomLevel = 13
            flecks.fillColor = NSExpression(forConstantValue: UIColor(0x868B97))   // light, low-contrast
            flecks.fillOpacity = interp([(13, 0), (14, 0.24), (16, 0.2), (18, 0.15)])
            flecks.fillAntialiased = NSExpression(forConstantValue: false)  // no darker rim around the spots
            addTerrain(flecks)
            // subtle rock texture (repeating pattern of tiny flecks) on bare rock and scree
            if let omt = style.source(withIdentifier: "omt") {
                let grain = MLNFillStyleLayer(identifier: "base-rock-grain", source: omt)
                grain.sourceLayerIdentifier = "landcover"
                grain.predicate = NSPredicate(format: "class == 'rock'")
                grain.fillPattern = NSExpression(forConstantValue: "pattern-grain")
                grain.minimumZoomLevel = 13
                grain.fillOpacity = interp([(13, 0), (14, 1)])
                addTerrain(grain)
            }
            let cliffs = MLNLineStyleLayer(identifier: "base-cliffs", source: src)
            cliffs.sourceLayerIdentifier = "cliffs"
            cliffs.minimumZoomLevel = 11.5
            cliffs.lineColor = NSExpression(forConstantValue: UIColor(0x4A4F5C))
            cliffs.lineWidth = interp([(11.5, 0.45), (15, 1.2), (17, 2.0)])
            cliffs.lineOpacity = NSExpression(forConstantValue: 0.75)
            addTerrain(cliffs)
        }

        // Contours from the LIDAR model (vector tiles): 10 m when zoomed in, bolder every 50 / 100 m
        if let contours = style.source(withIdentifier: "terrain") {
            func contour(_ id: String, k: Int, minZ: Float, color: UInt32, width: [(Double, Double)], opacity: [(Double, Double)]) {
                let l = MLNLineStyleLayer(identifier: id, source: contours)
                l.sourceLayerIdentifier = "contours"
                l.predicate = NSPredicate(format: "k == %d", k)
                l.minimumZoomLevel = minZ
                l.lineColor = NSExpression(forConstantValue: UIColor(color))
                l.lineWidth = interp(width)
                l.lineOpacity = interp(opacity)
                l.lineJoin = NSExpression(forConstantValue: "round")
                l.lineCap = NSExpression(forConstantValue: "round")
                addBelowLabels(l)
            }
            // (10 m lines exist in the tiles from z13)
            contour("contour-10", k: 0, minZ: 13, color: 0xB4B2AE, width: [(13, 0.3), (15, 0.5), (17, 0.85)], opacity: [(13, 0), (13.6, 0.55)])
            contour("contour-50", k: 1, minZ: 11, color: 0x9F9D99, width: [(11, 0.4), (14, 0.65), (17, 1.0)], opacity: [(11, 0.5), (14, 0.7)])
            contour("contour-100", k: 2, minZ: 11, color: 0x95938F, width: [(11, 0.5), (14, 0.8), (17, 1.25)], opacity: [(11, 0.65), (14, 0.75)])
            for (id, k, minZ) in [("contour-label", 2, Float(12)), ("contour-label-50", 1, Float(14))] {
                let label = MLNSymbolStyleLayer(identifier: id, source: contours)
                label.sourceLayerIdentifier = "contours"
                label.predicate = NSPredicate(format: "k == %d", k)
                label.minimumZoomLevel = minZ
                label.symbolPlacement = NSExpression(forConstantValue: "line")
                label.symbolSpacing = NSExpression(forConstantValue: 300)
                label.text = NSExpression(mglJSONObject: ["to-string", ["get", "e"]])
                label.textFontNames = NSExpression(forConstantValue: ["NotoSans-Regular"])
                label.textFontSize = interp([(12.5, 9.5), (17, 11.5)])
                label.textColor = NSExpression(forConstantValue: UIColor(0x797773))
                label.textHaloColor = NSExpression(forConstantValue: UIColor(0xF5F2EA, alpha: 0.95))
                label.textHaloWidth = NSExpression(forConstantValue: 1.6)
                label.textRotationAlignment = NSExpression(forConstantValue: "map")
                // contours are oriented with higher ground on the left → the top of every
                // number points uphill (cartographic convention); never flip them "upright"
                label.keepsTextUpright = NSExpression(forConstantValue: false)
                label.textPitchAlignment = NSExpression(forConstantValue: "viewport")
                addBelowLabels(label)
            }
        }

        let track = line("seg-track", segs, color: UIColor(0x9C9184), width: [(11, 0.5), (14, 0.9), (17, 1.8)])
        track.predicate = NSPredicate(format: "kind IN %@", ["track", "road"])
        track.lineDashPattern = NSExpression(forConstantValue: [3, 2])
        track.minimumZoomLevel = 11
        addBelowLabels(track)

        let unmarked = line("seg-unmarked", segs, color: UIColor(0x7A4E2D), width: [(11, 0.5), (14, 1.1), (17, 2.0)])
        unmarked.predicate = NSPredicate(format: "kind == 'unmarked' AND vis < 4")
        unmarked.lineDashPattern = NSExpression(forConstantValue: [2.2, 1.6])
        unmarked.minimumZoomLevel = 10.5
        addBelowLabels(unmarked)

        let restricted = line("seg-restricted", segs, color: UIColor(0xA0529A), width: [(11, 0.45), (14, 1.0), (17, 1.8)])
        restricted.predicate = NSPredicate(format: "kind == 'restricted' AND vis < 4")
        restricted.lineDashPattern = NSExpression(forConstantValue: [1, 1.8])
        restricted.minimumZoomLevel = 10.5
        addBelowLabels(restricted)

        // Rarely walked paths with a faint or no visible track – sparser dashes, same colour family
        let faint = line("seg-faint", segs, color: UIColor(0x7A4E2D), width: [(11, 0.45), (14, 1.0), (17, 1.8)])
        faint.predicate = NSPredicate(format: "kind IN %@ AND vis >= 4", ["unmarked", "restricted"])
        faint.lineColor = NSExpression(mglJSONObject: ["match", ["get", "kind"], "restricted", "#A0529A", "#7A4E2D"])
        faint.lineDashPattern = NSExpression(forConstantValue: [0.8, 2.8])
        faint.lineOpacity = NSExpression(forConstantValue: 0.85)
        faint.minimumZoomLevel = 10.5
        addBelowLabels(faint)

        // Old / abandoned trails – faint, finely dotted
        let abandoned = line("seg-abandoned", segs, color: UIColor(0x8C7A66), width: [(12, 0.5), (14, 0.9), (17, 1.6)])
        abandoned.predicate = NSPredicate(format: "kind == 'abandoned'")
        abandoned.lineDashPattern = NSExpression(forConstantValue: [0.6, 2.2])
        abandoned.lineOpacity = NSExpression(forConstantValue: 0.85)
        abandoned.minimumZoomLevel = 11.5
        addBelowLabels(abandoned)

        // Climbing routes – deep red dash-dot
        let climb = line("seg-climb", segs, color: UIColor(0xB03A2E), width: [(12, 0.7), (14, 1.2), (17, 2.2)])
        climb.predicate = NSPredicate(format: "kind == 'climb'")
        climb.lineDashPattern = NSExpression(forConstantValue: [3, 1.5, 0.6, 1.5])
        climb.minimumZoomLevel = 11.5
        addBelowLabels(climb)

        let ferrata = line("seg-ferrata", segs, color: UIColor(0x111111), width: [(11, 1), (14, 1.8), (17, 2.8)])
        ferrata.predicate = NSPredicate(format: "kind == 'via_ferrata'")
        ferrata.lineDashPattern = NSExpression(forConstantValue: [0.6, 0.9])
        addBelowLabels(ferrata)

        // Marked trails: thin white casing + up to three parallel lines in the marking colours
        let casing = MLNLineStyleLayer(identifier: "seg-marked-casing", source: segs)
        casing.predicate = NSPredicate(format: "kind == 'marked'")
        casing.lineColor = NSExpression(forConstantValue: UIColor.white)
        casing.lineOpacity = NSExpression(forConstantValue: 0)   // no white border around marked trails
        casing.lineWidth = NSExpression(mglJSONObject: ["interpolate", ["linear"], ["zoom"],
                                                        10, ["+", ["*", ["get", "nc"], 1.1], 0.8],
                                                        14, ["+", ["*", ["get", "nc"], 2.2], 1.6],
                                                        17, ["+", ["*", ["get", "nc"], 3.8], 2.4]])
        round(casing)
        addBelowLabels(casing)

        for i in 0..<3 {
            let l = MLNLineStyleLayer(identifier: "seg-marked-\(i)", source: segs)
            l.predicate = NSPredicate(format: "kind == 'marked' AND nc > %d", i)
            var match: [Any] = ["match", ["get", "c\(i)"]]
            for (name, hex) in Theme.trailHex { match += [name, String(format: "#%06X", hex)] }
            match.append("#888888")
            l.lineColor = NSExpression(mglJSONObject: match)
            l.lineWidth = interp([(10, 1.1), (14, 2.2), (17, 3.8)])
            let k: Any = ["match", ["get", "nc"], 2, i == 0 ? -0.5 : 0.5, 3, Double(i - 1), 0.0]
            l.lineOffset = NSExpression(mglJSONObject: ["interpolate", ["linear"], ["zoom"],
                                                        10, ["*", k, 1.1], 14, ["*", k, 2.2], 17, ["*", k, 3.8]])
            round(l)
            addBelowLabels(l)
        }

        // Invisible wide line used only for easier tap hit-testing of thin trails
        let hit = line("seg-hit", segs, color: .clear, width: [(10, 10), (16, 18)])
        hit.predicate = NSPredicate(format: "kind != 'street'")
        hit.lineOpacity = NSExpression(forConstantValue: 0.01)
        addBelowLabels(hit)

        let selCasing = line("seg-selected-casing", segs, color: .white, width: [(10, 6), (16, 11)])
        selCasing.predicate = noneFilter
        addBelowLabels(selCasing)
        let sel = line("seg-selected", segs, color: UIColor(0x00A3FF), width: [(10, 3), (16, 6)])
        sel.predicate = noneFilter
        addBelowLabels(sel)

        // The Tatras stand out: the land around stays visible under a light paper veil, with a fine
        // line along the edge. Trail icons and POIs go on top (they are all inside anyway).
        if let outlineURL = Bundle.main.url(forResource: "outline", withExtension: "geojson") {
            let src = MLNShapeSource(identifier: "outline", url: outlineURL, options: nil)
            style.addSource(src)
            let paper = UIColor(0xEBE8E1)
            let mask = MLNFillStyleLayer(identifier: "tatry-mask", source: src)
            mask.predicate = NSPredicate(format: "role == 'mask'")
            mask.fillColor = NSExpression(forConstantValue: paper)
            mask.fillAntialiased = NSExpression(forConstantValue: false)
            mask.fillOpacity = NSExpression(forConstantValue: 0.32)   // a light veil – the land around stays visible
            style.addLayer(mask)
            let feather = MLNLineStyleLayer(identifier: "tatry-mask-feather", source: src)
            feather.isVisible = false
            feather.predicate = NSPredicate(format: "role == 'edge'")
            feather.lineColor = NSExpression(forConstantValue: paper)
            let w = interp([(8, 3), (11, 7), (14, 14), (17, 24)])
            feather.lineWidth = w
            feather.lineBlur = w
            feather.lineOffset = interp([(8, -1), (11, -2.5), (14, -5), (17, -9)])   // negative = inwards
            feather.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(feather)
            let edge = MLNLineStyleLayer(identifier: "tatry-mask-edge", source: src)
            edge.predicate = NSPredicate(format: "role == 'edge'")
            edge.lineColor = NSExpression(forConstantValue: UIColor(0xA9A397))
            edge.lineOpacity = NSExpression(forConstantValue: 0.5)
            edge.lineWidth = interp([(8, 0.6), (14, 1.0)])
            edge.lineJoin = NSExpression(forConstantValue: "round")
            style.addLayer(edge)
        }

        // Trail icons (own chip style): chains, cairns, hazards, winter closure (only while active), no entry
        for (aid, predicate, placement, spacing, minZ) in [
            (TrailAid.chains, NSPredicate(format: "aid == 1"), "line", 120.0, Float(13)),
            (TrailAid.cairns, NSPredicate(format: "cairns == 1"), "line", 150.0, 13.5),
            (TrailAid.hazard, NSPredicate(format: "hazard != nil"), "line-center", 0, 12.5),
            (TrailAid.closed, noneFilter, "line-center", 0, 12.5),
            (TrailAid.closedNow, NSPredicate(format: "closedNow != nil"), "line-center", 0, 11.5),
            (TrailAid.noEntry, NSPredicate(format: "kind == 'restricted' AND len > 120 AND sac < 5"), "line-center", 0, 14),
            (TrailAid.extreme, NSPredicate(format: "kind == 'climb'"), "line-center", 0, 12.5),
        ] {
            let l = MLNSymbolStyleLayer(identifier: aid.imageName, source: segs)
            l.predicate = predicate
            l.iconImageName = NSExpression(forConstantValue: aid.imageName)
            l.symbolPlacement = NSExpression(forConstantValue: placement)
            if spacing > 0 { l.symbolSpacing = NSExpression(forConstantValue: spacing) }
            l.iconRotationAlignment = NSExpression(forConstantValue: "viewport")
            l.iconPadding = NSExpression(forConstantValue: 2)
            l.minimumZoomLevel = minZ
            style.addLayer(l)
        }

        // Difficulty (SAC T1–T6) as small badges on the trails: at most one in the middle of a segment, only
        // on segments long enough, keeping a distance from each other (longer segments first) – a trail
        // made of many short segments must not be covered with them. No badge = difficulty not known.
        // T1–T4 here, below the place labels; T5–T6 above them (see the end) – on a crowded ridge like
        // Orla Perć the warning must not lose its place to the peak names.
        for band in [DifficultyBand.easy, .hard] { style.addLayer(difficultyLayer(band, segs)) }

        // Planned route: a calm violet band; dashed where it leaves marked trails, dotted gaps
        // where two points could not be connected. Numbered points go on top of everything.
        let route = MLNShapeSource(identifier: "route", shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(route)
        let routeHalo = MLNLineStyleLayer(identifier: "route-halo", source: route)
        routeHalo.predicate = NSPredicate(format: "g == 0 AND f == 0")
        routeHalo.lineColor = NSExpression(forConstantValue: UIColor(Theme.routeHex))
        routeHalo.lineOpacity = NSExpression(forConstantValue: 0.22)
        routeHalo.lineWidth = interp([(9, 6), (13, 10), (16, 16)])
        round(routeHalo)
        style.addLayer(routeHalo)
        for (id, marked) in [("route-line", 1), ("route-line-unmarked", 0)] {
            let l = MLNLineStyleLayer(identifier: id, source: route)
            l.predicate = NSPredicate(format: "g == 0 AND f == 0 AND m == %d", marked)
            l.lineColor = NSExpression(forConstantValue: UIColor(Theme.routeHex))
            l.lineWidth = interp([(9, 2.4), (13, 3.6), (16, 5)])
            if marked == 0 { l.lineDashPattern = NSExpression(forConstantValue: [1.6, 1.1]) }
            round(l)
            style.addLayer(l)
        }
        // off-trail straight lines (hand-drawn, imported GPX): finely dotted, the halo stays
        let freeHalo = MLNLineStyleLayer(identifier: "route-free-halo", source: route)
        freeHalo.predicate = NSPredicate(format: "f == 1")
        freeHalo.lineColor = NSExpression(forConstantValue: UIColor(Theme.routeHex))
        freeHalo.lineOpacity = NSExpression(forConstantValue: 0.16)
        freeHalo.lineWidth = interp([(9, 5), (13, 8), (16, 13)])
        round(freeHalo)
        style.addLayer(freeHalo)
        let free = MLNLineStyleLayer(identifier: "route-line-free", source: route)
        free.predicate = NSPredicate(format: "f == 1")
        free.lineColor = NSExpression(forConstantValue: UIColor(Theme.routeHex))
        free.lineWidth = interp([(9, 2.4), (13, 3.4), (16, 4.6)])
        free.lineDashPattern = NSExpression(forConstantValue: [0.6, 1.8])
        round(free)
        style.addLayer(free)
        let gap = MLNLineStyleLayer(identifier: "route-gap", source: route)
        gap.predicate = NSPredicate(format: "g == 1")
        gap.lineColor = NSExpression(forConstantValue: UIColor(0x6B6F7A))
        gap.lineWidth = interp([(9, 1.5), (16, 2.5)])
        gap.lineDashPattern = NSExpression(forConstantValue: [0.5, 2])
        gap.lineCap = NSExpression(forConstantValue: "round")
        style.addLayer(gap)
        // legs of the plan (tappable) + the selected leg highlighted
        let legs = MLNShapeSource(identifier: "route-legs", shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(legs)
        let legSel = MLNLineStyleLayer(identifier: "route-leg-sel", source: legs)
        legSel.predicate = NSPredicate(format: "sel == 1")
        legSel.lineColor = NSExpression(forConstantValue: UIColor(Theme.highlightHex))
        legSel.lineOpacity = NSExpression(forConstantValue: 0.55)
        legSel.lineWidth = interp([(9, 7), (13, 11), (16, 16)])
        round(legSel)
        style.insertLayer(legSel, below: routeHalo)
        let legHit = MLNLineStyleLayer(identifier: "route-leg-hit", source: legs)
        legHit.lineColor = NSExpression(forConstantValue: UIColor.black)
        legHit.lineOpacity = NSExpression(forConstantValue: 0.01)
        legHit.lineWidth = NSExpression(forConstantValue: 22)
        style.addLayer(legHit)

        // Valleys, gullies and streams: the name written along the place, like on a printed map – at the
        // named point, turned in the direction of the fall line (terrain_label_lines.py). Places without a
        // clear fall line keep the level label below.
        var lineIDs: [String] = []
        if let url = Bundle.main.url(forResource: "terrain_labels", withExtension: "geojson") {
            if let d = try? Data(contentsOf: url), let fc = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let feats = fc["features"] as? [[String: Any]] {
                lineIDs = feats.compactMap { ($0["properties"] as? [String: Any])?["id"] as? String }
            }
            let lines = MLNShapeSource(identifier: "terrain-labels", url: url, options: [.maximumZoomLevel: 16])
            style.addSource(lines)
            for (id, type, minZ, size, spacing, color) in [
                ("name-line-valley", "valley", Float(12), [(12, 11.0), (14, 13.0), (16, 15.0)], 0.18, UIColor(0x6B5B45)),
                ("name-line-gully", "gully", Float(14), [(14, 10.5), (16, 12.0), (17, 13.0)], 0.06, UIColor(0x6B6459)),
                ("name-line-stream", "stream", Float(13.5), [(13.5, 10.0), (16, 12.0)], 0.05, UIColor(0x2A7F92)),
            ] {
                let l = MLNSymbolStyleLayer(identifier: id, source: lines)
                l.predicate = NSPredicate(format: "type == %@", type)
                l.minimumZoomLevel = minZ
                l.text = NSExpression(mglJSONObject: MapStyle.placeName)
                l.textFontNames = NSExpression(forConstantValue: ["Alegreya-Italic"])
                l.textFontSize = interp(size)
                l.textLetterSpacing = NSExpression(forConstantValue: spacing)
                l.textColor = NSExpression(forConstantValue: color)
                l.textHaloColor = NSExpression(forConstantValue: UIColor(0xF5F2EA, alpha: 0.85))
                l.textHaloWidth = NSExpression(forConstantValue: 1.3)
                l.textRotation = NSExpression(forKeyPath: "angle")          // along the valley / gully, upright
                l.textRotationAlignment = NSExpression(forConstantValue: "map")
                l.textPadding = NSExpression(forConstantValue: 4)
                style.addLayer(l)
            }
        }

        // Named terrain from the state name registers: text only, in the map's quiet italic.
        // Added before the place markers, so peaks, huts and lakes win label collisions.
        for (id, types, minZ, size, spacing) in [
            ("poi-names-1", ["valley", "ridge"], Float(11.5), [(11.5, 10), (15, 12), (17, 13.5)], 0.12),
            ("poi-names-2", ["gully", "meadow", "rock"], Float(13), [(13, 9.5), (15, 10.5), (17, 12)], 0.04),
            ("poi-names-3", ["stream", "slope"], Float(13.5), [(13.5, 9.5), (15, 10), (17, 11.5)], 0.04),
        ] {
            let l = MLNSymbolStyleLayer(identifier: id, source: pois)
            l.predicate = NSPredicate(format: "type IN %@ AND NOT (id IN %@)", types, lineIDs)   // those with a line are written along it
            l.minimumZoomLevel = minZ
            l.text = NSExpression(mglJSONObject: MapStyle.placeName)
            l.textFontNames = NSExpression(forConstantValue: ["NotoSans-Italic"])
            l.textFontSize = interp(size)
            l.textLetterSpacing = NSExpression(forConstantValue: spacing)
            l.textColor = NSExpression(mglJSONObject: ["match", ["get", "type"],
                                                       "stream", "#2A7F92", "meadow", "#55704A", "rock", "#5B5E66", "#6B6459"])
            l.textHaloColor = NSExpression(forConstantValue: UIColor(0xF5F2EA, alpha: 0.85))
            l.textHaloWidth = NSExpression(forConstantValue: 1.2)
            l.textPadding = NSExpression(forConstantValue: 6)
            l.maximumTextWidth = NSExpression(forConstantValue: 8)
            style.addLayer(l)
        }

        // The selected gully: its area instead of a dot at its named point –
        // under the trails, so they stay readable across it
        if let url = Bundle.main.url(forResource: "terrain_areas", withExtension: "geojson") {
            if let d = try? Data(contentsOf: url), let fc = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let feats = fc["features"] as? [[String: Any]] {
                areaIDs = Set(feats.compactMap { ($0["properties"] as? [String: Any])?["id"] as? String })
            }
            let areas = MLNShapeSource(identifier: "terrain-areas", url: url, options: nil)
            style.addSource(areas)
            let fill = MLNFillStyleLayer(identifier: "area-selected-fill", source: areas)
            fill.predicate = noneFilter
            fill.fillColor = NSExpression(forConstantValue: UIColor(0x00A3FF))
            fill.fillOpacity = NSExpression(forConstantValue: 0.14)
            let outline = MLNLineStyleLayer(identifier: "area-selected-line", source: areas)
            outline.predicate = noneFilter
            outline.lineColor = NSExpression(forConstantValue: UIColor(0x00A3FF))
            outline.lineOpacity = NSExpression(forConstantValue: 0.9)
            outline.lineWidth = NSExpression(forConstantValue: 2.2)
            round(outline)
            if let below = style.layer(withIdentifier: "seg-track") {
                style.insertLayer(fill, below: below)
                style.insertLayer(outline, below: below)
            } else {
                style.addLayer(fill)
                style.addLayer(outline)
            }
        }

        // POIs (on top, so peaks win label collisions against villages)
        let selPOI = MLNCircleStyleLayer(identifier: "poi-selected", source: pois)
        selPOI.predicate = noneFilter
        selPOI.circleRadius = NSExpression(forConstantValue: 16)
        selPOI.circleColor = NSExpression(forConstantValue: UIColor(0x00A3FF, alpha: 0.2))
        selPOI.circleStrokeColor = NSExpression(forConstantValue: UIColor(0x00A3FF))
        selPOI.circleStrokeWidth = NSExpression(forConstantValue: 2.5)
        style.addLayer(selPOI)

        // Elegant progressive disclosure: small markers first, names only when zoomed in.
        // (Label zoom thresholds are integers – symbol layout is evaluated per integer tile zoom.)
        let guide = symbol("poi-guidepost", pois, types: ["guidepost"], minZoom: 13.5, font: "NotoSans-Regular", textColor: UIColor(0x5C4A00), size: [(15, 9.5), (18, 11)])
        guide.text = label(from: 15, withEle: false)
        style.addLayer(guide)

        let spring = symbol("poi-spring", pois, types: ["spring"], minZoom: 13, font: "NotoSans-Italic", textColor: UIColor(0x1B7F92), size: [(15, 9.5), (18, 11)])
        spring.text = label(from: 15, withEle: false)
        style.addLayer(spring)

        let rescue = symbol("poi-rescue", pois, types: ["rescue"], minZoom: 11, font: "NotoSans-Bold", textColor: UIColor(0xB02A2A), size: [(13, 10), (17, 11.5)])
        rescue.text = label(from: 13, withEle: false)
        style.addLayer(rescue)

        let misc = symbol("poi-misc", pois, types: ["viewpoint", "waterfall", "cave", "cablecar", "station"], minZoom: 11.5, font: "NotoSans-Regular", textColor: UIColor(0x37424E), size: [(12, 10), (17, 11.5)])
        misc.text = label(from: 13, withEle: false)
        style.addLayer(misc)

        let lakes = symbol("poi-lake", pois, types: ["lake"], minZoom: 10.5, font: "NotoSans-Italic", textColor: UIColor(0x1B7F92), size: [(11, 10), (17, 12)])
        lakes.text = label(from: 11, withEle: false)
        style.addLayer(lakes)

        let huts = symbol("poi-hut", pois, types: ["hut"], minZoom: 9.5, font: "NotoSans-Bold", textColor: UIColor(0x8E2F20), size: [(10, 10), (17, 12)])
        huts.text = label(from: 10, withEle: false)
        style.addLayer(huts)

        let saddles = symbol("poi-saddle", pois, types: ["saddle"], minZoom: 11.5, font: "Alegreya-Italic", textColor: UIColor(0x4C5262), size: [(13, 9.5), (17, 11)])
        saddles.text = label(from: 13, withEle: true)
        style.addLayer(saddles)

        // Peaks by cartographic importance (rank from the data pipeline):
        //  rank 1 = main summits – visible with name even when zoomed out
        //  rank 2 = notable peaks – from mid zoom, everything else when zoomed in.
        // Labels never overlap: MapLibre's collision detection hides a label rather than overlap it.
        let none: [String: Any] = [:]
        let E: [Any] = ["format", "", none]
        let NM: [Any] = ["format", MapStyle.placeName, none]
        let FULL: [Any] = ["case", ["has", "eleT"],
                           ["format", MapStyle.placeName, none, "\n", none, ["get", "eleT"], ["font-scale": 0.82, "text-font": ["literal", ["Alegreya-Italic"]]]],
                           NM]
        let rank: Any = ["coalesce", ["get", "rank"], 3]
        let tiers: [(String, Float, Float, NSPredicate, [Any])] = [
            ("poi-peak-a", 8.2, 9.5, NSPredicate(format: "type == 'peak' AND rank == 1"),
             ["step", ["zoom"], NM, 9, FULL]),
            ("poi-peak-b", 9.5, 11, NSPredicate(format: "type == 'peak' AND (rank <= 2 OR ele >= 2300)"),
             ["step", ["zoom"], ["case", ["==", rank, 1], FULL, E], 10, ["case", ["<=", rank, 2], FULL, NM]]),
            ("poi-peak", 11, 24, NSPredicate(format: "type == 'peak'"),
             ["step", ["zoom"], ["case", ["<=", rank, 2], FULL, [">=", ["coalesce", ["get", "ele"], 0], 2200], NM, E], 12, FULL]),
        ]
        for (id, minZ, maxZ, predicate, text) in tiers {
            let peaks = symbol(id, pois, types: ["peak"], minZoom: minZ, font: "Alegreya-BoldItalic", textColor: UIColor(0x2E3440), size: [(9, 12), (12, 12.5), (15, 13.5), (17, 14.5)])
            peaks.predicate = predicate
            peaks.maximumZoomLevel = maxZ
            peaks.text = NSExpression(mglJSONObject: text)
            peaks.textLetterSpacing = NSExpression(forConstantValue: 0.01)
            peaks.symbolSortKey = NSExpression(mglJSONObject: ["-", ["*", rank, 10000], ["coalesce", ["get", "ele"], 0]])
            peaks.iconScale = NSExpression(mglJSONObject: ["match", rank, 1, 1.25, 2, 1.0, 0.85])
            peaks.iconPadding = NSExpression(forConstantValue: 3)
            style.addLayer(peaks)
        }

        style.addLayer(difficultyLayer(.extreme, segs))

        let routePoints = MLNShapeSource(identifier: "route-points", shape: MLNShapeCollectionFeature(shapes: []), options: nil)
        style.addSource(routePoints)
        let wp = MLNSymbolStyleLayer(identifier: "route-wp", source: routePoints)
        wp.iconImageName = NSExpression(mglJSONObject: ["get", "icon"])
        wp.iconAllowsOverlap = NSExpression(forConstantValue: true)
        wp.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        wp.text = NSExpression(mglJSONObject: ["get", "label"])
        wp.textFontNames = NSExpression(forConstantValue: ["NotoSans-Bold"])
        wp.textFontSize = NSExpression(forConstantValue: 11.5)
        wp.textColor = NSExpression(forConstantValue: UIColor.white)
        wp.textAllowsOverlap = NSExpression(forConstantValue: true)
        wp.textIgnoresPlacement = NSExpression(forConstantValue: true)
        wp.symbolSortKey = NSExpression(mglJSONObject: ["get", "order"])
        style.addLayer(wp)
    }

    // MARK: Dynamic updates

    static let noneFilter = NSPredicate(format: "id == %@", "__none__")

    /// Place name on the map: for places on the state border both names, the app's language first
    /// (precomputed in the data as lblSK / lblPL); otherwise the local name.
    nonisolated(unsafe) static var placeName: [Any] {
        ["coalesce", ["get", AppLanguage.placeNames == "pl" ? "lblPL" : "lblSK"], ["get", "name"]]
    }

    static func idFilter(_ ids: Set<String>) -> NSPredicate {
        ids.isEmpty ? noneFilter : NSPredicate(format: "id IN %@", Array(ids))
    }

    static func setFilter(_ layerID: String, ids: Set<String>, in style: MLNStyle) {
        (style.layer(withIdentifier: layerID) as? MLNVectorStyleLayer)?.predicate = idFilter(ids)
    }

    static func setRoute(_ overlay: RouteOverlay, in style: MLNStyle) {
        var lines: [MLNShape] = []
        for l in overlay.lines + overlay.preview where l.coordinates.count >= 2 {
            var c = l.coordinates
            let f = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
            f.attributes = ["m": l.marked ? 1 : 0, "g": l.gap ? 1 : 0, "f": l.free ? 1 : 0]
            lines.append(f)
        }
        (style.source(withIdentifier: "route") as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: lines)
        let legs: [MLNShape] = overlay.legs.enumerated().compactMap { k, coords in
            guard coords.count >= 2 else { return nil }
            var c = coords
            let f = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
            f.attributes = ["leg": k, "sel": overlay.selectedLeg == k ? 1 : 0]
            return f
        }
        (style.source(withIdentifier: "route-legs") as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: legs)
        let points: [MLNShape] = overlay.points.map { p in
            let f = MLNPointFeature()
            f.coordinate = p.coordinate
            // icon / label / order precomputed (nested expressions crash MapLibre's expression conversion)
            f.attributes = ["id": p.id.uuidString,
                            "icon": (p.shape ? "wp-dot" : "wp") + (p.selected ? "-sel" : ""),
                            "label": p.shape ? "" : "\(p.number)",
                            "order": p.shape ? p.number : 10_000 + p.number]
            return f
        }
        (style.source(withIdentifier: "route-points") as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: points)
    }

    static func setSelection(_ selection: MapSelection?, in style: MLNStyle) {
        var seg: Set<String> = [], poi: Set<String> = []
        switch selection {
        case .segment(let id): seg = [id]
        case .poi(let id): poi = [id]
        case nil: break
        }
        // a gully shows its area, not a dot
        let area = poi.filter { areaIDs.contains($0) }
        setFilter("seg-selected", ids: seg, in: style)
        setFilter("seg-selected-casing", ids: seg, in: style)
        setFilter("poi-selected", ids: poi.subtracting(area), in: style)
        setFilter("area-selected-fill", ids: area, in: style)
        setFilter("area-selected-line", ids: area, in: style)
    }

    /// Winter-closure icons only for closures that apply today.
    static func setActiveClosures(_ closures: Set<String>, in style: MLNStyle) {
        (style.layer(withIdentifier: TrailAid.closed.imageName) as? MLNVectorStyleLayer)?.predicate =
            closures.isEmpty ? noneFilter : NSPredicate(format: "closed IN %@", Array(closures))
    }

    /// the three layers of difficulty badges: which levels, from which zoom, on segments from which
    /// length, and how much room each badge keeps around itself (fewer, calmer badges for easy trails)
    enum DifficultyBand: CaseIterable {
        case easy, hard, extreme
        var id: String { switch self { case .easy: "seg-sac-easy"; case .hard: "seg-sac"; case .extreme: "seg-sac-high" } }
        var levels: ClosedRange<Int> { switch self { case .easy: 1...2; case .hard: 3...4; case .extreme: 5...6 } }
        var minZoom: Float { 12.5 }
        /// metres – the main thing that keeps a trail of many short segments from being covered with badges
        var minLength: Double { switch self { case .easy: 400; case .hard: 150; case .extreme: 150 } }
        /// a large padding would also collide with every label and icon around and hide the badge
        var padding: Double { switch self { case .easy: 12; case .hard: 8; case .extreme: 14 } }
    }

    static func difficultyPredicate(hidden: [String], band: DifficultyBand) -> NSPredicate {
        NSPredicate(format: "sac >= %d AND sac <= %d AND len >= %f AND kind != 'climb' AND NOT (kind IN %@)",
                    band.levels.lowerBound, band.levels.upperBound, band.minLength, hidden)
    }

    private static func difficultyLayer(_ band: DifficultyBand, _ segs: MLNSource) -> MLNSymbolStyleLayer {
        let l = MLNSymbolStyleLayer(identifier: band.id, source: segs)
        l.predicate = difficultyPredicate(hidden: ["street"], band: band)
        l.iconImageName = NSExpression(mglJSONObject: ["concat", "sac-", ["to-string", ["get", "sac"]]])
        l.symbolPlacement = NSExpression(forConstantValue: "line-center")
        l.symbolSortKey = NSExpression(mglJSONObject: ["-", 0, ["get", "len"]])     // longer segments first
        l.iconRotationAlignment = NSExpression(forConstantValue: "viewport")
        l.iconPadding = NSExpression(forConstantValue: band.padding)
        l.minimumZoomLevel = band.minZoom
        return l
    }

    /// The avalanche layer: an image over the terrain, under the trails (hidden when there is nothing to show).
    static func setAvalancheOverlay(_ o: AvalancheOverlay, in style: MLNStyle) {
        let id = "aval-terrain"
        guard let image = o.image else {
            style.layer(withIdentifier: id)?.isVisible = false
            return
        }
        let quad = MLNCoordinateQuad(
            topLeft: CLLocationCoordinate2D(latitude: o.bounds.north, longitude: o.bounds.west),
            bottomLeft: CLLocationCoordinate2D(latitude: o.bounds.south, longitude: o.bounds.west),
            bottomRight: CLLocationCoordinate2D(latitude: o.bounds.south, longitude: o.bounds.east),
            topRight: CLLocationCoordinate2D(latitude: o.bounds.north, longitude: o.bounds.east))
        if let src = style.source(withIdentifier: id) as? MLNImageSource {
            src.image = image
        } else {
            let src = MLNImageSource(identifier: id, coordinateQuad: quad, image: image)
            style.addSource(src)
            let l = MLNRasterStyleLayer(identifier: id, source: src)
            l.rasterFadeDuration = NSExpression(forConstantValue: 0)
            l.rasterResamplingMode = NSExpression(forConstantValue: "linear")   // 38 m cells – smooth, not blocky
            if let below = style.layer(withIdentifier: "seg-track") { style.insertLayer(l, below: below) } else { style.addLayer(l) }
        }
        style.layer(withIdentifier: id)?.isVisible = true
    }

    static func setFilters(_ f: MapFilters, in style: MLNStyle) {
        style.layer(withIdentifier: "slope-classes")?.isVisible = f.slope
        style.layer(withIdentifier: TrailAid.noEntry.imageName)?.isVisible = f.restricted
        style.layer(withIdentifier: "seg-unmarked")?.isVisible = f.unmarked
        style.layer(withIdentifier: "seg-restricted")?.isVisible = f.restricted
        style.layer(withIdentifier: "seg-track")?.isVisible = f.tracks
        style.layer(withIdentifier: "seg-abandoned")?.isVisible = f.abandoned
        style.layer(withIdentifier: "seg-faint")?.isVisible = f.unmarked || f.restricted
        style.layer(withIdentifier: "seg-climb")?.isVisible = f.climbing
        style.layer(withIdentifier: TrailAid.extreme.imageName)?.isVisible = f.climbing
        var hidden: [String] = ["street"]          // roads: routing only, the base map draws them
        if !f.unmarked { hidden.append("unmarked") }
        if !f.restricted { hidden.append("restricted") }
        if !f.tracks { hidden += ["track", "road"] }
        if !f.abandoned { hidden.append("abandoned") }
        if !f.climbing { hidden.append("climb") }
        (style.layer(withIdentifier: "seg-hit") as? MLNVectorStyleLayer)?.predicate = NSPredicate(format: "NOT (kind IN %@)", hidden)
        // difficulty badges only on the trails that are shown
        for band in DifficultyBand.allCases {
            let l = style.layer(withIdentifier: band.id) as? MLNVectorStyleLayer
            l?.predicate = difficultyPredicate(hidden: hidden, band: band)
            l?.isVisible = f.difficulty
        }
    }

    // MARK: Helpers

    private static func slopeQuad() -> MLNCoordinateQuad? {
        guard let url = Bundle.main.url(forResource: "slope", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let q = try? JSONDecoder().decode([String: Double].self, from: d),
              let n = q["north"], let s = q["south"], let w = q["west"], let e = q["east"] else { return nil }
        return MLNCoordinateQuad(
            topLeft: CLLocationCoordinate2D(latitude: n, longitude: w),
            bottomLeft: CLLocationCoordinate2D(latitude: s, longitude: w),
            bottomRight: CLLocationCoordinate2D(latitude: s, longitude: e),
            topRight: CLLocationCoordinate2D(latitude: n, longitude: e))
    }

    /// Label shown only from zoom `z` (name, optionally with a smaller elevation line).
    /// `early` shows just the names of high peaks a bit sooner (e.g. ≥ 2400 m from z12).
    private static func label(from z: Double, withEle: Bool, early: (Double, Double)? = nil) -> NSExpression {
        let none: [String: Any] = [:]
        let empty: [Any] = ["format", "", none]
        let nameOnly: [Any] = ["format", MapStyle.placeName, none]
        let full: Any = withEle
            ? ["case", ["has", "eleT"],
               ["format", MapStyle.placeName, none, "\n", none, ["get", "eleT"], ["font-scale": 0.82, "text-font": ["literal", ["Alegreya-Italic"]]]],
               nameOnly] as [Any]
            : nameOnly
        var step: [Any] = ["step", ["zoom"], empty]
        if let (ez, minEle) = early {
            step += [ez, ["case", [">=", ["coalesce", ["get", "ele"], 0], minEle], nameOnly, empty] as [Any]]
        }
        step += [z, full]
        return NSExpression(mglJSONObject: step)
    }

    private static func interp(_ stops: [(Double, Double)]) -> NSExpression {
        var arr: [Any] = ["interpolate", ["linear"], ["zoom"]]
        for (z, v) in stops { arr += [z, v] }
        return NSExpression(mglJSONObject: arr)
    }

    private static func round(_ l: MLNLineStyleLayer) {
        l.lineJoin = NSExpression(forConstantValue: "round")
        l.lineCap = NSExpression(forConstantValue: "round")
    }

    private static func line(_ id: String, _ src: MLNSource, color: UIColor, width: [(Double, Double)]) -> MLNLineStyleLayer {
        let l = MLNLineStyleLayer(identifier: id, source: src)
        l.lineColor = NSExpression(forConstantValue: color)
        l.lineWidth = interp(width)
        round(l)
        return l
    }

    private static func symbol(_ id: String, _ src: MLNSource, types: [String], minZoom: Float, font: String, textColor: UIColor, size: [(Double, Double)]) -> MLNSymbolStyleLayer {
        let l = MLNSymbolStyleLayer(identifier: id, source: src)
        l.predicate = types.count == 1 ? NSPredicate(format: "type == %@", types[0]) : NSPredicate(format: "type IN %@", types)
        l.minimumZoomLevel = minZoom
        l.iconImageName = NSExpression(forKeyPath: "type")
        l.text = NSExpression(mglJSONObject: MapStyle.placeName)
        l.textFontNames = NSExpression(forConstantValue: [font])
        l.textFontSize = interp(size)
        l.textColor = NSExpression(forConstantValue: textColor)
        l.textHaloColor = NSExpression(forConstantValue: UIColor(0xF8F7F3, alpha: 0.9))
        l.textHaloWidth = NSExpression(forConstantValue: 1.3)
        l.textHaloBlur = NSExpression(forConstantValue: 0.3)
        l.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 0.55)))
        l.textAnchor = NSExpression(forConstantValue: "top")
        l.textOptional = NSExpression(forConstantValue: true)
        l.maximumTextWidth = NSExpression(forConstantValue: 8)
        l.textLineHeight = NSExpression(forConstantValue: 1.1)
        return l
    }
}
