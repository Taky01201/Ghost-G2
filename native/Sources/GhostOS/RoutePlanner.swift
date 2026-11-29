// The phone's Route tab (0.27.0): plan the route like in Apple Maps, then send it to the glasses.
// Search → the whole route on the map (alternatives in grey, tap one in the list to pick it) → long-press the map to
// add a "via" pin (the route goes through it; tap a pin to remove it) → Walk / Car / Bike / BKK → Start on glasses.
import MapKit
import SwiftUI

struct RouteTab: View {
    @EnvironmentObject var glasses: Glasses
    @ObservedObject var nav: Navigator
    @State private var text = ""
    @State private var place: RoutePlace?
    @State private var fromText = ""
    @State private var origin: RoutePlace?     // nil = my location (default)
    @State private var field: Field = .to      // which box the search results are for
    @State private var mode: Navigator.Mode = .walk
    @State private var vias: [CLLocationCoordinate2D] = []
    @State private var candidates: [RouteCandidate] = []
    @State private var selected = 0
    @State private var planning = false
    @State private var addingVia = false
    @State private var message = ""
    @State private var camera: MapCameraPosition = .userLocation(fallback: .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47.4979, longitude: 19.0402), latitudinalMeters: 8000, longitudinalMeters: 8000)))
    @FocusState private var focus: Field?
    private enum Field { case from, to }

    private var pinsAllowed: Bool { mode == .walk || mode == .drive }
    private var modeName: String {
        switch mode { case .walk: "WALKING"; case .drive: "CAR"; case .bike: "BIKE"; case .transit: "BKK" }
    }

    var body: some View {
        ZStack(alignment: .top) {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { i, c in
                        if i != selected { MapPolyline(coordinates: c.path).stroke(.gray.opacity(0.8), lineWidth: 6) }
                    }
                    if let c = candidates[safe: selected] { MapPolyline(coordinates: c.path).stroke(.blue, lineWidth: 7) }
                    ForEach(Array(vias.enumerated()), id: \.offset) { i, v in
                        Annotation("Via \(i + 1)", coordinate: v) {
                            Button { vias.remove(at: i); replan() } label: {
                                Image(systemName: "mappin.circle.fill").font(.title).foregroundStyle(.orange, .white)
                            }
                        }
                    }
                    if let o = origin { Marker("From: " + o.name, systemImage: "figure.stand", coordinate: o.coordinate).tint(.green) }
                    if let p = place { Marker(p.name, coordinate: p.coordinate) }
                }
                .mapControls { MapUserLocationButton(); MapCompass() }
                // A plain tap (only after "+ Via") — the old long-press/drag gesture blocked pinch zoom.
                .onTapGesture { pt in
                    guard addingVia, place != nil, pinsAllowed, let c = proxy.convert(pt, from: .local) else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    addingVia = false
                    vias.append(c)
                    replan()
                }
            }
            .ignoresSafeArea(edges: .top)

            VStack(spacing: 8) {
                if nav.running {
                    HStack {
                        Image(systemName: "location.north.line.fill")
                        Text("On the glasses: " + (nav.destination?.name ?? "")).lineLimit(1)
                        Spacer()
                        Button("End", role: .destructive) { nav.stop() }
                    }
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(spacing: 0) {
                    HStack {   // FROM: empty = my location; type to pick another start
                        Image(systemName: origin == nil ? "location.fill" : "circle.fill")
                            .foregroundStyle(origin == nil ? Color.blue : Color.green).frame(width: 20)
                        TextField("From: My location", text: $fromText)
                            .focused($focus, equals: .from)
                            .submitLabel(.search)
                            .onSubmit { Task { await nav.search(fromText) } }
                        if origin != nil || !fromText.isEmpty {
                            Button { useMyLocation() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        }
                    }
                    .padding(10)
                    Divider().padding(.leading, 40)
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).frame(width: 20)
                        TextField("Where to?", text: $text)
                            .focused($focus, equals: .to)
                            .submitLabel(.search)
                            .onSubmit { Task { await nav.search(text) } }
                        if !text.isEmpty || place != nil {
                            Button { clear() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        }
                    }
                    .padding(10)
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: focus) {
                    if let f = focus, f != field { field = f; nav.results = [] }
                }
                if place == nil || (field == .from && (focus == .from || !nav.results.isEmpty)) {
                    results
                } else {
                    Picker("How", selection: $mode) {
                        Text("Walk").tag(Navigator.Mode.walk)
                        Text("Car").tag(Navigator.Mode.drive)
                        Text("Bike").tag(Navigator.Mode.bike)
                        Text("BKK").tag(Navigator.Mode.transit)
                    }
                    .pickerStyle(.segmented)
                    .padding(4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .onChange(of: mode) {
                        UserDefaults.standard.set(mode.rawValue, forKey: "routeMode")   // remembered for next time
                        if !pinsAllowed { vias = [] }
                        replan()
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
        }
        .safeAreaInset(edge: .bottom) { if place != nil { card } }
        .onDisappear { if !nav.running { nav.stopLocation() } }   // leaving the Route tab: GPS off
        .onAppear {
            nav.startLocation()
            if let m = UserDefaults.standard.string(forKey: "routeMode").flatMap(Navigator.Mode.init(rawValue:)) { mode = m }
        }
    }

    @ViewBuilder private var results: some View {
        let q = field == .from ? fromText : text
        if nav.busy && nav.query == q && !q.isEmpty {
            ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        } else if !nav.results.isEmpty || !nav.recent.isEmpty || field == .from, focus != nil || !nav.results.isEmpty {
            let list = nav.results.isEmpty ? nav.recent : nav.results
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if field == .from {
                        Button { useMyLocation() } label: {
                            Label("My location", systemImage: "location.fill")
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        }
                        Divider()
                    }
                    if nav.results.isEmpty, !nav.recent.isEmpty { Text("RECENT").font(.caption.bold()).foregroundStyle(.secondary).padding([.horizontal, .top], 10) }
                    ForEach(Array(list.enumerated()), id: \.offset) { _, p in
                        Button { choose(p) } label: {
                            VStack(alignment: .leading) {
                                Text(p.name).foregroundStyle(.primary)
                                if !p.address.isEmpty, p.address != p.name { Text(p.address).font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = place {
                HStack {
                    Text(p.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text(modeName).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                }
            }
            if planning { ProgressView() }
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.red) }
            ForEach(Array(candidates.enumerated()), id: \.element.id) { i, c in
                Button { selected = i; fit() } label: {
                    HStack {
                        Image(systemName: i == selected ? "largecircle.fill.circle" : "circle")
                        Text(c.summary).font(.subheadline).lineLimit(1)
                        Spacer()
                    }
                }
                .foregroundStyle(i == selected ? Color.accentColor : .primary)
            }
            if let o = origin {
                Text("Starts at \(o.name). The glasses guide you from wherever you really are.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if pinsAllowed && !candidates.isEmpty {
                HStack {
                    Button(addingVia ? "Cancel" : "+ Via") { addingVia.toggle() }
                        .buttonStyle(.bordered)
                    Text(addingVia ? "Tap the road on the map you want to go through."
                         : vias.isEmpty ? "Want another road? Tap + Via." : "Tap a pin to remove it.")
                        .font(.caption).foregroundStyle(addingVia ? Color.orange : .secondary)
                }
            }
            Button {
                guard let p = place, let c = candidates[safe: selected] else { return }
                nav.start(c, to: p)
                glasses.lens.openNav()
                message = ""
            } label: {
                Label("Start on glasses", systemImage: "eyeglasses").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(candidates.isEmpty || planning)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    private func useMyLocation() {
        origin = nil
        fromText = ""
        nav.results = []
        focus = nil
        field = .to
        replan()
    }

    private func choose(_ p: RoutePlace) {
        focus = nil
        if field == .from {
            origin = p
            fromText = p.name
            nav.results = []
            field = .to
            replan()
            return
        }
        place = p
        text = p.name
        nav.destination = p
        nav.results = []
        vias = []
        replan()
    }

    private func clear() {
        place = nil
        text = ""
        vias = []
        addingVia = false
        candidates = []
        message = ""
        nav.results = []
    }

    private func replan() {
        guard let p = place else { return }
        let m = mode, pins = vias, o = origin
        planning = true
        message = ""
        Task {
            switch m {
            case .walk, .drive:
                candidates = await nav.appleCandidates(to: p, via: pins, drive: m == .drive, origin: o)
            case .transit, .bike:
                await nav.planTransit(to: p, bike: m == .bike, origin: o)
                candidates = nav.options
            }
            selected = 0
            planning = false
            message = candidates.isEmpty ? (nav.error ?? "No route.") : ""
            fit()
        }
    }

    /// Show the whole selected route.
    private func fit() {
        guard let c = candidates[safe: selected], !c.path.isEmpty else { return }
        var rect = MKMapRect.null
        for pt in c.path {
            let m = MKMapPoint(pt)
            rect = rect.union(MKMapRect(x: m.x, y: m.y, width: 1, height: 1))
        }
        let padX = rect.width * 0.25 + 500, padY = rect.height * 0.6 + 800
        withAnimation { camera = .rect(rect.insetBy(dx: -padX, dy: -padY)) }
    }
}
