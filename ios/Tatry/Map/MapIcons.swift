import UIKit
@preconcurrency import MapLibre

/// Renders the POI icons used by the map style.
enum MapIcons {
    static func register(in style: MLNStyle) {
        let types: [(POIType, UIColor)] = [
            (.peak, slate), (.saddle, UIColor(0x5B6170)), (.lake, UIColor(0x2A9DB0)),
            (.hut, UIColor(0xB8432F)), (.viewpoint, UIColor(0x56677A)), (.waterfall, UIColor(0x2A9FD6)),
            (.cave, UIColor(0x5B5B5B)), (.cablecar, UIColor(0x43474D)), (.station, UIColor(0x43474D)),
            (.guidepost, UIColor(0xD9A400)), (.spring, UIColor(0x2A9DB0)), (.rescue, UIColor(0xD93B3B)),
        ]
        for (type, color) in types {
            let img: UIImage
            switch type {
            case .peak: img = peak()
            case .saddle: img = saddle(fill: color)
            case .guidepost: img = dot(fill: color, diameter: 5)
            case .lake: img = dot(fill: color, diameter: 6)
            default: img = badge(symbol: type.symbol, fill: color, diameter: 13)
            }
            style.setImage(img, forName: type.rawValue)
        }
        for aid in TrailAid.allCases { style.setImage(aid.image, forName: aid.imageName) }
        for n in 1...6 { style.setImage(difficultyBadge(n), forName: "sac-\(n)") }
        style.setImage(routePoint(selected: false), forName: "wp")
        style.setImage(routePoint(selected: true), forName: "wp-sel")
        style.setImage(shapePoint(selected: false), forName: "wp-dot")
        style.setImage(shapePoint(selected: true), forName: "wp-dot-sel")
        style.setImage(grain(), forName: "pattern-grain")
        style.setImage(pattern(rock: true), forName: "pattern-rock")
        style.setImage(pattern(rock: false), forName: "pattern-scree")
    }

    /// Numbered route point (the number is drawn by the map as text on top).
    static func routePoint(selected: Bool) -> UIImage {
        let d: CGFloat = selected ? 27 : 22
        let pad: CGFloat = selected ? 4 : 1.5
        let size = CGSize(width: d + 2 * pad, height: d + 2 * pad)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = ctx.cgContext
            let r = CGRect(x: pad, y: pad, width: d, height: d)
            if selected {
                g.setFillColor(UIColor(Theme.highlightHex).withAlphaComponent(0.9).cgColor)
                g.fillEllipse(in: r.insetBy(dx: -3.5, dy: -3.5))
            }
            g.setShadow(offset: CGSize(width: 0, height: 0.6), blur: 1.5, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            g.setFillColor(UIColor.white.cgColor)
            g.fillEllipse(in: r)
            g.setShadow(offset: .zero, blur: 0, color: nil)
            g.setFillColor(UIColor(Theme.routeHex).cgColor)
            g.fillEllipse(in: r.insetBy(dx: 2, dy: 2))
        }
    }

