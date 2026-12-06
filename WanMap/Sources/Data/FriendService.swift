import FirebaseFirestore
import Foundation
import Observation

/// サーバーの友達機能（フェーズ2単位2-4）。
/// - サインイン中だけ動く。FriendStore へサーバー状態を写し、
///   画面側は従来どおり FriendStore だけを見る（橋渡し役）
/// - 申請ドキュメントのIDは fromUid_toUid の決め打ち
///   （ルールが承認済み申請の存在を引く前提。firestore.rules 参照）
/// - 承認は2段階（申請を approved に確定 → 友達関係を作成）。
///   バッチでは申請の更新がルールから見えないため同時に行わない。
///   2段階目が失敗しても、承認済みで友達関係が無い申請を見つけたら
///   次のスナップショットで自動で作り直す（自己修復）
/// - ブロックは blocks/{uid}/targets へ相手情報の控え付きで保存する
///   （P0-3、2026-12-05で画面まで実装）。ブロック時は友達関係と申請を
///   サーバー側でも取り除き、閲覧ゲート（ルールの canView）が双方向に
///   閉じる。解除は blocks の登録を消すだけで、友達関係は戻らない
@MainActor
@Observable
final class FriendService {

    /// 連携中か（サインイン＋プロフィール確定で true）
    private(set) var isActive = false
    /// 友達画面へ出す失敗メッセージ
    var errorMessage: String?

    @ObservationIgnored private var myUid: String?
    @ObservationIgnored private var myDisplayId = ""
    @ObservationIgnored private var myDisplayName = ""
    @ObservationIgnored private weak var store: FriendStore?
    @ObservationIgnored private weak var dogPhotoStore: DogPhotoStore?
    @ObservationIgnored private var listeners: [ListenerRegistration] = []
    /// 友達ごとの users 文書リスナー（写真チップ、2026-12-01。設計の案A：
    /// 写真・犬種・表示名の変更が即時に届くよう、取得でなく購読にする）
    @ObservationIgnored private var profileListeners: [String: ListenerRegistration] = [:]
    /// 友達関係の購読は専用枠で持つ（エラー時に張り直すため。SyncService と
    /// 同じ理由：リスナーは一度エラーになると終了し、残したままでは
    /// 友達集合が二度と更新されず、予定・現在地の購読も始まらない）
    @ObservationIgnored private var friendshipsListener: ListenerRegistration?
    @ObservationIgnored private var friendshipsRetryTask: Task<Void, Never>?
    @ObservationIgnored private var friendshipsRetryCount = 0

    // スナップショットの合成材料
    @ObservationIgnored private var incomingRelations: [FriendRelation] = []
    @ObservationIgnored private var outgoingRelations: [FriendRelation] = []
    @ObservationIgnored private var friendRelations: [FriendRelation] = []
    @ObservationIgnored private var hiddenTargets: Set<String> = []
    /// ブロックした相手（解除画面の表示に使う相手情報の控え付き）
    @ObservationIgnored private var blockedUsers: [AppUser] = []
    @ObservationIgnored private var blockedTargets: Set<String> { Set(blockedUsers.map(\.internalId)) }
    @ObservationIgnored private var friendUids: Set<String> = []
    /// 友達uidの集合（同期サービスが購読先を決めるのに使う）
    var currentFriendUids: Set<String> { friendUids }
    /// 友達の集合が変わった時の通知先（SyncService が差す）
    @ObservationIgnored var onFriendUidsChanged: ((Set<String>) -> Void)?
    @ObservationIgnored private var profileCache: [String: AppUser] = [:]

    // MARK: - ID の組み立て（ルール側の約束と一致させる。単体テスト対象）

    nonisolated static func pairId(_ a: String, _ b: String) -> String {
        a < b ? "\(a)_\(b)" : "\(b)_\(a)"
    }

    nonisolated static func requestId(from: String, to: String) -> String {
        "\(from)_\(to)"
    }

