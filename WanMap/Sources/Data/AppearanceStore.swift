import Foundation
import Observation
import SwiftUI
import UIKit

/// 見た目の比較案の置き場（デザイン・気持ちよさ第一弾）
/// - 主ボタンの配色2案（コーラル／ココア）と、カレンダーヘッダーの
///   レイアウト2案（1段／2段）を切り替えるための設定。
///   どちらも本人がスクリーンショットで見比べて選ぶためのもので、
///   選ばれた方を後に既定化する。恒常機能として残してよい。
/// - 選択値は ThemeStore と同じく UserDefaults に小さく保存する。
/// - スクリーンショット撮影では起動引数で確定的に強制できる：
///   `-wmButtonVariant cocoa` / `-wmHeaderLayout stacked`
///   （引数があれば保存値より優先する。保存値自体は書き換えない）
@Observable
final class AppearanceStore {

    /// 主ボタンの配色案
    enum ButtonVariant: String, CaseIterable {
        /// 案A：現行。主ボタンはコーラル地＋白文字
        case coral
        /// 案B：主ボタンはココア地＋白文字。コーラルは選択・アクセント色として残す
        /// （白文字 on コーラルのコントラスト比 約2.79:1 への対案）
        case cocoa

        var displayName: String {
            switch self {
            case .coral: return "コーラル"
            case .cocoa: return "ココア"
            }
        }
    }

    /// カレンダーヘッダーのレイアウト案
    enum HeaderLayout: String, CaseIterable {
        /// 現行：年月ナビと補助操作を1段に並べる
        case standard
        /// 比較案：補助操作（取り込み・友達・設定）を2段目に落とす
        case stacked

        var displayName: String {
            switch self {
            case .standard: return "1段"
            case .stacked: return "2段"
            }
        }
    }

    /// カレンダー下部の飾り（ハスキー）の出し方。
    /// 本人の方針（2026-12-04）：既定は恐竜ハスキーで、設定で変更できる形。
    /// round2 P0-5 で穏やかな顔（husky-calm-face）を既定にしてしまったが、
    /// build 20 の実機確認で本人が「犬種チップに変わっている」と指摘し、
    /// 既定を恐竜ハスキーへ戻した（2026-12-06）。サイズは round2 以前の
    /// 従来表示（フッター64pt固定・husky-dino-peek）に合わせる。
    /// 旧 .large（恐竜ハスキーの大きめ表示）と新既定は同内容のため統合し、
    /// 保存値の互換のため rawValue は "large" のまま残す（既に保存済みの
    /// 選択は移行で上書きしない。未保存の利用者には新しい既定がそのまま効く）。
    enum DecorationStyle: String, CaseIterable {
        /// 既定：恐竜ハスキー（フッター64pt。従来表示）
        case dino = "large"
        /// 穏やかな顔の差分をフッター56ptに抑えた表示
        case compact
        /// 波帯だけ（犬は出さない）
        case waveOnly
        /// カスタム画像（利用者が選んだ好きな画像に差し替える。
        /// 本人の指示 2026-12-06：既定は全部恐竜ハスキーで、カスタムで
        /// 差し替えた時に装飾の出る全箇所が連動して変わる形にする。
        /// 画像本体は AppearanceStore が端末内（Documents）に保持する）
        case custom

        var displayName: String {
            switch self {
            case .dino: return "恐竜ハスキー"
            case .compact: return "穏やかな顔"
            case .waveOnly: return "波だけ"
            case .custom: return "カスタム画像"
            }
        }

        /// フッターに出す犬の画像リソース名（波だけ・カスタムの時は nil。
        /// カスタム画像は同梱リソースでなく customImage 側で解決する）
        var imageResourceName: String? {
            switch self {
            case .dino: return "husky-dino-peek"
            case .compact: return "husky-calm-face"
            case .waveOnly, .custom: return nil
            }
        }

        /// 装飾フッターの高さ（pt）。カスタム画像は当初、既定の恐竜
        /// ハスキーと同じ64ptにしていたが、実機確認（2026-12-06、build 22）
        /// で「小さすぎる」と指摘された。カスタム画像は透明な覗き絵でなく
        /// 四角い写真のため、同じ高さ＋波帯に隠す見せ方では縦長写真が
        /// 恐竜の約3分の2の面積まで縮み、写真の下部も波に隠れる。
        /// そのためカスタム時だけフッターを104pt（MonthDecorationLayout
        /// の上限と同じ）まで広げ、写真を波の上にカードとして出す
        /// （DecorationCustomImageLayout。切り取りはしない）。
        var footerHeight: CGFloat {
            switch self {
            case .dino: return 64
            case .custom: return 104
            case .compact: return 56
            case .waveOnly: return 26
            }
        }
    }