    /// Shape point of a hand-drawn line: a small white dot with a route-coloured ring.
    static func shapePoint(selected: Bool) -> UIImage {
        let d: CGFloat = selected ? 14 : 10
        let size = CGSize(width: d + 8, height: d + 8)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = ctx.cgContext
            let r = CGRect(x: 4, y: 4, width: d, height: d)
            if selected {
                g.setFillColor(UIColor(Theme.highlightHex).withAlphaComponent(0.9).cgColor)
                g.fillEllipse(in: r.insetBy(dx: -3, dy: -3))
            }
            g.setFillColor(UIColor(Theme.routeHex).cgColor)
            g.fillEllipse(in: r)
            g.setFillColor(UIColor.white.cgColor)
            g.fillEllipse(in: r.insetBy(dx: 2.2, dy: 2.2))
        }
    }

    /// Summit marker: a small, refined dot – white with a slate ring.
    static func peak() -> UIImage {
        let d: CGFloat = 7.5
        let size = CGSize(width: d + 3, height: d + 3)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(x: 1.5, y: 1.5, width: d, height: d)
            let o = UIBezierPath(ovalIn: r.insetBy(dx: -1.2, dy: -1.2))
            UIColor.white.withAlphaComponent(0.9).setFill()
            o.fill()
            let c = UIBezierPath(ovalIn: r)
            UIColor.white.setFill()
            c.fill()
            c.lineWidth = 1.7
            slate.setStroke()
            c.stroke()
        }
    }

    static let slate = UIColor(0x3B4252)

    /// colour of the difficulty badge (SAC scale): T1–T2 slate outline on white, T3 slate, T4 charcoal,
    /// T5 red, T6 dark red
    static func difficultyColor(_ n: Int) -> UIColor {
        switch n {
        case ...2: UIColor(0x6B7380)
        case 3: UIColor(0x5D6470)
        case 4: UIColor(0x23272E)
        case 5: UIColor(0xC0392B)
        default: UIColor(0x7A1C1C)
        }
    }

    /// "T4" in a small rounded badge – the same chip style as the trail icons
    static func difficultyBadge(_ n: Int) -> UIImage {
        let size = CGSize(width: 21, height: 14)
        return UIGraphicsImageRenderer(size: CGSize(width: size.width + 2, height: size.height + 2)).image { ctx in
            let r = CGRect(origin: CGPoint(x: 1, y: 1), size: size)
            let p = UIBezierPath(roundedRect: r, cornerRadius: 4.5)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 0.4), blur: 1, color: UIColor.black.withAlphaComponent(0.25).cgColor)
            let easy = n <= 2
            (easy ? UIColor.white : difficultyColor(n)).setFill()
            p.fill()
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            p.lineWidth = 1
            (easy ? difficultyColor(n) : UIColor.white).setStroke()
            p.stroke()
            let text = NSAttributedString(string: "T\(n)", attributes: [
                .font: UIFont.systemFont(ofSize: 8.5, weight: .heavy), .foregroundColor: easy ? difficultyColor(n) : UIColor.white,
            ])
            let t = text.size()
            text.draw(at: CGPoint(x: r.midX - t.width / 2, y: r.midY - t.height / 2))
        }
    }

    /// Subtle rock texture: thousands of tiny irregular flecks, only a shade darker than the rock,
    /// mostly slanted like the grain of the granite. A seamless repeating pattern – nothing is stored.
    static func grain() -> UIImage {
        let side: CGFloat = 120
        var rng = SplitMix(seed: 2026)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { ctx in
            let c = ctx.cgContext
            for _ in 0..<950 {
                let cx = CGFloat(rng.next()) * side, cy = CGFloat(rng.next()) * side
                let len = 2.2 + CGFloat(rng.next()) * 6.0          // 2.2 … 8.2 pt long
                let wid = 0.9 + CGFloat(rng.next()) * 1.8          // 0.9 … 2.7 pt wide
                let ang = -1.05 + (CGFloat(rng.next()) - 0.5) * 0.9 // mostly slanted ≈ 60°
                let shade = 0.08 + CGFloat(rng.next()) * 0.09
                // irregular blob: 7 points around a rotated ellipse with jittered radii
                var pts: [CGPoint] = []
                for k in 0..<7 {
                    let t = CGFloat(k) / 7 * 2 * .pi
                    let jr = 0.65 + CGFloat(rng.next()) * 0.6
                    let ex = cos(t) * len / 2 * jr, ey = sin(t) * wid / 2 * jr
                    pts.append(CGPoint(x: ex * cos(ang) - ey * sin(ang), y: ex * sin(ang) + ey * cos(ang)))
                }
                UIColor(red: 0.30, green: 0.30, blue: 0.31, alpha: shade).setFill()
                for dx in [-side, 0, side] {
                    for dy in [-side, 0, side] {
                        let p = UIBezierPath()
                        p.move(to: CGPoint(x: cx + dx + pts[0].x, y: cy + dy + pts[0].y))
                        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: cx + dx + q.x, y: cy + dy + q.y)) }
                        p.close()
                        c.addPath(p.cgPath)
                        c.fillPath()
                    }
                }
            }
        }
    }

    /// Tiny repeating textures for rock ("granite grain" dashes) and scree (dots).
    static func pattern(rock: Bool) -> UIImage {
        let side: CGFloat = rock ? 36 : 28
        var rng = SplitMix(seed: rock ? 42 : 7)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            let c = ctx.cgContext
            UIColor(0x565C6B, alpha: rock ? 0.5 : 0.42).setStroke()
            UIColor(0x565C6B, alpha: 0.42).setFill()
            let n = rock ? 16 : 18
            for _ in 0..<n {
                let x = CGFloat(rng.next()) * side, y = CGFloat(rng.next()) * side
                if rock {
                    let a = CGFloat(rng.next()) * .pi
                    let len = 1.8 + CGFloat(rng.next()) * 1.6
                    c.setLineWidth(0.7)
                    c.setLineCap(.round)
                    for dx in [-side, 0, side] { for dy in [-side, 0, side] {
                        c.move(to: CGPoint(x: x + dx - cos(a) * len / 2, y: y + dy - sin(a) * len / 2))
                        c.addLine(to: CGPoint(x: x + dx + cos(a) * len / 2, y: y + dy + sin(a) * len / 2))
                    } }
                    c.strokePath()
                } else {
                    let r = 0.45 + CGFloat(rng.next()) * 0.3
                    for dx in [-side, 0, side] { for dy in [-side, 0, side] {
                        c.fillEllipse(in: CGRect(x: x + dx - r, y: y + dy - r, width: 2 * r, height: 2 * r))
                    } }
                }
            }
        }
    }

    static func saddle(fill: UIColor) -> UIImage {
        let size = CGSize(width: 12, height: 8)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 1.5, y: 2))
            p.addQuadCurve(to: CGPoint(x: 10.5, y: 2), controlPoint: CGPoint(x: 6, y: 10))
            p.lineCapStyle = .round
            p.lineWidth = 3
            UIColor.white.withAlphaComponent(0.95).setStroke()
            p.stroke()
            p.lineWidth = 1.6
            fill.setStroke()
            p.stroke()
        }
    }

    static func dot(fill: UIColor, diameter d: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: d + 3, height: d + 3)).image { _ in
            let c = UIBezierPath(ovalIn: CGRect(x: 1.5, y: 1.5, width: d, height: d))
            fill.setFill()
            c.fill()
            c.lineWidth = 1.2
            UIColor.white.setStroke()
            c.stroke()
        }
    }

    static func badge(symbol: String, fill: UIColor, diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter + 2, height: diameter + 2)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let rect = CGRect(x: 1, y: 1, width: diameter, height: diameter)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 0.5), blur: 1.2, color: UIColor.black.withAlphaComponent(0.3).cgColor)
            fill.setFill()
            UIBezierPath(ovalIn: rect).fill()
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            UIColor.white.setStroke()
            let ring = UIBezierPath(ovalIn: rect.insetBy(dx: 0.6, dy: 0.6))
            ring.lineWidth = 1
            ring.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: diameter * 0.48, weight: .semibold)
            if let s = UIImage(systemName: symbol, withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let r = CGRect(x: rect.midX - s.size.width / 2, y: rect.midY - s.size.height / 2, width: s.size.width, height: s.size.height)
                s.draw(in: r)
            }
        }
    }
}

