import CoreLocation
import Foundation
import MapKit

/// 地図の初期表示範囲と「範囲内の施設」の判定（P0-2、2026-12-05）。
/// 地図を開いた直後に施設が1件も見えない問題への対処で、計算は
/// この1か所に集約し、単体テストで固定する。DogMapView は結果を
/// カメラへ反映するだけにする。
enum MapViewport {
    /// 初期表示で現在地と一緒に収める最寄り施設の件数
    static let initialFacilityCount = 5
    /// 範囲の最小幅（現在地と施設が重なるほど近い時でも地図が寄りすぎない）
    static let minimumSpan: CLLocationDegrees = 0.03
    /// 範囲の最大幅（最寄り施設が遠くても、日本全体のような広さにはしない）
    static let maximumSpan: CLLocationDegrees = 2.5
    /// 収める点の外接矩形に対する余白倍率
    static let paddingFactor = 1.4

    /// 基準点に近い順に施設座標を並べる（同距離は入力順を保つ）
    static func nearestCoordinates(to origin: CLLocationCoordinate2D,
                                   from coordinates: [CLLocationCoordinate2D],
                                   count: Int) -> [CLLocationCoordinate2D] {
        let base = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        return coordinates
            .enumerated()
            .sorted { lhs, rhs in
                let l = CLLocation(latitude: lhs.element.latitude, longitude: lhs.element.longitude)
                    .distance(from: base)
                let r = CLLocation(latitude: rhs.element.latitude, longitude: rhs.element.longitude)
                    .distance(from: base)
                return l == r ? lhs.offset < rhs.offset : l < r
            }
            .prefix(count)
            .map(\.element)
    }

    /// 初期表示の範囲：現在地＋最寄りの施設数件が全部入る範囲。
    /// 現在地が無い・施設が1件も無い時は nil（呼び出し側は従来表示を保つ）。
    static func initialRegion(userCoordinate: CLLocationCoordinate2D?,
                              facilityCoordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let userCoordinate else { return nil }
        let nearest = nearestCoordinates(to: userCoordinate, from: facilityCoordinates,
                                         count: initialFacilityCount)
        guard !nearest.isEmpty else { return nil }
        return fittingRegion(points: [userCoordinate] + nearest)
    }

    /// 日本の中心付近（フォールバック範囲の基準点）
    static let fallbackCenter = CLLocationCoordinate2D(latitude: 36.5, longitude: 138.0)

    /// 現在地が無い時の初期範囲（round2 P0-3）：日本全体は出さず、
    /// 基準点から最寄りの施設数件が入る都市単位の範囲にする。
    /// 施設が1件も無い時だけ、基準点中心の都市単位の範囲を返す。
    static func fallbackRegion(facilityCoordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let nearest = nearestCoordinates(to: fallbackCenter, from: facilityCoordinates,
                                         count: initialFacilityCount)
        guard !nearest.isEmpty, let region = fittingRegion(points: nearest) else {
            return MKCoordinateRegion(
                center: fallbackCenter,
                span: MKCoordinateSpan(latitudeDelta: 0.35, longitudeDelta: 0.35))
        }
        return region
    }

    /// 「近くの施設を探す」用：基準点（現在地が無ければ表示中心）から
    /// 最寄りの施設数件が入る範囲。施設が無ければ nil。
    static func nearbyRegion(around origin: CLLocationCoordinate2D,
                             facilityCoordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let nearest = nearestCoordinates(to: origin, from: facilityCoordinates,
                                         count: initialFacilityCount)
        guard !nearest.isEmpty else { return nil }
        return fittingRegion(points: [origin] + nearest)
    }

    /// 点群を全部収める範囲（余白付き、最小・最大幅で丸める）
    static func fittingRegion(points: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLng = first.longitude, maxLng = first.longitude
        for point in points.dropFirst() {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLng = min(minLng, point.longitude)
            maxLng = max(maxLng, point.longitude)
        }
        let latDelta = min(max((maxLat - minLat) * paddingFactor, minimumSpan), maximumSpan)
        let lngDelta = min(max((maxLng - minLng) * paddingFactor, minimumSpan), maximumSpan)
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                           longitude: (minLng + maxLng) / 2),
            span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lngDelta))
    }

    /// 同じ地点（座標が完全一致）の予定を1グループにまとめる
    /// （round2 P1-3残件：同じ地点の予定は件数付きマーカーへ集約する。
    /// 入力順を保ち、座標の無い予定は含めない）
    static func groupedPlans(_ plans: [Plan]) -> [[Plan]] {
        var groups: [[Plan]] = []
        var keys: [String] = []
        for plan in plans {
            guard let coordinate = plan.coordinate else { continue }
            let key = "\(coordinate.latitude),\(coordinate.longitude)"
            if let index = keys.firstIndex(of: key) {
                groups[index].append(plan)
            } else {
                keys.append(key)
                groups.append([plan])
            }
        }
        return groups
    }

    /// 座標が範囲内にあるか（境界上は内側として扱う）
    static func region(_ region: MKCoordinateRegion,
                       contains coordinate: CLLocationCoordinate2D) -> Bool {
        abs(coordinate.latitude - region.center.latitude) <= region.span.latitudeDelta / 2
            && abs(coordinate.longitude - region.center.longitude) <= region.span.longitudeDelta / 2
    }

    /// 範囲内にある施設座標の件数（空状態の案内を出すかの判定に使う）
    static func count(in region: MKCoordinateRegion,
                      of coordinates: [CLLocationCoordinate2D]) -> Int {
        coordinates.filter { self.region(region, contains: $0) }.count
    }
}
