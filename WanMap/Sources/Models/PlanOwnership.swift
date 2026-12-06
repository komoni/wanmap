import Foundation

/// 予定の所有者判定と、友達レール（今いる犬）でのグループ化キー。
///
/// 不具合（2026-12-06、build 20実機確認）：旧ビルド時代の自分の予定は
/// personName に犬の名前が入っており、personName でグループ化すると
/// 自分の犬が「別人」のチップとしてレールに出ていた。
/// 自分の予定は personName の値によらず「自分」のグループへまとめる。
enum PlanOwnership {
    /// 自分のグループのキー（現在のビルドが自分の予定に付ける personName と同じ）
    static let ownGroupName = "自分"

    /// 自分の予定か。端末内ローカル予定（ownerUid が無いもの）と、
    /// ownerUid が自分の uid のものが対象。ownUid が nil（未サインイン）の時は
    /// ownerUid 付きの予定は友達のものとして扱う。
    static func isOwn(_ plan: Plan, ownUid: String?) -> Bool {
        guard let ownerUid = plan.ownerUid else { return true }
        guard let ownUid else { return false }
        return ownerUid == ownUid
    }

    /// レールのグループ化キー。自分の予定は personName によらず ownGroupName、
    /// 友達の予定は従来どおり personName。
    static func groupKey(for plan: Plan, ownUid: String?) -> String {
        isOwn(plan, ownUid: ownUid) ? ownGroupName : plan.personName
    }

    /// 座標のある予定をグループ化する（レールの組み立て用）
    static func grouped(_ plans: [Plan], ownUid: String?) -> [String: [Plan]] {
        Dictionary(grouping: plans, by: { groupKey(for: $0, ownUid: ownUid) })
    }
}