    /// 検索入力の正規化：前後の空白・先頭の @ を落として小文字化する
    nonisolated static func normalizeCode(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("@") { s.removeFirst() }
        return s
    }

    // MARK: - プロフィール文書の解析（単体テスト対象）

    /// users 文書のデータから AppUser を組み立てる。
    /// 犬の名前・犬種・毛色・写真の版数も拾う（写真チップ、2026-12-01）。
    /// 写真本体（bytes）はここでは持たず、DogPhotoStore のキャッシュへ分離する
    nonisolated static func profileUser(uid: String, data: [String: Any]) -> AppUser {
        let displayId = data["displayId"] as? String ?? ""
        let name = data["displayName"] as? String ?? ""
        return AppUser(internalId: uid,
                       appIssuedId: displayId,
                       displayName: name.isEmpty ? displayId : name,
                       dogName: data["dogName"] as? String,
                       breedId: data["dogBreedId"] as? String,
                       dogColorId: data["dogColorId"] as? String,
                       dogPhotoVersion: data["dogPhotoVersion"] as? Int)
    }

    // MARK: - 開始・停止

    func start(uid: String, displayId: String, displayName: String,
               store: FriendStore, dogPhotoStore: DogPhotoStore) {
        if isActive, myUid == uid { return }
        stopListeners()
        myUid = uid
        myDisplayId = displayId
        myDisplayName = displayName
        self.store = store
        self.dogPhotoStore = dogPhotoStore
        isActive = true
        store.serverHideHandler = { [weak self] targetId, hide in
            Task { await self?.setHidden(targetUid: targetId, hidden: hide) }
        }
        store.serverBlockHandler = { [weak self] user, block in
            Task {
                if block {
                    await self?.blockUser(user)
                } else {
                    await self?.unblockUser(uid: user.internalId)
                }
            }
        }
        store.serverDogProfileHandler = { [weak self] breedId, colorId, dogName in
            Task { await self?.updateOwnDogProfile(breedId: breedId, colorId: colorId, dogName: dogName) }
        }
        dogPhotoStore.uploadHandler = { [weak self] data, version in
            Task {
                if let data {
                    await self?.uploadOwnPhoto(data: data, version: version)
                } else {
                    // Data=nil は clearMyPhoto（利用者の「写真をやめる」明示操作）
                    // からだけ届く。削除はこの経路でだけ行う（K2防御、2026-12-06）
                    await self?.deleteOwnPhoto(version: version)
                }
            }
        }
        // 自分の犬情報の初期整合：写真は版数が進んでいる方を取り込み、
        // 名前・犬種・毛色は端末の設定をサーバーへ送る
        Task { await self.syncOwnProfileOnStart(store: store, dogPhotoStore: dogPhotoStore) }

        let db = Firestore.firestore()

        // 届いている申請（受け手＝自分）
        listeners.append(
            db.collection("friendRequests").whereField("toUid", isEqualTo: uid)
                .addSnapshotListener { [weak self] snapshot, _ in
                    guard let self, let snapshot else { return }
                    Task { @MainActor in self.handleIncoming(snapshot.documents) }
                })

        // 送った申請（送り手＝自分）
        listeners.append(
            db.collection("friendRequests").whereField("fromUid", isEqualTo: uid)
                .addSnapshotListener { [weak self] snapshot, _ in
                    guard let self, let snapshot else { return }
                    Task { @MainActor in self.handleOutgoing(snapshot.documents) }
                })

        // 友達関係（members に自分を含む）
        subscribeFriendships(uid: uid)

        // 見せない相手（自分の targets）
        listeners.append(
            db.collection("hiddenFrom").document(uid).collection("targets")
                .addSnapshotListener { [weak self] snapshot, _ in
                    guard let self, let snapshot else { return }
                    Task { @MainActor in
                        self.hiddenTargets = Set(snapshot.documents.map(\.documentID))
                        self.publish()
                    }
                })

        // ブロックした相手（自分の targets）。文書には解除画面の表示に使う
        // 相手情報の控え（表示ID・名前・犬の名前・犬種・毛色）を持たせる。
        // ブロック後は相手の users 文書を読めない（閲覧ゲートが閉じる）ため、
        // 表示材料はこの控えが唯一の出所になる
        listeners.append(
            db.collection("blocks").document(uid).collection("targets")
                .addSnapshotListener { [weak self] snapshot, _ in
                    guard let self, let snapshot else { return }
                    Task { @MainActor in
                        self.blockedUsers = snapshot.documents.map { doc in
                            Self.blockedUser(uid: doc.documentID, data: doc.data())
                        }
                        self.publish()
                    }
                })
    }

