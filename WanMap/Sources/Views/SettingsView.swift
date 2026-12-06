import AuthenticationServices
import PhotosUI
import SwiftUI

/// 設定画面
/// - 自分のID（表示ID・内部ID）の確認
/// - 予定チップの色（テーマ設定 ThemeStore。タップで即変更・即保存）
/// - 見た目の比較案（ボタンの色／カレンダーヘッダーの段数。AppearanceStore）
/// - 音と触覚（効果音・触覚のON/OFFと試聴。FeedbackSettings／FeedbackService）
/// - 「見せない相手」リスト：友達画面と同じ FriendStore のデータを触るので連動する
/// - アカウント削除（単位2-7で実装。AccountDeletionView へ遷移）と、
///   ブロックした人（P0-3で実装。一覧で解除でき、ブロックは友達画面から）
/// - Instagram連携は行わない（公式APIの制約により2026-11-13に不採用を決定）
/// - 位置情報の扱い（端末内のみ・「今ここ」は2時間で消去）の説明と非表示モード
/// - ローカルデータ（予定・友達・追加した場所）のリセット（確認ダイアログ付き）
struct SettingsView: View {
    @Environment(FriendStore.self) private var friendStore
    @Environment(ThemeStore.self) private var themeStore
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(FeedbackSettings.self) private var feedbackSettings
    @Environment(FeedbackService.self) private var feedback
    @Environment(AuthService.self) private var authService
    @Environment(BreedStore.self) private var breedStore
    @Environment(MarkerSettings.self) private var markerSettings
    @Environment(DogPhotoStore.self) private var dogPhotoStore
    @Environment(PlanStore.self) private var planStore
    @Environment(UserPlaceStore.self) private var userPlaceStore
    @Environment(LocationService.self) private var location
    @Environment(\.dismiss) private var dismiss

    /// 自分の犬の名前の入力欄（確定タイミングでのみ FriendStore へ反映する）
    @State private var dogNameText = ""
    /// 名前入力欄のフォーカス（キーボードの「完了」で閉じるために使う）
    @FocusState private var dogNameFocused: Bool
    @State private var showResetConfirm = false
    /// リセット結果の表示文。失敗を成功として見せないため、結果に応じて出し分ける
    @State private var resetMessage: String?
    @State private var resetHadFailure = false
    /// 写真の選択（PhotosPicker の提示と選択結果、写真チップ 2026-12-01）
    @State private var showPhotoPicker = false
    @State private var photoPickerItem: PhotosPickerItem?
    /// 切り抜き待ちの写真と切り抜きシートの提示
    @State private var pendingCropImage: UIImage?
    @State private var showPhotoCrop = false
    /// 写真をやめる確認（破壊的操作のため .alert で出す。DEV_LESSONS 事例25）
    @State private var showPhotoClearConfirm = false
    /// 飾りのカスタム画像の選択（PhotosPicker の提示と選択結果、2026-12-06）
    @State private var showDecorationImagePicker = false
    @State private var decorationPickerItem: PhotosPickerItem?
    /// カスタム画像をやめる確認（保存した画像を消す操作のため .alert で出す。事例25）
    @State private var showDecorationClearConfirm = false
#if DEBUG
    /// テスト用サインイン（デバッグ専用）の入力欄
    @State private var testEmail = ""
    @State private var testPassword = ""
#endif

