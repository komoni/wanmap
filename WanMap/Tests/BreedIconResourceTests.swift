import UIKit
import XCTest
@testable import WanMap

/// 犬種アイコン（アセットカタログ BreedIcons）の同梱・名前解決の回帰テスト。
///
/// 経緯：2026-12-04 に全107色のアイコンが揃い、breeds.json の全色へ
/// icon 名が入った。マスタ側に名前だけあって実アセットが同梱されていないと、
/// BreedIconView は UIImage(named:) の nil を拾って代替表示に倒れるため、
/// 画面上は「出ていない」ことに気付きにくい（事例1・事例6の同型）。
/// このテストは、マスタが指す全アイコン名がアプリバンドル内で実際に
/// 画像として解決できることを守る回帰ガード。
/// テストはアプリホストで実行されるため、Bundle.main はアプリバンドル
/// （jp.wanmap.app）を指す。
final class BreedIconResourceTests: XCTestCase {

    func testAllBreedIconsResolveInAppBundle() {
        let store = BreedStore()
        store.remoteURL = nil  // テスト中にネットワークへ出ない

        var checked = 0
        for breed in store.breeds {
            for color in breed.colors {
                guard let icon = color.icon else {
                    XCTFail("アイコン未設定の色があります: \(breed.id)/\(color.id)")
                    continue
                }
                let image = UIImage(named: icon)
                XCTAssertNotNil(image,
                                "アイコン \(icon)（\(breed.id)/\(color.id)）がアプリバンドルで解決できませんでした")
                if let image {
                    XCTAssertGreaterThanOrEqual(image.size.width, 100,
                                                "アイコン \(icon) の幅が想定より小さいです")
                    XCTAssertGreaterThanOrEqual(image.size.height, 100,
                                                "アイコン \(icon) の高さが想定より小さいです")
                }
                checked += 1
            }
        }
        XCTAssertEqual(checked, 107, "検証したアイコン数はラインアップ表（107）と一致すること")
    }
}
