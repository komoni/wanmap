import Foundation
import Observation

/// 友達データの保持と端末内保存（モック）
///
/// 仕様（決定済み）：
/// - IDは2層で区別する：表示・検索用ID（アプリ発行ID `wan-xxxxxx`）と
///   不変の内部ID `usr-…`（AppUser 参照）。Instagram連携は行わない（2026-11-13決定）。
/// - 自分の AppUser は端末内に1件だけ保持する。
/// - 友達関係と申請状態は端末内のJSONファイル（Documents/friends.json）に保存する。
///   実通信はまだ無い：検索・申請・承認はすべて端末内のモック動作で、
///   申請は送ると自動承認される。仮想ユーザー「ムギ」からの受信申請は
///   DEBUG ビルドの初期モックだけ（P0-4、2026-12-05）。リリース版では
///   モック申請を作らず、初期の友達関係は空にする。
/// - 「見せない」（hideFromMe）は「この人には自分の位置・存在を見せない」リスト。
///   実データはこの relations の1か所だけで、友達画面と設定画面は同じデータを触る。
/// - ブロック（P0-3、2026-12-05で最低限実装）：友達の行からブロックすると
///   友達関係を解消し、blockedUsers へ移す。設定の「ブロックした人」一覧から
///   解除できる。サーバー側は blocks/{uid}/targets に保存され、閲覧ゲート
///   （firestore.rules の canView）が双方向に閉じるため、ブロックした相手にも
///   ブロックされた相手にも、互いの予定・今ここ・プロフィールは届かない。
/// - 共有範囲の原則：位置・予定が見えるのは「アプリ内友達 ∩ アプリ利用者 ∩
///   共有同意 ∩ 見せないリスト外 ∩ ブロック外」だけ。全員に見える設計にはしない。
@Observable
final class FriendStore {
    /// 自分（端末内に1件）
    private(set) var me: AppUser
    /// 友達関係の一覧（申請中・受信中・友達）
    private(set) var relations: [FriendRelation] = []
    /// ブロックした相手の一覧（解除の表示に必要な相手情報の控えを持つ）
    private(set) var blockedUsers: [AppUser] = []

    private let persists: Bool

    /// サーバー連携中か（フェーズ2単位2-4）。連携中は relations が
    /// サーバー状態の写しになり、端末ファイルへは保存しない。
    /// サインアウトで連携が終わると、端末内の状態へ戻る。
    private(set) var serverDriven = false

    /// 連携中の「見せない」切り替えの転送先（FriendService が設定する）
    @ObservationIgnored var serverHideHandler: ((String, Bool) -> Void)?

    /// 連携中のブロック／解除の転送先（FriendService が設定する）。
    /// 引数は（相手、ブロックするなら true・解除なら false）
    @ObservationIgnored var serverBlockHandler: ((AppUser, Bool) -> Void)?

    /// サーバー側のブロック一覧の反映（FriendService から呼ばれる）
    func applyServerBlocked(_ users: [AppUser]) {
        blockedUsers = users
    }

    /// 連携中の自分の犬情報（犬種・毛色）の転送先（FriendService が設定する）。
    /// 引数は（犬種ID・毛色ID）。写真チップ（2026-12-01）で、友達側の
    /// 犬種アイコンチップが実データで出るよう users 文書へ同期するために使う
    @ObservationIgnored var serverDogProfileHandler: ((String?, String?, String?) -> Void)?

    /// サーバー状態の反映（FriendService から呼ばれる）
    func applyServerRelations(_ newRelations: [FriendRelation]) {
        serverDriven = true
        relations = newRelations
    }

    /// サーバー連携の終了。端末内に保存済みの状態へ戻す
    func exitServerMode() {
        guard serverDriven else { return }
        serverDriven = false
        if !load() {
            relations = Self.seedRelations
        }
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("friends.json")
    }

    init() {
        persists = true
        me = Self.makeSelf()
        relations = Self.seedRelations
        if !load() { save() }
    }

