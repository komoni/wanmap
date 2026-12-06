import AuthenticationServices
import CryptoKit
import FirebaseAuth
import FirebaseFirestore
import Foundation
import Observation

/// サーバーアカウント（フェーズ2単位2-3）。
/// - Apple ID で Firebase Auth へサインインする
/// - 初回サインイン時に users/{uid} を作り、表示ID（wan-xxxxxx）を
///   displayIds コレクションで一意に採番する
/// - サインインは友達・共有機能のためのもの。未サインインでも
///   端末内の機能は従来どおり使える（アプリをゲートしない）
/// - 単位2-7：サインイン時に deletionJobs（削除の状態旗）が残っていたら
///   deletionPending を立て、RootView が削除の再開画面を差し込む。
///   あわせて lastActiveAt を更新する（ルールの休眠ゲートの材料）
@MainActor
@Observable
final class AuthService {

    /// Firebase Auth の uid（未サインインなら nil）
    private(set) var uid: String?
    /// サーバー表示ID（wan-xxxxxx）。プロフィール読み込み前は nil
    private(set) var displayId: String?
    /// サーバーに保存した表示名（Apple の氏名。未提供なら空）
    private(set) var serverDisplayName: String?
    /// サインイン処理中
    private(set) var isBusy = false
    /// 削除の途中状態がサーバーに残っている（単位2-7）。
    /// true の間、RootView は通常画面の代わりに削除の再開画面を出す
    private(set) var deletionPending = false
    /// 設定画面へ出す失敗メッセージ（成功時は nil）
    var errorMessage: String?

    var isSignedIn: Bool { uid != nil }

    @ObservationIgnored private var authListener: AuthStateDidChangeListenerHandle?
    @ObservationIgnored private var currentNonce: String?
    @ObservationIgnored private var deletionAuthorizationCode: String?

    /// 再認証直後のコードを1度だけ削除フローへ渡す（永続化・ログ出力しない）。
    func takeDeletionAuthorizationCode() -> String? {
        defer { deletionAuthorizationCode = nil }
        return deletionAuthorizationCode
    }
    @ObservationIgnored private var ensuringProfile = false

    init() {
        authListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            guard let self else { return }
            Task { @MainActor in
                self.uid = user?.uid
                if let user {
                    await self.handleSignedIn(uid: user.uid, appleDisplayName: nil)
                } else {
                    self.displayId = nil
                    self.serverDisplayName = nil
                    self.deletionPending = false
                }
            }
        }
    }

    // MARK: - Apple サインイン

    /// SignInWithAppleButton の onRequest から呼ぶ。nonce を発行して保持し、
    /// ハッシュ化したものを Apple へ渡す（Firebase の作法）。
    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonce()
        currentNonce = nonce
        request.requestedScopes = [.fullName]
        request.nonce = Self.sha256(nonce)
    }

    /// SignInWithAppleButton の onCompletion から呼ぶ。
    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            // 本人のキャンセルはエラーとして見せない
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = "サインインできませんでした。通信状態を確認してもう一度お試しください"
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8),
                  let nonce = currentNonce else {
                errorMessage = "サインイン情報を確認できませんでした。もう一度お試しください"
                return
            }
            currentNonce = nil
            isBusy = true
            defer { isBusy = false }
            do {
                let oauthCredential = OAuthProvider.appleCredential(withIDToken: idToken,
                                                                    rawNonce: nonce,
                                                                    fullName: credential.fullName)
                let authResult = try await Auth.auth().signIn(with: oauthCredential)
                let appleName = credential.fullName.map {
                    PersonNameComponentsFormatter().string(from: $0)
                }
                await handleSignedIn(uid: authResult.user.uid, appleDisplayName: appleName)
            } catch {
                errorMessage = "サインインできませんでした。通信状態を確認してもう一度お試しください"
            }
        }
    }

#if DEBUG
    // MARK: - テスト用サインイン（デバッグ専用）

    /// シミュレーターでの2アカウント検証専用。Sign in with Apple は
    /// シミュレーターで新規 Apple ID の本人確認が通らないため、
    /// デバッグビルドだけメール/パスワードの経路を用意する。
    /// Release（TestFlight の archive）ビルドには一切含まれない。
    func testSignIn(email: String, password: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let authResult = try await Auth.auth().signIn(withEmail: email, password: password)
            errorMessage = nil
            await handleSignedIn(uid: authResult.user.uid, appleDisplayName: nil)
        } catch {
            errorMessage = "テスト用サインインに失敗しました：\(error.localizedDescription)"
        }
    }

    /// テスト用アカウントの新規作成。成功時はそのままサインイン状態になり、
    /// プロフィール作成（users/{uid}＋表示ID採番）は Apple 経路と共通の
    /// handleSignedIn へ寄せる（表示名は空文字で作る）。
    func testCreateAccount(email: String, password: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let authResult = try await Auth.auth().createUser(withEmail: email, password: password)
            errorMessage = nil
            await handleSignedIn(uid: authResult.user.uid, appleDisplayName: nil)
        } catch {
            errorMessage = "テストアカウントを作成できませんでした：\(error.localizedDescription)"
        }
    }
