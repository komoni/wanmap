import XCTest
import SwiftUI
import UIKit
@testable import WanMap

/// AppearanceStore（見た目の比較案）の検証。
/// テスト専用の UserDefaults スイートを使い、実設定には触らない（hermetic）。
final class AppearanceStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "AppearanceStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefault_初期状態はコーラル案と2段ヘッダー() {
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.buttonVariant, .coral)
        XCTAssertEqual(store.headerLayout, .stacked)
        // 案Aの主ボタン色はコーラル #EE7869
        assertColor(store.primaryColor, hex: 0xEE7869)
    }

    func testVariant_ココア案を選ぶと即保存され主ボタン色がココアになる() {
        let store = AppearanceStore(defaults: defaults)
        store.buttonVariant = .cocoa

        XCTAssertEqual(defaults.string(forKey: "wanmap.appearance.buttonVariant"), "cocoa")
        // 案Bの主ボタン色はココア #533E38
        assertColor(store.primaryColor, hex: 0x533E38)

        let reloaded = AppearanceStore(defaults: defaults)
        XCTAssertEqual(reloaded.buttonVariant, .cocoa)
    }

    func testHeaderLayout_2段を選ぶと即保存され読み戻せる() {
        let store = AppearanceStore(defaults: defaults)
        store.headerLayout = .stacked

        XCTAssertEqual(defaults.string(forKey: "wanmap.appearance.headerLayout"), "stacked")
        let reloaded = AppearanceStore(defaults: defaults)
        XCTAssertEqual(reloaded.headerLayout, .stacked)
    }

    func testFallback_保存値が不明な値なら既定に戻る() {
        defaults.set("no-such-variant", forKey: "wanmap.appearance.buttonVariant")
        defaults.set("no-such-layout", forKey: "wanmap.appearance.headerLayout")
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.buttonVariant, .coral)
        XCTAssertEqual(store.headerLayout, .stacked)
    }

    func testLaunchArgument_引数の強制指定が保存値より優先される() {
        // 保存値は既定（コーラル／2段）のまま、撮影用の引数でだけ切り替わる
        let store = AppearanceStore(defaults: defaults,
                                    launchArguments: ["-wmButtonVariant", "cocoa",
                                                      "-wmHeaderLayout", "stacked"])
        XCTAssertEqual(store.buttonVariant, .cocoa)
        XCTAssertEqual(store.headerLayout, .stacked)
        // 引数で強制しても保存値は書き換えない（通常起動に影響を残さない）
        XCTAssertNil(defaults.string(forKey: "wanmap.appearance.buttonVariant"))
        XCTAssertNil(defaults.string(forKey: "wanmap.appearance.headerLayout"))
    }

    func testLaunchArgument_イコール形式と不正値の扱い() {
        let store = AppearanceStore(defaults: defaults,
                                    launchArguments: ["-wmButtonVariant=cocoa"])
        XCTAssertEqual(store.buttonVariant, .cocoa)

        let invalid = AppearanceStore(defaults: defaults,
                                      launchArguments: ["-wmButtonVariant", "purple"])
        XCTAssertEqual(invalid.buttonVariant, .coral)
    }

    // MARK: - 飾りの出し方（既定は恐竜ハスキー、2026-12-06 実機確認の指摘で差し戻し）

    func testDecoration_未保存時の既定は恐竜ハスキーでフッター64pt() {
        // キー未保存（設定で一度も変更していない）状態で作る
        XCTAssertNil(defaults.string(forKey: "wanmap.appearance.decorationStyle"))
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.decorationStyle, .dino)
        XCTAssertEqual(AppearanceStore.defaultDecorationStyle, .dino)
        XCTAssertEqual(store.decorationStyle.footerHeight, 64)
        XCTAssertEqual(store.decorationStyle.imageResourceName, "husky-dino-peek")
        XCTAssertEqual(AppearanceStore.DecorationStyle.compact.footerHeight, 56)
        XCTAssertEqual(AppearanceStore.DecorationStyle.waveOnly.footerHeight, 26)
    }

    func testDecoration_絵柄は既定が恐竜ハスキーで穏やかな顔も選べる() {
        XCTAssertEqual(AppearanceStore.DecorationStyle.dino.imageResourceName, "husky-dino-peek")
        XCTAssertEqual(AppearanceStore.DecorationStyle.compact.imageResourceName, "husky-calm-face")
        XCTAssertNil(AppearanceStore.DecorationStyle.waveOnly.imageResourceName)
    }

    func testDecoration_保存済みの選択は既定変更で上書きされない() {
        // round2 期に「穏やかな顔」を選んで保存した利用者はそのまま
        defaults.set("compact", forKey: "wanmap.appearance.decorationStyle")
        XCTAssertEqual(AppearanceStore(defaults: defaults).decorationStyle, .compact)
        // 旧「大きめ」（恐竜ハスキー）を保存した利用者は新既定の恐竜ハスキーになる
        defaults.set("large", forKey: "wanmap.appearance.decorationStyle")
        XCTAssertEqual(AppearanceStore(defaults: defaults).decorationStyle, .dino)
    }

    // MARK: - 飾りの連動（フッター以外の表示箇所、2026-12-06 本人の指示）

    func testDecorationLink_カーテン背面の画像も装飾設定に連動する() {
        // フッター以外で飾り画像が出るのはタブ切り替えカーテンの背面だけ。
        // 設定の絵柄がそのままカーテン側のリソース名に反映されること
        XCTAssertEqual(RootView.curtainImageResourceName(for: .dino), "husky-dino-peek")
        XCTAssertEqual(RootView.curtainImageResourceName(for: .compact), "husky-calm-face")
        // 波だけ：カーテン背面には波帯の置き場が無いため犬も波も出さない
        XCTAssertNil(RootView.curtainImageResourceName(for: .waveOnly))
    }

    func testDecorationLink_設定を変えるとカーテン背面の画像が切り替わる() {
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(RootView.curtainImageResourceName(for: store.decorationStyle),
                       "husky-dino-peek")
        XCTAssertNotNil(RootView.curtainImage(for: store.decorationStyle))
        store.decorationStyle = .compact
        XCTAssertEqual(RootView.curtainImageResourceName(for: store.decorationStyle),
                       "husky-calm-face")
        XCTAssertNotNil(RootView.curtainImage(for: store.decorationStyle))
        store.decorationStyle = .waveOnly
        XCTAssertNil(RootView.curtainImageResourceName(for: store.decorationStyle))
        XCTAssertNil(RootView.curtainImage(for: store.decorationStyle))
    }

    func testDecoration_選ぶと即保存され起動引数でも強制できる() {
        let store = AppearanceStore(defaults: defaults)
        store.decorationStyle = .dino
        // 保存値は旧 .large と互換の "large"（rawValue を維持しているため）
        XCTAssertEqual(defaults.string(forKey: "wanmap.appearance.decorationStyle"), "large")
        let forced = AppearanceStore(defaults: defaults,
                                     launchArguments: ["-wmDecoration", "waveOnly"])
        XCTAssertEqual(forced.decorationStyle, .waveOnly)
    }

    // MARK: - ヘルパー

    private func assertColor(_ color: Color, hex: UInt32, file: StaticString = #filePath, line: UInt = #line) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a),
                      "色のRGB成分を取り出せるはず", file: file, line: line)
        XCTAssertEqual(r, CGFloat((hex >> 16) & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(g, CGFloat((hex >> 8) & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(b, CGFloat(hex & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
    }
}