    /// 飾り画像の表示解決（装飾が出る全箇所で共通の決め方）。
    /// 表示側（カレンダー下フッター／タブ切り替えカーテン背面）は
    /// どちらもこの解決だけを見て出し分けるため、カスタム画像への
    /// 差し替えが全箇所へ一括で効く（2026-12-06、本人の指示）。
    enum DecorationImageChoice: Equatable {
        /// 同梱PNGを出す（リソース名）
        case bundled(String)
        /// 利用者のカスタム画像を出す（customImage を使う）
        case custom
        /// 画像を出さない（波だけ）
        case none

        /// 同梱PNGの時のリソース名。それ以外は nil
        var bundledResourceName: String? {
            if case .bundled(let name) = self { return name }
            return nil
        }
    }

    /// 現在の飾り設定で出す画像の解決。
    /// カスタム選択でも画像が未設定・読み込めない時は、既定の
    /// 恐竜ハスキーに倒す（飾りが消えたように見える状態を作らない）
    var decorationImageChoice: DecorationImageChoice {
        switch decorationStyle {
        case .waveOnly:
            return .none
        case .custom:
            return customImage != nil
                ? .custom
                : .bundled(DecorationStyle.dino.imageResourceName ?? "husky-dino-peek")
        case .dino, .compact:
            if let name = decorationStyle.imageResourceName {
                return .bundled(name)
            }
            return .none
        }
    }

    static let defaultButtonVariant: ButtonVariant = .coral
    static let defaultHeaderLayout: HeaderLayout = .stacked
    static let defaultDecorationStyle: DecorationStyle = .dino

    private static let buttonVariantKey = "wanmap.appearance.buttonVariant"
    private static let headerLayoutKey = "wanmap.appearance.headerLayout"
    private static let decorationStyleKey = "wanmap.appearance.decorationStyle"

    private let defaults: UserDefaults

    /// カスタム飾り画像の保存先（端末内 Documents。犬の写真と同じ置き場）
    @ObservationIgnored private let documentsURL: URL

    /// 利用者が選んだカスタム飾り画像（未設定は nil）。
    /// 端末内にだけ保存し、サーバーへは送らない
    private(set) var customImage: UIImage?

    private var customImageFileURL: URL {
        documentsURL.appendingPathComponent("decorationCustom.jpg")
    }

    /// 選択中の配色案。変更したら即 UserDefaults に保存する
    var buttonVariant: ButtonVariant {
        didSet { defaults.set(buttonVariant.rawValue, forKey: Self.buttonVariantKey) }
    }

    /// 選択中のヘッダーレイアウト。変更したら即 UserDefaults に保存する
    var headerLayout: HeaderLayout {
        didSet { defaults.set(headerLayout.rawValue, forKey: Self.headerLayoutKey) }
    }

    /// 選択中の飾りの出し方。変更したら即 UserDefaults に保存する
    var decorationStyle: DecorationStyle {
        didSet { defaults.set(decorationStyle.rawValue, forKey: Self.decorationStyleKey) }
    }

    init(defaults: UserDefaults = .standard, documentsURL: URL? = nil,
         launchArguments: [String] = []) {
        self.defaults = defaults
        self.documentsURL = documentsURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // カスタム飾り画像は起動時に端末内の保存から読み戻す。
        // ファイルが無い・壊れている時は nil のままで、表示解決側が
        // 既定の恐竜ハスキーに倒す（decorationImageChoice）
        if let data = try? Data(contentsOf: self.documentsURL
                .appendingPathComponent("decorationCustom.jpg")),
           let image = UIImage(data: data) {
            customImage = image
        } else {
            customImage = nil
        }
        let savedVariant = defaults.string(forKey: Self.buttonVariantKey)
            .flatMap(ButtonVariant.init(rawValue:)) ?? Self.defaultButtonVariant
        let savedLayout = defaults.string(forKey: Self.headerLayoutKey)
            .flatMap(HeaderLayout.init(rawValue:)) ?? Self.defaultHeaderLayout
        // 起動引数の強制指定があればそちらを優先する（撮影・検証用）
        buttonVariant = Self.argumentValue(named: "-wmButtonVariant", in: launchArguments)
            .flatMap(ButtonVariant.init(rawValue:)) ?? savedVariant
        headerLayout = Self.argumentValue(named: "-wmHeaderLayout", in: launchArguments)
            .flatMap(HeaderLayout.init(rawValue:)) ?? savedLayout
        let savedDecoration = defaults.string(forKey: Self.decorationStyleKey)
            .flatMap(DecorationStyle.init(rawValue:)) ?? Self.defaultDecorationStyle
        decorationStyle = Self.argumentValue(named: "-wmDecoration", in: launchArguments)
            .flatMap(DecorationStyle.init(rawValue:)) ?? savedDecoration
        // 撮影専用のサンプルカスタム画像（起動引数 -wmDecorationCustomSample。
        // RootView から起動引数が渡るのは DEBUG だけなので実利用には出ない）。
        // CI の撮影テストでカスタム表示の大きさを実画面で測るために使う
        if launchArguments.contains("-wmDecorationCustomSample") {
            customImage = Self.makeSampleCustomImage()
            decorationStyle = .custom
        }
    }