    var body: some View {
        @Bindable var location = location
        @Bindable var themeStore = themeStore
        @Bindable var appearanceStore = appearanceStore
        @Bindable var feedbackSettings = feedbackSettings
        @Bindable var markerSettings = markerSettings
        NavigationStack {
            List {
                // サーバーアカウント（フェーズ2）。友達・共有に使う。
                // 未サインインでも端末内の機能は従来どおり使える。
                Section("アカウント") {
                    if authService.isSignedIn {
                        HStack {
                            Text("サーバー表示ID")
                            Spacer()
                            Text(authService.displayId ?? "発行中…")
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        if let name = authService.serverDisplayName, !name.isEmpty {
                            HStack {
                                Text("表示名")
                                Spacer()
                                Text(name)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("サインアウト", role: .destructive) {
                            authService.signOut()
                        }
                    } else {
                        SignInWithAppleButton(.signIn) { request in
                            authService.configureAppleRequest(request)
                        } onCompletion: { result in
                            Task { await authService.completeAppleSignIn(result) }
                        }
                        .signInWithAppleButtonStyle(.black)
                        .frame(height: 44)
                        Text("友達と予定や「今ここ」を共有するには、Apple IDでのサインインが必要です。サインインしなくても、端末内の機能は今までどおり使えます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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

                Section("自分のID") {
                    HStack {
                        Text("表示ID")
                        Spacer()
                        Text(friendStore.me.publicId)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    // 表示IDが「友達に伝えるID」であることを明記する
                    // （round2 P2-1）
                    Text("友達に伝えるIDです。友達はこのIDであなたを探せます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // 内部ID（usr-…）は利用者向けには出さず、サポート用として
                    // 折りたたみの中だけに置く（round2 P2-1。round1 P2-12の再掲分）
                    DisclosureGroup("サポート用ID（通常は使いません）") {
                        HStack {
                            Text("内部ID")
                            Spacer()
                            Text(friendStore.me.internalId)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }

                // 自分の犬（任意設定）。初回に強制はしない。犬種・毛色は
                // 地図の犬種アイコンの材料になり、未設定の犬はミックスで表示される。
                Section {
                    HStack(spacing: 12) {
                        if let photo = dogPhotoStore.myPhoto {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 52, height: 52)
                                .clipShape(Circle())
                        } else {
                            BreedIconView(asset: breedStore.markerIconAsset(
                                breedId: friendStore.me.breedId,
                                colorId: friendStore.me.dogColorId), size: 52)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(friendStore.me.dogName ?? "名前は未設定")
                                .font(.headline)
                            Text(myDogSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text("写真")
                        Spacer()
                        if let photo = dogPhotoStore.myPhoto {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())
                        }
                        Button(dogPhotoStore.myPhoto == nil ? "設定する" : "変更する") {
                            showPhotoPicker = true
                        }
                        .accessibilityIdentifier("dogPhotoSetButton")
                    }
                    if dogPhotoStore.myPhoto != nil {
                        Button("写真をやめる", role: .destructive) {
                            showPhotoClearConfirm = true
                        }
                        .accessibilityIdentifier("dogPhotoClearButton")
                    }
                    // 写真が見える条件は「自分の地図」と「友達の地図」で分けて書く
                    // （round2 P0-9：条件なしに「友達の地図でも表示されます」と
                    // 書かれていて、未サインインでも公開されるように読めた。
                    // 対象が犬の写真であることも明示する）
                    Text("写真を設定すると、下の「チップの種類」を「写真」にした時、自分の地図でこの犬の写真がチップに表示されます。友達の地図にこの犬の写真が表示されるのは、サインインして友達と共有している時だけです。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(authService.isSignedIn
                         ? "現在はサインイン中のため、友達の地図にもこの犬の写真が表示されます。"
                         : "現在はサインインしていないため、友達の地図には表示されません。後からサインインすると、その時点から友達の地図にも表示されるようになります。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // チップの種類は写真のすぐ下に置く（2026-12-06、本人の指示）。
                    // 別の場所（旧「地図の表示」セクション）にあったため写真を
                    // 入れても表示方法の切り替えに気付かれなかった。保存先
                    // （MarkerSettings／UserDefaults キー）と挙動は従来どおり。
                    Picker("チップの種類", selection: $markerSettings.chipStyle) {
                        ForEach(MarkerChipStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .accessibilityIdentifier("markerChipStylePicker")
                    Text("地図に出る予定・今ここのチップの見た目です。「犬種アイコン」では、犬種が未設定の犬はミックスのアイコンで表示されます。「写真」では、写真を設定した犬は写真で、写真が無い犬は犬種アイコンで表示されます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("名前")
                        TextField("犬の名前", text: $dogNameText)
                            .multilineTextAlignment(.trailing)
                            .focused($dogNameFocused)
                            .onSubmit { commitDogName() }
                            .accessibilityIdentifier("myDogNameField")
                    }
                    NavigationLink {
                        BreedPickerView(currentBreedId: friendStore.me.breedId) { breedId in
                            friendStore.updateMyDogBreed(breedId: breedId)
                        }
                    } label: {
                        HStack {
                            Text("犬種")
                            Spacer()
                            Text(myBreed?.name ?? "未設定")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("breedPickerLink")
                    if let breed = myBreed, !breed.colors.isEmpty {
                        LazyVGrid(columns: colorColumns, spacing: 8) {
                            ForEach(breed.colors) { color in
                                BreedColorCell(
                                    color: color,
                                    isSelected: friendStore.me.dogColorId == color.id
                                ) {
                                    friendStore.updateMyDogColor(colorId: color.id)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        if friendStore.me.dogColorId != nil {
                            Button("毛色を設定しない") {
                                friendStore.updateMyDogColor(colorId: nil)
                            }
                            .font(.caption)
                        }
                    }
                } header: {
                    Text("自分の犬")
                } footer: {
                    Text("任意の設定です。設定しなくても今まで通り使えます。犬種を選ぶと、地図の「犬種アイコン」で自分の犬の顔が出ます。")
                }

                Section("デザイン") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("予定チップの色")
                        HStack(spacing: 14) {
                            ForEach(ThemeStore.chipColorPresets) { preset in
                                chipSwatch(preset)
                            }
                        }
                        Text(themeStore.chipColorPreset.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                // 見た目の比較案（デザイン・気持ちよさ第一弾）。
                // 本人がスクショで見比べて選ぶための切り替えで、選ばれた方を後に既定化する。
                Section {
                    Picker("テーマ", selection: $themeStore.appTheme) {
                        ForEach(ThemeStore.AppTheme.allCases, id: \.self) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .accessibilityIdentifier("appThemePicker")
                    Picker("強調色", selection: $appearanceStore.buttonVariant) {
                        ForEach(AppearanceStore.ButtonVariant.allCases, id: \.self) { variant in
                            Text(variant.displayName).tag(variant)
                        }
                    }
                    Picker("カレンダーのヘッダー", selection: $appearanceStore.headerLayout) {
                        ForEach(AppearanceStore.HeaderLayout.allCases, id: \.self) { layout in
                            Text(layout.displayName).tag(layout)
                        }
                    }
                    Picker("カレンダーの飾り", selection: $appearanceStore.decorationStyle) {
                        ForEach(AppearanceStore.DecorationStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .accessibilityIdentifier("decorationStylePicker")
                    // カスタム画像の選択はこの Picker を錨に提示する
                    // （常時ある部品に付け、条件付きの行の出現と競合させない）
                    .photosPicker(isPresented: $showDecorationImagePicker,
                                  selection: $decorationPickerItem, matching: .images)
                    .onChange(of: decorationPickerItem) { _, newItem in
                        guard let newItem else { return }
                        Task { @MainActor in
                            if let data = try? await newItem.loadTransferable(type: Data.self),
                               let image = UIImage(data: data) {
                                appearanceStore.setCustomImage(image)
                            }
                            decorationPickerItem = nil
                        }
                    }
                    // カスタム画像の導線（カスタム選択時だけ出す、2026-12-06）。
                    // 選んだ画像はフッターとタブ切り替えカーテンの両方に効く
                    if appearanceStore.decorationStyle == .custom {
                        HStack {
                            Text("カスタム画像")
                            Spacer()
                            if let image = appearanceStore.customImage {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Button(appearanceStore.customImage == nil ? "選ぶ" : "変更する") {
                                showDecorationImagePicker = true
                            }
                            .accessibilityIdentifier("decorationCustomImageButton")
                        }
                        if appearanceStore.customImage != nil {
                            Button("カスタム画像をやめる") {
                                showDecorationClearConfirm = true
                            }
                            .accessibilityIdentifier("decorationCustomClearButton")
                        }
                        Text("選んだ画像が、カレンダーの飾りとタブ切り替えの飾りの両方に使われます。画像はこの端末の中にだけ保存されます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("見た目")
                } footer: {
                    Text("テーマはカレンダー画面の配色をまとめて切り替えます（地図など他の画面は今の配色のままです）。「強調色」はテーマがパステルの時に、今日ボタン・矢印・ヘッダーのアイコン・今日の丸・＋ボタン・選択中のタブ・月の見出しに効きます。ダーク／クールではテーマ側の強調色を使います。")
                }

                Section {
                    Toggle("効果音", isOn: $feedbackSettings.soundEnabled)
                    Toggle("触覚フィードバック", isOn: $feedbackSettings.hapticsEnabled)
                    Button("効果を試す") { feedback.preview() }
                } header: {
                    Text("音と触覚")
                } footer: {
                    Text("効果音はサイレントモードでは鳴りません。触覚設定はこのアプリが追加する振動に適用されます（端末や標準部品の振動までは止めません）。「効果を試す」は設定にかかわらず1回だけ鳴ります。")
                }

                Section {
                    ForEach(friendStore.friends) { relation in
                        HStack {
                            BreedIconView(asset: breedStore.markerIconAsset(
                                breedId: relation.user.breedId,
                                colorId: relation.user.dogColorId), size: 28)
                            Text(friendDisplayName(relation.user))
                            Spacer()
                            Toggle("見せない",
                                   isOn: hideFromMeBinding(store: friendStore,
                                                           internalId: relation.user.internalId))
                                .font(.caption)
                                .fixedSize()
                        }
                    }
                    if friendStore.friends.isEmpty {
                        Text("友達がいません")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("見せない相手")
                } footer: {
                    Text("ここでオンにした相手には、自分の位置と存在が見えません。友達画面の「見せない」と同じリストです。")
                }

                // プライバシー・安全。アカウント削除は単位2-7で実装済み
                // （AccountDeletionView へ遷移）。ブロックした人は P0-3
                // （2026-12-05）で実装済み：一覧（BlockedUsersView）で
                // 件数の確認と解除ができる。ブロック自体は友達画面の行から。
                Section {
                    NavigationLink {
                        BlockedUsersView()
                    } label: {
                        HStack {
                            Text("ブロックした人")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(friendStore.blockedUsers.count)件")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("blockedPeopleRow")
                    if authService.isSignedIn {
                        NavigationLink {
                            AccountDeletionView()
                        } label: {
                            Text("アカウントを削除")
                                .foregroundStyle(.primary)
                        }
                        .accessibilityIdentifier("deleteAccountRow")
                    } else {
                        // 未サインインでは削除は行えない。押せる見た目の
                        // まま出さず、無効化した行として理由つきで淡く出す
                        // （round2 P1-4）
                        Button {
                        } label: {
                            HStack {
                                Text("アカウントを削除")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("サインインすると表示されます")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(true)
                        .accessibilityIdentifier("deleteAccountRow")
                    }
                } header: {
                    Text("プライバシー・安全")
                } footer: {
                    Text("アカウント削除はサインイン中に行えます。サーバーに保存されたプロフィール・予定・友達関係が削除されます。")
                }

                Section {
                    Toggle("自分の位置を表示しない", isOn: $location.hideMode)
                    HStack {
                        Text("位置情報の許可")
                        Spacer()
                        Text(authorizationStatusText)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("位置情報")
                } footer: {
                    Text(locationFooterText)
                }

                // ご意見・ご要望（単位2-6）。サーバーの共通受け口へ送る。
                // 送信にはサインインが要る（フォーム側で案内する）。
                Section {
                    NavigationLink {
                        FeedbackFormView()
                    } label: {
                        Text("意見・要望を送る")
                    }
                    .accessibilityIdentifier("feedbackFormLink")
                } footer: {
                    Text("要望や不具合の報告は、開発側へ直接届きます。")
                }

                Section("データ") {
                    Button("データをリセット", role: .destructive) {
                        showResetConfirm = true
                    }
                    if let resetMessage {
                        Text(resetMessage)
                            .font(.caption)
                            .foregroundStyle(resetHadFailure ? Color.red : Color.secondary)
                    }
                }

#if DEBUG
                // テスト用サインイン（デバッグ専用）。シミュレーターでの
                // 2アカウント検証に使う。List の末尾に置き、既存項目の
                // 位置を動かさない（DEV_LESSONS 事例23）。Release には含まれない。
                if !authService.isSignedIn {
                    Section("テスト用サインイン（デバッグ専用）") {
                        TextField("メールアドレス", text: $testEmail)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("パスワード", text: $testPassword)
                            .textContentType(.password)
                        Button("テストアカウント作成") {
                            Task {
                                await authService.testCreateAccount(
                                    email: testEmail, password: testPassword)
                            }
                        }
                        Button("サインイン") {
                            Task {
                                await authService.testSignIn(
                                    email: testEmail, password: testPassword)
                            }
                        }
                    }
                }
#endif
                Section("このアプリについて") {
                    Link("プライバシーポリシー", destination: URL(string: "https://komoni.github.io/wanmap/privacy/")!)
                    Link("利用規約", destination: URL(string: "https://komoni.github.io/wanmap/terms/")!)
                    Link("サポート", destination: URL(string: "https://komoni.github.io/wanmap/support/")!)
                }
            }
            .navigationTitle("設定")
            .onAppear { dogNameText = friendStore.me.dogName ?? "" }
            .onChange(of: friendStore.me.internalId) { _, _ in
                // データリセットで自分が作り直されたら入力欄も追随させる
                dogNameText = friendStore.me.dogName ?? ""
            }
            .onDisappear { commitDogName() }
            .onChange(of: location.hideMode) { _, hidden in
                // 非表示をやめたら、本人の操作として取得を再開する
                if !hidden { location.requestPermissionAndStart() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .toolbar {
                // キーボードの「完了」（キーボード表示中だけ出る）。
                // 名前入力欄はキーボードに隠れて閉じにくい、という実機フィードバック対応。
                // 押したら名前を確定してからキーボードを閉じる
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") {
                        commitDogName()
                        dogNameFocused = false
                    }
                }
            }
            .confirmationDialog("データをリセット", isPresented: $showResetConfirm) {
                Button("すべて消す", role: .destructive) {
                    let result = planStore.resetAllData()
                    friendStore.resetAll()
                    userPlaceStore.resetAll()
                    if !result.fileReset {
                        // 予定ファイル自体を初期化できなかった場合は成功として見せない
                        resetHadFailure = true
                        resetMessage = "予定のリセットに失敗しました：" + result.failures.joined(separator: "／")
                    } else if result.failures.isEmpty {
                        resetHadFailure = false
                        resetMessage = "リセットしました"
                    } else {
                        // 本体の初期化はできたが、退避ファイルの削除などで失敗が残った
                        resetHadFailure = true
                        resetMessage = "リセットしました（ただし一部失敗：" + result.failures.joined(separator: "／") + "）"
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("この端末に保存した予定・友達・追加した場所のデータをすべて消します。自分のIDも新しく作り直されます。")
            }
            // 写真の選択→切り抜き→保存（写真チップ、2026-12-01）。
            // シートは画面の根に付ける（DEV_LESSONS 事例20）
            .photosPicker(isPresented: $showPhotoPicker,
                          selection: $photoPickerItem, matching: .images)
            .onChange(of: photoPickerItem) { _, newItem in
                guard let newItem else { return }
                Task { @MainActor in
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        pendingCropImage = image
                        showPhotoCrop = true
                    }
                    photoPickerItem = nil
                }
            }
            .sheet(isPresented: $showPhotoCrop) {
                if let image = pendingCropImage {
                    DogPhotoCropView(image: image, onConfirm: { rect in
                        if let data = DogPhotoProcessor.chipJPEG(from: image, squareRect: rect) {
                            dogPhotoStore.setMyPhoto(jpegData: data)
                        }
                        showPhotoCrop = false
                        pendingCropImage = nil
                    }, onCancel: {
                        showPhotoCrop = false
                        pendingCropImage = nil
                    })
                }
            }
            .alert("写真をやめますか", isPresented: $showPhotoClearConfirm) {
                Button("やめる", role: .destructive) {
                    dogPhotoStore.clearMyPhoto()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("地図のチップは犬種アイコンの表示に戻ります。友達の画面でも写真は表示されなくなります。")
            }
            // 飾りを「カスタム画像」に切り替えて画像がまだ無い時は、
            // そのまま写真を選ぶ所まで案内する（2026-12-06）
            .onChange(of: appearanceStore.decorationStyle) { _, newStyle in
                if newStyle == .custom, appearanceStore.customImage == nil {
                    showDecorationImagePicker = true
                }
            }
            .alert("カスタム画像をやめますか", isPresented: $showDecorationClearConfirm) {
                Button("やめる", role: .destructive) {
                    appearanceStore.clearCustomImage()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("選んだ画像はこの端末から消え、飾りは恐竜ハスキーに戻ります。")
            }
        }
    }

    // MARK: - 自分の犬まわり

    private var myBreed: Breed? { breedStore.breed(id: friendStore.me.breedId) }

    private var myDogSummary: String {
        guard let breed = myBreed else { return "犬種は未設定（ミックスで表示）" }
        if let color = breed.color(id: friendStore.me.dogColorId) {
            return "\(breed.name)・\(color.name)"
        }
        return breed.name
    }

    private var colorColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 84), spacing: 8)]
    }

    /// 名前入力の確定（改行・画面を閉じる時に呼ぶ）。変わっていない時は何もしない
    private func commitDogName() {
        if dogNameText != (friendStore.me.dogName ?? "") {
            friendStore.updateMyDogName(dogNameText)
        }
    }

    /// チップ色のスウォッチ（円）。選択中はコーラルのリング＋チェックで示す。
    /// タップで即変更・即保存される（ThemeStore 側で UserDefaults に書く）。
    private func chipSwatch(_ preset: ThemeStore.ChipColorPreset) -> some View {
        let isSelected = themeStore.chipColorPreset.id == preset.id
        return Button {
            themeStore.selectChipColor(id: preset.id)
        } label: {
            Circle()
                .fill(preset.color)
                .frame(width: 36, height: 36)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(WanStyle.cocoa)
                    }
                }
                .overlay {
                    Circle()
                        .strokeBorder(isSelected ? WanStyle.coral : Color.black.opacity(0.08),
                                      lineWidth: isSelected ? 2.5 : 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// 許可状態の表示名（現状を正直に書く。許可されていないのに
    /// バックグラウンドで動くとは書かない）
    private var authorizationStatusText: String {
        switch location.authorizationStatus {
        case .authorizedAlways: return "常に許可"
        case .authorizedWhenInUse: return "アプリ使用中のみ"
        case .denied, .restricted: return "許可されていません"
        case .notDetermined: return "未設定"
        @unknown default: return "不明"
        }
    }

    /// 位置情報の説明（P0-5、2026-12-05）。端末内に留まる現在地と、
    /// 「今ここ」を置いた時に共有で送る情報を分けて書き、アカウント欄の
    /// 共有説明・「今ここ」の範囲表示（P0-1）と矛盾しない文言にする。
    private var locationFooterText: String {
        var text = "現在地そのものはこの端末の中だけで使われ、勝手に外へ送られることはありません。外に送られるのは、本人が地図で「今ここ」を置いた時だけです。"
        if authService.isSignedIn {
            text += "サインイン中は、「今ここ」の場所が友達（共有に同意した相手）に2時間だけ見えるようになります。"
        } else {
            text += "サインインしていない時は、「今ここ」はこの端末だけに表示され、友達には見えません。"
        }
        text += "「今ここ」は置いてから2時間で自動的に消え、新しい位置を置くと前の場所は残りません。「今ここ」は本人が地図で置いた時だけ動き、移動に自動ではついてきません。現在地が更新されるのはアプリを開いている間だけです。"
        if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
            text += "位置情報が許可されていないため、「今ここ」は使えません。端末の設定アプリから許可できます（サインインとは別の設定です）。"
        }
        return text
    }
}

#Preview {
    SettingsView()
        .environment(FriendStore.preview)
        .environment(BreedStore())
        .environment(MarkerSettings(defaults: UserDefaults(suiteName: "preview-marker")!))
        .environment(ThemeStore())
        .environment(AppearanceStore())
        .environment(FeedbackSettings())
        .environment(FeedbackService(settings: FeedbackSettings()))
        .environment(AuthService())
        .environment(DogPhotoStore(documentsURL: FileManager.default.temporaryDirectory,
                                   cachesURL: FileManager.default.temporaryDirectory,
                                   defaults: UserDefaults(suiteName: "preview-photo")!))
        .environment(PlanStore(samplePlans: []))
        .environment(UserPlaceStore(samplePlaces: []))
        .environment(LocationService())
}
