#if DEBUG
import UIKit
@preconcurrency import MapLibre

/// Smoothness measurement on the device (Debug builds only): `-demoBench` flies a fixed camera
/// script over the Tatras twice (1st pass loads tiles, 2nd pass = cached) and prints frame stats.
/// `-benchHide poi-,seg-` hides layers whose id starts with one of the prefixes (what costs how much).
@MainActor
final class MapBenchmark {
    static var active: MapBenchmark?

    private weak var map: MLNMapView?
    private var frames: [(t: CFTimeInterval, encode: Double, render: Double)] = []
    private var recording = false
    private var pass = 0

    static func startIfRequested(_ map: MLNMapView) {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demoBench"), active == nil else { return }
        if let i = args.firstIndex(of: "-benchHide"), i + 1 < args.count, let style = map.style {
            let prefixes = args[i + 1].split(separator: ",").map(String.init)
            for l in style.layers where prefixes.contains(where: { l.identifier.hasPrefix($0) }) { l.isVisible = false }
        }
        let b = MapBenchmark()
        b.map = map
        active = b
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            // a still map should not redraw at all: count frames during 3 s without any movement
            b.sampling = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                b.sampling = false
                print("BENCH still map: \(b.staticFrames) frames in 3 s, fully rendered \(b.staticFull)")
                b.runPass()
            }
        }
    }

    private var settle: [Double] = []
    private var settleFrames: [Int] = []

    /// after a move the map redraws only while tiles arrive and labels fade in – the last redraw
    /// within 3 s marks the moment the view is complete
    private var postStop: [CFTimeInterval] = []
    private var watchingStop = false
    private func waitIdle(since t0: CFTimeInterval, then: @escaping () -> Void) {
        postStop = []
        watchingStop = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.watchingStop = false
            self.settle.append(((self.postStop.last ?? t0) - t0) * 1000)
            self.settleFrames.append(self.postStop.count)
            then()
        }
    }

    private var staticFrames = 0, staticFull = 0, sampling = false
    func frame(encode: Double, render: Double, fully: Bool) {
        if sampling { staticFrames += 1; if fully { staticFull += 1 } }
        if watchingStop { postStop.append(CACurrentMediaTime()) }
        guard recording else { return }
        frames.append((CACurrentMediaTime(), encode, render))
    }

    private typealias Step = (lat: Double, lon: Double, zoom: Double, seconds: Double)
    private let script: [Step] = [
        (49.200, 19.980, 12.0, 0.1),
        (49.230, 19.850, 12.0, 2.0),   // pan west at z12
        (49.200, 20.000, 15.0, 2.0),   // zoom in
        (49.190, 20.060, 15.0, 2.0),   // pan at z15
        (49.200, 20.030, 10.0, 2.0),   // zoom out
        (49.170, 20.150, 14.0, 2.0),   // zoom in elsewhere
        (49.150, 20.200, 14.0, 2.0),   // pan at z14
        (49.155, 20.190, 17.0, 2.0),   // zoom to detail
        (49.158, 20.205, 17.0, 2.0),   // pan at z17
        (49.200, 20.050, 11.0, 2.0),   // zoom out
    ]

    private func runPass() {
        guard let map else { return }
        pass += 1
        frames = []
        settle = []
        settleFrames = []
        var i = 0
        func next() {
            guard i < script.count else { finishPass(); return }
            let s = script[i]
            i += 1
            let cam = map.camera
            cam.centerCoordinate = CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon)
            cam.altitude = MLNAltitudeForZoomLevel(s.zoom, cam.pitch, s.lat, map.bounds.size)
            recording = true
            map.setCamera(cam, withDuration: s.seconds, animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut)) {
                // after the move: how long until every tile / label of the new view is drawn
                self.recording = false
                self.waitIdle(since: CACurrentMediaTime()) { next() }
            }
        }
        next()
    }

    private func finishPass() {
        recording = false
        let t = frames.map(\.t)
        let intervals = zip(t.dropFirst(), t).map { ($0 - $1) * 1000 }.filter { $0 < 500 }
        func p(_ a: [Double], _ q: Double) -> Double {
            guard !a.isEmpty else { return 0 }
            let s = a.sorted()
            return s[min(s.count - 1, Int(Double(s.count) * q))]
        }
        let enc = frames.map(\.encode), ren = frames.map(\.render)
        let long = intervals.filter { $0 > 25 }.count
        print(String(format: "BENCH pass %d: frames %d, fps %.1f, interval p50 %.1f p95 %.1f max %.0f ms, >25ms %d (%.1f %%), encode p50 %.1f p95 %.1f, render p50 %.1f p95 %.1f",
                     pass, frames.count, Double(frames.count) / max((t.last ?? 0) - (t.first ?? 0), 0.001),
                     p(intervals, 0.5), p(intervals, 0.95), intervals.max() ?? 0, long,
                     100 * Double(long) / Double(max(intervals.count, 1)), p(enc, 0.5), p(enc, 0.95), p(ren, 0.5), p(ren, 0.95)))
        print(String(format: "BENCH pass %d settle after stop: p50 %.0f ms, max %.0f ms, all %@", pass, p(settle, 0.5), settle.max() ?? 0,
                     zip(settle, settleFrames).map { "\(Int($0))/\($1)f" }.joined(separator: ",")))
        if pass < 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.runPass() }
        } else {
            print("BENCH done")
        }
    }
}
#endif