    /// 撮影用サンプルカスタム画像（横長4:3の単純な風景画）。
    /// 実写真の代わりに大きさ・形だけを再現するもので、保存はしない
    private static func makeSampleCustomImage() -> UIImage {
        let size = CGSize(width: 800, height: 600)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor(red: 0.62, green: 0.78, blue: 0.92, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 800, height: 380))
            UIColor(red: 0.55, green: 0.72, blue: 0.45, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 380, width: 800, height: 220))
            UIColor(red: 0.98, green: 0.85, blue: 0.35, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 620, y: 60, width: 110, height: 110)).fill()
            UIColor(red: 0.45, green: 0.32, blue: 0.22, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 300, y: 240, width: 200, height: 200)).fill()
        }
    }

    // MARK: - カスタム飾り画像

    /// カスタム画像を設定・差し替える（写真ライブラリで選んだ画像を渡す）。
    /// 加工して端末内へ保存し、飾りの選択も「カスタム画像」へ切り替える。
    /// 加工・保存に失敗した時は、選択も画像も変えない（中途半端な
    /// 「カスタムなのに画像が無い」状態を新規には作らない）
    func setCustomImage(_ image: UIImage) {
        guard let data = DecorationImageProcessor.jpegData(from: image),
              let processed = UIImage(data: data) else { return }
        try? data.write(to: customImageFileURL, options: .atomic)
        customImage = processed
        decorationStyle = .custom
    }

    /// カスタム画像をやめる。画像を端末から消し、カスタム選択中だった
    /// 場合は既定の恐竜ハスキーへ戻す（既定に戻す導線）
    func clearCustomImage() {
        try? FileManager.default.removeItem(at: customImageFileURL)
        customImage = nil
        if decorationStyle == .custom {
            decorationStyle = .dino
        }
    }

    /// 主ボタンの地色（案で切り替わる唯一の色。文字は常に白）
    var primaryColor: Color {
        switch buttonVariant {
        case .coral: return WanStyle.coral
        case .cocoa: return WanStyle.cocoa
        }
    }

    /// 起動引数 `-name value` または `-name=value` の値を取る
    private static func argumentValue(named name: String, in arguments: [String]) -> String? {
        for (index, arg) in arguments.enumerated() {
            if arg == name, index + 1 < arguments.count {
                return arguments[index + 1]
            }
            if arg.hasPrefix(name + "=") {
                return String(arg.dropFirst(name.count + 1))
            }
        }
        return nil
    }
}

/// カスタム飾り画像の加工（端末内保存専用、2026-12-06）。
/// 犬の写真（DogPhotoProcessor）と同じ考え方で、向きを正規化してから
/// 保存する。こちらはサーバー送信が無いため容量上限でなく表示解像度で
/// 決める：飾りの最大表示はカーテン背面の高さ170pt（@3xで510px）なので、
/// 長辺1024pxあれば十分で、それ以上は端末に置くだけ無駄になる。
enum DecorationImageProcessor {
    /// 保存時の長辺の上限（px）
    static let maxPixelDimension: CGFloat = 1024

    /// 向きを正し、長辺が上限を超える場合は縮小して JPEG にする
    static func jpegData(from image: UIImage) -> Data? {
        guard let normalized = uprightImage(image) else { return nil }
        let longest = max(normalized.size.width, normalized.size.height)
        if longest > maxPixelDimension {
            let scale = maxPixelDimension / longest
            let size = CGSize(width: floor(normalized.size.width * scale),
                              height: floor(normalized.size.height * scale))
            guard let resized = resized(normalized, to: size) else { return nil }
            return encode(resized)
        }
        return encode(normalized)
    }

    private static func encode(_ image: UIImage) -> Data? {
        for quality in [0.85, 0.7, 0.5] {
            if let data = image.jpegData(compressionQuality: quality) {
                return data
            }
        }
        return nil
    }

    /// 向きを正し、scale 1 のビットマップとして描き直す
    /// （DogPhotoProcessor の正規化と同じ形）
    private static func uprightImage(_ image: UIImage) -> UIImage? {
        if image.imageOrientation == .up, image.scale == 1 { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func resized(_ image: UIImage, to size: CGSize) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
