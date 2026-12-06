import CoreGraphics

/// タブ切り替えスワイプの判定ロジック（試作、2026-12-06）。
///
/// 移植した型（Apple Music スペースのスワイプ最終仕様、2026-12-05に
/// 本人が実機で確定したもの）:
/// 1. 決定は「指を離した瞬間」だけ。ドラッグ中に閾値を超えても決めない
///    （`decision(onRelease:)` 以外の経路では絶対に切り替えない）。
/// 2. 閾値は `threshold`（90pt）。実機の感触で調整する時はここだけ変える。
/// 3. 閾値に届かず離したら切り替えず元のタブへ戻る（スナップバックは
///    呼び出し側のアニメーションが担い、判定は `.stay` を返すだけ）。
/// 4. ドラッグ中は現在の画面が指に追随し、隣タブ側の面が覗く
///    （追随量そのものは呼び出し側のオフセットが担う）。
/// 5. 確定の瞬間に呼び出し側が同期で行うのは切り替えアニメーションの
///    開始だけ。重い処理はアニメーション完了後へ回す前提の設計で、
///    この判定自体は純粋計算のみ（副作用なし）。
///
/// 競合回避:
/// - 地図タブ: 画面中央のドラッグは地図の移動に譲る。開始位置が左右の
///   端ゾーン（`edgeWidth`）内の時だけスワイプ候補にし、左端開始は
///   右方向（前のタブへ）、右端開始は左方向（次のタブへ）だけを取る。
/// - カレンダー等の縦スクロール画面: 横の動きが明らかに勝った時だけ
///   スワイプ側が取る（方向ロック `lockDirection`）。
enum TabSwipe {
    /// 切り替え確定の閾値（pt）。実機の感触で調整する定数はここだけ。
    static let threshold: CGFloat = 90

    /// 地図タブでスワイプを開始できる端ゾーンの幅（pt）。
    /// 44→60へ広げた経緯は RootView 側の実機フィードバック（2026-11-19）
    /// を参照。端そのものが触りにくい端末向けに内寄せしてある。
    static let edgeWidth: CGFloat = 60

    /// 離した瞬間の行き先判定
    enum ReleaseDecision: Equatable {
        case stay
        case next
        case previous
    }

    /// 方向ロックの判定結果
    enum DragLock: Equatable {
        case undecided
        case horizontal
        case vertical
        /// 地図タブで端ゾーン外から始まった（対象外＝地図パンに譲る）
        case outside
    }

    /// ドラッグ中の方向ロック判定。
    /// 縦が先に明らかに勝てば `.vertical`（スワイプは取らない）、
    /// 横が縦の1.4倍を超えて勝てば `.horizontal`、どちらでもなければ
    /// `.undecided`（まだ決めない）。
    /// 地図タブ（edgeOnly）では、端ゾーン外の開始を最初に `.outside` で弾く。
    static func lockDirection(dx: CGFloat, dy: CGFloat,
                              startX: CGFloat, screenWidth: CGFloat,
                              edgeOnly: Bool) -> DragLock {
        if edgeOnly, !isEdgeStart(startX: startX, screenWidth: screenWidth) {
            return .outside
        }
        if abs(dy) > 14, abs(dy) > abs(dx) {
            return .vertical
        }
        if abs(dx) > 16, abs(dx) > abs(dy) * 1.4 {
            return .horizontal
        }
        return .undecided
    }

    /// 地図タブ用: 開始位置が左右どちらかの端ゾーン内か
    static func isEdgeStart(startX: CGFloat, screenWidth: CGFloat) -> Bool {
        startX <= edgeWidth || startX >= screenWidth - edgeWidth
    }

    /// 地図タブ用: 端ゾーンとドラッグ方向の整合。
    /// 左端開始は右方向だけ、右端開始は左方向だけを許す。
    /// 中央開始は常に不許可（地図の横パンと競合するため）。
    static func mapDragAllowed(dx: CGFloat, startX: CGFloat, screenWidth: CGFloat) -> Bool {
        if startX <= edgeWidth {
            return dx > 0
        }
        if startX >= screenWidth - edgeWidth {
            return dx < 0
        }
        return false
    }

    /// 指を離した瞬間の最終移動量だけで切り替えを決める。
    /// ドラッグ途中の最大到達量や予測到達位置（フリックの勢い）は
    /// 一切使わない（型1: 決定は離した瞬間）。
    /// - hasNext / hasPrevious: その方向に隣タブが無い端では決めない。
    /// - mapStartX: 地図タブの時だけ開始位置を渡す。端ゾーン外開始や
    ///   端と逆方向のドラッグは `.stay`。
    static func decision(onReleaseDX dx: CGFloat,
                         hasNext: Bool, hasPrevious: Bool,
                         mapStartX: CGFloat? = nil,
                         screenWidth: CGFloat = 0) -> ReleaseDecision {
        if let mapStartX {
            guard mapDragAllowed(dx: dx, startX: mapStartX, screenWidth: screenWidth) else {
                return .stay
            }
        }
        if dx <= -threshold, hasNext {
            return .next
        }
        if dx >= threshold, hasPrevious {
            return .previous
        }
        return .stay
    }
}
