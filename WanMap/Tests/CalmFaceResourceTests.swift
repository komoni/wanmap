import UIKit
import XCTest

/// 穏やかな顔のハスキー差分（カレンダー装飾フッターの既定絵柄）の
/// ファイルリソース同梱の回帰テスト。恐竜ハスキー（DinoPeekResourceTests）と
/// 同じ経路（Resources/husky-calm-face.png を Bundle.main.url(forResource:) で
/// 引き、UIImage(contentsOfFile:) で読み込む。DecorationFooterView の実装）を守る。
/// XcodeGen の resources: 無視問題（2026-11-07に原因確定）の再発検出も兼ねる。
final class CalmFaceResourceTests: XCTestCase {

    func testCalmFaceFileResourceLoadsFromAppBundle() {
        let url = Bundle.main.url(forResource: "husky-calm-face", withExtension: "png")
        XCTAssertNotNil(url,
                        "husky-calm-face.png がアプリバンドルから見つかりませんでした（ファイルリソースが同梱されていない可能性）")
        guard let url else { return }

        let image = UIImage(contentsOfFile: url.path)
        XCTAssertNotNil(image,
                        "husky-calm-face.png を UIImage として読み込めませんでした")
        guard let image else { return }
        XCTAssertGreaterThanOrEqual(image.size.width, 300,
                                    "husky-calm-face の幅が想定より小さいです")
        XCTAssertGreaterThanOrEqual(image.size.height, 300,
                                    "husky-calm-face の高さが想定より小さいです")
    }
}
