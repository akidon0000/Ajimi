import AXSimCore
import MapKit
import SwiftUI

/// 地図。クリックした位置を `onPick` で返す。登録した場所と経路の地点を、印と線で重ねて出す。
struct LocationMapPicker: View {
    var markers: [MapMarker]
    /// 経路の線（2 地点以上のとき）。
    var path = [CLLocationCoordinate2D]()
    let onPick: (CLLocationCoordinate2D) -> Void
    @State private var position = MapCameraPosition.automatic

    struct MapMarker: Identifiable {
        let id: UUID
        let title: String
        let coordinate: CLLocationCoordinate2D
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                ForEach(markers) { marker in
                    Marker(marker.title, coordinate: marker.coordinate)
                }
                if path.count >= 2 {
                    MapPolyline(coordinates: path)
                        .stroke(.blue, lineWidth: 3)
                }
            }
            .onTapGesture { point in
                if let coordinate = proxy.convert(point, from: .local) {
                    onPick(coordinate)
                }
            }
        }
        .onChange(of: markers.map(\.id)) { _, _ in
            // 地点が増えたら、全部が見える範囲にする
            position = .automatic
        }
    }
}
