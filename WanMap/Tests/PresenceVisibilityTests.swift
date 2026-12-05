import XCTest
@testable import WanMap

/// 「今ここ」の公開範囲の文言（P0-1、2026-12-05）。
/// 押す前・発動中とも、サインイン状態に応じた実際の共有範囲を
/// 表示することを固定する。設定画面の共有説明（P0-5）とも矛盾しないこと。
final class PresenceVisibilityTests: XCTestCase {

    func test押す前の表示はサインイン時は友達と2時間を伝える() {
        XCTAssertEqual(PresenceVisibility.preActivationText(isSignedIn: true),
                       "友達に2時間だけ見せます")
    }

    func test押す前の表示は未サインイン時は端末だけと伝える() {
        let text = PresenceVisibility.preActivationText(isSignedIn: false)
        XCTAssertTrue(text.contains("この端末だけ"))
        XCTAssertTrue(text.contains("友達には見えません"))
    }

    func test発動中の表示は共有範囲と固定と終了条件を含む() {
        let signedIn = PresenceVisibility.activeText(isSignedIn: true)
        XCTAssertTrue(signedIn.contains("友達に表示中"))
        XCTAssertTrue(signedIn.contains("この場所に固定"))
        XCTAssertTrue(signedIn.contains("2時間で終了"))

        let signedOut = PresenceVisibility.activeText(isSignedIn: false)
        XCTAssertTrue(signedOut.contains("この端末だけ（友達には見えません）"))
        XCTAssertTrue(signedOut.contains("この場所に固定"))
        XCTAssertTrue(signedOut.contains("2時間で終了"))
    }

    func test初回説明はサインインと位置許可を分けて伝える() {
        let signedOut = PresenceVisibility.introText(isSignedIn: false)
        XCTAssertTrue(signedOut.contains("サインインが必要"))
        XCTAssertTrue(signedOut.contains("位置情報の許可とは別"))
        XCTAssertTrue(signedOut.contains("2時間"))

        let signedIn = PresenceVisibility.introText(isSignedIn: true)
        XCTAssertTrue(signedIn.contains("友達に2時間だけ"))
        XCTAssertTrue(signedIn.contains("移動してもついてきません"))
    }
}