#endif

    func signOut() {
        do {
            try Auth.auth().signOut()
            errorMessage = nil
        } catch {
            errorMessage = "サインアウトできませんでした"
        }
    }

    /// アカウント削除の最終段（Auth ユーザー削除）で再認証が要る時に使う。
    /// configureAppleRequest で nonce を用意してから、SignInWithAppleButton の
    /// onCompletion の結果をここへ渡す。成功したら true。
    func reauthenticateApple(_ result: Result<ASAuthorization, Error>) async -> Bool {
        deletionAuthorizationCode = nil
        guard case .success(let authorization) = result,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8),
              let nonce = currentNonce,
              let user = Auth.auth().currentUser else {
            return false
        }
        currentNonce = nil
        let oauthCredential = OAuthProvider.appleCredential(withIDToken: idToken,
                                                            rawNonce: nonce,
                                                            fullName: credential.fullName)
        do {
            try await user.reauthenticate(with: oauthCredential)
            deletionAuthorizationCode = credential.authorizationCode.flatMap {
                String(data: $0, encoding: .utf8)
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - サインイン後の共通処理（削除の再開チェック→プロフィール）

    /// 削除の状態旗（deletionJobs/{uid}）が残っていたら、プロフィールには
    /// 触らず deletionPending を立てる（削除の再開が優先。設計 v0.3）。
    /// 旗の読み取りに失敗した時は「旗なし」と決めつけない：削除済みの
    /// users 文書が無い状態で ensureProfile へ進むと、新規プロフィールを
    /// 作って削除途中のアカウントを復活させてしまう（修正バッチ2で発見）。
    /// 判定できない時はプロフィールに触らず、再判定の機会を待つ。
    private func handleSignedIn(uid: String, appleDisplayName: String?) async {
        switch await deletionJobState(uid: uid) {
        case .exists:
            deletionPending = true
            displayId = nil
            serverDisplayName = nil
        case .absent:
            deletionPending = false
            await ensureProfile(uid: uid, appleDisplayName: appleDisplayName)
        case .unknown:
            // 前面復帰時（retryPendingSignInCheck）か次のサインインで再判定する
            return
        }
    }

    private enum DeletionJobState {
        case exists
        case absent
        case unknown
    }

    private func deletionJobState(uid: String) async -> DeletionJobState {
        do {
            // 起動直後のキャッシュに古い「無い」が残っていると再開を取りこぼす
            // ため、サーバー側の状態で判定する
            let doc = try await Firestore.firestore()
                .collection("deletionJobs").document(uid)
                .getDocument(source: .server)
            return doc.exists ? .exists : .absent
        } catch {
            return .unknown
        }
    }

    /// 削除旗の判定が通信失敗で持ち越しになった時、前面復帰のタイミングで
    /// 再判定するための入口（RootView の scenePhase から呼ぶ）。
    /// プロフィール未読込（表示IDが nil）で、削除の再開ゲート表示中でない
    /// 時だけ動く。
    func retryPendingSignInCheck() async {
        guard let uid, displayId == nil, !deletionPending else { return }
        await handleSignedIn(uid: uid, appleDisplayName: nil)
    }

    /// 削除が完了した時に、再開ゲートを確実に下ろす（AccountDeletionView
    /// から呼ぶ）。Auth ユーザー削除に伴うサインアウトでも下りるが、
    /// セッションが既に無いまま完了する経路ではリスナー通知が来ないため、
    /// 明示的にも下ろす。
    func clearDeletionPending() {
        deletionPending = false
    }

    // MARK: - プロフィール（users ドキュメントと表示IDの採番）

    /// users/{uid} があれば読み、無ければ表示IDを採番して作る。
    /// 採番は displayIds への create（ルールで create のみ許可・上書き不可）と
    /// users 作成を1つのバッチにまとめる。万一同じ候補が同時に出ても、
    /// 後からのバッチは displayIds 側が更新扱いでルールに弾かれ、
    /// バッチごと失敗するので、別候補で再試行する。
    private func ensureProfile(uid: String, appleDisplayName: String?) async {
        guard !ensuringProfile else { return }
        ensuringProfile = true
        defer { ensuringProfile = false }

        let db = Firestore.firestore()
        let userRef = db.collection("users").document(uid)
        do {
            let snapshot = try await userRef.getDocument()
            if let data = snapshot.data() {
                displayId = data["displayId"] as? String
                serverDisplayName = data["displayName"] as? String
                // users 側の deleting 旗だけが残っている場合も再開扱いにする
                if data["deleting"] as? Bool == true {
                    deletionPending = true
                }
                // 最終ログインを記録する（休眠ゲートの材料。失敗しても流れは止めない）
                try? await userRef.setData(
                    ["lastActiveAt": FieldValue.serverTimestamp()], merge: true)
                return
            }
        } catch {
            errorMessage = "プロフィールを読み込めませんでした"
            return
        }

        let name = appleDisplayName ?? ""
        for _ in 0..<8 {
            let candidate = DisplayID.generate()
            let batch = db.batch()
            batch.setData(["uid": uid],
                          forDocument: db.collection("displayIds").document(candidate))
            batch.setData([
                "displayId": candidate,
                "displayName": name,
                "createdAt": FieldValue.serverTimestamp(),
                "lastActiveAt": FieldValue.serverTimestamp(),
                "schemaVersion": 1,
            ], forDocument: userRef)
            do {
                try await batch.commit()
                displayId = candidate
                serverDisplayName = name
                errorMessage = nil
                return
            } catch {
                continue // 候補の衝突など。別候補で再試行する
            }
        }
        errorMessage = "表示IDを発行できませんでした。時間をおいてもう一度お試しください"
    }

    // MARK: - nonce

    private static func randomNonce(length: Int = 32) -> String {
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var rng = SystemRandomNumberGenerator()
        result.reserveCapacity(length)
        for _ in 0..<length {
            result.append(charset[Int.random(in: 0..<charset.count, using: &rng)])
        }
        return result
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
