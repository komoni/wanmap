import CoreLocation
import Foundation
import MapKit
import SwiftUI

/// 地図の方角（heading）の扱い（本人の指示、2026-12-06）。
///
/// 従来の強制の正体：DogMapView のプログラム移動は全て
/// `MapCameraPosition.region(MKCoordinateRegion)` で行っていたが、
/// MKCoordinateRegion は方角を持たないため、MapKit はその移動を
/// 「北が上（heading 0）」として解釈する。つまり中心やズームだけを
/// 変えるつもりの操作（現在位置・クラスタ・レール／検索の飛び先）でも、
/// 利用者が回転ジェスチャーで付けた方角が毎回北へ戻されていた。
///
/// 方針：
/// - 方角は利用者の操作後の状態を保つ。アプリ側の移動では上書きしない。
/// - 初期表示だけ北が上（heading 0）を既定とする（初期カメラは
///   region 指定のままで、その時点では利用者の回転はまだ無い）。
/// - 北へ戻すのはコンパスの明示操作だけ。その時も中心・距離
///   （ズーム）・ピッチは変えず、方角だけを 0 へ戻す。
/// カメラの組み立てはここへ集約し、単体テストで固定する。
enum MapHeading {
    /// 北が上の方角
    static let north: Double = 0

    /// 方角を 0..<360 へ正規化する（カメラから取り込んだ値の表示用）
    static func normalized(_ heading: Double) -> Double {
        let value = heading.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    /// 中心だけを変え、方角・距離（ズーム）・ピッチは今のカメラのまま保つ
    static func cameraPreservingHeading(from current: MapCamera,
                                        center: CLLocationCoordinate2D) -> MapCamera {
        MapCamera(centerCoordinate: center,
                  distance: current.distance,
                  heading: current.heading,
                  pitch: current.pitch)
    }

    /// 中心と距離（ズーム）だけを変え、方角・ピッチは今のカメラのまま保つ。
    /// 距離は「新しい表示幅／今の表示幅」の比率で今の距離へ掛けて求める
    /// （表示幅と距離は比例するため、ズームの段階感は region 指定時と揃う）。
    static func cameraPreservingHeading(from current: MapCamera,
                                        center: CLLocationCoordinate2D,
                                        newSpanLongitudeDelta: CLLocationDegrees,
                                        currentSpanLongitudeDelta: CLLocationDegrees) -> MapCamera {
        guard currentSpanLongitudeDelta > 0 else {
            return cameraPreservingHeading(from: current, center: center)
        }
        let ratio = newSpanLongitudeDelta / currentSpanLongitudeDelta
        return MapCamera(centerCoordinate: center,
                         distance: current.distance * ratio,
                         heading: current.heading,
                         pitch: current.pitch)
    }

    /// コンパスの明示操作用：中心・距離（ズーム）・ピッチは変えず、
    /// 方角だけを北（0）へ戻す
    static func cameraFacingNorth(from current: MapCamera) -> MapCamera {
        MapCamera(centerCoordinate: current.centerCoordinate,
                  distance: current.distance,
                  heading: north,
                  pitch: current.pitch)
    }
}
