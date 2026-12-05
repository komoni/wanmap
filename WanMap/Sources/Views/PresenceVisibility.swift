import Foundation

/// 「今ここ」の公開範囲の文言（P0-1、2026-12-05）。
/// 押す前・発動中のどちらでも「誰に見えるか」が分かることが目的で、
/// 文言の組み立てはこの1か所に集約し、単体テストで固定する。
/// 実際の共有の仕組み：サインイン中は SyncService が presence を
/// サーバーへ写し、友達（共有に同意した相手）に見える。未サインイン時は
/// 端末内だけに保持し、友達には見えない（PlanStore.ownPresence の仕様）。
enum PresenceVisibility {
    /// 押す前に操作付近へ出す範囲表示
    static func preActivationText(isSignedIn: Bool) -> String {
        isSignedIn
            ? "友達に2時間だけ見せます"
            : "この端末だけ（友達には見えません）"
    }

    /// 初回だけ出す説明（アラート本文）。サインインと位置許可は別の
    /// 案内であることもここで分けて伝える
    static func introText(isSignedIn: Bool) -> String {
        if isSignedIn {
            return "「今ここ」を置くと、今いる場所が友達に2時間だけ見えるようになります。この場所に固定され、移動してもついてきません。2時間が過ぎると自動で終了します。"
        }
        return "サインインしていないため、「今ここ」はこの端末だけに表示され、友達には見えません。この場所に固定され、移動してもついてきません。2時間が過ぎると自動で終了します。友達に見せるには、サインインが必要です（位置情報の許可とは別の手続きです）。"
    }

    /// 発動中の表示（チップ内）。実際の共有範囲＋固定・終了条件
    static func activeText(isSignedIn: Bool) -> String {
        isSignedIn
            ? "友達に表示中・この場所に固定・2時間で終了"
            : "この端末だけ（友達には見えません）・この場所に固定・2時間で終了"
    }

    /// 配置直後のステータス表示
    static func placedStatusText(isSignedIn: Bool) -> String {
        isSignedIn
            ? "今ここを表示しました（友達に2時間だけ見せます）"
            : "今ここを表示しました（この端末だけ）"
    }
}