    /// プレビュー専用。端末ファイルには読み書きしない。
    private init(me: AppUser, relations: [FriendRelation]) {
        persists = false
        self.me = me
        self.relations = relations
    }

    static var preview: FriendStore {
        FriendStore(
            me: AppUser(internalId: "usr-preview",
                        appIssuedId: "wan-prev00", displayName: "自分", dogName: nil),
            relations: [
                FriendRelation(user: mockDirectory[0], state: .incoming, hideFromMe: false),
                FriendRelation(user: mockDirectory[1], state: .friends, hideFromMe: false),
                FriendRelation(user: mockDirectory[3], state: .friends, hideFromMe: true),
            ])
    }

    // MARK: - 仮想ユーザー（モックの相手）

    /// ID検索とコード追加でヒットする仮想ユーザー。
    /// SeedData の予定と名前を揃えてある（飼い主名／犬の名前）。
    static let mockDirectory: [AppUser] = [
        AppUser(internalId: "usr-mock-mugi", appIssuedId: "wan-mugi27", displayName: "ケン", dogName: "ムギ",
                breedId: "siberian-husky", dogColorId: "black-white"),
        AppUser(internalId: "usr-mock-sora",
                appIssuedId: "wan-sora31", displayName: "タクミ", dogName: "ソラ",
                breedId: "toy-poodle", dogColorId: "red"),
        AppUser(internalId: "usr-mock-haru",
                appIssuedId: "wan-haru08", displayName: "ミサキ", dogName: "ハル",
                breedId: "siberian-husky", dogColorId: "silver-white"),
        AppUser(internalId: "usr-mock-momo",
                appIssuedId: "wan-momo52", displayName: "ユイ", dogName: "モモ",
                breedId: "chihuahua", dogColorId: "fawn"),
        AppUser(internalId: "usr-mock-kotaro",
                appIssuedId: "wan-kota66", displayName: "シン", dogName: "コタロウ",
                breedId: "mixed", dogColorId: "brown-white"),
        AppUser(internalId: "usr-mock-reo",
                appIssuedId: "wan-reo19", displayName: "あかり", dogName: "レオ",
                breedId: "chihuahua", dogColorId: "black-tan"),
    ]

    /// 初期の友達関係。ムギからの受信申請は DEBUG ビルド（プレビュー・
    /// UIフローテスト）だけのモックで、リリース版では作らない（P0-4）。
    static var seedRelations: [FriendRelation] {
        #if DEBUG
        [FriendRelation(user: mockDirectory[0], state: .incoming, hideFromMe: false)]
        #else
        []
        #endif
    }

    /// 保存済みの関係から、モックの仮想ユーザーからの受信申請を取り除く。
    /// リリース版の読み込み時に使い、旧バージョンで端末に保存された
    /// モック申請がリリース版の画面に出ないようにする（P0-4）。
    /// 承認済みの友達関係は利用者の操作の結果なので対象にしない。
    static func removingMockIncomingRequests(
        from relations: [FriendRelation]
    ) -> [FriendRelation] {
        let mockIds = Set(mockDirectory.map(\.internalId))
        return relations.filter {
            !($0.state == .incoming && mockIds.contains($0.user.internalId))
        }
    }

    private static func makeSelf() -> AppUser {
        AppUser(internalId: "usr-" + randomToken(6),
                appIssuedId: "wan-" + randomToken(6),
                displayName: "自分",
                dogName: nil)
    }

