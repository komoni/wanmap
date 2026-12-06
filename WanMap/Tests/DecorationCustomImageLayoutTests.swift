import CoreGraphics
import XCTest
@testable import WanMap

/// カスタム画像のフッター表示サイズ（2026-12-06、build 22 実機確認の
/// 指摘「小さすぎる。恐竜ハスキーぐらいのサイズにして」）の検証。
/// 切り取りなし（scaledToFit）で表示箱に収まることと、代表的な
/// アスペクト比で恐竜ハスキーの表示枠と同程度の存在感（面積・高さ）
/// になることを守る。
final class DecorationCustomImageLayoutTests: XCTestCase {

    private func size(_ w: CGFloat, _ h: CGFloat) -> CGSize {
        DecorationCustomImageLayout.displaySize(for: CGSize(width: w, height: h))
    }

    private var dinoArea: CGFloat {
        let d = DecorationCustomImageLayout.dinoDisplaySize
        return d.width * d.height
    }

    func testDino_比較基準は原画620x551を高さ76ptで表示した枠() {
        let d = DecorationCustomImageLayout.dinoDisplaySize
        XCTAssertEqual(d.height, 76, accuracy: 0.001)
        XCTAssertEqual(d.width, 620 * 76 / 551, accuracy: 0.001)
    }

    func testCustom_縦長3x4は恐竜より大きくなる() {
        // 従来は幅57pt・面積は恐竜の約67%だった代表ケース
        let s = size(768, 1024)
        XCTAssertEqual(s.height, 100, accuracy: 0.001)
        XCTAssertEqual(s.width, 75, accuracy: 0.001)
        XCTAssertGreaterThan(s.width * s.height, dinoArea)
    }

    func testCustom_正方形は恐竜より大きくなる() {
        let s = size(1024, 1024)
        XCTAssertEqual(s, CGSize(width: 100, height: 100))
        XCTAssertGreaterThan(s.width * s.height, dinoArea)
    }

    func testCustom_横長4x3は恐竜より大きくなる() {
        let s = size(1024, 768)
        XCTAssertEqual(s.height, 100, accuracy: 0.001)
        XCTAssertGreaterThan(s.width * s.height, dinoArea)
    }

    func testCustom_横長16x9は幅上限で決まり恐竜より大きくなる() {
        let s = size(1024, 576)
        XCTAssertEqual(s.width, DecorationCustomImageLayout.maxWidth, accuracy: 1.0)
        XCTAssertLessThanOrEqual(s.height, DecorationCustomImageLayout.maxHeight)
        XCTAssertGreaterThan(s.width * s.height, dinoArea)
    }

    func testCustom_縦長9x16は切り取りを避けた範囲で最大化される() {
        // 切り取りなしでは高さ上限で決まるのが最大。面積は恐竜の8割以上を保つ
        let s = size(576, 1024)
        XCTAssertEqual(s.height, 100, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(s.width * s.height, dinoArea * 0.8)
    }

    func testCustom_パノラマは幅上限で決まりはみ出さない() {
        // 従来は幅約228ptまで広がっていたケース。箱の幅に収める
        let s = size(1024, 341)
        XCTAssertEqual(s.width, DecorationCustomImageLayout.maxWidth, accuracy: 1.0)
        XCTAssertLessThanOrEqual(s.height, DecorationCustomImageLayout.maxHeight)
    }

    func testCustom_どの形でも箱に収まりアスペクト比が保たれる() {
        for (w, h) in [(768.0, 1024.0), (1024.0, 1024.0), (1024.0, 768.0),
                       (1024.0, 576.0), (576.0, 1024.0), (1024.0, 341.0),
                       (48.0, 32.0)] {
            let s = size(CGFloat(w), CGFloat(h))
            XCTAssertLessThanOrEqual(s.width, DecorationCustomImageLayout.maxWidth + 0.001)
            XCTAssertLessThanOrEqual(s.height, DecorationCustomImageLayout.maxHeight + 0.001)
            XCTAssertEqual(s.width / s.height, CGFloat(w / h), accuracy: 0.02,
                           "アスペクト比が変わっています（切り取り・引き伸ばしなし）: \(w)x\(h)")
        }
    }

    func testCustom_空の画像はゼロを返す() {
        XCTAssertEqual(size(0, 100), .zero)
        XCTAssertEqual(size(100, 0), .zero)
    }

    func testCustom_フッター高さは表示箱が収まる104pt() {
        XCTAssertEqual(AppearanceStore.DecorationStyle.custom.footerHeight, 104)
        XCTAssertGreaterThanOrEqual(AppearanceStore.DecorationStyle.custom.footerHeight,
                                    DecorationCustomImageLayout.maxHeight)
        // 同梱側のフッター高さは従来どおり（対象外）
        XCTAssertEqual(AppearanceStore.DecorationStyle.dino.footerHeight, 64)
    }
}
