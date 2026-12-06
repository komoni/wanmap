import Foundation

/// 「今いる犬」レール（友達レール）に出す範囲（本人の決定、2026-12-06）。
///
/// 不具合（build 20実機確認）：DogMapView.mapPeople は座標のある予定を
/// 日付で絞らずに人を立てていたため、過去・未来の予定だけの人が
/// 「今いる犬」に出てしまい、レールの看板（実時間）と中身がずれていた。
/// 地図本体の予定表示（mapPlans）は選択中の日付・時間帯で絞られているが、
/// レールは選択日付に連動せず、常に「今」を基準に以下だけを出す：
/// 1. 有効な presence（今ここ）を持つ人
/// 2. 今日の予定を持ち、その時間帯が「今の時刻の時間帯」と一致する人
///    （終日の予定は常に対象）
/// 3. 過去・未来（今日以外）の予定だけの人は出さない
enum RailScope {
    /// 今の時刻が属する時間帯。TimeBand には時刻の区切りが定義されていないため、
    /// ここで一元定義する（朝＝5時〜12時未満／昼＝12時〜18時未満／夜＝それ以外）。
    static func currentBand(at now: Date, calendar: Calendar = .current) -> TimeBand {
        switch calendar.component(.hour, from: now) {
        case 5..<12: return .morning
        case 12..<18: return .noon
        default: return .night
        }
    }

    /// 1件の予定がレールの範囲内か
    static func isInScope(_ plan: Plan, now: Date, calendar: Calendar = .current) -> Bool {
        // 有効な presence は常に対象（期限切れは PlanStore.activePlans 側で除かれる）
        if plan.isPresence { return true }
        // 今日以外の予定は対象外
        guard calendar.isDate(plan.date, inSameDayAs: now) else { return false }
        // 終日は常に対象。それ以外は今の時間帯と一致する時だけ
        return plan.timeBand == .allDay
            || plan.timeBand == currentBand(at: now, calendar: calendar)
    }

    /// 範囲内の予定だけを残す（代表地点の選びに範囲外を混ぜないため、
    /// グループ化の前に適用する）
    static func scoped(_ plans: [Plan], now: Date, calendar: Calendar = .current) -> [Plan] {
        plans.filter { isInScope($0, now: now, calendar: calendar) }
    }

    /// 代表地点に使う予定：presence があればそれ、無ければ一番早い予定。
    /// 入力は scoped 済み（範囲内だけ）を前提とするため、範囲外の予定が
    /// 代表になることはない。
    static func representative(of scopedPlans: [Plan]) -> Plan? {
        scopedPlans.first { $0.isPresence }
            ?? scopedPlans.min(by: { $0.date < $1.date })
    }
}
