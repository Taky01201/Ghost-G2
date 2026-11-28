// Navigation on the lens (0.26.0): Apps → Route.
//   Destination: typed on the glasses keyboard / the phone, or spoken (or Ghost: "take me to Deák tér by metro").
//   Search: Apple Maps (MKLocalSearch), near you. Google Maps can't be used: it gives other apps no route.
//   WALK / DRIVE: Apple Maps directions (MKDirections), turn by turn.
//   BKK: the official BKK FUTÁR trip planner (opendata.bkk.hu, Taki's own key in the Keychain): walk → board → ride
//        → get off, with live departure times and delays.
//   On the lens: the current step + distance (text, instant) and a small minimap picture (only the route and you,
//   north up; refreshed at most every ~10 s because pictures are slow over Bluetooth).
//   GPS: the phone's location while a route is running (also with the phone locked: background location).
import CoreLocation
import MapKit
import UIKit

struct RoutePlace: Codable, Equatable {
    var name: String
    var address: String
    var lat: Double
    var lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

/// One instruction: what to do, and the point where it is done (reaching it moves to the next step).
struct NavStep: Equatable {
    var text: String
    var lat: Double
    var lon: Double
    /// Reached when closer than this (metres). Larger for stops (GPS is poor underground).
    var radius: Double = 25
    var location: CLLocation { CLLocation(latitude: lat, longitude: lon) }
}

/// A BKK trip option.
struct TransitOption {
    var summary: String
    var start: Date
    var end: Date
    var steps: [NavStep]
    var path: [CLLocationCoordinate2D]
}

@MainActor
final class Navigator: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Mode: String { case walk, transit, drive }

    var onChange: () -> Void = {}
    private let manager = CLLocationManager()
    private(set) var location: CLLocation?

    // the screens' state
    var query = ""
    var results: [RoutePlace] = []
    var options: [TransitOption] = []
    var busy = false
    var error: String?
    var destination: RoutePlace?

    // the running route
    private(set) var mode: Mode = .walk
    private(set) var steps: [NavStep] = []
    var stepIndex = 0
    private(set) var path: [CLLocationCoordinate2D] = []
    private(set) var arrival: Date?
    private(set) var arrived = false
    var running: Bool { !steps.isEmpty }

    static var bkkKey: String {
        get { Keychain.get("bkk") ?? "" }
        set { Keychain.set("bkk", newValue) }
    }

    /// Destinations used before (newest first, max 8).
    private(set) var recent: [RoutePlace] = {
        guard let d = UserDefaults.standard.data(forKey: "routeRecent") else { return [] }
        return (try? JSONDecoder().decode([RoutePlace].self, from: d)) ?? []
    }()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: location

