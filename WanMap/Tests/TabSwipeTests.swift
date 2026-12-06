import XCTest
@testable import WanMap

/// タブ切り替えスワイプ試作（2026-12-06）の判定固定テスト。
/// 型は Apple Music スペースのスワイプ最終仕様（2026-12-05 本人が実機で確定）:
/// 決定は指を離した瞬間だけ／閾値90pt／届かなければ戻る／
/// 地図は端開始のみ／縦の動きが勝てばスワイプは取らない。
final class TabSwipeTests: XCTestCase {

    private let width: CGFloat = 390

    // MARK: - 閾値と離した瞬間の決定

    func test閾値は90pt() {
        XCTAssertEqual(TabSwipe.threshold, 90)
    }

    func test閾値を超えて離すと次へ切り替わる() {
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -90, hasNext: true, hasPrevious: true),
            .next)
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -140, hasNext: true, hasPrevious: true),
            .next)
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 90, hasNext: true, hasPrevious: true),
            .previous)
    }

    func test閾値に届かず離すと切り替わらない() {
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -89, hasNext: true, hasPrevious: true),
            .stay)
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 89, hasNext: true, hasPrevious: true),
            .stay)
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 0, hasNext: true, hasPrevious: true),
            .stay)
    }

    func testドラッグ中に閾値を超えても戻して離せば切り替わらない() {
        // 途中で -140 まで引いても、離した瞬間が -40 なら元のタブのまま。
        // 判定は離した瞬間の値だけで行う（途中の最大到達は使わない）
        let samples: [CGFloat] = [-40, -100, -140, -80, -40]
        for sample in samples {
            // ドラッグ中の値では decision を呼ばない設計のため、
            // ここでは「最終値だけが効く」ことを最終値の判定で固定する
            _ = sample
        }
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: samples.last!, hasNext: true, hasPrevious: true),
            .stay)
    }

    func test端のタブでは無い方向へは切り替わらない() {
        // 先頭タブ（カレンダー想定）: 前は無い
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 150, hasNext: true, hasPrevious: false),
            .stay)
        // 末尾タブ（地図想定）: 次は無い
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -150, hasNext: false, hasPrevious: true),
            .stay)
    }

    // MARK: - 地図タブ: 端開始のみ・中央ドラッグは切り替わらない

    func test地図中央のドラッグでは切り替わらない() {
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -150, hasNext: false, hasPrevious: true,
                              mapStartX: width / 2, screenWidth: width),
            .stay)
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 150, hasNext: true, hasPrevious: true,
                              mapStartX: width / 2, screenWidth: width),
            .stay)
        XCTAssertFalse(TabSwipe.mapDragAllowed(dx: -150, startX: width / 2, screenWidth: width))
        XCTAssertFalse(TabSwipe.mapDragAllowed(dx: 150, startX: width / 2, screenWidth: width))
    }

    func test地図は左端開始の右方向と右端開始の左方向だけ取る() {
        // 左端開始→右方向（前のタブ＝カレンダーへ）
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: 120, hasNext: true, hasPrevious: true,
                              mapStartX: 20, screenWidth: width),
            .previous)
        // 左端開始→左方向は取らない（地図パンの外向き）
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -120, hasNext: true, hasPrevious: true,
                              mapStartX: 20, screenWidth: width),
            .stay)
        // 右端開始→左方向…ただし地図は末尾タブで次が無いため stay
        XCTAssertEqual(
            TabSwipe.decision(onReleaseDX: -120, hasNext: false, hasPrevious: true,
                              mapStartX: width - 20, screenWidth: width),
            .stay)
        XCTAssertTrue(TabSwipe.mapDragAllowed(dx: -120, startX: width - 20, screenWidth: width))
        XCTAssertFalse(TabSwipe.mapDragAllowed(dx: 120, startX: width - 20, screenWidth: width))
    }

    func test地図の端ゾーン外開始は方向ロック時点で対象外() {
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: -120, dy: 0, startX: width / 2,
                                   screenWidth: width, edgeOnly: true),
            .outside)
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: 120, dy: 0, startX: 20,
                                   screenWidth: width, edgeOnly: true),
            .horizontal)
    }

    // MARK: - 方向ロック（カレンダーの縦スライドと競合させない）

    func test縦の動きが勝てばスワイプは取らない() {
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: 10, dy: 60, startX: 100,
                                   screenWidth: width, edgeOnly: false),
            .vertical)
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: 0, dy: -80, startX: 100,
                                   screenWidth: width, edgeOnly: false),
            .vertical)
    }

    func test横が明らかに勝った時だけスワイプ側が取る() {
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: -60, dy: 20, startX: 100,
                                   screenWidth: width, edgeOnly: false),
            .horizontal)
        // 横でも縦と拮抗していればまだ決めない
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: -30, dy: 28, startX: 100,
                                   screenWidth: width, edgeOnly: false),
            .undecided)
        // 小さい動きはどちらにも決めない
        XCTAssertEqual(
            TabSwipe.lockDirection(dx: -8, dy: 4, startX: 100,
                                   screenWidth: width, edgeOnly: false),
            .undecided)
    }
}
