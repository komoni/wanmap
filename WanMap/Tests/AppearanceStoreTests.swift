import XCTest
import SwiftUI
import UIKit
@testable import WanMap

/// AppearanceStore（見た目の比較案）の検証。
/// テスト専用の UserDefaults スイートを使い、実設定には触らない（hermetic）。
final class AppearanceStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    /// カスタム飾り画像の保存先（テスト専用の一時ディレクトリ。実保存先には触らない）
    private var documentsURL: URL!

    override func setUp() {
        super.setUp()
        suiteName = "AppearanceStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        documentsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppearanceStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        if let documentsURL {
            try? FileManager.default.removeItem(at: documentsURL)
        }
        documentsURL = nil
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

    // MARK: - カスタム飾り画像（2026-12-06、本人の指示：差し替えが全箇所へ連動する）

    func testCustomDecoration_未設定の間はカスタム画像が無く解決は恐竜ハスキー() {
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        XCTAssertNil(store.customImage)
        XCTAssertEqual(store.decorationStyle, .dino)
        XCTAssertEqual(store.decorationImageChoice, .bundled("husky-dino-peek"))
        XCTAssertEqual(store.decorationStyle.footerHeight, 64)
    }

    func testCustomDecoration_画像を設定するとカスタム選択になり全箇所の解決がカスタムになる() {
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        store.setCustomImage(makeTestImage())

        XCTAssertNotNil(store.customImage)
        XCTAssertEqual(store.decorationStyle, .custom)
        XCTAssertEqual(defaults.string(forKey: "wanmap.appearance.decorationStyle"), "custom")
        // 表示解決はフッター／カーテン背面で共通（decorationImageChoice）。
        // カーテン側の解決でも同じカスタム画像がそのまま返ること
        XCTAssertEqual(store.decorationImageChoice, .custom)
        let curtain = RootView.curtainImage(for: store.decorationImageChoice,
                                            customImage: store.customImage)
        XCTAssertTrue(curtain === store.customImage)
        // 端末内（保存先ディレクトリ）にファイルとして残っていること
        let file = documentsURL.appendingPathComponent("decorationCustom.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testCustomDecoration_保存した画像と選択は再読み込みでも残る() {
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        store.setCustomImage(makeTestImage())

        let reloaded = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        XCTAssertEqual(reloaded.decorationStyle, .custom)
        XCTAssertNotNil(reloaded.customImage)
        XCTAssertEqual(reloaded.decorationImageChoice, .custom)
    }

    func testCustomDecoration_やめると画像が消えて既定の恐竜ハスキーに戻る() {
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        store.setCustomImage(makeTestImage())
        store.clearCustomImage()

        XCTAssertNil(store.customImage)
        XCTAssertEqual(store.decorationStyle, .dino)
        XCTAssertEqual(store.decorationImageChoice, .bundled("husky-dino-peek"))
        let file = documentsURL.appendingPathComponent("decorationCustom.jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        let reloaded = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        XCTAssertEqual(reloaded.decorationStyle, .dino)
        XCTAssertNil(reloaded.customImage)
    }

    func testCustomDecoration_カスタム保存値でも画像ファイルが無ければ恐竜ハスキーに倒れる() {
        // 保存値だけ「カスタム」で画像が無い（ファイル喪失等）状態
        defaults.set("custom", forKey: "wanmap.appearance.decorationStyle")
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        XCTAssertEqual(store.decorationStyle, .custom)
        XCTAssertNil(store.customImage)
        // 飾りが消えたように見せず、既定の恐竜ハスキーが出る解決になる
        XCTAssertEqual(store.decorationImageChoice, .bundled("husky-dino-peek"))
        XCTAssertNotNil(RootView.curtainImage(for: store.decorationImageChoice,
                                              customImage: store.customImage))
    }

    func testCustomDecoration_撮影用サンプル引数ではカスタム画像が入りフッター104ptになる() {
        // CI撮影テスト（test21）専用の起動引数。サンプルが入り、カスタム
        // 選択＋フッター104pt（恐竜64ptより広い）になること
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL,
                                    launchArguments: ["-wmDecorationCustomSample"])
        XCTAssertNotNil(store.customImage)
        XCTAssertEqual(store.decorationStyle, .custom)
        XCTAssertEqual(store.decorationImageChoice, .custom)
        XCTAssertEqual(store.decorationStyle.footerHeight, 104)
    }

    func testCustomDecoration_プリセットへ切り替えても画像は残りカスタムへ戻すと使える() {
        // 画像を設定した後にプリセットへ切り替えても画像自体は残る
        // （削除の経路は「カスタム画像をやめる」だけ）
        let store = AppearanceStore(defaults: defaults, documentsURL: documentsURL)
        store.setCustomImage(makeTestImage())
        store.decorationStyle = .compact
        XCTAssertEqual(store.decorationImageChoice, .bundled("husky-calm-face"))
        XCTAssertNotNil(store.customImage)
        store.decorationStyle = .custom
        XCTAssertEqual(store.decorationImageChoice, .custom)
    }

    // MARK: - ヘルパー

    /// カスタム画像用の単色テスト画像
    private func makeTestImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 32))
        return renderer.image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        }
    }

    private func assertColor(_ color: Color, hex: UInt32, file: StaticString = #filePath, line: UInt = #line) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a),
                      "色のRGB成分を取り出せるはず", file: file, line: line)
        XCTAssertEqual(r, CGFloat((hex >> 16) & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(g, CGFloat((hex >> 8) & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(b, CGFloat(hex & 0xFF) / 255, accuracy: 0.01, file: file, line: line)
    }
}
