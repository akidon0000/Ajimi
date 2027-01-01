import AppKit
import AXSimCore
import CoreLocation
import SwiftUI

/// 場所と経路の登録・編集。左の一覧と、右の編集欄。地図のクリックか、緯度経度の貼り付けで地点を決める。
struct LocationEditor: View {
    let model: AppModel
    @Bindable var library: LocationLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab
    @State private var selectedLocationID: UUID?
    @State private var selectedRouteID: UUID?

    init(model: AppModel, library: LocationLibrary, tab: Tab = .locations, selectedLocationID: UUID? = nil, selectedRouteID: UUID? = nil) {
        self.model = model
        self.library = library
        _tab = State(initialValue: tab)
        _selectedLocationID = State(initialValue: selectedLocationID)
        _selectedRouteID = State(initialValue: selectedRouteID)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case locations
        case routes

        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .locations: "Locations"
            case .routes: "Routes"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Kind", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            HStack(spacing: 0) {
                list
                    .frame(width: 210)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 880, height: 600)
    }

    // MARK: 一覧

    private var list: some View {
        VStack(spacing: 0) {
            switch tab {
            case .locations:
                List(selection: $selectedLocationID) {
                    ForEach(library.locations) { location in
                        Text(location.name.isEmpty ? String(localized: "(no name)") : location.name)
                            .tag(location.id)
                    }
                }
            case .routes:
                List(selection: $selectedRouteID) {
                    ForEach(library.routes) { route in
                        Text(route.name.isEmpty ? String(localized: "(no name)") : route.name)
                            .tag(route.id)
                    }
                }
            }
            Divider()
            HStack {
                Button {
                    add()
                } label: {
                    Label("Add", systemImage: "plus")
                }
                Button {
                    removeSelected()
                } label: {
                    Label("Remove", systemImage: "minus")
                }
                .disabled(tab == .locations ? selectedLocationID == nil : selectedRouteID == nil)
                Spacer()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    private func add() {
        switch tab {
        case .locations:
            // 今の位置（無ければ東京駅）を入れておく。あとで地図か緯度経度で直す
            let location = library.addLocation(name: String(localized: "New Location"), latitude: 35.6812, longitude: 139.7671)
            selectedLocationID = location.id
        case .routes:
            let route = library.addRoute(name: String(localized: "New Route"))
            selectedRouteID = route.id
        }
    }

    private func removeSelected() {
        switch tab {
        case .locations:
            library.locations.removeAll { $0.id == selectedLocationID }
            selectedLocationID = nil
        case .routes:
            if library.routes.first(where: { $0.id == selectedRouteID })?.id == model.playingRoute?.id {
                model.stopRoute()
            }
            library.routes.removeAll { $0.id == selectedRouteID }
            selectedRouteID = nil
        }
    }

    // MARK: 編集欄

    @ViewBuilder
    private var detail: some View {
        switch tab {
        case .locations:
            if let index = library.locations.firstIndex(where: { $0.id == selectedLocationID }) {
                LocationDetail(location: $library.locations[index], model: model)
            } else {
                ContentUnavailableView("Choose or add a location", systemImage: "mappin.and.ellipse")
            }
        case .routes:
            if let index = library.routes.firstIndex(where: { $0.id == selectedRouteID }) {
                RouteDetail(route: $library.routes[index], model: model)
            } else {
                ContentUnavailableView("Choose or add a route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
        }
    }
}

/// 緯度・経度の入力欄。数字の欄 2 つと、「35.68, 139.76」を貼り付ける欄。
private struct CoordinateFields: View {
    @Binding var latitude: Double
    @Binding var longitude: Double
    @State private var pasted = ""
    @State private var pasteFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Latitude")
                TextField("Latitude", value: $latitude, format: .number.precision(.fractionLength(0...6)))
                    .frame(width: 110)
                Text("Longitude")
                TextField("Longitude", value: $longitude, format: .number.precision(.fractionLength(0...6)))
                    .frame(width: 110)
            }
            HStack {
                TextField("Paste “35.6812, 139.7671”", text: $pasted)
                    .onSubmit { apply(pasted) }
                Button("Paste from Clipboard") {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        pasted = text
                        apply(text)
                    }
                }
            }
            if pasteFailed {
                Text("Could not read a latitude and longitude from that text.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func apply(_ text: String) {
        if let parsed = CoordinateParser.parse(text) {
            latitude = parsed.latitude
            longitude = parsed.longitude
            pasteFailed = false
        } else {
            pasteFailed = true
        }
    }
}

private struct LocationDetail: View {
    @Binding var location: SavedLocation
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $location.name)
                .textFieldStyle(.roundedBorder)
            CoordinateFields(latitude: $location.latitude, longitude: $location.longitude)
            HStack {
                Button("Use This Location") {
                    Task { await model.applyLocation(.coordinate(latitude: location.latitude, longitude: location.longitude)) }
                }
                .disabled(model.session == nil)
                Text("Click the map to set the location.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LocationMapPicker(
                markers: [.init(id: location.id, title: location.name, coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude))]
            ) { coordinate in
                location.latitude = coordinate.latitude
                location.longitude = coordinate.longitude
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(14)
    }
}

private struct RouteDetail: View {
    @Binding var route: LocationRoute
    let model: AppModel

    private var isPlayingThis: Bool {
        model.playingRoute?.id == route.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $route.name)
                .textFieldStyle(.roundedBorder)
            playbackControls
            HStack {
                Toggle("Repeat", isOn: $route.repeats)
                Spacer()
                Text(durationText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if isPlayingThis {
                    Button("Stop") { model.stopRoute() }
                } else {
                    Button("Play") { model.playRoute(route) }
                        .disabled(model.session == nil || route.points.count < 2)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                pointList
                    .frame(width: 300)
                VStack(alignment: .leading, spacing: 4) {
                    LocationMapPicker(
                        markers: route.points.enumerated().map { index, point in
                            .init(id: point.id, title: "\(index + 1)", coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
                        },
                        path: route.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    ) { coordinate in
                        route.points.append(RoutePoint(latitude: coordinate.latitude, longitude: coordinate.longitude))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("Click the map to add a point.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .onDisappear {
            // 編集欄を閉じても、再生は続ける
        }
    }

    private var durationText: String {
        let seconds = Int(route.estimatedDuration.rounded())
        let distance = Int(route.totalDistance.rounded())
        return String(localized: "\(route.points.count) points · \(distance) m · about \(seconds) s")
    }

    @ViewBuilder
    private var playbackControls: some View {
        Picker("Playback", selection: $route.playback) {
            Text("Speed (simctl)").tag(LocationRoute.Playback.simctl)
            Text("Time per point (Ajimi)").tag(LocationRoute.Playback.timed)
        }
        .pickerStyle(.segmented)
        switch route.playback {
        case .simctl:
            HStack {
                Picker("Speed", selection: speedPreset) {
                    Text("Walk").tag(RouteSpeedPreset?.some(.walk))
                    Text("Run").tag(RouteSpeedPreset?.some(.run))
                    Text("Bicycle").tag(RouteSpeedPreset?.some(.bicycle))
                    Text("Car").tag(RouteSpeedPreset?.some(.car))
                    Text("Custom").tag(RouteSpeedPreset?.none)
                }
                .frame(width: 200)
                TextField("m/s", value: $route.speed, format: .number.precision(.fractionLength(0...2)))
                    .frame(width: 60)
                Text("m/s")
                Text("Update every")
                TextField("s", value: $route.updateInterval, format: .number.precision(.fractionLength(0...2)))
                    .frame(width: 50)
                Text("s")
            }
        case .timed:
            Text("Set how many seconds to wait before moving to each point.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var speedPreset: Binding<RouteSpeedPreset?> {
        Binding(
            get: { RouteSpeedPreset.allCases.first { abs($0.metersPerSecond - route.speed) < 0.001 } },
            set: {
                if let preset = $0 {
                    route.speed = preset.metersPerSecond
                }
            }
        )
    }

    private var pointList: some View {
        List {
            ForEach($route.points) { $point in
                HStack(spacing: 4) {
                    Text("\(index(of: point) + 1)")
                        .font(.caption.monospacedDigit())
                        .frame(width: 18)
                    TextField("Lat", value: $point.latitude, format: .number.precision(.fractionLength(0...5)))
                    TextField("Lon", value: $point.longitude, format: .number.precision(.fractionLength(0...5)))
                    if route.playback == .timed {
                        TextField("s", value: $point.delay, format: .number.precision(.fractionLength(0...1)))
                            .frame(width: 44)
                            .disabled(index(of: point) == 0)
                            .help("Seconds to wait before moving to this point")
                    }
                    Button {
                        route.points.removeAll { $0.id == point.id }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                }
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            }
            .onMove { route.points.move(fromOffsets: $0, toOffset: $1) }
        }
    }

    private func index(of point: RoutePoint) -> Int {
        route.points.firstIndex { $0.id == point.id } ?? 0
    }
}
