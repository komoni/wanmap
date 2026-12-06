import XCTest
@testable import WanMap

/// 写真チップ（2026-12-01）の検証：写真の加工（容量保証・切り抜き）、
/// 自分の写真の保存と版数、友達の写真キャッシュ、サーバープロフィールの解析。
/// テスト専用の一時フォルダと UserDefaults スイートを使い、実データには触らない。
@MainActor
final class DogPhotoTests: XCTestCase {

    private var rootURL: URL!
    private var documentsURL: URL!
    private var cachesURL: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DogPhotoTests-\(UUID().uuidString)", isDirectory: true)
        documentsURL = rootURL.appendingPathComponent("docs", isDirectory: true)
        cachesURL = rootURL.appendingPathComponent("caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cachesURL, withIntermediateDirectories: true)
        suiteName = "DogPhotoTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: rootURL)
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func makeStore() -> DogPhotoStore {
        DogPhotoStore(documentsURL: documentsURL, cachesURL: cachesURL, defaults: defaults)
    }

    /// JPEG が効きにくい細かいノイズ画像（容量保証の材料）
    private func noisyImage(size: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size),
                                       format: format).image { context in
            let cell = 4
            for y in stride(from: 0, to: size, by: cell) {
                for x in stride(from: 0, to: size, by: cell) {
                    let hue = CGFloat((x * 7 + y * 13) % 360) / 360
                    UIColor(hue: hue, saturation: 0.9, brightness: 0.9, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: cell, height: cell))
                }
            }
        }
    }

    /// 左半分が赤・右半分が青の画像（切り抜き範囲の検証用）
    private func halfColorImage(size: Int = 400) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size),
                                       format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size / 2, height: size))
            UIColor.blue.setFill()
            context.fill(CGRect(x: size / 2, y: 0, width: size / 2, height: size))
        }
    }

    /// 画像の中心付近1ピクセルの色（縮小描画して中心を読む）
    private func centerPixel(of image: UIImage) -> (r: Int, g: Int, b: Int) {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = CGContext(data: &pixels, width: side, height: side,
                                bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: side, height: side))
        let index = ((side / 2) * side + side / 2) * 4
        return (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
    }

    // MARK: - 加工（DogPhotoProcessor）

    func testProcessor_ノイズ写真でも256pxで32KB以下に収まる() throws {
        let data = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: noisyImage(size: 1024)))
        XCTAssertLessThanOrEqual(data.count, DogPhotoProcessor.maxBytes,
                                 "端末側の上限32KBを必ず守ること")
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size, CGSize(width: 256, height: 256),
                       "チップ用は256px四方になること")
    }

    func testProcessor_横長写真は正方形に切り抜かれる() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400),
                                           format: format).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        let data = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: wide))
        let decoded = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(decoded.size.width, decoded.size.height, "正方形であること")
        XCTAssertEqual(decoded.size.width, 256)
    }

    func testProcessor_切り抜き範囲を指定するとその範囲が残る() throws {
        let image = halfColorImage()
        // 左半分（赤）の内側だけを切り抜く。中心が赤青の境界に乗らない範囲にし、
        // 左右反転のような取り違えも検出できる形にする
        let data = try XCTUnwrap(DogPhotoProcessor.chipJPEG(
            from: image, squareRect: CGRect(x: 0, y: 100, width: 200, height: 200)))
        let decoded = try XCTUnwrap(UIImage(data: data))
        let pixel = centerPixel(of: decoded)
        XCTAssertGreaterThan(pixel.r, 150, "赤側が切り抜かれていること: \(pixel)")
        XCTAssertLessThan(pixel.b, 100, "青が混ざっていないこと: \(pixel)")

        // 右半分（青）を切り抜くと青になることも対で確認する
        let blueData = try XCTUnwrap(DogPhotoProcessor.chipJPEG(
            from: image, squareRect: CGRect(x: 200, y: 100, width: 200, height: 200)))
        let blueDecoded = try XCTUnwrap(UIImage(data: blueData))
        let bluePixel = centerPixel(of: blueDecoded)
        XCTAssertGreaterThan(bluePixel.b, 150, "青側が切り抜かれていること: \(bluePixel)")
        XCTAssertLessThan(bluePixel.r, 100, "赤が混ざっていないこと: \(bluePixel)")
    }

    // MARK: - 自分の写真（DogPhotoStore）

    func testStore_写真を設定すると版数が上がり読み直せる() throws {
        let store = makeStore()
        XCTAssertNil(store.myPhoto)
        XCTAssertEqual(store.myPhotoVersion, 0)
        var uploadedData: [Data?] = []
        var uploadedVersions: [Int] = []
        store.uploadHandler = { data, version in
            uploadedData.append(data)
            uploadedVersions.append(version)
        }

        let jpeg = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: halfColorImage(size: 100)))
        store.setMyPhoto(jpegData: jpeg)
        XCTAssertNotNil(store.myPhoto)
        XCTAssertEqual(store.myPhotoVersion, 1)
        XCTAssertEqual(uploadedVersions, [1], "サーバー転送が版数1で1回呼ばれること")
        XCTAssertEqual(uploadedData.count, 1)
        XCTAssertNotNil(uploadedData[0])

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.myPhotoVersion, 1, "版数が永続化されていること")
        XCTAssertNotNil(reloaded.myPhoto, "写真が端末に残っていること")
    }

    func testStore_写真をやめると版数が上がり写真が消える() throws {
        let store = makeStore()
        var uploadedData: [Data?] = []
        var uploadedVersions: [Int] = []
        store.uploadHandler = { data, version in
            uploadedData.append(data)
            uploadedVersions.append(version)
        }
        let jpeg = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: halfColorImage(size: 100)))
        store.setMyPhoto(jpegData: jpeg)
        store.clearMyPhoto()
        XCTAssertNil(store.myPhoto)
        XCTAssertEqual(store.myPhotoVersion, 2, "取りやめでも版数は前に進むこと")
        XCTAssertEqual(uploadedVersions, [1, 2])
        XCTAssertEqual(uploadedData.count, 2)
        XCTAssertNil(uploadedData[1], "取りやめは Data=nil で伝わること")

        let reloaded = makeStore()
        XCTAssertNil(reloaded.myPhoto)
        XCTAssertEqual(reloaded.myPhotoVersion, 2)
    }

    func testStore_サーバーの新しい写真だけを取り込む() throws {
        let store = makeStore()
        let jpeg = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: halfColorImage(size: 100)))
        store.adoptServerPhoto(data: jpeg, version: 5)
        XCTAssertEqual(store.myPhotoVersion, 5)
        XCTAssertNotNil(store.myPhoto)
        // 古い版数で上書きしない
        store.adoptServerPhoto(data: jpeg, version: 3)
        XCTAssertEqual(store.myPhotoVersion, 5)
        // 版数だけ進んだ取りやめ状態の取り込み
        store.adoptServerVersion(6)
        XCTAssertEqual(store.myPhotoVersion, 6)
        XCTAssertNil(store.myPhoto)
    }

    func testStore_版数が同値でも端末に写真が無ければサーバー写真を取り込む() throws {
        // 版数だけが残りローカルファイルが無い状態を再現する：
        // 版数を先に進めたスイートで、写真ファイルの無いストアを作る
        defaults.set(5, forKey: "wanmap.dogPhoto.version")
        let store = makeStore()
        XCTAssertEqual(store.myPhotoVersion, 5)
        XCTAssertNil(store.myPhoto)
        let jpeg = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: halfColorImage(size: 100)))
        store.adoptServerPhoto(data: jpeg, version: 5)
        XCTAssertNotNil(store.myPhoto, "同版数でも写真が無ければ取り込むこと")
        XCTAssertEqual(store.myPhotoVersion, 5)
        // 写真がある状態では同版数で上書きしない
        let other = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: noisyImage(size: 100)))
        let before = store.myPhotoData
        store.adoptServerPhoto(data: other, version: 5)
        XCTAssertEqual(store.myPhotoData, before, "写真がある時は同版数で上書きしないこと")
    }

    func testStore_デコードできないファイルでは写真なし扱いだがファイルと版数は残る() throws {
        // K3の固定（2026-12-06）：init でデコードに失敗すると myPhotoData も
        // nil になるが、ファイル自体と版数は消えない。同期側はこの状態を
        // OwnPhotoSync が .none（何も書かない）に倒すため、サーバーの写真が
        // 消える方向には倒れない（OwnPhotoSyncTests で判断側を固定）
        try Data("not-a-jpeg".utf8).write(to: documentsURL.appendingPathComponent("myDogPhoto.jpg"))
        defaults.set(3, forKey: "wanmap.dogPhoto.version")
        let store = makeStore()
        XCTAssertNil(store.myPhoto)
        XCTAssertNil(store.myPhotoData)
        XCTAssertEqual(store.myPhotoVersion, 3, "版数は残ること")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: documentsURL.appendingPathComponent("myDogPhoto.jpg").path),
                      "デコード失敗でファイルまで消さないこと")
    }

    // MARK: - 友達の写真キャッシュ

    func testStore_友達キャッシュは版数で引けて削除で消える() throws {
        let store = makeStore()
        let jpeg = try XCTUnwrap(DogPhotoProcessor.chipJPEG(from: halfColorImage(size: 100)))
        XCTAssertNil(store.friendPhoto(uid: "friend-1", version: 2))
        store.storeFriendPhoto(jpeg, uid: "friend-1", version: 2)
        XCTAssertNotNil(store.friendPhoto(uid: "friend-1", version: 2))
        XCTAssertNil(store.friendPhoto(uid: "friend-1", version: 1),
                     "版数が違う写真は引けないこと")
        XCTAssertNil(store.friendPhoto(uid: "friend-2", version: 2))

        store.removeFriendPhotos(uid: "friend-1")
        XCTAssertNil(store.friendPhoto(uid: "friend-1", version: 2),
                     "削除後はメモリ・ディスクとも消えていること")

        store.storeFriendPhoto(jpeg, uid: "friend-1", version: 3)
        store.clearAllFriendPhotos()
        XCTAssertNil(store.friendPhoto(uid: "friend-1", version: 3),
                     "全消去（サインアウト）で消えること")
    }

    // MARK: - サーバープロフィールの解析

    func testProfileUser_犬種毛色と写真版数を拾う() {
        let user = FriendService.profileUser(uid: "uid-1", data: [
            "displayId": "wan-abc123",
            "displayName": "さくら",
            "dogBreedId": "shiba",
            "dogColorId": "red",
            "dogPhotoVersion": 4,
        ])
        XCTAssertEqual(user.internalId, "uid-1")
        XCTAssertEqual(user.displayName, "さくら")
        XCTAssertEqual(user.breedId, "shiba")
        XCTAssertEqual(user.dogColorId, "red")
        XCTAssertEqual(user.dogPhotoVersion, 4)
    }

    func testProfileUser_項目が無ければnilで表示名はIDに倒れる() {
        let user = FriendService.profileUser(uid: "uid-2", data: [
            "displayId": "wan-xyz789",
        ])
        XCTAssertEqual(user.displayName, "wan-xyz789")
        XCTAssertNil(user.breedId)
        XCTAssertNil(user.dogColorId)
        XCTAssertNil(user.dogPhotoVersion)
    }

    // MARK: - AppUser の後方互換

    func testAppUser_写真版数ありが往復で保持され旧JSONではnil() throws {
        var user = FriendStore.preview.me
        user.dogPhotoVersion = 7
        let data = try JSONEncoder().encode(user)
        let decoded = try JSONDecoder().decode(AppUser.self, from: data)
        XCTAssertEqual(decoded.dogPhotoVersion, 7)

        let legacy = """
        {"internalId":"usr-legacy","appIssuedId":"wan-legacy","displayName":"自分","dogName":"ムギ"}
        """
        let legacyUser = try JSONDecoder().decode(AppUser.self, from: Data(legacy.utf8))
        XCTAssertNil(legacyUser.dogPhotoVersion, "旧形式JSONでも壊れず nil になること")
    }
}
