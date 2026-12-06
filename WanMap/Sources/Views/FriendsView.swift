import AuthenticationServices
import SwiftUI
import UIKit

/// 「見せない」トグルの Binding。友達画面と設定画面で共有するが、
/// 実データは FriendStore.relations の1か所だけ（片方の変更がもう片方に即反映される）。
func hideFromMeBinding(store: FriendStore, internalId: String) -> Binding<Bool> {
    Binding(
        get: { store.relations.first { $0.user.internalId == internalId }?.hideFromMe ?? false },
        set: { store.setHide(internalId: internalId, $0) }
    )
}

/// 表示名：犬の名前を優先し、無ければ飼い主名
func friendDisplayName(_ user: AppUser) -> String {
    if let dog = user.dogName, !dog.isEmpty { return dog }
    return user.displayName
}

/// サインイン後はサーバーと連携する友達画面。
struct FriendsView: View {
    @Environment(FriendStore.self) private var friendStore
    @Environment(BreedStore.self) private var breedStore
    @Environment(AuthService.self) private var authService
    @Environment(FriendService.self) private var friendService
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    /// サーバー検索の入力は「wan-」固定で、後ろ6文字だけを打つ（修正バッチ4、2026-12-02）
    @State private var searchSuffix = ""
    @State private var showMyQR = false
#if DEBUG
    @State private var showQRAdd = false
#endif
    @State private var message: String?
    /// ブロックの確認対象（破壊的操作のため確認を挟む）
    @State private var blockTarget: AppUser?
    @State private var reportTarget: AppUser?
    @State private var reportService = UserFeedbackService()
    /// サーバー検索の状態（サインイン中だけ使う）
    @State private var serverSearch: ServerSearchState = .idle

    private enum ServerSearchState: Equatable {
        case idle
        case searching
        case found(uid: String, displayId: String)
        case notFound
        case isSelf
    }

    private var serverMode: Bool { friendStore.serverDriven }

