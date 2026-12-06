import Foundation

/// 自分の写真の起動時整合（FriendService.syncOwnProfileOnStart）の判断。
///
/// K2防御（2026-12-06、写真チップ件の決着）：旧実装は分岐3
/// 「端末版数＞サーバー版数、または端末に写真がある」→ uploadOwnPhoto(myPhotoData)
/// で、myPhotoData が nil のまま送るとサーバー側で「写真フィールドの削除」に
/// 化けていた。端末版数だけが先行し写真データが無い状態（ローカルファイル喪失、
/// init時のデコード失敗＝K3、getDocument失敗でサーバー版数0扱い等）で踏むと、
/// 利用者が「写真をやめる」を選んでいないのにサーバーの写真が消える。
/// そのため判断をここへ切り出し、「実データがある時だけ送る／データが無ければ
/// 何もしない（サーバーの写真を保全する）」を単体テストで固定する。
/// サーバーの写真の削除は、明示操作（DogPhotoStore.clearMyPhoto）からの
/// 経路でだけ行う（FriendService.deleteOwnPhoto）。
enum OwnPhotoSync {
    enum Action: Equatable {
        /// サーバーの写真を端末へ取り込む
        case adoptServerPhoto
        /// サーバー側で取りやめ済み（版数だけ進んでいる）状態を端末へ取り込む
        case adoptServerRemoval
        /// 端末の写真データをサーバーへ送る
        case uploadLocalPhoto
        /// 何もしない（サーバーの写真も版数も触らない）
        case none
    }

    static func action(serverVersion: Int, hasServerPhoto: Bool,
                       localVersion: Int, hasLocalPhoto: Bool,
                       hasLocalPhotoData: Bool) -> Action {
        if serverVersion > localVersion {
            return hasServerPhoto ? .adoptServerPhoto : .adoptServerRemoval
        }
        if serverVersion == localVersion, !hasLocalPhoto, hasServerPhoto {
            // 版数は同値だが端末に写真が無い（ローカルファイル喪失等）：
            // サーバーの写真を取り直す（2026-12-06、c1532546）
            return .adoptServerPhoto
        }
        if localVersion > serverVersion || hasLocalPhoto {
            // 端末側が正のケースでも、送る実データがある時だけ送る。
            // データが無いのに送ると nil＝削除としてサーバーの写真を
            // 消してしまうため、その場合は何もしない（K2防御の芯）
            return hasLocalPhotoData ? .uploadLocalPhoto : .none
        }
        return .none
    }
}
