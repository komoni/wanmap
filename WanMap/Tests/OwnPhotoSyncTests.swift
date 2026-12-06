import XCTest
@testable import WanMap

/// 自分の写真の起動時整合の判断（OwnPhotoSync）の固定テスト。
/// K2防御（2026-12-06、写真チップ件の決着）：端末版数だけが先行し写真データが
/// 無い状態で nil を送ると、サーバーの写真が削除に化けていた。
/// 「写真をやめる」の明示操作以外では、nil のアップロードでサーバーの写真を
/// 消さない（＝判断が .none になり、写真・版数とも何も書かない）ことを固定する。
final class OwnPhotoSyncTests: XCTestCase {

    private func action(serverVersion: Int, hasServerPhoto: Bool,
                        localVersion: Int, hasLocalPhoto: Bool,
                        hasLocalPhotoData: Bool) -> OwnPhotoSync.Action {
        OwnPhotoSync.action(serverVersion: serverVersion,
                            hasServerPhoto: hasServerPhoto,
                            localVersion: localVersion,
                            hasLocalPhoto: hasLocalPhoto,
                            hasLocalPhotoData: hasLocalPhotoData)
    }

    // MARK: - K2防御の芯

    func test_端末版数が先行し写真データが無ければサーバー写真を消さない() {
        // 状態d：端末版数3＞サーバー版数2、端末に写真データなし、
        // サーバーには写真がある。旧分岐3は uploadOwnPhoto(nil) で削除していた
        XCTAssertEqual(action(serverVersion: 2, hasServerPhoto: true,
                              localVersion: 3, hasLocalPhoto: false,
                              hasLocalPhotoData: false),
                       .none, "nil を送らずサーバーの写真を保全すること")
    }

    func test_サーバー取得失敗で版数0扱いでも写真データが無ければ何も書かない() {
        // 状態e：getDocument 失敗時はサーバー版数0・写真なしとして扱われる。
        // 端末に写真データが無ければ、失敗を削除に化けさせないこと
        XCTAssertEqual(action(serverVersion: 0, hasServerPhoto: false,
                              localVersion: 3, hasLocalPhoto: false,
                              hasLocalPhotoData: false),
                       .none)
    }

    func test_デコード失敗で写真データが無い状態でもサーバー写真を消さない() {
        // K3の帰結：init のデコード失敗で myPhoto／myPhotoData が両方 nil、
        // 版数だけが残る。この状態からも削除は発生しないこと
        XCTAssertEqual(action(serverVersion: 2, hasServerPhoto: true,
                              localVersion: 3, hasLocalPhoto: false,
                              hasLocalPhotoData: false),
                       .none)
    }

    // MARK: - 従来の正当な経路は維持する

    func test_端末版数が先行し写真データがあれば送る() {
        XCTAssertEqual(action(serverVersion: 2, hasServerPhoto: true,
                              localVersion: 3, hasLocalPhoto: true,
                              hasLocalPhotoData: true),
                       .uploadLocalPhoto)
    }

    func test_サーバー取得失敗でも端末に写真データがあれば送る() {
        // 未サインイン中に設定した写真は、サインイン後の整合で初めて送られる経路
        XCTAssertEqual(action(serverVersion: 0, hasServerPhoto: false,
                              localVersion: 1, hasLocalPhoto: true,
                              hasLocalPhotoData: true),
                       .uploadLocalPhoto)
    }

    func test_サーバーが新しければ写真を取り込む() {
        XCTAssertEqual(action(serverVersion: 5, hasServerPhoto: true,
                              localVersion: 3, hasLocalPhoto: true,
                              hasLocalPhotoData: true),
                       .adoptServerPhoto)
    }

    func test_サーバーが新しく写真が無ければ取りやめ状態を取り込む() {
        XCTAssertEqual(action(serverVersion: 5, hasServerPhoto: false,
                              localVersion: 3, hasLocalPhoto: true,
                              hasLocalPhotoData: true),
                       .adoptServerRemoval)
    }

    func test_同版数で端末に写真が無ければサーバー写真を取り直す() {
        // c1532546 の回復経路（ローカルファイル喪失時の取り直し）を維持する
        XCTAssertEqual(action(serverVersion: 5, hasServerPhoto: true,
                              localVersion: 5, hasLocalPhoto: false,
                              hasLocalPhotoData: false),
                       .adoptServerPhoto)
    }

    func test_同版数で端末に写真があれば従来どおり送る() {
        XCTAssertEqual(action(serverVersion: 5, hasServerPhoto: true,
                              localVersion: 5, hasLocalPhoto: true,
                              hasLocalPhotoData: true),
                       .uploadLocalPhoto)
    }

    func test_両側とも未設定なら何もしない() {
        XCTAssertEqual(action(serverVersion: 0, hasServerPhoto: false,
                              localVersion: 0, hasLocalPhoto: false,
                              hasLocalPhotoData: false),
                       .none)
    }
}
