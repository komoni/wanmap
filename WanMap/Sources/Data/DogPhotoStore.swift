import Foundation
import Observation
import UIKit

/// 犬の写真の加工（写真チップ、2026-12-01。設計 PHOTO_CHIP_DESIGN_2026-12-01 §2.1）。
/// 端末側で完結する純粋な変換で、Firestore の bytes フィールドへ書く前に
/// 「256px・JPEG・32KB以下」を決定的に保証する。単体テスト対象。
enum DogPhotoProcessor {
    /// 端末側の容量上限（ルール側のバックストップ 64KB に対する実上限）
    static let maxBytes = 32 * 1024
    /// 採用サイズ（チップ表示 26pt≒78px@3x に対して十分な解像度）
    static let primaryPixelSize = 256

    /// 中央の正方形で切り抜いてからチップ用 JPEG にする
    static func chipJPEG(from image: UIImage) -> Data? {
        guard let normalized = uprightImage(image) else { return nil }
        let side = min(normalized.size.width, normalized.size.height)
        let rect = CGRect(x: (normalized.size.width - side) / 2,
                          y: (normalized.size.height - side) / 2,
                          width: side, height: side)
        return chipJPEG(fromNormalized: normalized, squareRect: rect)
    }

    /// 切り抜き範囲（画像のポイント座標の正方形）を指定してチップ用 JPEG にする。
    /// 範囲は画像内に収まるよう丸める。範囲が不正なら中央の正方形に倒す。
    static func chipJPEG(from image: UIImage, squareRect: CGRect) -> Data? {
        guard let normalized = uprightImage(image) else { return nil }
        let bounds = CGRect(origin: .zero, size: normalized.size)
        var rect = squareRect.intersection(bounds)
        if rect.isNull || rect.width < 8 || rect.height < 8 {
            let side = min(bounds.width, bounds.height)
            rect = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2,
                          width: side, height: side)
        }
        // 正方形でない範囲は短い辺に合わせて中央寄せする
        let side = min(rect.width, rect.height)
        rect = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2,
                      width: side, height: side)
        return chipJPEG(fromNormalized: normalized, squareRect: rect)
    }

    private static func chipJPEG(fromNormalized image: UIImage, squareRect: CGRect) -> Data? {
        guard let cg = image.cgImage else { return nil }
        // 正規化済み画像は scale 1 のため、ポイント＝ピクセルで切り抜ける
        let cropRect = squareRect.integral.intersection(
            CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !cropRect.isNull, cropRect.width >= 8,
              let cropped = cg.cropping(to: cropRect) else { return nil }
        return encodeWithinLimit(UIImage(cgImage: cropped))
    }

    /// サイズ→品質の梯子を降りながら、maxBytes 以下に収まる JPEG を返す。
    /// 最終段（128px・低品質）でも実用上は数KBに収まるため、上限は決定的に守られる。
    static func encodeWithinLimit(_ image: UIImage) -> Data? {
        var smallest: Data?
        for size in [primaryPixelSize, 192, 128] {
            guard let resized = resized(image, pixelSize: size) else { continue }
            for quality in [0.7, 0.6, 0.5, 0.4, 0.3, 0.2] {
                guard let data = resized.jpegData(compressionQuality: quality) else { continue }
                if smallest == nil || data.count < smallest!.count { smallest = data }
                if data.count <= maxBytes { return data }
            }
        }
        return smallest
    }

    /// 向きを正し、scale 1 のビットマップとして描き直す（後段の切り抜きを単純にする）
    private static func uprightImage(_ image: UIImage) -> UIImage? {
        if image.imageOrientation == .up, image.scale == 1 { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func resized(_ image: UIImage, pixelSize: Int) -> UIImage? {
        let target = CGSize(width: pixelSize, height: pixelSize)
        if image.size == target { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// 犬の写真の保持（写真チップ、2026-12-01）。
/// - 自分の写真：加工済み JPEG を端末（Documents）に保存し、版数を持つ。
///   サーバーへの書き込みは FriendService が uploadHandler 経由で担う
///   （未サインイン時は端末内だけに残り、サインイン後に送られる）。
/// - 友達の写真：users 文書のリスナー（FriendService）が受け取った bytes を
///   版数をキーにメモリ＋ディスク（Caches）へ置く。表示側は
///   「uid＋版数」で引くため、差し替え・取りやめは版数の変化で自然に切り替わる。
@MainActor
@Observable
final class DogPhotoStore {
    /// 自分の犬の写真（未設定は nil）
    private(set) var myPhoto: UIImage?
    /// 自分の写真の JPEG 本体（サーバー同期の材料）
    private(set) var myPhotoData: Data?
    /// 自分の写真の版数（未設定の初期値は 0。設定・差し替え・取りやめで +1）
    private(set) var myPhotoVersion: Int

    /// サーバーへのアップロード転送先（FriendService が開始時に設定する）。
    /// 引数は（写真 Data・版数）。Data=nil を送るのは clearMyPhoto
    /// （利用者の「写真をやめる」明示操作）だけで、それがサーバー側の
    /// 写真削除に繋がる唯一の経路（K2防御、2026-12-06）
    @ObservationIgnored var uploadHandler: ((Data?, Int) -> Void)?

    @ObservationIgnored private let documentsURL: URL
    @ObservationIgnored private let cachesURL: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let memoryCache = NSCache<NSString, UIImage>()
    /// メモリキャッシュに入れた版数の記録（人単位で消せるようにする）
    @ObservationIgnored private var cachedVersions: [String: Set<Int>] = [:]

    private static let versionKey = "wanmap.dogPhoto.version"

    init(documentsURL: URL? = nil, cachesURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.documentsURL = documentsURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.cachesURL = cachesURL
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.defaults = defaults
        myPhotoVersion = defaults.integer(forKey: Self.versionKey)
        // K3確認（2026-12-06）：ファイルがあってもデコードに失敗すると
        // myPhotoData も nil になるが、ファイル自体は消さない。同期側は
        // 「データ無し＝何も書かない」（OwnPhotoSync）が K2防御で担保され、
        // サーバーに写真があれば同値でも取り直せるため、写真が消える
        // 方向には倒れない（壊れたデータを送り返す方が悪いので、
        // デコードできないデータを myPhotoData へは入れない）
        if let data = try? Data(contentsOf: myPhotoFileURL),
           let image = UIImage(data: data) {
            myPhotoData = data
            myPhoto = image
        }
    }

    private var myPhotoFileURL: URL {
        documentsURL.appendingPathComponent("myDogPhoto.jpg")
    }

    private var friendCacheDirectory: URL {
        cachesURL.appendingPathComponent("dogPhotos", isDirectory: true)
    }

    private func friendPhotoFileURL(uid: String, version: Int) -> URL {
        friendCacheDirectory.appendingPathComponent("\(uid)-v\(version).jpg")
    }

    // MARK: - 自分の写真

    /// 写真を設定・差し替える（加工済み JPEG を渡す）。版数を上げて保存し、
    /// サーバー連携中ならアップロードも転送する
    func setMyPhoto(jpegData: Data) {
        guard let image = UIImage(data: jpegData) else { return }
        try? jpegData.write(to: myPhotoFileURL, options: .atomic)
        myPhotoData = jpegData
        myPhoto = image
        myPhotoVersion += 1
        defaults.set(myPhotoVersion, forKey: Self.versionKey)
        uploadHandler?(jpegData, myPhotoVersion)
    }

    /// 写真をやめる。版数を上げて「写真なし」をサーバーにも伝える
    func clearMyPhoto() {
        try? FileManager.default.removeItem(at: myPhotoFileURL)
        myPhotoData = nil
        myPhoto = nil
        myPhotoVersion += 1
        defaults.set(myPhotoVersion, forKey: Self.versionKey)
        uploadHandler?(nil, myPhotoVersion)
    }

    /// サーバー側の新しい写真を端末へ取り込む（サインイン時の整合用）。
    /// アップロードは発生させない。
    /// 版数が同値でも、端末に写真が無い（ローカルファイル喪失等）時は取り込む
    /// （2026-12-06、build 20実機確認：版数だけ見ると同値で弾かれ、
    /// サーバーに写真があるのに自分のチップが写真にならないままになる）
    func adoptServerPhoto(data: Data, version: Int) {
        guard version > myPhotoVersion || (version == myPhotoVersion && myPhoto == nil),
              let image = UIImage(data: data) else { return }
        try? data.write(to: myPhotoFileURL, options: .atomic)
        myPhotoData = data
        myPhoto = image
        myPhotoVersion = version
        defaults.set(version, forKey: Self.versionKey)
    }

    /// サーバー側で取りやめ済み（版数だけ進んでいる）状態を端末へ取り込む
    func adoptServerVersion(_ version: Int) {
        guard version > myPhotoVersion else { return }
        try? FileManager.default.removeItem(at: myPhotoFileURL)
        myPhotoData = nil
        myPhoto = nil
        myPhotoVersion = version
        defaults.set(version, forKey: Self.versionKey)
    }

    // MARK: - 友達の写真キャッシュ

    /// 友達の写真を引く（メモリ→ディスクの順）。版数が合う写真が無ければ nil
    func friendPhoto(uid: String, version: Int) -> UIImage? {
        let key = "\(uid)-v\(version)" as NSString
        if let cached = memoryCache.object(forKey: key) { return cached }
        guard let data = try? Data(contentsOf: friendPhotoFileURL(uid: uid, version: version)),
              let image = UIImage(data: data) else { return nil }
        memoryCache.setObject(image, forKey: key)
        cachedVersions[uid, default: []].insert(version)
        return image
    }

    /// 友達の写真を受け取ってキャッシュへ置く（FriendService のリスナーから呼ばれる）
    func storeFriendPhoto(_ data: Data, uid: String, version: Int) {
        guard let image = UIImage(data: data) else { return }
        memoryCache.setObject(image, forKey: "\(uid)-v\(version)" as NSString)
        cachedVersions[uid, default: []].insert(version)
        try? FileManager.default.createDirectory(
            at: friendCacheDirectory, withIntermediateDirectories: true)
        try? data.write(to: friendPhotoFileURL(uid: uid, version: version), options: .atomic)
    }

    /// その人の写真キャッシュをすべて消す（取りやめ検知・友達解除・サインアウト時）
    func removeFriendPhotos(uid: String) {
        for version in cachedVersions[uid] ?? [] {
            memoryCache.removeObject(forKey: "\(uid)-v\(version)" as NSString)
        }
        cachedVersions[uid] = nil
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: friendCacheDirectory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix("\(uid)-v") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// 全員分の写真キャッシュを消す（サインアウト時）
    func clearAllFriendPhotos() {
        memoryCache.removeAllObjects()
        cachedVersions = [:]
        try? FileManager.default.removeItem(at: friendCacheDirectory)
    }
}
