import CoreLocation
import MapKit
import SwiftUI
import XCTest
@testable import WanMap

/// 地図の方角の扱い（本人の指示、2026-12-06）の固定テスト。
/// 方角は利用者の操作後の状態を保ち、アプリ側の移動で上書きしない。
/// 北へ戻すのはコンパスの明示操作だけ（中心・ズームは変えない）。
final class MapHeadingTests: XCTestCase {

    private func camera(heading: Double = 120, distance: Double = 5_000,
                        pitch: Double = 0,
                        lat: Double = 34.86, lng: Double = 137.06) -> MapCamera {
        MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                  distance: distance, heading: heading, pitch: pitch)
    }

    func test北は0度() {
        XCTAssertEqual(MapHeading.north, 0, accuracy: 0.0001)
    }

    func test方角の正規化() {
        XCTAssertEqual(MapHeading.normalized(0), 0, accuracy: 0.0001)
        XCTAssertEqual(MapHeading.normalized(120), 120, accuracy: 0.0001)
        XCTAssertEqual(MapHeading.normalized(360), 0, accuracy: 0.0001)
        XCTAssertEqual(MapHeading.normalized(370), 10, accuracy: 0.0001)
        XCTAssertEqual(MapHeading.normalized(-10), 350, accuracy: 0.0001)
    }

    func test中心だけの移動では方角と距離とピッチを保つ() {
        let current = camera(heading: 120, distance: 5_000, pitch: 15)
        let moved = MapHeading.cameraPreservingHeading(
            from: current,
            center: CLLocationCoordinate2D(latitude: 35.0, longitude: 138.0))
        XCTAssertEqual(moved.centerCoordinate.latitude, 35.0, accuracy: 0.0001)
        XCTAssertEqual(moved.centerCoordinate.longitude, 138.0, accuracy: 0.0001)
        XCTAssertEqual(moved.heading, 120, accuracy: 0.0001)
        XCTAssertEqual(moved.distance, 5_000, accuracy: 0.001)
        XCTAssertEqual(moved.pitch, 15, accuracy: 0.0001)
    }

    func testズームを伴う移動でも方角を保ち距離は表示幅の比率で変わる() {
        let current = camera(heading: 200, distance: 10_000)
        // 表示幅を4割へ絞る（クラスタタップの zoomIn と同じ比率）
        let moved = MapHeading.cameraPreservingHeading(
            from: current,
            center: CLLocationCoordinate2D(latitude: 35.0, longitude: 138.0),
            newSpanLongitudeDelta: 0.04, currentSpanLongitudeDelta: 0.1)
        XCTAssertEqual(moved.heading, 200, accuracy: 0.0001)
        XCTAssertEqual(moved.distance, 4_000, accuracy: 0.001)
    }

    func test表示幅が不正な時は距離を保つ() {
        let current = camera(heading: 45, distance: 8_000)
        let moved = MapHeading.cameraPreservingHeading(
            from: current,
            center: CLLocationCoordinate2D(latitude: 35.0, longitude: 138.0),
            newSpanLongitudeDelta: 0.02, currentSpanLongitudeDelta: 0)
        XCTAssertEqual(moved.heading, 45, accuracy: 0.0001)
        XCTAssertEqual(moved.distance, 8_000, accuracy: 0.001)
    }

    func test北へ戻す時は方角だけが変わり中心と距離とピッチは保つ() {
        let current = camera(heading: 270, distance: 3_000, pitch: 10,
                             lat: 34.9, lng: 137.1)
        let north = MapHeading.cameraFacingNorth(from: current)
        XCTAssertEqual(north.heading, MapHeading.north, accuracy: 0.0001)
        XCTAssertEqual(north.centerCoordinate.latitude, 34.9, accuracy: 0.0001)
        XCTAssertEqual(north.centerCoordinate.longitude, 137.1, accuracy: 0.0001)
        XCTAssertEqual(north.distance, 3_000, accuracy: 0.001)
        XCTAssertEqual(north.pitch, 10, accuracy: 0.0001)
    }
}
