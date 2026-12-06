import XCTest
@testable import WanMap

/// カレンダーヘッダーの年月タイトルの固定幅（本人の指摘、2026-12-06、
/// build 20 実機確認）の固定テスト。
/// 1桁月と2桁月でタイトル表示領域の幅が変わらず、どの月のタイトルも
/// 年表示も縮小なし（実寸のまま）で固定幅に収まることを担保する。
final class CalendarTitleLayoutTests: XCTestCase {

    func testタイトル領域の幅は月によって変わらない() {
        for compact in [true, false] {
            let widths = (1...12).map { month in
                CalendarTitleLayout.reservedWidth(
                    forTitle: CalendarTitleLayout.monthTitle(year: 2026, month: month),
                    compact: compact)
            }
            XCTAssertEqual(Set(widths).count, 1,
                           "compact=\(compact) で月ごとに幅が変わっています: \(widths)")
            XCTAssertEqual(widths.first, CalendarTitleLayout.reservedWidth(compact: compact))
        }
    }

    func test固定幅は基準文字列の実寸と一致する() {
        for compact in [true, false] {
            XCTAssertEqual(CalendarTitleLayout.reservedWidth(compact: compact),
                           CalendarTitleLayout.measuredWidth(
                               of: CalendarTitleLayout.widthReferenceTitle, compact: compact),
                           "compact=\(compact)")
        }
    }

    func test全月のタイトルが固定幅に縮小なしで収まる() {
        // 年の桁幅は等幅のため、代表として 2026 年で全月を確認する
        for compact in [true, false] {
            let reserved = CalendarTitleLayout.reservedWidth(compact: compact)
            for month in 1...12 {
                let title = CalendarTitleLayout.monthTitle(year: 2026, month: month)
                XCTAssertLessThanOrEqual(CalendarTitleLayout.measuredWidth(of: title, compact: compact),
                                         reserved,
                                         "\(title)（compact=\(compact)）が固定幅 \(reserved) に収まりません")
            }
            // 12月（2桁月で最長）が固定幅に収まり、かつ固定幅が実寸から
            // 1文字分以上は離れていないこと（基準幅＝2桁月の実寸の担保。
            // 数字の字形幅が等幅でない環境でも成立するよう等号では固定しない）
            let december = CalendarTitleLayout.monthTitle(year: 2026, month: 12)
            let decemberWidth = CalendarTitleLayout.measuredWidth(of: december, compact: compact)
            XCTAssertLessThanOrEqual(decemberWidth, reserved, "compact=\(compact)")
            XCTAssertLessThanOrEqual(reserved - decemberWidth,
                                     CalendarTitleLayout.fontSize(compact: compact),
                                     "compact=\(compact): 固定幅が12月の実寸から離れすぎています")
        }
    }

    func test年表示も同じ固定幅に縮小なしで収まる() {
        for compact in [true, false] {
            let reserved = CalendarTitleLayout.reservedWidth(compact: compact)
            let year = CalendarTitleLayout.yearTitle(year: 2026)
            XCTAssertLessThanOrEqual(CalendarTitleLayout.measuredWidth(of: year, compact: compact),
                                     reserved, "compact=\(compact)")
        }
    }

    func test表示文字列は従来形式のまま() {
        // 幅の固定が目的で、表示はゼロ埋めにしない（1桁月は1桁のまま）
        XCTAssertEqual(CalendarTitleLayout.monthTitle(year: 2026, month: 1), "2026年1月")
        XCTAssertEqual(CalendarTitleLayout.monthTitle(year: 2026, month: 12), "2026年12月")
        XCTAssertEqual(CalendarTitleLayout.yearTitle(year: 2026), "2026年")
    }
}
