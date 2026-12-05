import Foundation
import XCTest

/// 対応言語（CFBundleLocalizations／開発言語）が実バンドルの Info.plist に
/// 入っていることの回帰テスト（round2 P2-6）。
///
/// 経緯：くろ round2 #17 で「Sign in with Apple」ボタンだけ英語表記と
/// 指摘された。標準ボタンは端末の言語設定に従うが、アプリの対応言語に
/// ja が入っていないと日本語環境でも英語のままになる可能性がある。
/// 設定の正は project.yml（options.developmentLanguage と WanMap
/// ターゲットの info.properties）。Info.plist は実ファイル方式のため、
/// LocationUsageDescriptionTests と同じく実バンドルで検証する。
/// 日本語環境の実機で「Appleでサインイン」と出ること自体は、
/// 提出前の通し確認（検証リスト）で判定する。
final class LocalizationTests: XCTestCase {

    func test対応言語に日本語が含まれる() {
        let localizations = Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String]
        XCTAssertTrue(localizations?.contains("ja") ?? false,
                      "CFBundleLocalizations に ja がありません（標準ボタンが日本語化されません）")
    }

    func test開発言語が日本語である() {
        let region = Bundle.main.object(forInfoDictionaryKey: "CFBundleDevelopmentRegion") as? String
        XCTAssertEqual(region, "ja",
                       "CFBundleDevelopmentRegion が ja ではありません")
    }
}