    var body: some View {
        NavigationStack {
            List {
                if !authService.isSignedIn {
                    signInSection
                }
                myIdSection
                if authService.isSignedIn {
                    searchSection
                }
                if !friendStore.incomingRequests.isEmpty {
                    incomingSection
                }
                if serverMode {
                    outgoingSection
                }
                friendsSection
                if !friendStore.blockedUsers.isEmpty {
                    blockedSection
                }
                // 完了メッセージは常にここへ出す（2026-12-05、CI run 172の
                // フロー5失敗の修正）。以前は検索セクションの中にだけあり、
                // P0-4で未サインイン時に検索を隠したことで、承認しても
                // 完了表示が出る場所が無くなっていた
                if let message {
                    Section {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text(serverMode
                         ? "友達機能はサーバーと連携しています。申請や承認は実際に相手へ届きます。位置と予定が見えるのは、承認し合った友達のうち「見せない」にしていない相手だけです。"
                         : "友達とつながるにはサインインが必要です。サインインしなくても、地図と予定はこの端末で使えます。位置と予定が見えるのは、友達のうち共有に同意した相手だけです（全員には見えません）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("友達")
            .toolbar {
#if DEBUG
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showQRAdd = true } label: {
                        Image(systemName: "qrcode")
                    }
                }
#endif
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .sheet(isPresented: $showMyQR) { MyQRView() }
#if DEBUG
            .sheet(isPresented: $showQRAdd) { QRAddView() }
#endif
            .confirmationDialog(
                "このユーザーを通報しますか？",
                isPresented: Binding(get: { reportTarget != nil },
                                     set: { if !$0 { reportTarget = nil } }),
                titleVisibility: .visible,
                presenting: reportTarget
            ) { user in
                Button("通報する") {
                    guard let uid = authService.uid else { return }
                    Task {
                        let sent = await reportService.submit(
                            uid: uid, kind: .report,
                            body: "ユーザーの通報：表示ID \(user.publicId)、表示名 \(user.displayName)（表示：\(friendDisplayName(user))）",
                            attachDeviceInfo: false)
                        message = sent ? "通報を送信しました" : "通報を送信できませんでした。もう一度お試しください"
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: { user in
                Text("\(friendDisplayName(user)) さんの表示IDと表示名を開発側へ送信します。")
            }
            .confirmationDialog(
                "ブロックしますか？",
                isPresented: Binding(get: { blockTarget != nil },
                                     set: { if !$0 { blockTarget = nil } }),
                titleVisibility: .visible,
                presenting: blockTarget
            ) { user in
                // 対象はアクションの引数（表示時点の控え）で確保し、ストア操作は
                // 1回だけ行う。ダイアログは標準動作で閉じるため、ここでは
                // blockTarget を書き換えない（SeriesDeletionDialog の E2 と同じ）
                Button("ブロックする", role: .destructive) {
                    friendStore.block(user: user)
                    message = "\(friendDisplayName(user)) さんをブロックしました"
                }
                Button("キャンセル", role: .cancel) {}
            } message: { user in
                Text("\(friendDisplayName(user)) さんとは友達でなくなり、お互いに位置と予定が見えなくなります。設定の「ブロックした人」から解除できます。")
            }
        }
    }

    /// 友達に渡すID。サインイン中はサーバー表示ID（検索で実際に引ける方）、
    /// 未サインインでは端末内のモックID。
    private var shareableId: String {
        authService.displayId ?? friendStore.me.publicId
    }

    /// 自分のIDをタッチでコピーした直後の表示
    @State private var copiedMyId = false

    private func copyMyId() {
        UIPasteboard.general.string = shareableId
        copiedMyId = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedMyId = false
        }
    }

    /// 未サインイン時の案内（P0-4）。友達シートの上部に置き、その場で
    /// サインインできる導線にする（設定画面まで戻らせない）。
    private var signInSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("サインインすると利用規約とプライバシーポリシーに同意したことになります")
                HStack {
                    Link("利用規約", destination: URL(string: "https://komoni.github.io/wanmap/terms/")!)
                    Link("プライバシーポリシー", destination: URL(string: "https://komoni.github.io/wanmap/privacy/")!)
                }
            }
            .font(.caption)
            Text("友達とつながるにはサインインが必要です")
                .font(.headline)
            SignInWithAppleButton(.signIn) { request in
                authService.configureAppleRequest(request)
            } onCompletion: { result in
                Task { await authService.completeAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 44)
            if authService.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("サインイン中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let message = authService.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var myIdSection: some View {
        Section("自分のID") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(shareableId)
                        .font(.title2.bold())
                        .onTapGesture { copyMyId() }
                    Button { copyMyId() } label: {
                        Image(systemName: copiedMyId ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("IDをコピー")
                }
                if copiedMyId {
                    Text("コピーしました")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if authService.displayId != nil {
                    Text("サーバー表示ID（友達検索で使われるID）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    // 内部ID（usr-…）は利用者向けに出さない（round2 P2-1）。
                    // ここに出すのは友達に伝えるID（上の大きい表示）だけにする
                    Text("友達に伝えるIDです（サインインすると友達検索で使われるIDになります）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("このIDを相手に伝えて、友達画面の「友達を探す」で入力してもらうと友達申請できます")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button { showMyQR = true } label: {
                Label("QRコードを表示", systemImage: "qrcode")
            }
        }
    }

    @ViewBuilder
    private var searchSection: some View {
        if serverMode {
            serverSearchSection
        } else {
#if DEBUG
            localSearchSection
#else
            Section("友達を探す") {
                Text("読み込み中です。しばらく待っても切り替わらない時は再試行してください")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("再試行") {
                    Task { await authService.retryPendingSignInCheck() }
                }
                .disabled(authService.isBusy)
            }
#endif
        }
    }

    /// 入力の整形：英小文字と数字だけ・最大6文字。
    /// 「wan-xxxxxx」を丸ごと貼った場合は接頭辞を落として後ろ6文字にする。
    private static func sanitizeSuffix(_ raw: String) -> String {
        var s = raw.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if s.hasPrefix("wan"), s.count > 6 { s.removeFirst(3) }
        return String(s.prefix(6))
    }

    /// サインイン中：表示IDの完全一致でサーバーから探す。
    /// 入力は「wan-」固定表示＋後ろ6文字だけ（修正バッチ4、2026-12-02）。
    private var serverSearchSection: some View {
        Section("友達を探す") {
            HStack {
                HStack(spacing: 0) {
                    Text("wan-")
                        .foregroundStyle(.secondary)
                    TextField("xxxxxx", text: $searchSuffix)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: searchSuffix) { _, newValue in
                            let cleaned = Self.sanitizeSuffix(newValue)
                            if cleaned != newValue { searchSuffix = cleaned }
                        }
                }
                Button("探す") {
                    serverSearch = .searching
                    let code = "wan-" + searchSuffix
                    Task {
                        switch await friendService.lookup(displayId: code) {
                        case .found(let uid):
                            serverSearch = .found(uid: uid,
                                                  displayId: FriendService.normalizeCode(code))
                        case .notFound:
                            serverSearch = .notFound
                        case .isSelf:
                            serverSearch = .isSelf
                        }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(searchSuffix.count != 6
                          || serverSearch == .searching)
            }
            switch serverSearch {
            case .idle:
                EmptyView()
            case .searching:
                Text("探しています…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .notFound:
                Text("その表示IDの相手は見つかりませんでした")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .isSelf:
                Text("それは自分の表示IDです")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .found(let uid, let displayId):
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayId)
                        Text("このIDの相手が見つかりました")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if friendStore.friends.contains(where: { $0.user.internalId == uid }) {
                        Text("友達です")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if friendStore.relations.contains(where: {
                        $0.user.internalId == uid && $0.state == .outgoing
                    }) {
                        Text("申請中です")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if friendStore.incomingRequests.contains(where: {
                        $0.user.internalId == uid
                    }) {
                        Text("相手から申請が届いています")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("申請") {
                            Task {
                                await friendService.sendRequest(toUid: uid, displayId: displayId)
                                if friendService.errorMessage == nil {
                                    message = "申請を送りました"
                                    serverSearch = .idle
                                    searchSuffix = ""
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            if let error = friendService.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

#if DEBUG
    /// デバッグ専用：端末内モックの検索
    private var localSearchSection: some View {
        Section("友達を探す") {
            HStack {
                TextField("ID・名前・犬の名前で検索", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            ForEach(friendStore.searchDirectory(searchText)) { user in
                HStack {
                    userRowLabel(user)
                    Spacer()
                    Button("申請") {
                        friendStore.sendRequest(to: user)
                        message = "\(friendDisplayName(user)) さんと友達になりました"
                        searchText = ""
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

#endif

    /// 申請中（サーバー連携中だけ表示）
    private var outgoingSection: some View {
        Section("申請中") {
            let outgoing = friendStore.relations.filter { $0.state == .outgoing }
            if outgoing.isEmpty {
                Text("申請中の相手はいません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(outgoing) { relation in
                HStack {
                    userRowLabel(relation.user)
                    reportButton(for: relation.user)
                    Spacer()
                    Button("取り消す", role: .destructive) {
                        Task { await friendService.cancelOutgoing(toUid: relation.user.internalId) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var incomingSection: some View {
        Section("届いている申請") {
            ForEach(friendStore.incomingRequests) { relation in
                HStack {
                    userRowLabel(relation.user)
                    reportButton(for: relation.user)
                    Spacer()
                    Button("ブロック") { blockTarget = relation.user }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    Button("承認") {
                        if serverMode {
                            Task {
                                await friendService.approve(fromUid: relation.user.internalId)
                                if friendService.errorMessage == nil {
                                    message = "\(friendDisplayName(relation.user)) さんと友達になりました"
                                }
                            }
                        } else {
                            friendStore.approve(internalId: relation.user.internalId)
                            message = "\(friendDisplayName(relation.user)) さんと友達になりました"
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("断る", role: .destructive) {
                        if serverMode {
                            Task { await friendService.reject(fromUid: relation.user.internalId) }
                        } else {
                            friendStore.reject(internalId: relation.user.internalId)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var friendsSection: some View {
        Section("友達") {
            if friendStore.friends.isEmpty {
                Text("まだ友達がいません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(friendStore.friends) { relation in
                HStack {
                    userRowLabel(relation.user)
                    reportButton(for: relation.user)
                    Spacer()
                    Toggle("見せない",
                           isOn: hideFromMeBinding(store: friendStore,
                                                   internalId: relation.user.internalId))
                        .font(.caption)
                        .fixedSize()
                    Button("ブロック", role: .destructive) {
                        blockTarget = relation.user
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private func reportButton(for user: AppUser) -> some View {
        if authService.uid != nil {
            Button("通報") { reportTarget = user }
                .font(.caption)
                .buttonStyle(.borderless)
                .disabled(reportService.isSending)
        }
    }

    /// ブロックした人（解除はここでも設定でもできる。実データは同じ1か所）
    private var blockedSection: some View {
        Section("ブロックした人") {
            ForEach(friendStore.blockedUsers) { user in
                HStack {
                    userRowLabel(user)
                    Spacer()
                    Button("解除") {
                        friendStore.unblock(internalId: user.internalId)
                        message = "\(friendDisplayName(user)) さんのブロックを解除しました"
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    /// 友達の行のラベル：犬種アイコン＋名前だけ。
    /// 表示IDは出さない（本人の原則「ID検索以外では全部友達の名前にする」、
    /// 修正バッチ4、2026-12-02）。
    /// アイコンの解決は地図・設定と同じ（未設定・未制作はミックスに寄せる）。
    private func userRowLabel(_ user: AppUser) -> some View {
        HStack(spacing: 10) {
            BreedIconView(asset: breedStore.markerIconAsset(breedId: user.breedId,
                                                             colorId: user.dogColorId),
                          size: 36)
            Text(friendDisplayName(user))
        }
    }
}

// MARK: - QRコード生成

/// CoreImage で QR コードを実際に生成する（外部ライブラリなし）
enum QRCodeRenderer {
    static func image(from string: String, scale: CGFloat = 12) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// 自分の表示IDの QR コード
struct MyQRView: View {
    @Environment(FriendStore.self) private var friendStore
    @Environment(AuthService.self) private var authService
    @Environment(\.dismiss) private var dismiss

    /// サインイン中はサーバー表示ID（検索で実際に引ける方）を出す
    private var effectiveId: String { authService.displayId ?? friendStore.me.publicId }

    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image = QRCodeRenderer.image(from: effectiveId) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                }
                Text(effectiveId)
                    .font(.title3.bold())
                    .onTapGesture {
                        UIPasteboard.general.string = effectiveId
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                if copied {
                    Text("コピーしました")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("このIDを相手に伝えて、友達画面の「友達を探す」で入力してもらうと友達申請できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .navigationTitle("自分のQR")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}

#if DEBUG
/// QR／コードで友達追加
/// 読み取り側：このモック版にはカメラ読み取りは入っていないため、コード手入力で追加する。
/// 仮想ユーザーのIDを一覧で見せるので、手入力の流れがそのまま動作確認できる。
struct QRAddView: View {
    @Environment(FriendStore.self) private var friendStore
    @Environment(AuthService.self) private var authService
    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var message: String?

    /// サインイン中はサーバー表示ID（検索で実際に引ける方）を出す
    private var effectiveId: String { authService.displayId ?? friendStore.me.publicId }

    var body: some View {
        NavigationStack {
            List {
                Section("自分のQR") {
                    HStack(spacing: 16) {
                        if let image = QRCodeRenderer.image(from: effectiveId) {
                            Image(uiImage: image)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 88, height: 88)
                        }
                        Text(effectiveId)
                            .font(.headline)
                            .textSelection(.enabled)
                    }
                }
                if friendStore.serverDriven {
                    Section {
                        Text("サインイン中は、コードでの追加は友達画面の「友達を探す」から表示IDで申請する形になります。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                Section("コードで追加") {
                    TextField("相手のID（例：wan-sora31）", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("追加") { addFromCode() }
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                #if DEBUG
                Section("仮想の相手（動作確認用）") {
                    ForEach(FriendStore.mockDirectory) { user in
                        Button { code = user.publicId } label: {
                            HStack {
                                Text("🐶 \(friendDisplayName(user))")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(user.publicId)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                #endif
                Section {
                    Text("カメラでのQR読み取りはまだ使えません。コード入力で追加できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                }
            }
            .navigationTitle("QRで追加")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func addFromCode() {
        switch friendStore.add(byCode: code) {
        case .added(let user):
            message = "\(friendDisplayName(user)) さんを追加しました"
            code = ""
        case .alreadyFriends(let user):
            message = "\(friendDisplayName(user)) さんとはすでに友達です"
        case .notFound:
            message = "そのIDの相手は見つかりませんでした"
        }
    }
}

#endif

/// ブロックした人の一覧（設定の「プライバシー・安全」から開く）。
/// 解除だけを行う画面で、実データは友達画面と同じ FriendStore の1か所。
struct BlockedUsersView: View {
    @Environment(FriendStore.self) private var friendStore
    @Environment(BreedStore.self) private var breedStore

    var body: some View {
        List {
            if friendStore.blockedUsers.isEmpty {
                Text("ブロックした人はいません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(friendStore.blockedUsers) { user in
                HStack(spacing: 10) {
                    BreedIconView(asset: breedStore.markerIconAsset(
                        breedId: user.breedId, colorId: user.dogColorId), size: 36)
                    Text(friendDisplayName(user))
                    Spacer()
                    Button("解除") {
                        friendStore.unblock(internalId: user.internalId)
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }
            Section {
                Text("ブロックすると友達でなくなり、お互いに位置と予定が見えなくなります。解除しても友達には戻りません（必要なら改めて申請してください）。ブロックは友達画面の各行から行えます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("ブロックした人")
    }
}

#Preview {
    FriendsView()
        .environment(FriendStore.preview)
        .environment(BreedStore())
        .environment(AuthService())
        .environment(FriendService())
}
