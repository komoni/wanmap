import UIKit
import XCTest
@testable import WanMap

/// 施設マーカー単独ピン（5カテゴリ）のファイルリソース同梱の回帰テスト。
/// HuskyFaceResourceTests と同じ型：実際に使う経路（Bundle.main のファイル
/// リソース）を守る。project.yml では sources ＋ buildPhase: resources で登録する。
final class FacilityPinResourceTests: XCTestCase {

    func testFacilityPinFileResourcesLoadFromAppBundle() {
        for name in ["facility-pin-dogrun", "facility-pin-cafe", "facility-pin-lodging",
                     "facility-pin-park", "facility-pin-shop"] {
            let url = Bundle.main.url(forResource: name, withExtension: "png")
            XCTAssertNotNil(url, "\(name).png がアプリバンドルから見つかりませんでした")
            guard let url else { continue }
            let image = UIImage(contentsOfFile: url.path)
            XCTAssertNotNil(image, "\(name).png を UIImage として読み込めませんでした")
            guard let image else { continue }
            XCTAssertGreaterThanOrEqual(image.size.width, 100, "\(name) の幅が想定より小さいです")
            XCTAssertGreaterThanOrEqual(image.size.height, 100, "\(name) の高さが想定より小さいです")
        }
    }

    /// 複合ピン（26通り）のファイルリソース同梱の回帰テスト。
    /// 対応表（FacilityMarkerLayout.allCompositePinResourceNames）が26通りちょうどで、
    /// 全てバンドルに存在し UIImage として読めることを固定する。
    func testCompositePinFileResourcesLoadFromAppBundle() {
        let names = FacilityMarkerLayout.allCompositePinResourceNames
        XCTAssertEqual(names.count, 26, "複合ピンは26通りのはずです")
        XCTAssertEqual(Set(names).count, 26, "複合ピンのリソース名に重複があります")
        for expected in ["facility-pin-rl", "facility-pin-lc", "facility-pin-ps",
                         "facility-pin-rlc", "facility-pin-cps",
                         "facility-pin-rlcp", "facility-pin-lcps", "facility-pin-rlcps"] {
            XCTAssertTrue(names.contains(expected), "対応表に \(expected) がありません")
        }
        for name in names {
            let url = Bundle.main.url(forResource: name, withExtension: "png")
            XCTAssertNotNil(url, "\(name).png がアプリバンドルから見つかりませんでした")
            guard let url else { continue }
            let image = UIImage(contentsOfFile: url.path)
            XCTAssertNotNil(image, "\(name).png を UIImage として読み込めませんでした")
            guard let image else { continue }
            XCTAssertGreaterThanOrEqual(image.size.width, 100, "\(name) の幅が想定より小さいです")
            XCTAssertGreaterThanOrEqual(image.size.height, 100, "\(name) の高さが想定より小さいです")
        }
    }
}