extension UIColor {
    convenience init(_ hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Small deterministic RNG so the textures look the same on every launch.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}

/// Small icons drawn along trails: our own rounded "chips" in the app's palette.
enum TrailAid: String, CaseIterable {
    case chains, cairns, hazard, closed, closedNow, noEntry, extreme

    var imageName: String { "aid-" + rawValue }

    var title: String {
        switch self {
        case .chains: String(localized: "Zajištění – řetězy, lana")
        case .cairns: String(localized: "Značeno kamennými mužíky")
        case .hazard: String(localized: "Nebezpečí (kamení, laviny)")
        case .closed: String(localized: "Zimní uzávěra (jen když platí)")
        case .closedNow: String(localized: "Aktuálně uzavřeno správou parku")
        case .noEntry: String(localized: "Vstup zakázán / jen s vůdcem")
        case .extreme: String(localized: "Horolezecký výstup – lezení, jen pro zkušené")
        }
    }

    var image: UIImage {
        switch self {
        case .chains: Self.chip(fill: UIColor(0xE39B2D), symbol: "link")
        case .hazard: Self.chip(fill: UIColor(0xD9534F), symbol: "exclamationmark")
        case .closed: Self.chip(fill: UIColor(0x5B7FA6), symbol: "snowflake")
        case .closedNow: Self.chip(fill: UIColor(0xC2410C), symbol: "xmark")
        case .cairns: Self.cairnChip()
        case .noEntry: Self.noEntry()
        case .extreme: Self.chip(fill: UIColor(0x1F2328), symbol: "exclamationmark.2")
        }
    }

    private static func chipBase(_ fill: UIColor, _ draw: (CGRect) -> Void) -> UIImage {
        let side: CGFloat = 14
        return UIGraphicsImageRenderer(size: CGSize(width: side + 2, height: side + 2)).image { ctx in
            let r = CGRect(x: 1, y: 1, width: side, height: side)
            let p = UIBezierPath(roundedRect: r, cornerRadius: 4.5)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 0.4), blur: 1, color: UIColor.black.withAlphaComponent(0.25).cgColor)
            fill.setFill()
            p.fill()
            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            p.lineWidth = 1
            UIColor.white.setStroke()
            p.stroke()
            draw(r)
        }
    }

    private static func chip(fill: UIColor, symbol: String) -> UIImage {
        chipBase(fill) { r in
            let cfg = UIImage.SymbolConfiguration(pointSize: 7.5, weight: .bold)
            if let s = UIImage(systemName: symbol, withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                s.draw(in: CGRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height))
            }
        }
    }

    /// Three stacked stones – a Tatra cairn ("mužík").
    private static func cairnChip() -> UIImage {
        chipBase(UIColor(0x4C5466)) { r in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: r.midX - 4.2, y: r.midY + 1.6, width: 8.4, height: 3.2)).fill()
            UIBezierPath(ovalIn: CGRect(x: r.midX - 3.0, y: r.midY - 1.4, width: 6.0, height: 2.8)).fill()
            UIBezierPath(ovalIn: CGRect(x: r.midX - 1.8, y: r.midY - 4.0, width: 3.6, height: 2.4)).fill()
        }
    }

    private static func noEntry() -> UIImage {
        let d: CGFloat = 10
        return UIGraphicsImageRenderer(size: CGSize(width: d + 2, height: d + 2)).image { _ in
            let r = CGRect(x: 1, y: 1, width: d, height: d)
            let c = UIBezierPath(ovalIn: r)
            UIColor.white.withAlphaComponent(0.92).setFill()
            c.fill()
            c.lineWidth = 1.6
            UIColor(0xA0529A).setStroke()
            c.stroke()
            let l = UIBezierPath()
            l.move(to: CGPoint(x: r.minX + 2.6, y: r.maxY - 2.6))
            l.addLine(to: CGPoint(x: r.maxX - 2.6, y: r.minY + 2.6))
            l.lineWidth = 1.6
            l.stroke()
        }
    }
}