    private static func randomToken(_ length: Int) -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<length).map { _ in chars.randomElement()! })
    }

    // MARK: - 読み取り

    var friends: [FriendRelation] { relations.filter { $0.state == .friends } }
    var incomingRequests: [FriendRelation] { relations.filter { $0.state == .incoming } }

    func relation(for user: AppUser) -> FriendRelation? {
        relations.first { $0.user.internalId == user.internalId }
    }

    /// ID・名前・犬の名前で仮想ユーザーを検索する（既に関係がある相手は除く）。
    /// 正規化は施設検索と同じルール（全角→半角・小文字化・記号除去）。
    func searchDirectory(_ query: String) -> [AppUser] {
        let q = FacilityStore.normalize(query)
        guard !q.isEmpty else { return [] }
        return Self.mockDirectory.filter { user in
            if let rel = relation(for: user), rel.state != .none { return false }
            let haystacks = [user.publicId, user.appIssuedId, user.internalId,
                             user.displayName, user.dogName ?? ""]
            return haystacks.contains { FacilityStore.normalize($0).contains(q) }
        }
    }

    // MARK: - 申請・承認（モック）

    /// 申請を送る。モックでは端末内で即時に自動承認され、そのまま友達になる。
    /// サーバー連携中は何もしない（画面側が FriendService を使う）。
    func sendRequest(to user: AppUser) {
        guard !serverDriven else { return }
        upsert(user: user, state: .friends)
        save()
    }

    /// 受信申請を承認する
    func approve(internalId: String) {
        guard !serverDriven else { return }
        guard let index = relations.firstIndex(where: { $0.user.internalId == internalId }) else { return }
        relations[index].state = .friends
        save()
    }

    /// 受信申請を断る（関係自体を消す）
    func reject(internalId: String) {
        guard !serverDriven else { return }
        relations.removeAll { $0.user.internalId == internalId }
        save()
    }

    enum AddByCodeResult {
        case added(AppUser)
        case alreadyFriends(AppUser)
        case notFound
    }

    /// QRコード／手入力のIDで友達追加する。表示ID（@付き含む）・アプリ発行ID・内部IDの
    /// いずれでも照合する。見つかればモックとして相互同意済みの扱いで友達になる。
    func add(byCode code: String) -> AddByCodeResult {
        // サーバー連携中はモックのコード追加は使わない（友達画面の検索から申請する）
        guard !serverDriven else { return .notFound }
        let q = FacilityStore.normalize(code)
        guard !q.isEmpty,
              let user = Self.mockDirectory.first(where: {
                  FacilityStore.normalize($0.publicId) == q
                      || FacilityStore.normalize($0.appIssuedId) == q
                      || FacilityStore.normalize($0.internalId) == q
              })
        else { return .notFound }
        if let rel = relation(for: user), rel.state == .friends {
            return .alreadyFriends(user)
        }
        upsert(user: user, state: .friends)
        save()
        return .added(user)
    }

    // MARK: - 自分の犬（設定タブ「自分の犬」。すべて任意項目で、未設定でも困らない）

    /// 自分の犬の名前。空文字は未設定（nil）として持つ
    func updateMyDogName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        me.dogName = trimmed.isEmpty ? nil : trimmed
        notifyServerDogProfile()
        save()
    }

    /// 自分の犬の犬種。犬種を変えたら毛色は未設定に戻す
    /// （色名が同じでも犬種ごとに意味が違うため、機械的に引き継がない）
    func updateMyDogBreed(breedId: String?) {
        if me.breedId != breedId { me.dogColorId = nil }
        me.breedId = breedId
        notifyServerDogProfile()
        save()
    }

    /// 自分の犬の毛色
    func updateMyDogColor(colorId: String?) {
        me.dogColorId = colorId
        notifyServerDogProfile()
        save()
    }

    /// サーバー連携中は、自分の犬の名前・犬種・毛色を users 文書へも送る
    private func notifyServerDogProfile() {
        if serverDriven {
            serverDogProfileHandler?(me.breedId, me.dogColorId, me.dogName)
        }
    }

    // MARK: - 見せないリスト

    /// 「この人には自分の位置・存在を見せない」の切り替え。
    /// 友達画面と設定画面はこの同じデータを触るので、片方の変更がもう片方にも反映される。
    /// サーバー連携中はサービスへ転送し、手元の表示だけ先に切り替える
    /// （確定はスナップショットで戻ってくる）。
    func setHide(internalId: String, _ hide: Bool) {
        guard let index = relations.firstIndex(where: { $0.user.internalId == internalId }) else { return }
        relations[index].hideFromMe = hide
        if serverDriven {
            serverHideHandler?(internalId, hide)
        } else {
            save()
        }
    }

    // MARK: - ブロック

    /// 友達をブロックする。友達関係はその場で解消し、相手はブロック一覧へ移る。
    /// サーバー連携中はサービスへ転送する（サーバー側で関係の削除と
    /// blocks への登録を行い、確定はスナップショットで戻ってくる）。
    /// 手元の表示は先に切り替える（「見せない」と同じ流儀）。
    func block(user: AppUser) {
        let result = Self.applyingBlock(relations: relations, blocked: blockedUsers, user: user)
        relations = result.relations
        blockedUsers = result.blocked
        if serverDriven {
            serverBlockHandler?(user, true)
        } else {
            save()
        }
    }

    /// ブロックを解除する。友達関係は戻らない（必要なら改めて申請する）。
    func unblock(internalId: String) {
        guard let user = blockedUsers.first(where: { $0.internalId == internalId }) else { return }
        blockedUsers = Self.applyingUnblock(blocked: blockedUsers, internalId: internalId)
        if serverDriven {
            serverBlockHandler?(user, false)
        } else {
            save()
        }
    }

    /// ブロックの純粋な状態遷移（単体テスト対象）：関係を全て取り除き、
    /// ブロック一覧へ重複なく加える。
    static func applyingBlock(relations: [FriendRelation], blocked: [AppUser],
                              user: AppUser) -> (relations: [FriendRelation], blocked: [AppUser]) {
        var newBlocked = blocked
        if !newBlocked.contains(where: { $0.internalId == user.internalId }) {
            newBlocked.append(user)
        }
        return (relations.filter { $0.user.internalId != user.internalId }, newBlocked)
    }

    /// 解除の純粋な状態遷移（単体テスト対象）
    static func applyingUnblock(blocked: [AppUser], internalId: String) -> [AppUser] {
        blocked.filter { $0.internalId != internalId }
    }

    // MARK: - リセット

    /// 自分のIDを作り直し、友達関係を初期状態に戻す
    /// （DEBUG ではムギからの申請1件、リリース版では空）
    func resetAll() {
        me = Self.makeSelf()
        relations = Self.seedRelations
        blockedUsers = []
        save()
    }

    // MARK: - 内部処理

    private func upsert(user: AppUser, state: FriendRequestState) {
        if let index = relations.firstIndex(where: { $0.user.internalId == user.internalId }) {
            relations[index].state = state
        } else {
            relations.append(FriendRelation(user: user, state: state, hideFromMe: false))
        }
    }

    private struct PersistedState: Codable {
        var me: AppUser
        var relations: [FriendRelation]
        var blocked: [AppUser] = []

        // blocked は P0-3 で追加した項目。追加前の保存ファイルにはキーが
        // 無いので、欠けていたら空として読む（全体の読み込みを失敗させない）
        init(me: AppUser, relations: [FriendRelation], blocked: [AppUser]) {
            self.me = me
            self.relations = relations
            self.blocked = blocked
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            me = try container.decode(AppUser.self, forKey: .me)
            relations = try container.decode([FriendRelation].self, forKey: .relations)
            blocked = try container.decodeIfPresent([AppUser].self, forKey: .blocked) ?? []
        }
    }

    /// 保存済みがあれば読み込む。読み込めたら true。
    private func load() -> Bool {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return false }
        me = decoded.me
        blockedUsers = decoded.blocked
        #if DEBUG
        relations = decoded.relations
        #else
        relations = Self.removingMockIncomingRequests(from: decoded.relations)
        #endif
        return true
    }

    private func save() {
        guard persists else { return }
        let state = PersistedState(me: me, relations: relations, blocked: blockedUsers)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
