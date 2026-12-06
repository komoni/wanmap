import XCTest
@testable import WanMap

/// 「今いる犬」レールの範囲（本人の決定、2026-12-06、build 20実機確認）の固定テスト。
/// レールは実時間基準：presence のある人／今日の予定で時間帯が今と一致する人
/// （終日は常時）だけを出し、過去・未来の予定だけの人は出さない。
final class RailScopeTests: XCTestCase {

    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }()

    /// 基準時刻：2026-12-06 10:00（朝の時間帯）
    private var morningNow: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
    }

    private func date(dayOffset: Int, hour: Int = 10) -> Date {
        let base = calendar.date(byAdding: .day, value: dayOffset, to: morningNow)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: base)!
    }

    private func plan(dayOffset: Int, band: TimeBand, isPresence: Bool = false,
                      latitude: Double = 34.86) -> Plan {
        Plan(id: UUID(), personName: "ケン", dogName: "ムギ",
             placeName: "SKドッグラン", latitude: latitude, longitude: 137.06,
             date: date(dayOffset: dayOffset), timeBand: isPresence ? .now : band,
             level: .going, isEvent: false, eventDeadline: nil,
             isPresence: isPresence, createdAt: morningNow, ownerUid: "uid-friend")
    }

    func test過去の予定だけの人はレールに出ない() {
        let past = plan(dayOffset: -1, band: .allDay)
        XCTAssertFalse(RailScope.isInScope(past, now: morningNow, calendar: calendar))
        XCTAssertTrue(RailScope.scoped([past], now: morningNow, calendar: calendar).isEmpty)
    }

    func test未来の予定だけの人はレールに出ない() {
        let future = plan(dayOffset: 1, band: .allDay)
        XCTAssertFalse(RailScope.isInScope(future, now: morningNow, calendar: calendar))
        XCTAssertTrue(RailScope.scoped([future], now: morningNow, calendar: calendar).isEmpty)
    }

    func testPresenceのある人は出る() {
        let presence = plan(dayOffset: 0, band: .now, isPresence: true)
        XCTAssertTrue(RailScope.isInScope(presence, now: morningNow, calendar: calendar))
    }

    func test今日の予定で時間帯が今と一致する人は出て一致しない人は出ない() {
        // 基準時刻は朝（10時）
        XCTAssertTrue(RailScope.isInScope(plan(dayOffset: 0, band: .morning),
                                          now: morningNow, calendar: calendar))
        XCTAssertFalse(RailScope.isInScope(plan(dayOffset: 0, band: .noon),
                                           now: morningNow, calendar: calendar))
        XCTAssertFalse(RailScope.isInScope(plan(dayOffset: 0, band: .night),
                                           now: morningNow, calendar: calendar))
        // 昼（13時）なら昼だけが一致する
        let noonNow = date(dayOffset: 0, hour: 13)
        XCTAssertTrue(RailScope.isInScope(plan(dayOffset: 0, band: .noon),
                                          now: noonNow, calendar: calendar))
        XCTAssertFalse(RailScope.isInScope(plan(dayOffset: 0, band: .morning),
                                           now: noonNow, calendar: calendar))
    }

    func test終日の今日の予定はどの時間帯でも出る() {
        for hour in [7, 13, 20] {
            let now = date(dayOffset: 0, hour: hour)
            XCTAssertTrue(RailScope.isInScope(plan(dayOffset: 0, band: .allDay),
                                              now: now, calendar: calendar),
                          "終日は \(hour) 時でも対象")
        }
    }

    func test代表地点は範囲外の予定を選ばない() {
        // 過去の予定（別の座標）と今日の朝の予定を持つ人：代表は今日の予定になる
        let past = plan(dayOffset: -3, band: .allDay, latitude: 35.0)
        let todayPlan = plan(dayOffset: 0, band: .morning, latitude: 34.86)
        let scoped = RailScope.scoped([past, todayPlan], now: morningNow, calendar: calendar)
        XCTAssertEqual(scoped, [todayPlan])
        XCTAssertEqual(RailScope.representative(of: scoped)?.id, todayPlan.id)
    }

    func test代表地点はPresenceを優先する() {
        let todayPlan = plan(dayOffset: 0, band: .allDay, latitude: 34.86)
        let presence = plan(dayOffset: 0, band: .now, isPresence: true, latitude: 35.5)
        let scoped = RailScope.scoped([todayPlan, presence], now: morningNow, calendar: calendar)
        XCTAssertEqual(RailScope.representative(of: scoped)?.id, presence.id)
    }

    func test現在時間帯の区切り() {
        XCTAssertEqual(RailScope.currentBand(at: date(dayOffset: 0, hour: 7), calendar: calendar), .morning)
        XCTAssertEqual(RailScope.currentBand(at: date(dayOffset: 0, hour: 13), calendar: calendar), .noon)
        XCTAssertEqual(RailScope.currentBand(at: date(dayOffset: 0, hour: 20), calendar: calendar), .night)
        XCTAssertEqual(RailScope.currentBand(at: date(dayOffset: 0, hour: 3), calendar: calendar), .night)
    }
}
