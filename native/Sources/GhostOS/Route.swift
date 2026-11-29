// Navigation (0.26.0, redone 0.27.0).
//   Plan on the PHONE (Route tab: the whole route on a map, alternatives, long-press = "via" pin, Walk / Car / Bike /
//   BKK, Start on glasses) or quickly on the GLASSES (Apps → Route, or Ghost: "take me to Deák tér by metro").
//   WALK / CAR: Apple Maps (MKDirections; alternatives; via pins = one route per part, joined).
//   BKK / BIKE: the official BKK FUTÁR trip planner (Taki's key in the Keychain; mode TRANSIT,WALK or BICYCLE).
//   Google / the Apple Maps app can't be used: neither gives another app the route.
//   Lens (Taki's layout): top left empty (see the road) · top right: rotating street minimap (OpenStreetMap streets,
//   heading-up, GTA-radar style) with km left / arrival / clock under it · bottom left: the turn ARROW + distance.
//   Apple gives no turn type, only a sentence: the arrow comes from the road's angle at the turn (+ words like
//   "roundabout" / "exit"). BKK gives the exact turn type.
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

/// What the arrow shows.
enum NavTurn: Equatable {
    case straight, slightLeft, left, sharpLeft, slightRight, right, sharpRight, uturn, keepLeft, keepRight
    case roundabout(Int?)
    case arrive
    case board(String)
    case alight
}

/// One instruction at a point: the arrow, the street, and the place where it happens (reaching it = the next step).
struct NavStep: Equatable {
    var text: String
    var street: String
    var lat: Double
    var lon: Double
    var radius: Double = 25
    var turn: NavTurn = .straight
    /// Shown instead of the distance (e.g. "M2  14:08").
    var big: String? = nil
    var location: CLLocation { CLLocation(latitude: lat, longitude: lon) }
}

/// One way to get there (an Apple route, or a BKK trip).
struct RouteCandidate: Identifiable {
    let id = UUID()
    var mode: Navigator.Mode
    var title: String
    var seconds: Double
    var meters: Double
    var steps: [NavStep]
    var path: [CLLocationCoordinate2D]
    var end: Date?
    /// One line for lists: "18 MIN · 7.2 KM · via Andrássy út" / "14:03–14:31  28 MIN  M2 › TRAM 4".
    var summary: String
}