    /// blocks の控えから AppUser を組み立てる（単体テスト対象）
    nonisolated static func blockedUser(uid: String, data: [String: Any]) -> AppUser {
        AppUser(internalId: uid,
                appIssuedId: data["displayId"] as? String ?? "",
                displayName: data["displayName"] as? String ?? "",
                dogName: data["dogName"] as? String,
                breedId: data["dogBreedId"] as? String,
                dogColorId: data["dogColorId"] as? String)
    }

    func stop() {
        stopListeners()
        isActive = false
        myUid = nil
        incomingRelations = []
        outgoingRelations = []
        friendRelations = []
        hiddenTargets = []
        blockedUsers = []
        friendUids = []
        profileCache = [:]
        store?.serverHideHandler = nil
        store?.serverBlockHandler = nil
        store?.serverDogProfileHandler = nil
        store?.exitServerMode()
        store = nil
        dogPhotoStore?.uploadHandler = nil
        // サインアウト時は友達の写真キャッシュを端末から消す（設計 §2.4）
        dogPhotoStore?.clearAllFriendPhotos()
        dogPhotoStore = nil
    }

    private func stopListeners() {
        listeners.forEach { $0.remove() }
        listeners = []
        profileListeners.values.forEach { $0.remove() }
        profileListeners = [:]
        friendshipsListener?.remove()
        friendshipsListener = nil
        friendshipsRetryTask?.cancel()
        friendshipsRetryTask = nil
        friendshipsRetryCount = 0
    }

