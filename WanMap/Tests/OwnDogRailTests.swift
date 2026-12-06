import XCTest
@testable import WanMap

/// 自分の犬が「今いる犬」レールに別人として出る不具合の再現テスト
/// （2026-12-06、build 20実機確認）。
/// 旧ビルド時代の自分の予定は personName に犬の名前を持ち、personName で
/// グループ化すると別人チップになっていた。自分の予定（ownerUid 無し／
/// 自分の uid）は personName によらず「自分」へまとまることを固定する。
final class OwnDogRailTests: XCTestCase {

    private func plan(personName: String, ownerUid: String? = nil,
                      isPresence: Bool = false) -> Plan {
        Plan(id: UUID(), personName: personName, dogName: "ムギ",
             placeName: "SKドッグラン", latitude: 34.86, longitude: 137.06,
             date: Date(), timeBand: isPresence ? .now : .allDay, level: .going,
             isEvent: false, eventDeadline: nil, isPresence: isPresence,
             createdAt: Date(), ownerUid: ownerUid)
    }

    func test自分のローカル予定はpersonNameが犬の名前でも自分へまとまる() {
        let oldOwn = plan(personName: "ムギ")                 // 旧ビルドの残り（犬の名前）
        let presence = plan(personName: "自分", isPresence: true)
        let grouped = PlanOwnership.grouped([oldOwn, presence], ownUid: "uid-me")
        XCTAssertEqual(grouped.count, 1, "レールは1人分だけになること")
        XCTAssertEqual(grouped[PlanOwnership.ownGroupName]?.count, 2)
    }

    func test自分のuid付き予定も自分へまとまる() {
        let serverOwn = plan(personName: "ムギ", ownerUid: "uid-me")
        let grouped = PlanOwnership.grouped([serverOwn], ownUid: "uid-me")
        XCTAssertEqual(grouped.keys.sorted(), [PlanOwnership.ownGroupName])
    }

    func test友達の予定は従来どおりpersonNameで分かれる() {
        let friend = plan(personName: "ケン", ownerUid: "uid-friend")
        let own = plan(personName: "ムギ")
        let grouped = PlanOwnership.grouped([friend, own], ownUid: "uid-me")
        XCTAssertEqual(grouped.count, 2)
        XCTAssertEqual(grouped["ケン"]?.count, 1)
        XCTAssertEqual(grouped[PlanOwnership.ownGroupName]?.count, 1)
    }

    func test未サインイン時はownerUid付きを自分のものにしない() {
        let friend = plan(personName: "ケン", ownerUid: "uid-friend")
        XCTAssertFalse(PlanOwnership.isOwn(friend, ownUid: nil))
        XCTAssertTrue(PlanOwnership.isOwn(plan(personName: "ムギ"), ownUid: nil),
                      "端末内ローカル予定は未サインインでも自分のもの")
    }
}