@MainActor
final class Navigator: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Mode: String { case walk, transit, bike, drive }

    var onChange: () -> Void = {}
    var log: (String) -> Void = { _ in }
    private let manager = CLLocationManager()
    @Published private(set) var location: CLLocation?

    // planning state (glasses screens + phone planner)
    @Published var query = ""
    @Published var results: [RoutePlace] = []
    @Published var options: [RouteCandidate] = []
    @Published var busy = false
    @Published var error: String?
    @Published var destination: RoutePlace?

    // the running route
    @Published private(set) var mode: Mode = .walk
    @Published private(set) var steps: [NavStep] = []
    @Published var stepIndex = 0
    private(set) var path: [CLLocationCoordinate2D] = []
    private(set) var arrival: Date?
    private(set) var arrived = false
    var running: Bool { !steps.isEmpty }
    /// Direction of travel (degrees from north), from GPS course while moving.
    private(set) var heading: Double = 0

    static var bkkKey: String {
        get { Keychain.get("bkk") ?? "" }
        set { Keychain.set("bkk", newValue) }
    }

    private(set) var recent: [RoutePlace] = {
        guard let d = UserDefaults.standard.data(forKey: "routeRecent") else { return [] }
        return (try? JSONDecoder().decode([RoutePlace].self, from: d)) ?? []
    }()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 3
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        // standing still sends no GPS updates, so check every 30 s whether anything still needs the GPS
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.stopLocationIfIdle() }
        }
    }

    // MARK: location

    /// GPS only while it's needed (0.28.3: it used to run all day from app start, the iPhone showed a route the whole time):
    /// planning (search / route list / the Route tab) = 2 minutes, foreground only; a running route = background too,
    /// until you end it or ~1 minute after you arrived.
    private var planningUntil = Date.distantPast

    func startLocation() {
        planningUntil = Date().addingTimeInterval(120)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        let allowed = manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
        let background = running && !arrived && allowed
        manager.allowsBackgroundLocationUpdates = background   // UIBackgroundModes: location (only during a route)
        manager.showsBackgroundLocationIndicator = background
        manager.startUpdatingLocation()
    }

    func stopLocation() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
    }

    /// Nothing needs the GPS any more → off.
    private func stopLocationIfIdle() {
        let routeNeedsIt = running && (!arrived || Date().timeIntervalSince(arrivedAt ?? Date()) < 60)
        if !routeNeedsIt && Date() > planningUntil { stopLocation() }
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
            } else if (status == .authorizedWhenInUse || status == .authorizedAlways),
                      self.running || Date() < self.planningUntil {
                self.startLocation()   // only if something is waiting for it (NOT at every app start)
            }
        }
    }

    private var lastDraw = Date.distantPast
    private var arrivedAt: Date?
    private var nearBoard = false
    /// Off the route → a new route from where you are (walk / car / bike; not BKK).
    @Published private(set) var rerouting = false
    private var offSince: Date?
    private var lastReroute = Date.distantPast

    private func moved(to l: CLLocation) {
        location = l
        if l.course >= 0, l.speed > 0.7 { heading = l.course }   // standing still: keep the last direction
        if running { ensureStreets() }
        guard running, !arrived else { stopLocationIfIdle(); return }
        var advanced = false
        while stepIndex < steps.count {
            let s = steps[stepIndex]
            let d = l.distance(from: s.location)
            let reached: Bool
            if case .board = s.turn {
                // waiting at the stop shows "take M2"; it moves on once you've left the stop (you're on board)
                if d < 80 { nearBoard = true }
                reached = nearBoard && d > 200
            } else {
                reached = d < max(s.radius, min(l.horizontalAccuracy, 50))
            }
            guard reached else { break }
            if stepIndex == steps.count - 1 { arrived = true; arrivedAt = Date(); break }
            stepIndex += 1
            nearBoard = false
            advanced = true
        }
        checkOffRoute(l)
        stopLocationIfIdle()
        if advanced || arrived || Date().timeIntervalSince(lastDraw) > 2 {
            lastDraw = Date()
            onChange()
        }
    }

    /// How far you are from the route line (metres).
    private func offRouteDistance(_ l: CLLocation) -> Double {
        guard path.count > 1 else { return 0 }
        let c = l.coordinate
        let k = cos(c.latitude * .pi / 180)
        func xy(_ p: CLLocationCoordinate2D) -> (Double, Double) {
            ((p.longitude - c.longitude) * 111_320 * k, (p.latitude - c.latitude) * 110_540)
        }
        var best = Double.greatestFiniteMagnitude
        var a = xy(path[0])
        for p in path.dropFirst() {
            let b = xy(p)
            let dx = b.0 - a.0, dy = b.1 - a.1
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(a.0 * dx + a.1 * dy) / len2)) : 0
            let px = a.0 + t * dx, py = a.1 + t * dy
            best = min(best, (px * px + py * py).squareRoot())
            a = b
        }
        return best
    }

    /// Off the line for 6 s (and not just a bad GPS fix) → plan again from here, at most every 20 s.
    private func checkOffRoute(_ l: CLLocation) {
        guard running, !arrived, !rerouting, mode != .transit, let dest = destination,
              l.horizontalAccuracy >= 0, l.horizontalAccuracy < 65 else { return }
        let limit = min(100, max(mode == .drive ? 50 : 35, l.horizontalAccuracy * 1.5))
        guard offRouteDistance(l) > limit else { offSince = nil; return }
        if offSince == nil { offSince = Date() }
        guard let since = offSince, Date().timeIntervalSince(since) > 6, Date().timeIntervalSince(lastReroute) > 20 else { return }
        offSince = nil
        lastReroute = Date()
        rerouting = true
        log("route: off the route (\(Int(offRouteDistance(l))) m), planning again")
        onChange()
        let m = mode
        Task {
            var c: RouteCandidate?
            if m == .bike {
                await planTransit(to: dest, bike: true)
                c = options.first
            } else {
                c = await appleCandidates(to: dest, drive: m == .drive, extras: false).first
            }
            rerouting = false
            if let c, running {
                start(c, to: dest, rerouted: true)
                log("route: new route, \(c.summary)")
            } else {
                log("route: replanning failed: \(error ?? "no route")")
                onChange()
            }
        }
    }

    var distanceToStep: Double? {
        guard let l = location, running, stepIndex < steps.count else { return nil }
        return l.distance(from: steps[stepIndex].location)
    }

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

    // MARK: WALK / CAR (Apple Maps): alternatives, or one route through the via pins

    /// Ways to `p` (walk / car). No via pins: up to 3 alternatives. Via pins: one route through them (part by part).
    /// `origin` nil = from where you are now (the phone's location).
    func appleCandidates(to p: RoutePlace, via: [CLLocationCoordinate2D] = [], drive: Bool, origin: RoutePlace? = nil,
                         extras: Bool = true) async -> [RouteCandidate] {
        let src: MKMapItem = origin.map { MKMapItem(placemark: MKPlacemark(coordinate: $0.coordinate)) } ?? .forCurrentLocation()
        error = nil
        busy = true
        startLocation()
        onChange()
        defer { busy = false; onChange() }
        func request(_ from: MKMapItem, _ to: CLLocationCoordinate2D, alternates: Bool) async throws -> [MKRoute] {
            let req = MKDirections.Request()
            req.source = from
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
            req.transportType = drive ? .automobile : .walking
            req.requestsAlternateRoutes = alternates
            return try await MKDirections(request: req).calculate().routes
        }
        let mode: Mode = drive ? .drive : .walk
        do {
            if via.isEmpty {
                let routes = try await request(src, p.coordinate, alternates: true)
                guard let best = routes.first else { throw GhostError("No route found.") }
                var list = routes.prefix(3).map { candidate([$0], mode: mode, to: p, title: $0.name.isEmpty ? "" : "via " + $0.name) }
                // Apple often gives only one (walking especially): make alternatives through a point left / right of
                // the middle of the trip; keep the ones that are really different and not much longer.
                // WALK only: for a car, a forced point beside the road made detours off the motorway and turn-backs.
                if extras, list.count < 3, !drive, best.polyline.pointCount > 1 {
                    let a = best.polyline.points()[0].coordinate
                    let mid = CLLocationCoordinate2D(latitude: (a.latitude + p.lat) / 2, longitude: (a.longitude + p.lon) / 2)
                    let off = min(3000, max(250, best.distance * 0.18))
                    let dir = Self.bearing(a, p.coordinate)
                    for side in [-90.0, 90.0] where list.count < 3 {
                        let v = Self.offset(mid, bearing: dir + side, metres: off)
                        guard let r1 = try? await request(src, v, alternates: false).first,
                              let r2 = try? await request(MKMapItem(placemark: MKPlacemark(coordinate: v)), p.coordinate, alternates: false).first
                        else { continue }
                        let name = !r1.name.isEmpty ? r1.name : r2.name
                        let c = candidate([r1, r2], mode: mode, to: p, title: (name.isEmpty ? "other way" : "via " + name) + " (extra)")
                        let similar = list.contains { abs($0.meters - c.meters) < $0.meters * 0.04 && abs($0.seconds - c.seconds) < $0.seconds * 0.04 }
                        if !similar, c.seconds < best.expectedTravelTime * 1.4 { list.append(c) }
                    }
                }
                return list
            }
            var parts: [MKRoute] = []
            var from = src
            for c in via + [p.coordinate] {
                guard let r = try await request(from, c, alternates: false).first else { throw GhostError("No route through that pin.") }
                parts.append(r)
                from = MKMapItem(placemark: MKPlacemark(coordinate: c))
            }
            return [candidate(parts, mode: mode, to: p, title: "via \(via.count) pin\(via.count > 1 ? "s" : "")")]
        } catch {
            self.error = "Route failed: " + error.localizedDescription
            return []
        }
    }

    /// The glasses' quick way: the first Apple route, started at once.
    func startApple(to p: RoutePlace, drive: Bool) async {
        if let c = await appleCandidates(to: p, drive: drive).first { start(c, to: p) }
    }

    private func candidate(_ parts: [MKRoute], mode: Mode, to p: RoutePlace, title: String) -> RouteCandidate {
        let all = parts.flatMap(\.steps)
        var list: [NavStep] = []
        var prevLine: MKPolyline?
        for s in all {
            defer { prevLine = s.polyline }
            guard !s.instructions.isEmpty, s.polyline.pointCount > 0 else { continue }
            let start = s.polyline.points()[0].coordinate
            let turn = Self.classify(text: s.instructions, before: prevLine, after: s.polyline)
            list.append(NavStep(text: s.instructions, street: Self.street(from: s.instructions), lat: start.latitude,
                                lon: start.longitude, radius: mode == .drive ? 35 : 18, turn: turn))
        }
        list.append(NavStep(text: "Arrive: " + p.name, street: p.name, lat: p.lat, lon: p.lon, radius: mode == .drive ? 40 : 20, turn: .arrive))
        let path = parts.flatMap { r in (0 ..< r.polyline.pointCount).map { r.polyline.points()[$0].coordinate } }
        let secs = parts.reduce(0) { $0 + $1.expectedTravelTime }
        let metres = parts.reduce(0) { $0 + $1.distance }
        let summary = "\(Int((secs / 60).rounded())) MIN · " + Self.km(metres) + (title.isEmpty ? "" : " · " + title)
        return RouteCandidate(mode: mode, title: title, seconds: secs, meters: metres, steps: list, path: path,
                              end: Date().addingTimeInterval(secs), summary: summary)
    }

    static func km(_ m: Double) -> String { m < 1000 ? "\(Int(m / 10) * 10) M" : String(format: "%.1f KM", m / 1000) }

    /// "Turn right onto Andrássy út" → "Andrássy út" (else the whole sentence).
    private static func street(from s: String) -> String {
        for key in [" onto ", " on ", " toward ", " to "] {
            if let r = s.range(of: key, options: .backwards) { return String(s[r.upperBound...]) }
        }
        return s
    }

    /// The point `metres` away from `c` in direction `bearing` (degrees from north).
    private static func offset(_ c: CLLocationCoordinate2D, bearing: Double, metres: Double) -> CLLocationCoordinate2D {
        let b = bearing * .pi / 180
        return CLLocationCoordinate2D(latitude: c.latitude + metres * cos(b) / 110_540,
                                      longitude: c.longitude + metres * sin(b) / (111_320 * cos(c.latitude * .pi / 180)))
    }

    private static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let la1 = a.latitude * .pi / 180, la2 = b.latitude * .pi / 180
        let dl = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dl) * cos(la2)
        let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dl)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The arrow for an Apple step: words for roundabouts / keep left-right / U-turns (English + Hungarian), otherwise
    /// the angle between the road before the turn and after it.
    private static func classify(text: String, before: MKPolyline?, after: MKPolyline) -> NavTurn {
        let t = text.lowercased()
        if t.contains("roundabout") || t.contains("körforgalom") || t.contains("rotary") {
            let n = t.range(of: "\\d+", options: .regularExpression).flatMap { Int(t[$0]) }
            return .roundabout(n)
        }
        if t.contains("u-turn") || t.contains("megfordul") { return .uturn }
        if t.contains("keep left") || t.contains("stay left") || t.contains("tartson balra") { return .keepLeft }
        if t.contains("keep right") || t.contains("stay right") || t.contains("tartson jobbra") { return .keepRight }
        guard let before, before.pointCount > 1, after.pointCount > 1 else { return .straight }
        let bp = before.points(), ap = after.points()
        let corner = ap[0].coordinate
        let cornerLoc = CLLocation(latitude: corner.latitude, longitude: corner.longitude)
        // a point ~20 m before the corner and ~20 m after it (short segments make bad angles)
        var inPt = bp[0].coordinate
        for i in stride(from: before.pointCount - 2, through: 0, by: -1) {
            inPt = bp[i].coordinate
            if cornerLoc.distance(from: CLLocation(latitude: inPt.latitude, longitude: inPt.longitude)) > 20 { break }
        }
        var outPt = ap[after.pointCount - 1].coordinate
        for i in 1 ..< after.pointCount {
            outPt = ap[i].coordinate
            if cornerLoc.distance(from: CLLocation(latitude: outPt.latitude, longitude: outPt.longitude)) > 20 { break }
        }
        var d = bearing(corner, outPt) - bearing(inPt, corner)
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        switch abs(d) {
        case ..<20: return .straight
        case ..<50: return d > 0 ? .slightRight : .slightLeft
        case ..<130: return d > 0 ? .right : .left
        case ..<165: return d > 0 ? .sharpRight : .sharpLeft
        default: return .uturn
        }
    }

    // MARK: BKK (FUTÁR trip planner): public transport, or bike

    /// `origin` nil = from where you are now.
    func planTransit(to p: RoutePlace, bike: Bool = false, origin: RoutePlace? = nil) async {
        error = nil
        options = []
        busy = true
        startLocation()
        onChange()
        defer { busy = false; onChange() }
        let key = Self.bkkKey
        guard !key.isEmpty else { error = "Add your BKK API key: phone → Settings → BKK."; return }
        let start: CLLocationCoordinate2D, startName: String
        if let o = origin {
            start = o.coordinate
            startName = o.name
        } else {
            guard let here = await currentLocation() else { error = "No location yet (allow Location for GhostProject)."; return }
            start = here.coordinate
            startName = "Here"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        let now = Date()
        var c = URLComponents(string: "https://futar.bkk.hu/api/query/v1/ws/otp/api/where/plan-trip.json")!
        c.queryItems = [
            .init(name: "fromPlace", value: "\(startName)::\(start.latitude),\(start.longitude)"),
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

    func startTransit(_ o: RouteCandidate, to p: RoutePlace) { start(o, to: p) }

    private func currentLocation() async -> CLLocation? {
        for _ in 0 ..< 20 {
            if let l = location { return l }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return location
    }

    static func parsePlan(_ data: Data, to p: RoutePlace, bike: Bool = false) throws -> [RouteCandidate] {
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
            var metres = 0.0
            for (li, leg) in legs.enumerated() {
                let mode = leg["mode"] as? String ?? "WALK"
                let from = leg["from"] as? [String: Any] ?? [:]
                let to = leg["to"] as? [String: Any] ?? [:]
                let toName = to["name"] as? String ?? p.name
                metres += num(leg["distance"])
                if let g = (leg["legGeometry"] as? [String: Any])?["points"] as? String { path += decodePolyline(g) }
                let last = li == legs.count - 1
                if mode == "WALK" || mode == "BICYCLE" {
                    // each street step happens AT its own point (its turn), then the leg ends at `to`
                    for (i, s) in (leg["steps"] as? [[String: Any]] ?? []).enumerated() where i > 0 {
                        let street = (s["bogusName"] as? Bool == true ? nil : s["streetName"] as? String) ?? "the path"
                        let turn = direction(s["relativeDirection"] as? String)
                        steps.append(NavStep(text: street, street: street, lat: num(s["lat"]), lon: num(s["lon"]), radius: 18, turn: turn))
                    }
                    steps.append(NavStep(text: (last ? "Arrive: " : "To the stop: ") + toName, street: toName,
                                         lat: num(to["lat"]), lon: num(to["lon"]), radius: 25, turn: last ? .arrive : .straight))
                } else {
                    let line = lineName(mode, leg["routeShortName"] as? String)
                    lines.append(line)
                    let head = leg["headsign"] as? String ?? ""
                    let dep = date(leg["startTime"]) ?? date(from["departure"])
                    let delay = Int(num(leg["departureDelay"]) / 60)
                    let when = dep.map { tf.string(from: $0) } ?? ""
                    steps.append(NavStep(text: "Take \(line) → \(head)", street: "→ " + head + (delay > 0 ? "  (+\(delay) min)" : ""),
                                         lat: num(from["lat"]), lon: num(from["lon"]), radius: 60, turn: .board(line),
                                         big: line + (when.isEmpty ? "" : "  " + when)))
                    let stops = (leg["intermediateStops"] as? [Any])?.count
                    let arr = date(leg["endTime"]).map { tf.string(from: $0) } ?? ""
                    steps.append(NavStep(text: "Get off at \(toName)", street: toName, lat: num(to["lat"]), lon: num(to["lon"]),
                                         radius: 120, turn: .alight,
                                         big: (stops.map { "\($0 + 1) STOPS" } ?? "GET OFF") + (arr.isEmpty ? "" : "  " + arr)))
                }
            }
            if steps.isEmpty { steps = [NavStep(text: "Go to " + p.name, street: p.name, lat: p.lat, lon: p.lon, turn: .arrive)] }
            let start = date(it["startTime"]) ?? Date()
            let end = date(it["endTime"]) ?? start.addingTimeInterval(num(it["duration"]))
            let mins = Int((end.timeIntervalSince(start) / 60).rounded())
            let summary = "\(tf.string(from: start))–\(tf.string(from: end))  \(mins) MIN  "
                + (lines.isEmpty ? (bike ? "BIKE " + km(metres) : "WALK") : lines.joined(separator: " › "))
            return RouteCandidate(mode: bike ? .bike : .transit, title: lines.joined(separator: " › "),
                                  seconds: end.timeIntervalSince(start), meters: metres, steps: steps, path: path,
                                  end: end, summary: summary)
        }
    }

    private static func num(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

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

    private static func direction(_ d: String?) -> NavTurn {
        switch d ?? "" {
        case "LEFT": return .left
        case "HARD_LEFT": return .sharpLeft
        case "SLIGHTLY_LEFT": return .slightLeft
        case "RIGHT": return .right
        case "HARD_RIGHT": return .sharpRight
        case "SLIGHTLY_RIGHT": return .slightRight
        case "UTURN_LEFT", "UTURN_RIGHT": return .uturn
        case "CIRCLE_CLOCKWISE", "CIRCLE_COUNTERCLOCKWISE": return .roundabout(nil)
        default: return .straight
        }
    }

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

    /// `rerouted`: a new route for the same trip (keeps the streets already downloaded).
    func start(_ c: RouteCandidate, to p: RoutePlace, rerouted: Bool = false) {
        mode = c.mode
        destination = p
        steps = c.steps
        path = c.path
        arrival = c.end
        arrived = false
        stepIndex = 0
        nearBoard = false
        if let l = location {   // skip steps you're already past (e.g. the first corner while standing at it)
            while stepIndex < steps.count - 1, l.distance(from: steps[stepIndex].location) < steps[stepIndex].radius,
                  { if case .board = steps[stepIndex].turn { return false } else { return true } }() {
                stepIndex += 1
            }
        }
        if path.count > 1 { heading = Self.bearing(path[0], path[min(path.count - 1, 3)]) }
        if !rerouted { remember(p) }
        mapAt = nil
        routeSerial += 1
        offSince = nil
        if !rerouted { streets = []; streetIDs = [] }
        streetsDone = []
        streetsTried = .distantPast
        startLocation()
        ensureStreets()
        onChange()
    }

    func stop() {
        rerouting = false
        offSince = nil
        steps = []
        path = []
        arrival = nil
        arrived = false
        arrivedAt = nil
        options = []
        stopLocation()
        onChange()
    }

    // MARK: streets for the minimap (OpenStreetMap through the public Overpass API; only your position is sent)

    private struct Street { var pts: [CLLocationCoordinate2D]; var rank: Int }
    private var streetIDs = Set<Int>()   // OSM way ids already drawn (a new route after a detour reuses them)
    private var streets: [Street] = []
    private var routeSerial = 0
    private var streetsRoute = -1
    private var streetsLoading = false
    private var streetsTried = Date.distantPast
    private var streetsDone = Set<Int>()   // pieces of the current route already downloaded

    /// The streets along the whole route, downloaded when it starts, in pieces of ~2 km (nearest first, so the map
    /// near you fills in after ~10 s instead of one huge request that can time out). Each piece tries the servers in
    /// turn; a failed piece is retried after a minute. Everything is written to the log.
    private func ensureStreets() {
        guard running, !streetsLoading, streetsRoute != routeSerial, path.count > 1,
              Date().timeIntervalSince(streetsTried) > 60 else { return }
        streetsLoading = true
        streetsTried = Date()
        let serial = routeSerial
        var pieces: [[CLLocationCoordinate2D]] = [[path[0]]]
        var run = 0.0
        for i in 1..<path.count {
            run += CLLocation(latitude: path[i - 1].latitude, longitude: path[i - 1].longitude)
                .distance(from: CLLocation(latitude: path[i].latitude, longitude: path[i].longitude))
            pieces[pieces.count - 1].append(path[i])
            if run > 2000, i < path.count - 1 { pieces.append([path[i]]); run = 0 }
        }
        let todo = pieces.indices.filter { !streetsDone.contains($0) }
        let foot = mode != .drive
        let types = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|motorway_link|trunk_link|primary_link|secondary_link"
            + (foot ? "|pedestrian|footway|cycleway|path|steps" : "")
        Task {
            defer { streetsLoading = false }
            for idx in todo {
                let piece = pieces[idx]
                let every = max(1, piece.count / 25)
                var pts = stride(from: 0, to: piece.count, by: every).map { piece[$0] }
                if let last = piece.last { pts.append(last) }
                let line = pts.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ",")
                let q = "[out:json][timeout:50];way(around:\(foot ? 300 : 350),\(line))[\"highway\"~\"^(\(types))$\"];out tags geom;"
                var got = false
                for server in ["https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass-api.de/api/interpreter",
                               "https://overpass.kumi.systems/api/interpreter"] {
                    let t0 = Date()
                    var req = URLRequest(url: URL(string: server)!, timeoutInterval: 60)
                    req.httpMethod = "POST"
                    req.setValue("GhostProject (personal smart-glasses navigation)", forHTTPHeaderField: "User-Agent")
                    req.httpBody = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).data(using: .utf8)
                    let host = URL(string: server)?.host ?? server
                    do {
                        let (data, resp) = try await URLSession.shared.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let els = root["elements"] as? [[String: Any]] else {
                            log("streets: piece \(idx + 1)/\(pieces.count) \(host) HTTP \(code), \(data.count) B, \(Int(Date().timeIntervalSince(t0))) s")
                            continue
                        }
                        guard serial == routeSerial else { return }   // another route started meanwhile
                        let new: [Street] = els.compactMap { e in
                            let hw = (e["tags"] as? [String: Any])?["highway"] as? String ?? ""
                            let pts = (e["geometry"] as? [[String: Any]] ?? []).map { CLLocationCoordinate2D(latitude: Self.num($0["lat"]), longitude: Self.num($0["lon"])) }
                            let id = (e["id"] as? NSNumber)?.intValue ?? -1
                            guard pts.count > 1, id < 0 || !streetIDs.contains(id) else { return nil }
                            if id >= 0 { streetIDs.insert(id) }
                            let rank: Int
                            switch hw {
                            case "motorway", "trunk", "primary", "motorway_link", "trunk_link", "primary_link": rank = 3
                            case "secondary", "tertiary", "secondary_link": rank = 2
                            case "residential", "unclassified", "living_street", "pedestrian": rank = 1
                            default: rank = 0
                            }
                            return Street(pts: pts, rank: rank)
                        }
                        streets += new
                        streetsDone.insert(idx)
                        log("streets: piece \(idx + 1)/\(pieces.count) \(host) \(new.count) ways, \(Int(Date().timeIntervalSince(t0))) s")
                        mapAt = nil   // redraw with the streets
                        onChange()
                        got = true
                        break
                    } catch {
                        log("streets: piece \(idx + 1)/\(pieces.count) \(host) failed after \(Int(Date().timeIntervalSince(t0))) s: \(error.localizedDescription)")
                    }
                }
                if !got { log("streets: piece \(idx + 1) failed on every server, retry in 1 min"); return }
            }
            if serial == routeSerial { streetsRoute = serial }
        }
    }

    // MARK: minimap: heading-up (rotates with your direction), streets grey, the route bright, you as an arrow

    private var mapAt: (date: Date, loc: CLLocation?, heading: Double, step: Int, key: String)?

    /// A new picture at most every 4 s, and only when you moved ~8 m, turned ~12° or the step changed.
    func minimapKey() -> String {
        let l = location
        if let m = mapAt {
            let movedFar = (l.map { m.loc?.distance(from: $0) ?? 999 } ?? 0) >= 8
            var dh = abs(m.heading - heading).truncatingRemainder(dividingBy: 360)
            if dh > 180 { dh = 360 - dh }
            if Date().timeIntervalSince(m.date) < 4 || (!movedFar && dh < 12 && m.step == stepIndex) { return m.key }
        }
        let key = "map:\(stepIndex):\(Int(Date().timeIntervalSince1970))"
        mapAt = (Date(), l, heading, stepIndex, key)
        return key
    }

    func minimap(w: Int, h: Int) -> String {
        let center = mapAt?.loc?.coordinate ?? location?.coordinate ?? path.first ?? CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402)
        let mpp = mode == .drive ? 5.0 : 2.5   // metres per pixel
        let k = cos(center.latitude * .pi / 180)
        let th = (mapAt?.heading ?? heading) * .pi / 180
        let cx = CGFloat(w) / 2, cy = CGFloat(h) * 0.68   // you: a bit below the middle (more road ahead)
        func pt(_ c: CLLocationCoordinate2D) -> CGPoint {
            let dx = (c.longitude - center.longitude) * 111_320 * k / mpp
            let dy = (c.latitude - center.latitude) * 110_540 / mpp
            let x = dx * cos(th) - dy * sin(th)
            let y = dx * sin(th) + dy * cos(th)
            return CGPoint(x: cx + CGFloat(x), y: cy - CGFloat(y))
        }
        func line(_ pts: [CLLocationCoordinate2D], _ ctx: CGContext) {
            guard pts.count > 1 else { return }
            ctx.move(to: pt(pts[0]))
            for c in pts.dropFirst() { ctx.addLine(to: pt(c)) }
            ctx.strokePath()
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
            let ctx = r.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for s in streets.sorted(by: { $0.rank < $1.rank }) {
                UIColor(white: [0.45, 0.6, 0.7, 0.75][s.rank], alpha: 1).setStroke()   // 4-bit lens: thin dim lines vanished
                ctx.setLineWidth([2, 3, 4, 5][s.rank])
                line(s.pts, ctx)
            }
            UIColor.black.setStroke()   // dark edge so the route stands out over the streets
            ctx.setLineWidth(10)
            line(Array(path), ctx)
            UIColor.white.setStroke()
            ctx.setLineWidth(6)
            line(Array(path), ctx)
            if stepIndex < steps.count {
                let p = pt(steps[stepIndex].location.coordinate)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
            }
            // you: an arrow pointing up (the direction you're going)
            let me = UIBezierPath()
            me.move(to: CGPoint(x: cx, y: cy - 9))
            me.addLine(to: CGPoint(x: cx + 7, y: cy + 7))
            me.addLine(to: CGPoint(x: cx, y: cy + 3))
            me.addLine(to: CGPoint(x: cx - 7, y: cy + 7))
            me.close()
            UIColor.black.setStroke()
            me.lineWidth = 3
            me.stroke()
            UIColor.white.setFill()
            me.fill()
            UIColor.white.setStroke()
            ctx.setLineWidth(1)
            ctx.stroke(CGRect(x: 0.5, y: 0.5, width: CGFloat(w) - 1, height: CGFloat(h) - 1))
        }
        return img.pngData()?.base64EncodedString() ?? ""
    }

    // MARK: the turn arrow (bottom left of the lens)

    static func turnIcon(_ t: NavTurn, w: Int, h: Int) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let W = CGFloat(w), H = CGFloat(h)
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
            let ctx = r.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            UIColor.white.setStroke()
            UIColor.white.setFill()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(9)
            let base = CGPoint(x: W / 2, y: H - 8), mid = CGPoint(x: W / 2, y: H * 0.5)
            func arrow(_ pts: [CGPoint]) {
                ctx.move(to: pts[0])
                for p in pts.dropFirst() { ctx.addLine(to: p) }
                ctx.strokePath()
                let a = pts[pts.count - 2], b = pts[pts.count - 1]
                let ang = atan2(b.y - a.y, b.x - a.x)
                let len: CGFloat = 20, spread: CGFloat = .pi / 4.2
                let head = UIBezierPath()
                head.move(to: CGPoint(x: b.x + cos(ang) * 6, y: b.y + sin(ang) * 6))
                head.addLine(to: CGPoint(x: b.x - cos(ang - spread) * len, y: b.y - sin(ang - spread) * len))
                head.addLine(to: CGPoint(x: b.x - cos(ang + spread) * len, y: b.y - sin(ang + spread) * len))
                head.close()
                head.fill()
            }
            func text(_ s: String, size: CGFloat, at c: CGPoint, color: UIColor = .white) {
                let a = NSAttributedString(string: s, attributes: [.font: UIFont.boldSystemFont(ofSize: size), .foregroundColor: color])
                let sz = a.size()
                a.draw(at: CGPoint(x: c.x - sz.width / 2, y: c.y - sz.height / 2))
            }
            switch t {
            case .straight: arrow([base, CGPoint(x: W / 2, y: 14)])
            case .right: arrow([base, mid, CGPoint(x: W - 14, y: H * 0.5)])
            case .left: arrow([base, mid, CGPoint(x: 14, y: H * 0.5)])
            case .slightRight: arrow([base, CGPoint(x: W / 2, y: H * 0.58), CGPoint(x: W - 20, y: 18)])
            case .slightLeft: arrow([base, CGPoint(x: W / 2, y: H * 0.58), CGPoint(x: 20, y: 18)])
            case .sharpRight: arrow([base, CGPoint(x: W / 2, y: H * 0.3), CGPoint(x: W - 16, y: H * 0.72)])
            case .sharpLeft: arrow([base, CGPoint(x: W / 2, y: H * 0.3), CGPoint(x: 16, y: H * 0.72)])
            case .keepRight, .keepLeft:
                let right = t == .keepRight
                UIColor(white: 0.4, alpha: 1).setStroke()
                ctx.move(to: base); ctx.addLine(to: CGPoint(x: W / 2, y: 14)); ctx.strokePath()
                UIColor.white.setStroke()
                arrow([base, CGPoint(x: W / 2, y: H * 0.62), CGPoint(x: right ? W - 22 : 22, y: 22)])
            case .uturn:
                ctx.move(to: base)
                ctx.addLine(to: CGPoint(x: W * 0.62, y: H * 0.4))
                ctx.addArc(center: CGPoint(x: W * 0.42, y: H * 0.4), radius: W * 0.2, startAngle: 0, endAngle: .pi, clockwise: true)
                ctx.strokePath()
                arrow([CGPoint(x: W * 0.22, y: H * 0.4), CGPoint(x: W * 0.22, y: H * 0.72)])
            case let .roundabout(n):
                let c = CGPoint(x: W / 2, y: H * 0.45), rad = W * 0.2
                ctx.setLineWidth(7)
                ctx.strokeEllipse(in: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
                ctx.setLineWidth(9)
                ctx.move(to: base); ctx.addLine(to: CGPoint(x: c.x, y: c.y + rad)); ctx.strokePath()
                arrow([CGPoint(x: c.x + rad * 0.7, y: c.y - rad * 0.7), CGPoint(x: W - 12, y: 12)])
                if let n { text("\(n)", size: 22, at: c) }
            case .arrive:
                ctx.setLineWidth(6)
                ctx.strokeEllipse(in: CGRect(x: W / 2 - 30, y: H / 2 - 30, width: 60, height: 60))
                ctx.fillEllipse(in: CGRect(x: W / 2 - 13, y: H / 2 - 13, width: 26, height: 26))
            case let .board(line):
                let box = CGRect(x: 6, y: H * 0.2, width: W - 12, height: H * 0.6)
                UIBezierPath(roundedRect: box, cornerRadius: 12).fill()
                let label = line.replacingOccurrences(of: "TROLLEY ", with: "").replacingOccurrences(of: "TRAM ", with: "")
                    .replacingOccurrences(of: "BUS ", with: "")
                text(label, size: label.count > 3 ? 22 : 34, at: CGPoint(x: W / 2, y: H / 2), color: .black)
            case .alight:
                ctx.setLineWidth(6)
                ctx.stroke(CGRect(x: 10, y: 10, width: W - 20, height: H * 0.42))
                ctx.setLineWidth(9)
                arrow([CGPoint(x: W / 2, y: H * 0.32), CGPoint(x: W / 2, y: H - 12)])
            }
        }
        return img.pngData()?.base64EncodedString() ?? ""
    }
}
