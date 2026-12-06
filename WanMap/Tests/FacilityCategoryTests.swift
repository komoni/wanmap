import XCTest
@testable import WanMap

/// 施設マーカーのカテゴリ判定・主要の決定・ピン形の検証（2026-12-06 組み込み）。
/// 確定仕様：設計メモ FACILITY_MARKER_DESIGN_2026-12-06 §6／§10／§11 と本人の v5 判定。
final class FacilityCategoryTests: XCTestCase {

    private func facility(dogRun: String = "no", name: String = "テスト施設",
                          memo: String? = nil, shopsMemo: String? = nil) -> Facility {
        Facility(
            id: "test-\(name)", name: name, displayName: name, dogRun: dogRun,
            address: nil, lat: nil, lng: nil, hours: nil, closed: nil, fee: nil,
            reservation: nil, mannersWear: nil, vaccine: nil, sizeLimit: nil, parking: nil,
            notes: nil, events: nil, memo: memo, shopsMemo: shopsMemo, phone: nil, url: nil,
            instagram: nil, source: nil, checkedDate: nil, updatedAt: nil
        )
    }

    // MARK: - カテゴリ判定

    func testDogRun_フィールドで判定する() {
        XCTAssertEqual(facility(dogRun: "yes").markerCategories.first, .dogRun)
        XCTAssertTrue(facility(dogRun: "yes").markerCategories.contains(.dogRun))
    }

    func testCafe_文面キーワードで判定する() {
        let f = facility(memo: "ドッグカフェは店内も利用でき")
        XCTAssertTrue(f.markerCategories.contains(.cafe))
    }

    func testLodging_文面キーワードで判定する() {
        let f = facility(memo: "ペットと泊まれるコテージ")
        XCTAssertTrue(f.markerCategories.contains(.lodging))
    }

    func testPark_文面キーワードで判定する() {
        let f = facility(dogRun: "no", name: "中央公園ドッグラン")
        XCTAssertTrue(f.markerCategories.contains(.park))
    }

    func testShop_文面キーワードで判定する() {
        let f = facility(shopsMemo: "トリミングサロン併設")
        XCTAssertTrue(f.markerCategories.contains(.shop))
    }

    func test該当なしは店その他へ倒れる() {
        XCTAssertEqual(facility(name: "なぞの場所").markerCategories, [.shop])
    }

    // MARK: - 主要の決定規則

    func test主要_ドッグランがあればドッグラン() {
        let f = facility(dogRun: "yes", memo: "ホテル併設のカフェ")
        XCTAssertEqual(f.primaryCategory, .dogRun)
    }

    func test主要_ドッグランが無ければ宿泊が最優先() {
        let f = facility(memo: "カフェとホテルがある公園")
        XCTAssertEqual(f.primaryCategory, .lodging)
        XCTAssertEqual(f.markerCategories, [.lodging, .cafe, .park])
    }

    func test主要_宿泊が無ければカフェ次に公園次に店() {
        XCTAssertEqual(facility(memo: "カフェのある公園").primaryCategory, .cafe)
        XCTAssertEqual(facility(memo: "公園とトリミング").primaryCategory, .park)
        XCTAssertEqual(facility(memo: "トリミングのみ").primaryCategory, .shop)
    }

    // MARK: - カテゴリ数→ピン形・分割

    func testピン形_1種は単独() {
        XCTAssertEqual(FacilityMarkerLayout.shape(forCategoryCount: 1), .single)
        XCTAssertEqual(facility(dogRun: "yes").markerShape, .single)
    }

    func testピン形_2種は2分割() {
        XCTAssertEqual(FacilityMarkerLayout.shape(forCategoryCount: 2), .twoSplit)
        let f = facility(dogRun: "yes", name: "緑の公園")
        XCTAssertEqual(f.markerShape, .twoSplit)
        XCTAssertEqual(FacilityMarkerLayout.displayCategories(from: f.markerCategories),
                       [.dogRun, .park])
    }

    func testピン形_3種以上は四角で要素数分割() {
        XCTAssertEqual(FacilityMarkerLayout.shape(forCategoryCount: 3), .square(count: 3))
        XCTAssertEqual(FacilityMarkerLayout.shape(forCategoryCount: 4), .square(count: 4))
        XCTAssertEqual(FacilityMarkerLayout.shape(forCategoryCount: 5), .square(count: 5))
        let f = facility(dogRun: "yes", memo: "カフェとホテルとトリミング")
        XCTAssertEqual(f.markerCategories.count, 4)
        XCTAssertEqual(f.markerShape, .square(count: 4))
        XCTAssertEqual(FacilityMarkerLayout.displayCategories(from: f.markerCategories).count, 4)
    }

    // MARK: - 複合ピンの画像対応表

    func test複合ピン対応_カテゴリ集合からリソース名が決まる() {
        XCTAssertEqual(
            FacilityMarkerLayout.compositePinResourceName(for: [.dogRun, .lodging]),
            "facility-pin-rl")
        XCTAssertEqual(
            FacilityMarkerLayout.compositePinResourceName(for: [.cafe, .park, .shop]),
            "facility-pin-cps")
        XCTAssertEqual(
            FacilityMarkerLayout.compositePinResourceName(
                for: [.dogRun, .lodging, .cafe, .park, .shop]),
            "facility-pin-rlcps")
        XCTAssertNil(FacilityMarkerLayout.compositePinResourceName(for: [.dogRun]))
        XCTAssertNil(FacilityMarkerLayout.compositePinResourceName(for: []))
    }

    func test複合ピン対応_全26通りが揃う() {
        let names = FacilityMarkerLayout.allCompositePinResourceNames
        XCTAssertEqual(names.count, 26)
        XCTAssertEqual(Set(names).count, 26)
    }

    func test複合ピン対応_施設のカテゴリから引ける() {
        let f = facility(dogRun: "yes", memo: "ペットと泊まれるホテル")
        XCTAssertEqual(f.markerCategories, [.dogRun, .lodging])
        XCTAssertEqual(
            FacilityMarkerLayout.compositePinResourceName(for: f.markerCategories),
            "facility-pin-rl")
    }

    // MARK: - ユーザー追加場所の対応

    func testUserPlaceKindのカテゴリ対応() {
        XCTAssertEqual(UserPlaceKind.dogRun.facilityCategory, .dogRun)
        XCTAssertEqual(UserPlaceKind.dogCafe.facilityCategory, .cafe)
        XCTAssertEqual(UserPlaceKind.other.facilityCategory, .shop)
    }
}
