import XCTest
@testable import WanMap

/// FriendStore の初期状態とモック申請の扱い（P0-4、2026-12-05）。
/// リリース版ではモック申請を作らない。モック基盤（mockDirectory と
/// DEBUG のシード）はプレビュー・UIフローテスト用に残す。
final class FriendStoreTests: XCTestCase {

    func test初期の友達関係はビルド種別どおり() {
        #if DEBUG
        XCTAssertEqual(FriendStore.seedRelations.count, 1)
        XCTAssertEqual(FriendStore.seedRelations.first?.state, .incoming)
        XCTAssertEqual(FriendStore.seedRelations.first?.user.internalId,
                       FriendStore.mockDirectory[0].internalId)
        #else
        XCTAssertTrue(FriendStore.seedRelations.isEmpty,
                      "リリース版ではモック申請を作らない")
        #endif
    }

    // MARK: - ブロック（P0-3）

    func testブロックで関係が消えて一覧へ移る() {
        let target = FriendStore.mockDirectory[1]
        let other = FriendStore.mockDirectory[2]
        let relations = [
            FriendRelation(user: target, state: .friends, hideFromMe: true),
            FriendRelation(user: other, state: .friends, hideFromMe: false),
            FriendRelation(user: target, state: .incoming, hideFromMe: false),
        ]
        let result = FriendStore.applyingBlock(relations: relations, blocked: [], user: target)
        XCTAssertEqual(result.relations.count, 1)
        XCTAssertEqual(result.relations.first?.user.internalId, other.internalId)
        XCTAssertEqual(result.blocked.map(\.internalId), [target.internalId])
    }

    func testブロックは重複して加わらない() {
        let target = FriendStore.mockDirectory[1]
        let once = FriendStore.applyingBlock(relations: [], blocked: [], user: target)
        let twice = FriendStore.applyingBlock(relations: [], blocked: once.blocked, user: target)
        XCTAssertEqual(twice.blocked.count, 1)
    }

    func test解除で一覧からだけ消える() {
        let a = FriendStore.mockDirectory[1]
        let b = FriendStore.mockDirectory[2]
        let after = FriendStore.applyingUnblock(blocked: [a, b], internalId: a.internalId)
        XCTAssertEqual(after.map(\.internalId), [b.internalId])
    }

    func testモックの受信申請だけを取り除く() {
        let mock = FriendStore.mockDirectory[0]
        let other = AppUser(internalId: "usr-real-1", appIssuedId: "wan-real01",
                            displayName: "実在の相手", dogName: nil)
        let relations = [
            FriendRelation(user: mock, state: .incoming, hideFromMe: false),
            FriendRelation(user: mock, state: .friends, hideFromMe: false),
            FriendRelation(user: other, state: .incoming, hideFromMe: false),
        ]
        let filtered = FriendStore.removingMockIncomingRequests(from: relations)
        // 仮想ユーザーからの受信申請はモック・実在ユーザー問わず全て除く対象では
        // ない：除くのは mockDirectory の相手からの受信申請だけ。
        // mock の承認済み（friends）と、対象外ユーザーの受信申請は残る。
        XCTAssertEqual(filtered.count, 2)
        XCTAssertFalse(filtered.contains {
            $0.state == .incoming && $0.user.internalId == mock.internalId
        })
        XCTAssertTrue(filtered.contains {
            $0.state == .friends && $0.user.internalId == mock.internalId
        })
        XCTAssertTrue(filtered.contains {
            $0.state == .incoming && $0.user.internalId == other.internalId
        })
    }
}