    /// 友達関係の購読。エラーで終了したら間隔を空けて張り直す
    /// （SyncService.scheduleResubscribe と同じ背景・同じ上限）
    private func subscribeFriendships(uid: String) {
        friendshipsListener?.remove()
        friendshipsListener = Firestore.firestore()
            .collection("friendships").whereField("members", arrayContains: uid)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self else { return }
                if error != nil || snapshot == nil {
                    Task { @MainActor in self.scheduleFriendshipsRetry(uid: uid) }
                    return
                }
                guard let snapshot else { return }
                Task { @MainActor in
                    self.friendshipsRetryCount = 0
                    self.handleFriendships(snapshot.documents)
                }
            }
    }

    private func scheduleFriendshipsRetry(uid: String) {
        friendshipsListener?.remove()
        friendshipsListener = nil
        friendshipsRetryCount += 1
        friendshipsRetryTask?.cancel()
        friendshipsRetryTask = nil
        guard friendshipsRetryCount <= 8 else { return }
        let delay = min(60.0, pow(2.0, Double(friendshipsRetryCount)))
        friendshipsRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.isActive, self.myUid == uid, !Task.isCancelled else { return }
            self.friendshipsRetryTask = nil
            self.subscribeFriendships(uid: uid)
        }
    }

    // MARK: - スナップショットの処理

    private func handleIncoming(_ docs: [QueryDocumentSnapshot]) {
        var relations: [FriendRelation] = []
        for doc in docs {
            let data = doc.data()
            guard let fromUid = data["fromUid"] as? String,
                  let status = data["status"] as? String else { continue }
            if status == "approved" {
                healFriendship(with: fromUid)
            } else if status == "pending", !blockedTargets.contains(fromUid) {
                let fromId = data["fromDisplayId"] as? String ?? ""
                let fromName = data["fromDisplayName"] as? String ?? ""
                let user = AppUser(internalId: fromUid,
                                   appIssuedId: fromId,
                                   displayName: fromName.isEmpty ? fromId : fromName,
                                   dogName: nil)
                relations.append(FriendRelation(user: user, state: .incoming, hideFromMe: false))
            }
        }
        incomingRelations = relations
        publish()
    }

    private func handleOutgoing(_ docs: [QueryDocumentSnapshot]) {
        var relations: [FriendRelation] = []
        for doc in docs {
            let data = doc.data()
            guard let toUid = data["toUid"] as? String,
                  let status = data["status"] as? String else { continue }
            if status == "approved" {
                healFriendship(with: toUid)
            } else if status == "pending" {
                // 送り先の表示名は友達になるまで引けない（ルールの閲覧ゲート）。
                // 行には表示IDだけを出す
                let user = AppUser(internalId: toUid,
                                   appIssuedId: pendingDisplayIds[toUid] ?? "",
                                   displayName: pendingDisplayIds[toUid] ?? "",
                                   dogName: nil)
                relations.append(FriendRelation(user: user, state: .outgoing, hideFromMe: false))
            }
        }
        outgoingRelations = relations
        publish()
    }

    /// 送った申請の表示IDメモ（申請時に覚えて、申請中リストの表示に使う。
    /// 再起動後も残るよう UserDefaults に持つ）
    @ObservationIgnored private var pendingDisplayIds: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "friendService.pendingDisplayIds") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "friendService.pendingDisplayIds") }
    }

    private func handleFriendships(_ docs: [QueryDocumentSnapshot]) {
        guard let myUid else { return }
        var others: [String] = []
        for doc in docs {
            guard let members = doc.data()["members"] as? [String] else { continue }
            others.append(contentsOf: members.filter { $0 != myUid })
        }
        // ブロックした相手は、関係文書が残っていても友達として扱わない
        let newUids = Set(others).subtracting(blockedTargets)
        let changed = newUids != friendUids
        // 友達でなくなった相手は、購読・プロフィール・写真キャッシュを片付ける
        for removed in friendUids.subtracting(newUids) {
            profileListeners[removed]?.remove()
            profileListeners[removed] = nil
            profileCache[removed] = nil
            dogPhotoStore?.removeFriendPhotos(uid: removed)
        }
        friendUids = newUids
        if changed { onFriendUidsChanged?(newUids) }
        for other in others where profileListeners[other] == nil {
            subscribeProfile(uid: other)
        }
        rebuildFriends()
        publish()
    }

    /// 友達の users 文書を購読する（写真チップの案A、2026-12-01）。
    /// プロフィール・犬種・毛色・写真の変更が即時に届く。
    /// 読み取りはルールの友達ゲート（canView）の内側だけが通るため、
    /// 見せない・ブロック・削除予定になるとスナップショットはエラーになり、
    /// その友達の表示材料は空として扱う（予定の購読と同じ流儀）
    private func subscribeProfile(uid: String) {
        let registration = Firestore.firestore().collection("users").document(uid)
            .addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in
                    guard let self else { return }
                    if error != nil || snapshot?.exists != true {
                        self.profileCache[uid] = nil
                        self.dogPhotoStore?.removeFriendPhotos(uid: uid)
                    } else if let data = snapshot?.data() {
                        self.profileCache[uid] = Self.profileUser(uid: uid, data: data)
                        self.applyPhotoState(uid: uid, data: data)
                    }
                    self.rebuildFriends()
                    self.publish()
                }
            }
        profileListeners[uid] = registration
    }

    /// 写真の状態をキャッシュへ反映する。版数があるのに写真が無い＝取りやめ済み
    private func applyPhotoState(uid: String, data: [String: Any]) {
        guard let dogPhotoStore else { return }
        if let photo = data["dogPhoto"] as? Data {
            dogPhotoStore.storeFriendPhoto(photo, uid: uid,
                                           version: data["dogPhotoVersion"] as? Int ?? 0)
        } else if data["dogPhotoVersion"] != nil {
            dogPhotoStore.removeFriendPhotos(uid: uid)
        }
    }

    private func rebuildFriends() {
        friendRelations = friendUids.compactMap { uid in
            profileCache[uid].map {
                FriendRelation(user: $0, state: .friends, hideFromMe: hiddenTargets.contains(uid))
            }
        }
    }

    /// 承認済みなのに友達関係が無い申請を見つけたら作り直す
    private func healFriendship(with otherUid: String) {
        // ブロックした相手との関係は作り直さない（ブロック時に申請も消すが、
        // 残っていた場合の自己修復で関係が復活しないための担保）
        guard let myUid, !friendUids.contains(otherUid),
              !blockedTargets.contains(otherUid) else { return }
        let pair = Self.pairId(myUid, otherUid)
        Task { @MainActor in
            try? await Firestore.firestore().collection("friendships").document(pair)
                .setData(["members": [myUid, otherUid].sorted(),
                          "createdAt": FieldValue.serverTimestamp()])
        }
    }

    private func publish() {
        rebuildFriends()
        // blocks と申請の購読順に依存せず、ブロック反映時にも除外する。
        let visibleIncoming = incomingRelations.filter { !blockedTargets.contains($0.user.internalId) }
        store?.applyServerRelations(visibleIncoming + outgoingRelations + friendRelations)
        store?.applyServerBlocked(blockedUsers)
    }

    // MARK: - 検索・申請

    enum LookupResult: Equatable {
        case found(uid: String)
        case notFound
        case isSelf
    }

    /// 表示IDから相手の uid を引く（displayIds の単体取得。ルールで許可済み）
    func lookup(displayId rawCode: String) async -> LookupResult {
        let code = Self.normalizeCode(rawCode)
        guard let myUid else { return .notFound }
        if code == myDisplayId { return .isSelf }
        do {
            let doc = try await Firestore.firestore().collection("displayIds").document(code).getDocument()
            guard let uid = doc.data()?["uid"] as? String else { return .notFound }
            if uid == myUid { return .isSelf }
            return .found(uid: uid)
        } catch {
            return .notFound
        }
    }

    /// 申請を送る。拒否済みの申請があれば再申請として pending に戻す
    func sendRequest(toUid: String, displayId: String) async {
        guard let myUid else { return }
        var ids = pendingDisplayIds
        ids[toUid] = displayId
        pendingDisplayIds = ids
        let db = Firestore.firestore()
        let ref = db.collection("friendRequests").document(Self.requestId(from: myUid, to: toUid))
        let expires = Timestamp(date: Date().addingTimeInterval(30 * 24 * 60 * 60))
        do {
            let existing = try await ref.getDocument()
            if let status = existing.data()?["status"] as? String {
                switch status {
                case "pending":
                    errorMessage = "すでに申請中です"
                    return
                case "approved":
                    errorMessage = "すでに友達です"
                    return
                case "rejected":
                    try await ref.updateData([
                        "status": "pending",
                        "createdAt": FieldValue.serverTimestamp(),
                        "expiresAt": expires,
                    ])
                    errorMessage = nil
                    return
                default:
                    break
                }
            }
            try await ref.setData([
                "fromUid": myUid,
                "toUid": toUid,
                "fromDisplayId": myDisplayId,
                "fromDisplayName": myDisplayName,
                "status": "pending",
                "createdAt": FieldValue.serverTimestamp(),
                "expiresAt": expires,
            ])
            errorMessage = nil
        } catch {
            errorMessage = "申請を送れませんでした。通信状態を確認してもう一度お試しください"
        }
    }

    /// 受信申請を承認する（2段階：承認の確定 → 友達関係の作成）
    func approve(fromUid: String) async {
        guard let myUid else { return }
        let db = Firestore.firestore()
        do {
            try await db.collection("friendRequests")
                .document(Self.requestId(from: fromUid, to: myUid))
                .updateData(["status": "approved"])
            try await db.collection("friendships")
                .document(Self.pairId(myUid, fromUid))
                .setData(["members": [myUid, fromUid].sorted(),
                          "createdAt": FieldValue.serverTimestamp()])
            errorMessage = nil
        } catch {
            // 2段階目だけ失敗した場合は、承認済み申請の自己修復が次回に作り直す
            errorMessage = "承認の処理を完了できませんでした。時間をおいてもう一度お試しください"
        }
    }

    /// 受信申請を断る
    func reject(fromUid: String) async {
        guard let myUid else { return }
        do {
            try await Firestore.firestore().collection("friendRequests")
                .document(Self.requestId(from: fromUid, to: myUid))
                .updateData(["status": "rejected"])
            errorMessage = nil
        } catch {
            errorMessage = "処理できませんでした。通信状態を確認してもう一度お試しください"
        }
    }

    /// 送った申請を取り消す
    func cancelOutgoing(toUid: String) async {
        guard let myUid else { return }
        do {
            try await Firestore.firestore().collection("friendRequests")
                .document(Self.requestId(from: myUid, to: toUid))
                .delete()
            errorMessage = nil
        } catch {
            errorMessage = "取り消せませんでした。通信状態を確認してもう一度お試しください"
        }
    }

    /// ブロック（FriendStore.block から転送される）。
    /// blocks へ登録し、友達関係と申請（双方向）を取り除く。
    /// 登録が失敗したら関係は消さない（ブロックできていないのに友達だけ
    /// 消える状態を作らない）。
    func blockUser(_ user: AppUser) async {
        guard let myUid else { return }
        let db = Firestore.firestore()
        var data: [String: Any] = [
            "displayId": user.appIssuedId,
            "displayName": user.displayName,
            "createdAt": FieldValue.serverTimestamp(),
        ]
        if let v = user.dogName { data["dogName"] = v }
        if let v = user.breedId { data["dogBreedId"] = v }
        if let v = user.dogColorId { data["dogColorId"] = v }
        do {
            try await db.collection("blocks").document(myUid)
                .collection("targets").document(user.internalId).setData(data)
        } catch {
            errorMessage = "ブロックを保存できませんでした。通信状態を確認してもう一度お試しください"
            return
        }
        // 関係の後片付けはベストエフォート：残っても閲覧ゲートが閉じ、
        // 友達一覧の合成でもブロック相手は除外される
        try? await db.collection("friendships")
            .document(Self.pairId(myUid, user.internalId)).delete()
        try? await db.collection("friendRequests")
            .document(Self.requestId(from: myUid, to: user.internalId)).delete()
        try? await db.collection("friendRequests")
            .document(Self.requestId(from: user.internalId, to: myUid)).delete()
        errorMessage = nil
    }

    /// ブロック解除（FriendStore.unblock から転送される）。
    /// 友達関係は戻らない（必要なら改めて申請してもらう）。
    func unblockUser(uid targetUid: String) async {
        guard let myUid else { return }
        do {
            try await Firestore.firestore().collection("blocks").document(myUid)
                .collection("targets").document(targetUid).delete()
            errorMessage = nil
        } catch {
            errorMessage = "ブロックを解除できませんでした。通信状態を確認してもう一度お試しください"
        }
    }

    /// 見せない設定（FriendStore.setHide から転送される）
    func setHidden(targetUid: String, hidden: Bool) async {
        guard let myUid else { return }
        let ref = Firestore.firestore().collection("hiddenFrom").document(myUid)
            .collection("targets").document(targetUid)
        do {
            if hidden {
                try await ref.setData(["createdAt": FieldValue.serverTimestamp()])
            } else {
                try await ref.delete()
            }
        } catch {
            errorMessage = "見せない設定を保存できませんでした"
        }
    }

    // MARK: - 自分の犬情報の同期（写真チップ、2026-12-01）

    /// 開始時の初期整合。写真は版数が進んでいる方を正とする：
    /// サーバーが新しければ端末へ取り込み、端末が新しければサーバーへ送る
    /// （未サインイン中に設定した写真は、ここで初めて送られる）。
    /// 犬種・毛色は端末の設定が正なので、開始時に一度送る
    private func syncOwnProfileOnStart(store: FriendStore, dogPhotoStore: DogPhotoStore) async {
        guard let myUid else { return }
        let ref = Firestore.firestore().collection("users").document(myUid)
        let snapshot = try? await ref.getDocument()
        let data = snapshot?.data()
        let serverVersion = data?["dogPhotoVersion"] as? Int ?? 0
        let serverPhoto = data?["dogPhoto"] as? Data
        // 判断は OwnPhotoSync へ切り出し（K2防御：端末に写真データが無いのに
        // 送ると削除に化ける分岐を構造的に塞ぎ、単体テストで固定する）
        switch OwnPhotoSync.action(serverVersion: serverVersion,
                                   hasServerPhoto: serverPhoto != nil,
                                   localVersion: dogPhotoStore.myPhotoVersion,
                                   hasLocalPhoto: dogPhotoStore.myPhoto != nil,
                                   hasLocalPhotoData: dogPhotoStore.myPhotoData != nil) {
        case .adoptServerPhoto:
            if let serverPhoto {
                dogPhotoStore.adoptServerPhoto(data: serverPhoto, version: serverVersion)
            }
        case .adoptServerRemoval:
            // サーバーでは取りやめ済み（版数だけ進んでいる）
            dogPhotoStore.adoptServerVersion(serverVersion)
        case .uploadLocalPhoto:
            if let localData = dogPhotoStore.myPhotoData {
                await uploadOwnPhoto(data: localData,
                                     version: dogPhotoStore.myPhotoVersion)
            }
        case .none:
            // 端末版数だけ先行し写真データが無い等：サーバーの写真を
            // 消さないため、写真・版数とも何も書かない
            break
        }
        await updateOwnDogProfile(breedId: store.me.breedId, colorId: store.me.dogColorId, dogName: store.me.dogName)
    }

    /// 自分の写真を users 文書へ書く。写真データ必須で、削除は含まない
    private func uploadOwnPhoto(data: Data, version: Int) async {
        await writeOwnPhotoField(data, version: version)
    }

    /// 自分の写真の取りやめを users 文書へ書く（写真フィールドの削除）。
    /// 呼べるのは clearMyPhoto の明示操作からの経路だけ（K2防御、2026-12-06）
    private func deleteOwnPhoto(version: Int) async {
        await writeOwnPhotoField(FieldValue.delete(), version: version)
    }

    private func writeOwnPhotoField(_ photoField: Any, version: Int) async {
        guard let myUid else { return }
        let fields: [String: Any] = [
            "dogPhoto": photoField,
            "dogPhotoVersion": version,
            "dogPhotoUpdatedAt": FieldValue.serverTimestamp(),
        ]
        try? await Firestore.firestore().collection("users").document(myUid)
            .setData(fields, merge: true)
    }

    /// 自分の犬の名前・犬種・毛色を users 文書へ書く（未設定はフィールドの削除）
    private func updateOwnDogProfile(breedId: String?, colorId: String?, dogName: String?) async {
        guard let myUid else { return }
        var fields: [String: Any] = [:]
        if let breedId {
            fields["dogBreedId"] = breedId
        } else {
            fields["dogBreedId"] = FieldValue.delete()
        }
        if let colorId {
            fields["dogColorId"] = colorId
        } else {
            fields["dogColorId"] = FieldValue.delete()
        }
        if let dogName {
            fields["dogName"] = dogName
        } else {
            fields["dogName"] = FieldValue.delete()
        }
        try? await Firestore.firestore().collection("users").document(myUid)
            .setData(fields, merge: true)
    }
}
