import AuthenticationServices
import SwiftUI

/// アカウント削除の画面（単位2-7）。設定から開く通常の導線と、
/// 削除の再開（サインイン直後に RootView が通常画面の上へ差し込む）の
/// 両方で使う。再開モード（isResumeGate）では、削除を終えるまで
/// 他の画面へ進ませない。
struct AccountDeletionView: View {
    @Environment(AuthService.self) private var authService
    @State private var service = AccountDeletionService()
    @State private var showConfirm = false
    @State private var reauthError: String?
    var isResumeGate = false

    var body: some View {
        Form {
            if let warning = service.revocationWarning {
                Section {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("deletionRevocationWarning")
                }
            }
            if !authService.isSignedIn {
                // 再開ゲート表示中は設定画面へ到達できないため、案内だけで
                // 終わらせず、この画面から直接サインインできるようにする
                // （修正バッチ2：ゲートの死路対策）
                Section {
                    Text("アカウントの削除には、Apple IDでのサインインが必要です。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("deletionSignInNotice")
                    SignInWithAppleButton(.signIn) { request in
                        authService.configureAppleRequest(request)
                    } onCompletion: { result in
                        Task { await authService.completeAppleSignIn(result) }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 44)
                    .accessibilityIdentifier("deletionSignInButton")
                    if authService.isBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("サインイン中…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let errorMessage = authService.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            } else {
                switch service.phase {
                case .done:
                    doneSection
                case .working:
                    workingSection
                case .needsReauthentication:
                    reauthSection
                case .idle, .failed:
                    confirmSections
                }
            }
        }
        .navigationTitle(isResumeGate ? "アカウント削除の続き" : "アカウントを削除")
        .navigationBarTitleDisplayMode(.inline)
        // 削除が完了したら再開ゲートを確実に下ろす（サインアウト通知が
        // 来ない経路でも通常画面へ戻れるように。修正バッチ2）
        .onChange(of: service.phase) { _, phase in
            if phase == .done {
                authService.clearDeletionPending()
            }
        }
    }

    // MARK: - 確認（開始前・失敗後の再試行）

    @ViewBuilder
    private var confirmSections: some View {
        if isResumeGate {
            Section {
                Text("前回のアカウント削除が途中で終わっています。続きを行います。")
                    .font(.callout)
                    .accessibilityIdentifier("deletionResumeNotice")
            }
        }
        Section {
            Text("サーバーに保存された、あなたの次の情報が削除されます。")
                .font(.callout)
            Text("・プロフィールと表示ID\n・登録した予定と「今ここ」\n・友達関係と友達申請\n・見せない／ブロックの設定")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("端末内に保存された情報（この端末の予定など）は残ります。送信済みのご意見・ご要望は、この操作では削除されません。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("削除されるもの")
        }
        Section {
            Button(role: .destructive) {
                showConfirm = true
            } label: {
                HStack {
                    Spacer()
                    Text(isResumeGate ? "削除の続きを実行する" : "アカウントを削除する")
                    Spacer()
                }
            }
            .accessibilityIdentifier("deleteAccountStartButton")
            if service.phase == .failed {
                Text(service.statusText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("deletionErrorText")
            }
        }
        // 確認は alert で出す。confirmationDialog はポップオーバー表示になると
        // 「やめる」が明示されず外タップでしか閉じられないため（ビルド16の実機指摘）
        .alert("本当に削除しますか？", isPresented: $showConfirm) {
            Button("削除する", role: .destructive) {
                Task { await startDeletion() }
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("この操作は取り消せません。")
        }
    }

    // MARK: - 実行中

    private var workingSection: some View {
        Section {
            HStack {
                ProgressView()
                Text(service.statusText)
                    .font(.callout)
            }
            .accessibilityIdentifier("deletionStatusText")
        }
    }

    // MARK: - 再認証

    private var reauthSection: some View {
        Section {
            Text(service.statusText)
                .font(.callout)
                .accessibilityIdentifier("deletionReauthNotice")
            SignInWithAppleButton(.signIn) { request in
                authService.configureAppleRequest(request)
            } onCompletion: { result in
                Task {
                    if await authService.reauthenticateApple(result) {
                        reauthError = nil
                        await service.finishAfterReauthentication(
                            authorizationCode: authService.takeDeletionAuthorizationCode())
                    } else {
                        // 本人のキャンセルは無言でよい。それ以外の失敗は
                        // 理由を見せる（無言だと「押しても進まないエラー
                        // 状態」に見える。修正バッチ2）
                        switch result {
                        case .failure(let error)
                            where (error as? ASAuthorizationError)?.code == .canceled:
                            reauthError = nil
                        default:
                            reauthError = "本人確認できませんでした。通信状態を確認して、もう一度お試しください"
                        }
                    }
                }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 48)
            .accessibilityIdentifier("deletionReauthButton")
            if let reauthError {
                Text(reauthError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("deletionReauthErrorText")
            }
        }
    }

    // MARK: - 完了

    private var doneSection: some View {
        Section {
            Label("削除が完了しました", systemImage: "checkmark.circle.fill")
                .foregroundStyle(WanStyle.coral)
                .accessibilityIdentifier("deletionDoneMessage")
            Text("サーバー上のアカウント情報は削除されました。アプリはサインインしていない状態に戻ります。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func startDeletion() async {
        guard let uid = authService.uid else { return }
        await service.run(uid: uid, displayId: authService.displayId)
    }
}
