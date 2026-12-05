import CoreLocation
import MapKit
import XCTest
@testable import WanMap

/// 地図の初期表示範囲（P0-2、2026-12-05）。
/// 「地図を開いた直後に施設が1件も見えない」ことの再発防止として、
/// 現在地＋最寄り施設が初期範囲に収まることを固定する。
final class MapViewportTests: XCTestCase {

    /// 西尾市付近の現在地（モック現在地と同じ地域）
    private let user = CLLocationCoordinate2D(latitude: 34.862, longitude: 137.062)

    private func coord(_ lat: Double, _ lng: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    func test最寄りは距離順に並び件数で切れる() {
        let facilities = [coord(35.7, 138.0), coord(34.87, 137.07), coord(34.90, 137.10)]
        let nearest = MapViewport.nearestCoordinates(to: user, from: facilities, count: 2)
        XCTAssertEqual(nearest.count, 2)
        XCTAssertEqual(nearest[0].latitude, 34.87, accuracy: 0.0001)
        XCTAssertEqual(nearest[1].latitude, 34.90, accuracy: 0.0001)
    }

    func test初期範囲は現在地と最寄り施設を全部含む() {
        let facilities = [coord(34.87, 137.07), coord(34.90, 137.10), coord(35.7, 138.0)]
        let region = MapViewport.initialRegion(userCoordinate: user, facilityCoordinates: facilities)
        let unwrapped = try? XCTUnwrap(region)
        XCTAssertNotNil(unwrapped)
        guard let region = unwrapped else { return }
        XCTAssertTrue(MapViewport.region(region, contains: user))
        XCTAssertTrue(MapViewport.region(region, contains: coord(34.87, 137.07)))
        XCTAssertTrue(MapViewport.region(region, contains: coord(34.90, 137.10)))
    }

    func test初期範囲は遠い施設に引っ張られて広がりすぎない() {
        // 最寄り5件に入らない遠方施設（北海道）があっても範囲は最寄りだけで決まる
        var facilities = (0..<5).map { coord(34.87 + Double($0) * 0.01, 137.07) }
        facilities.append(coord(43.0, 141.0))
        let region = MapViewport.initialRegion(userCoordinate: user, facilityCoordinates: facilities)
        XCTAssertNotNil(region)
        guard let region else { return }
        XCTAssertLessThan(region.span.latitudeDelta, 0.5)
        XCTAssertFalse(MapViewport.region(region, contains: coord(43.0, 141.0)))
    }

    func test施設が至近でも最小幅を保つ() {
        let region = MapViewport.initialRegion(userCoordinate: user,
                                                 facilityCoordinates: [user])
        XCTAssertNotNil(region)
        guard let region else { return }
        XCTAssertEqual(region.span.latitudeDelta, MapViewport.minimumSpan, accuracy: 0.0001)
        XCTAssertEqual(region.span.longitudeDelta, MapViewport.minimumSpan, accuracy: 0.0001)
    }

    func test現在地が無い時と施設が無い時は初期範囲を作らない() {
        XCTAssertNil(MapViewport.initialRegion(userCoordinate: nil,
                                                 facilityCoordinates: [coord(34.87, 137.07)]))
        XCTAssertNil(MapViewport.initialRegion(userCoordinate: user, facilityCoordinates: []))
        XCTAssertNil(MapViewport.nearbyRegion(around: user, facilityCoordinates: []))
    }

    // MARK: - round2 P0-3（現在地が無い時のフォールバック範囲）

    func testフォールバック範囲は日本全体にならず最寄り施設を含む() {
        // 基準点（日本の中心付近）から見て近い施設を「最寄り5件」の枠いっぱいに
        // 用意し、それより遠い施設は枠に入らないことを見る（近い施設が枠未満しか
        // 無いと遠方も最寄りに入ってしまう。CI run 175 の失敗で確定）
        var facilities = (0..<5).map { coord(36.6 + Double($0) * 0.05, 138.1 + Double($0) * 0.05) }
        facilities.append(coord(43.0, 141.0))
        let region = MapViewport.fallbackRegion(facilityCoordinates: facilities)
        XCTAssertLessThan(region.span.latitudeDelta, 2.5)
        XCTAssertTrue(MapViewport.region(region, contains: coord(36.6, 138.1)))
        XCTAssertFalse(MapViewport.region(region, contains: coord(43.0, 141.0)))
    }

    func testフォールバック範囲は施設が無くても都市単位の幅になる() {
        let region = MapViewport.fallbackRegion(facilityCoordinates: [])
        XCTAssertLessThanOrEqual(region.span.latitudeDelta, 0.35)
        XCTAssertEqual(region.center.latitude, 36.5, accuracy: 0.0001)
    }

    func test範囲内の件数を数えられる() {
        let region = MKCoordinateRegion(
            center: user,
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1))
        let facilities = [coord(34.87, 137.07), coord(35.7, 138.0), user]
        XCTAssertEqual(MapViewport.count(in: region, of: facilities), 2)
    }

    // MARK: - round2 P1-3残件（同じ地点の予定の集約）

    private func planAt(_ lat: Double?, _ lng: Double?, place: String) -> Plan {
        Plan(id: UUID(), personName: "テスト", dogName: nil, placeName: place,
             latitude: lat, longitude: lng, date: Date(), timeBand: .allDay,
             level: .going, isEvent: false, eventDeadline: nil,
             isPresence: false, createdAt: Date())
    }

    func test同じ地点の予定は1グループにまとまり入力順を保つ() {
        let a = planAt(34.87, 137.07, place: "A")
        let b = planAt(35.0, 137.5, place: "B")
        let c = planAt(34.87, 137.07, place: "A2")
        let groups = MapViewport.groupedPlans([a, b, c])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].map(\.placeName), ["A", "A2"])
        XCTAssertEqual(groups[1].map(\.placeName), ["B"])
    }

    func test座標の無い予定は集約に含めない() {
        let noCoord = planAt(nil, nil, place: "座標なし")
        let withCoord = planAt(34.87, 137.07, place: "A")
        let groups = MapViewport.groupedPlans([noCoord, withCoord])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].map(\.placeName), ["A"])
    }
}