    /// Ask for the location (once) and start following it.
    func startLocation() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true   // UIBackgroundModes: location (Info.plist)
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stopLocation() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.moved(to: l) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .denied || status == .restricted {
                self.error = "Location is off for GhostProject (iPhone Settings → GhostProject → Location)."
                self.onChange()
            }
        }
    }

    private var lastDraw = Date.distantPast

    private func moved(to l: CLLocation) {
        location = l
        guard running, !arrived else { return }
        // reached the current step's point (or several at once) → the next step
        var advanced = false
        while stepIndex < steps.count, l.distance(from: steps[stepIndex].location) < max(steps[stepIndex].radius, l.horizontalAccuracy) {
            if stepIndex == steps.count - 1 { arrived = true; break }
            stepIndex += 1
            advanced = true
        }
        // text is fast: redraw on a step change, otherwise at most every 2 s
        if advanced || arrived || Date().timeIntervalSince(lastDraw) > 2 {
            lastDraw = Date()
            onChange()
        }
    }

    /// Metres to the current step's point.
    var distanceToStep: Double? {
        guard let l = location, running, stepIndex < steps.count else { return nil }
        return l.distance(from: steps[stepIndex].location)
    }

    /// Metres left on the route (current step's point + the rest of the steps).
    var distanceLeft: Double? {
        guard let first = distanceToStep else { return nil }
        var total = first
        var prev = steps[stepIndex].location
        for s in steps.dropFirst(stepIndex + 1) {
            total += prev.distance(from: s.location)
            prev = s.location
        }
        return total
    }

    // MARK: search

    func search(_ q: String) async {
        query = q
        results = []
        error = nil
        busy = true
        startLocation()
        onChange()
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        let center = location?.coordinate ?? CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402)   // Budapest
        req.region = MKCoordinateRegion(center: center, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        do {
            let r = try await MKLocalSearch(request: req).start()
            results = r.mapItems.prefix(12).map { item in
                let p = item.placemark
                let street = [p.thoroughfare, p.subThoroughfare].compactMap { $0 }.joined(separator: " ")
                let addr = [street, p.locality ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
                return RoutePlace(name: item.name ?? addr, address: addr, lat: p.coordinate.latitude, lon: p.coordinate.longitude)
            }
            if results.isEmpty { error = "Nothing found for \"\(q)\"." }
        } catch {
            self.error = "Search failed: " + error.localizedDescription
        }
        busy = false
        onChange()
    }

    private func remember(_ p: RoutePlace) {
        recent = [p] + recent.filter { $0.name != p.name || abs($0.lat - p.lat) > 0.0005 }
        recent = Array(recent.prefix(8))
        if let d = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(d, forKey: "routeRecent") }
    }

    // MARK: WALK / DRIVE (Apple Maps)

    func startApple(to p: RoutePlace, drive: Bool) async {
        error = nil
        busy = true
        startLocation()
        onChange()
        let req = MKDirections.Request()
        req.source = MKMapItem.forCurrentLocation()
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        req.transportType = drive ? .automobile : .walking
        do {
            let r = try await MKDirections(request: req).calculate()
            guard let route = r.routes.first else { throw GhostError("No route found.") }
            var list: [NavStep] = []
            for s in route.steps where !s.instructions.isEmpty {
                let pts = s.polyline.points()
                let end = pts[max(0, s.polyline.pointCount - 1)].coordinate
                list.append(NavStep(text: s.instructions, lat: end.latitude, lon: end.longitude, radius: drive ? 40 : 20))
            }
            if list.isEmpty { list = [NavStep(text: "Go to " + p.name, lat: p.lat, lon: p.lon)] }
            let pts = route.polyline.points()
            begin(drive ? .drive : .walk, to: p, steps: list,
                  path: (0 ..< route.polyline.pointCount).map { pts[$0].coordinate },
                  arrival: Date().addingTimeInterval(route.expectedTravelTime))
        } catch {
            self.error = "Route failed: " + error.localizedDescription
        }
        busy = false
        onChange()
    }

    // MARK: BKK (FUTÁR trip planner)

    /// BKK trip options: public transport (+ walking), or bike = BKK's bicycle routing (Apple Maps has no bike routes).
    func planTransit(to p: RoutePlace, bike: Bool = false) async {
        error = nil
        options = []
        busy = true
        startLocation()
        onChange()
        defer { busy = false; onChange() }
        let key = Self.bkkKey
        guard !key.isEmpty else { error = "Add your BKK API key: phone → Settings → BKK."; return }
        guard let here = await currentLocation() else { error = "No location yet (allow Location for GhostProject)."; return }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        let now = Date()
        var c = URLComponents(string: "https://futar.bkk.hu/api/query/v1/ws/otp/api/where/plan-trip.json")!
        c.queryItems = [
            .init(name: "fromPlace", value: "Here::\(here.coordinate.latitude),\(here.coordinate.longitude)"),
            .init(name: "toPlace", value: "\(p.name)::\(p.lat),\(p.lon)"),
            .init(name: "mode", value: bike ? "BICYCLE" : "TRANSIT,WALK"),
            .init(name: "numItineraries", value: "4"),
            .init(name: "date", value: df.string(from: now)),
            .init(name: "time", value: tf.string(from: now)),
            .init(name: "arriveBy", value: "false"),
            .init(name: "showIntermediateStops", value: "true"),
            .init(name: "includeReferences", value: "false"),
            .init(name: "appVersion", value: "ghostproject-" + ghostVersion),
            .init(name: "key", value: key),
        ]
        do {
            var req = URLRequest(url: c.url!, timeoutInterval: 30)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                throw GhostError(code == 401 || code == 403 ? "BKK refused the key (HTTP \(code)). Check it in Settings → BKK."
                                 : "BKK answered HTTP \(code).")
            }
            options = try Self.parsePlan(data, to: p, bike: bike)
            if options.isEmpty { error = "BKK found no trip." }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func startTransit(_ o: TransitOption, to p: RoutePlace) {
        begin(.transit, to: p, steps: o.steps, path: o.path, arrival: o.end)
    }

    private func currentLocation() async -> CLLocation? {
        for _ in 0 ..< 20 {   // up to 10 s for the first fix
            if let l = location { return l }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return location
    }

    static func parsePlan(_ data: Data, to p: RoutePlace, bike: Bool = false) throws -> [TransitOption] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GhostError("BKK: unreadable answer.") }
        let entry = (root["data"] as? [String: Any])?["entry"] as? [String: Any] ?? [:]
        let plan = entry["plan"] as? [String: Any] ?? entry
        let its = plan["itineraries"] as? [[String: Any]] ?? []
        if its.isEmpty, let text = root["text"] as? String, text != "OK" { throw GhostError("BKK: " + text) }
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        return its.map { it in
            let legs = it["legs"] as? [[String: Any]] ?? []
            var steps: [NavStep] = []
            var path: [CLLocationCoordinate2D] = []
            var lines: [String] = []
            for (li, leg) in legs.enumerated() {
                let mode = leg["mode"] as? String ?? "WALK"
                let from = leg["from"] as? [String: Any] ?? [:]
                let to = leg["to"] as? [String: Any] ?? [:]
                let toName = to["name"] as? String ?? p.name
                if let g = (leg["legGeometry"] as? [String: Any])?["points"] as? String { path += decodePolyline(g) }
                if mode == "WALK" || mode == "BICYCLE" {
                    let ws = leg["steps"] as? [[String: Any]] ?? []
                    for (i, s) in ws.enumerated() {
                        let street = (s["bogusName"] as? Bool == true ? nil : s["streetName"] as? String) ?? "the path"
                        let dir = direction(s["relativeDirection"] as? String, first: i == 0)
                        let target = i + 1 < ws.count ? ws[i + 1] : to
                        steps.append(NavStep(text: "\(dir) \(street)  (\(Int(num(s["distance"]))) m)",
                                             lat: num(target["lat"]), lon: num(target["lon"]), radius: 20))
                    }
                    if ws.isEmpty || li == legs.count - 1 {   // the street steps end where the leg ends; say where
                        steps.append(NavStep(text: (mode == "BICYCLE" ? "Ride to " : "Walk to ") + "\(toName)  (\(Int(num(leg["distance"]))) m)",
                                             lat: num(to["lat"]), lon: num(to["lon"]), radius: 25))
                    }
                } else {
                    let line = lineName(mode, leg["routeShortName"] as? String)
                    lines.append(line)
                    let head = leg["headsign"] as? String ?? ""
                    let dep = date(leg["startTime"]) ?? date(from["departure"])
                    let delay = Int(num(leg["departureDelay"]) / 60)
                    let stops = (leg["intermediateStops"] as? [Any])?.count
                    let when = dep.map { " at " + tf.string(from: $0) } ?? ""
                    let late = delay > 0 ? " (+\(delay) min)" : ""
                    steps.append(NavStep(text: "Take \(line) → \(head)\(when)\(late) from \(from["name"] as? String ?? "the stop")",
                                         lat: num(from["lat"]), lon: num(from["lon"]), radius: 60))
                    let arr = date(leg["endTime"]).map { " (" + tf.string(from: $0) + ")" } ?? ""
                    steps.append(NavStep(text: "Ride \(stops.map { "\($0 + 1) stops" } ?? "") · get off at \(toName)\(arr)",
                                         lat: num(to["lat"]), lon: num(to["lon"]), radius: 120))
                }
            }
            if steps.isEmpty { steps = [NavStep(text: "Go to " + p.name, lat: p.lat, lon: p.lon)] }
            let start = date(it["startTime"]) ?? Date()
            let end = date(it["endTime"]) ?? start.addingTimeInterval(num(it["duration"]))
            let mins = Int((end.timeIntervalSince(start) / 60).rounded())
            let summary = "\(tf.string(from: start))–\(tf.string(from: end))  \(mins) MIN  "
                + (lines.isEmpty ? (bike ? "BIKE" : "WALK") : lines.joined(separator: " › "))
            return TransitOption(summary: summary, start: start, end: end, steps: steps, path: path)
        }
    }

    private static func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    /// BKK times: epoch milliseconds (a number or a string), or an ISO date.
    private static func date(_ v: Any?) -> Date? {
        if let s = v as? String, s.contains("-"), let d = ISO8601DateFormatter().date(from: s) { return d }
        let ms = num(v)
        return ms > 1_000_000_000_000 ? Date(timeIntervalSince1970: ms / 1000) : ms > 1_000_000_000 ? Date(timeIntervalSince1970: ms) : nil
    }

    private static func lineName(_ mode: String, _ short: String?) -> String {
        let s = short ?? ""
        switch mode {
        case "SUBWAY": return s.isEmpty ? "METRO" : s
        case "TRAM": return "TRAM " + s
        case "BUS", "COACH": return "BUS " + s
        case "TROLLEYBUS": return "TROLLEY " + s
        case "RAIL", "SUBURBAN_RAILWAY": return s.isEmpty ? "TRAIN" : s
        case "FERRY": return "BOAT " + s
        default: return s.isEmpty ? mode : s
        }
    }

    private static func direction(_ d: String?, first: Bool) -> String {
        if first { return "Start on" }
        switch d ?? "" {
        case "LEFT", "HARD_LEFT": return "Turn left onto"
        case "SLIGHTLY_LEFT": return "Bear left onto"
        case "RIGHT", "HARD_RIGHT": return "Turn right onto"
        case "SLIGHTLY_RIGHT": return "Bear right onto"
        case "UTURN_LEFT", "UTURN_RIGHT": return "Turn around onto"
        case "CIRCLE_CLOCKWISE", "CIRCLE_COUNTERCLOCKWISE": return "Roundabout onto"
        case "ELEVATOR": return "Take the lift to"
        default: return "Continue on"
        }
    }

    /// Google encoded polyline (precision 5), as OTP sends it.
    static func decodePolyline(_ s: String) -> [CLLocationCoordinate2D] {
        var out: [CLLocationCoordinate2D] = []
        let bytes = Array(s.utf8)
        var i = 0, lat = 0, lon = 0
        func next() -> Int? {
            var result = 0, shift = 0
            while i < bytes.count {
                let b = Int(bytes[i]) - 63
                i += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }
        while i < bytes.count {
            guard let dlat = next(), let dlon = next() else { break }
            lat += dlat
            lon += dlon
            out.append(.init(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5))
        }
        return out
    }

    // MARK: running

    private func begin(_ m: Mode, to p: RoutePlace, steps list: [NavStep], path pts: [CLLocationCoordinate2D], arrival a: Date?) {
        mode = m
        destination = p
        steps = list
        path = pts
        arrival = a
        arrived = false
        stepIndex = 0
        // skip steps you're already at (e.g. "Start on ..." while standing at its end)
        if let l = location {
            while stepIndex < steps.count - 1, l.distance(from: steps[stepIndex].location) < steps[stepIndex].radius { stepIndex += 1 }
        }
        remember(p)
        mapAt = nil
        startLocation()
    }

    func stop() {
        steps = []
        path = []
        arrival = nil
        arrived = false
        options = []
        stopLocation()
    }

    // MARK: minimap (north up: the route, the next point as a ring, you as a dot; ~600 m across)

    private var mapAt: (date: Date, loc: CLLocation?, step: Int, key: String)?

    /// The picture's key changes at most every 10 s (and only when you moved ~20 m or the step changed),
    /// so the glasses get a new picture rarely.
    func minimapKey() -> String {
        let l = location
        if let m = mapAt, Date().timeIntervalSince(m.date) < 10 || (m.step == stepIndex && (l.map { m.loc?.distance(from: $0) ?? 999 } ?? 0) < 20) {
            return m.key
        }
        let key = "map:\(stepIndex):\(Int(Date().timeIntervalSince1970))"
        mapAt = (Date(), l, stepIndex, key)
        return key
    }

    func minimap(w: Int, h: Int) -> String {
        let center = mapAt?.loc?.coordinate ?? location?.coordinate ?? path.first ?? CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402)
        let mpp = 3.0   // metres per pixel
        let k = cos(center.latitude * .pi / 180)
        func pt(_ c: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(x: CGFloat((c.longitude - center.longitude) * 111_320 * k / mpp) + CGFloat(w) / 2,
                    y: CGFloat(-(c.latitude - center.latitude) * 110_540 / mpp) + CGFloat(h) / 2)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
            let ctx = r.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            UIColor.white.setStroke()
            ctx.setLineWidth(1)
            ctx.stroke(CGRect(x: 0.5, y: 0.5, width: CGFloat(w) - 1, height: CGFloat(h) - 1))
            if path.count > 1 {
                ctx.setLineWidth(3)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: pt(path[0]))
                for c in path.dropFirst() { ctx.addLine(to: pt(c)) }
                ctx.strokePath()
            }
            if stepIndex < steps.count {
                let p = pt(CLLocationCoordinate2D(latitude: steps[stepIndex].lat, longitude: steps[stepIndex].lon))
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            }
            if let me = location?.coordinate {
                let p = pt(me)
                UIColor.white.setFill()
                ctx.fillEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
                UIColor.black.setFill()
                ctx.fillEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
            }
            let n = NSAttributedString(string: "N", attributes: [.font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.white])
            n.draw(at: CGPoint(x: 4, y: 2))
        }
        return img.pngData()?.base64EncodedString() ?? ""
    }
}
