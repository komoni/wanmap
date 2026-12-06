import Foundation
import UIKit

/// カレンダーヘッダーの年月タイトルの固定幅（本人の指摘、2026-12-06、
/// build 20 実機確認）。
///
/// 不具合：タイトルは「yyyy年M月」形式で月の桁数が変わるため、1桁月と
/// 2桁月で幅が変わり、従来の minimumScaleFactor(0.8) では2桁月で文字が
/// 縮小され、ヘッダーの幅予算を超えて要素が画面外へ出ることがあった。
/// 対策：表示領域を最初から「2桁月」の実寸幅で固定する。表示文字列
/// そのものは変えない（1桁月は1桁のまま。ゼロ埋め表示にはしない）。
/// 年表示（「yyyy年」）も同じ固定幅の中に縮小なしで収まる。
enum CalendarTitleLayout {
    /// 幅の基準にする文字列：4桁年＋2桁月。数字は等幅で描かれるため、
    /// 実際の年（例：2026年12月）と同じ実寸になる
    static let widthReferenceTitle = "0000年00月"

    /// タイトルのフォントサイズ（CalendarView の従来値：1段23／2段26）
    static func fontSize(compact: Bool) -> CGFloat {
        compact ? 23 : 26
    }

    /// タイトル表示領域の固定幅。どの月のタイトルでも同じ値を返す
    static func reservedWidth(compact: Bool) -> CGFloat {
        measuredWidth(of: widthReferenceTitle, compact: compact)
    }

    /// 任意のタイトル文字列でも、返す幅は固定幅（月によって変わらない）
    static func reservedWidth(forTitle title: String, compact: Bool) -> CGFloat {
        _ = title
        return reservedWidth(compact: compact)
    }

    /// 文字列の実寸幅（タイトルと同じフォント・ウェイトで測る）
    static func measuredWidth(of title: String, compact: Bool) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize(compact: compact), weight: .semibold)
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 月タイトルの表示文字列（従来の「yyyy年M月」と同じ。1桁月は1桁）
    static func monthTitle(year: Int, month: Int) -> String {
        "\(year)年\(month)月"
    }

    /// 年タイトルの表示文字列（従来の「yyyy年」と同じ）
    static func yearTitle(year: Int) -> String {
        "\(year)年"
    }
}
