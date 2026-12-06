import XCTest

/// 仮想ユーザーE2Eフロー検証（フェーズP）
///
/// 目的：実機（TestFlight）前に、「本当にアプリとして使える」ことを
/// シミュレータ上の実操作で証明すること。主要なユーザー操作フローを
/// UIテストとして実行し、各フローの最後にスクリーンショット
/// （XCTAttachment・keepAlways）を残す。CI の wanmap-screenshots
/// アーティファクトで、画面撮影（WanMapScreenshotTests）と並べて確認できる。
///
/// 起動引数：
/// - -UITestingSeedData：仮想ユーザーのシード予定で起動（画面撮影と同じ）
/// - -UITestingFlowData：加えてモック現在地（ドッグウィズ付近）を1回流し込む。
///   実GPSの無いシミュレータでも「今ここ」のON/OFFを検証するための
///   DEBUG専用経路（RootView 側で MockLocationManager に差し替える）。
///   画面撮影側はこの引数を付けないので、撮影される画面は従来どおり。
/// - フロー7だけは上記を使わず、-UITestingPersistentPlans（＋初回のみ
///   -UITestingPersistentPlansReset）で隔離した永続保存先を使う。
///   シードは再起動で残らないため、「再起動しても予定が残る」証明はこちらで担う。
/// - 全フロー共通で -AppleLanguages (ja) / -AppleLocale ja_JP も付け、
///   OSが合成するボタン（スワイプ削除の「削除」など）の表記を日本語に固定し、
///   CIシミュレータの言語設定に左右されないようにする（CI #38 対応）。
///   フロー7の再起動時もこの2引数は落とさない。
///
/// 状態の後片付け：チップ色はデフォルト（ラベンダー）に戻し、友達承認は
/// 設定のデータリセットで初期モックに戻す。後続の画面撮影に影響を残さないため。
///
/// 対象外：地図マーカーのタップ（座標依存で不安定なため、従来方針どおり外す）。
final class WanMapFlowTests: XCTestCase {

    /// ロケール固定の起動引数（全フロー共通）。起動引数を差し替える
    /// フロー7でも、必ずこの2引数を足してから使うこと。
    private static let localeArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]

    private var app: XCUIApplication!
    /// 割り込みモニタのトークン（テスト中保持しておく）
    private var interruptionMonitor: NSObjectProtocol?

    override func setUpWithError() throws {
        continueAfterFailure = false

        app = XCUIApplication()
        app.launchArguments += ["-UITestingSeedData", "-UITestingFlowData"] + Self.localeArguments

        // 起動直後に出うるシステムの許可アラートを捌く（画面撮影側と同じ構え。
        // フロー検証ではモック位置を使うため通常は出ないが、保険として置く）。
        interruptionMonitor = addUIInterruptionMonitor(withDescription: "位置情報の許可アラート") { alert in
            for label in ["Allow While Using App", "アプリの使用中は許可", "Appの使用中は許可",
                          "Allow Once", "一度だけ許可"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
    }

    override func tearDownWithError() throws {
        if let interruptionMonitor {
            removeUIInterruptionMonitor(interruptionMonitor)
        }
        app = nil
    }

    // MARK: - フロー1：予定の追加

    /// カレンダーの今日セル → 日別予定 → 予定追加（候補地検索で施設を選び、犬の名前を入力）
    /// → 保存 → 日別一覧に反映され、カレンダーを開き直しても残っていることを確認する。
    func test01_addPlan() throws {
        launchAndSettleOnCalendar()
        openTodayDayPlans()

        // 予定追加フォームを開く
        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 場所：候補地検索で既存施設「ドッグウィズ」を選ぶ
        let placeField = app.textFields["場所を検索"]
        XCTAssertTrue(placeField.waitForExistence(timeout: 10),
                      "場所の検索欄が見つかりませんでした")
        placeField.tap()
        placeField.typeText("ドッグウィズ")
        let candidate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ'")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 10),
                      "施設の候補が出ませんでした")
        candidate.tap()
        XCTAssertTrue(app.staticTexts["ドッグウィズ"].waitForExistence(timeout: 10),
                      "施設が選択状態になりませんでした")

        // 犬の名前：初期値（前回の使い回し名）を消してから入れる
        let dogField = app.textFields["犬の名前"]
        XCTAssertTrue(dogField.waitForExistence(timeout: 10),
                      "犬の名前欄が見つかりませんでした")
        dogField.tap()
        if let value = dogField.value as? String, !value.isEmpty {
            dogField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                     count: value.count))
        }
        dogField.typeText("ポチ")

        // 保存 → 日別一覧に戻り、新しい予定（犬の名前「ポチ」を含む行）が見える
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ポチ'")).firstMatch
            .waitForExistence(timeout: 10),
            "保存した予定が日別一覧に反映されませんでした")

        // カレンダーに戻って開き直しても残っていること（保存が一時的でないこと）
        dismissTopSheetByDrag()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
        openTodayDayPlans()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ポチ'")).firstMatch
            .waitForExistence(timeout: 10),
            "開き直した日別一覧に予定が残っていませんでした")
        attachScreenshot("flow01-add-plan")
        dismissTopSheetByDrag()
    }

    // MARK: - フロー2：「今ここ」のON/OFF

    /// 地図タブで「今ここ」をタップ →（初回は説明アラートで「見せる」を押す）→
    /// 表示が「今ここを終了」に切り替わる → もう一度タップで戻る（P0-1、2026-12-05）。
    /// 現在地はモック（-UITestingFlowData）。実GPSの挙動確認は TestFlight 段階で行う。
    func test02_presenceToggle() throws {
        launchAndSettleOnCalendar()
        app.tabBars.buttons["地図"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15),
                      "地図が表示されませんでした")
        // タイルとマーカーの描画が落ち着くまで待つ
        Thread.sleep(forTimeInterval: 2)

        let onButton = app.buttons["今ここ"]
        let offButton = app.buttons["今ここを終了"]
        XCTAssertTrue(onButton.waitForExistence(timeout: 10),
                      "「今ここ」ボタンが見つかりませんでした")
        // 押す前から公開範囲が分かること（未サインイン＝この端末だけ）
        XCTAssertTrue(app.staticTexts["この端末だけ（友達には見えません）"].waitForExistence(timeout: 10),
                      "押す前の公開範囲表示が見つかりませんでした")

        // モック現在地の到達がタップより遅れる場合があるため、表示が切り替わるまで
        // 最大3回までタップを試す（到達前のタップはステータス表示だけで無害）。
        // 初回は説明アラート（P0-1）が出るので、「見せる」を押して先へ進める。
        var turnedOn = false
        for _ in 0..<3 where !turnedOn {
            onButton.tap()
            let introButton = app.alerts.buttons["見せる"]
            if introButton.waitForExistence(timeout: 2) {
                introButton.tap()
            }
            turnedOn = offButton.waitForExistence(timeout: 6)
        }
        XCTAssertTrue(turnedOn,
                      "「今ここ」をタップしても表示が「今ここを終了」に切り替わりませんでした")
        // 発動中は右下に状態チップ（時刻・残り・ワープボタン）が出る
        XCTAssertTrue(app.staticTexts["今ここ発動中"].waitForExistence(timeout: 10),
                      "今ここ発動中のチップが表示されませんでした")
        XCTAssertTrue(app.buttons["今ここへ移動"].exists,
                      "今ここへのワープボタンが見つかりませんでした")
        attachScreenshot("flow02-presence-on")

        offButton.tap()
        XCTAssertTrue(onButton.waitForExistence(timeout: 10),
                      "終了しても「今ここ」に戻りませんでした")
        attachScreenshot("flow02-presence-off")
    }

    // MARK: - フロー3：チップ色の変更反映

    /// 設定で「予定チップの色」をミントに変え、カレンダーに戻って予定チップが
    /// 存在することを確認する（色の変化そのものはスクリーンショットで目視確認）。
    /// 最後にデフォルト（ラベンダー）へ戻す。
    func test03_chipColor() throws {
        launchAndSettleOnCalendar()
        openSettings()

        tapSettingsButton("ミント")
        // 選択中の色名表示が「ミント」に変わる（スウォッチ自体はボタンなので、
        // staticText で拾えるのは下部の色名表示だけ）
        XCTAssertTrue(app.staticTexts["ミント"].waitForExistence(timeout: 10),
                      "選択中の色名がミントに変わりませんでした")

        app.buttons["閉じる"].tap()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
        // 月チップは round2 P0-4 で場所名テキストを無くした（犬種アイコン＋
        // 時間帯1文字）。予定の有無は今日のセルの読み上げラベル（場所名を
        // 含む）で確認する（CI run 175 の失敗で追随）
        let todayCell = dayCellElement(on: Date())
        XCTAssertTrue(todayCell.waitForExistence(timeout: 10),
                      "今日のセルが見つかりませんでした")
        XCTAssertTrue(todayCell.label.contains("SKドッグラン"),
                      "カレンダーの予定チップが見つかりませんでした: \(todayCell.label)")
        attachScreenshot("flow03-chip-color-mint")

        // 後片付け：デフォルト（ラベンダー）に戻し、後続の画面撮影に影響を残さない
        openSettings()
        tapSettingsButton("ラベンダー")
        XCTAssertTrue(app.staticTexts["ラベンダー"].waitForExistence(timeout: 10),
                      "選択中の色名がラベンダーに戻りませんでした")
        app.buttons["閉じる"].tap()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
    }

    // MARK: - フロー4：テキスト取り込み

    /// 文面（施設名＋日付表現＋時間帯の語）を貼る → 下書き候補が出る →
    /// タップすると予定フォームが開くことを確認する（自動保存はされない前提のフロー）。
    func test04_storyImport() throws {
        launchAndSettleOnCalendar()
        let importButton = app.buttons["calendarStoryImportButton"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 15),
                      "取り込みボタンが見つかりませんでした")
        importButton.tap()
        XCTAssertTrue(app.navigationBars["テキストから取り込む"].waitForExistence(timeout: 15),
                      "取り込み画面が開きませんでした")

        let expectedText = "明日はドッグウィズに行く予定！朝からたくさん遊ぶよ"
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10),
                      "文面の入力欄が見つかりませんでした")
        editor.tap()
        editor.typeText(expectedText)

        // 入力した文面がそのまま入っているか、値で確認する。日本語入力の
        // 確定タイミングで欠落・重複が起きていた場合だけ、全消去して
        // 1回まで入れ直す（解析を連打するような再試行はしない。
        // UI_TEST_FIX_TRIAGE の採否どおり）。
        if !waitForTextValue(of: editor, toEqual: expectedText, timeout: 5) {
            if let current = editor.value as? String, !current.isEmpty {
                editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                       count: current.count))
            }
            editor.typeText(expectedText)
            let note = XCTAttachment(
                string: "入力値が期待文と一致しなかったため、全消去して再入力しました（1回）。")
            note.name = "flow04-story-import-input-retry"
            note.lifetime = .keepAlways
            add(note)
            if !waitForTextValue(of: editor, toEqual: expectedText, timeout: 5) {
                attachFailureEvidence("flow04-input-mismatch", element: editor)
                XCTFail("文面が正しく入力できませんでした")
            }
        }

        // 「下書きを作る」は、存在するだけでなく操作できる状態
        // （有効＋タップ可能。空欄の間はアプリ側で無効になる）になってから押す
        let parseButton = app.buttons["下書きを作る"]
        let parseReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"),
            object: parseButton)
        if XCTWaiter().wait(for: [parseReady], timeout: 10) != .completed {
            attachFailureEvidence("flow04-parse-button-not-ready", element: parseButton)
            XCTFail("「下書きを作る」ボタンが操作可能になりませんでした")
        }
        parseButton.tap()

        // 場所が名前で一致し日付表現も明示的なので、確度は「中」で候補が出る。
        // 候補は Button（場所名・確度など複数のテキストを持つ行）として探す。
        // 確度だけの StaticText はボタンラベルへ統合されて独立に公開されない
        // ことがあるため、待ちの対象にしない（確度「中」の要求自体は緩めない）。
        let draft = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ' AND label CONTAINS '推測：中'"))
            .firstMatch
        if !draft.waitForExistence(timeout: 10) {
            attachFailureEvidence("flow04-draft-not-found", element: editor)
            XCTFail("下書き候補（ドッグウィズ／推測：中）が表示されませんでした")
        }

        // 下書きをタップ → 予定フォームが開く
        draft.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "下書きから予定フォームが開きませんでした")
        attachScreenshot("flow04-story-import-form")
    }

    // MARK: - フロー5：友達申請の承認

    /// 届いている申請（シードの仮想ユーザー ムギ）を承認し、友達一覧に
    /// 表示されることを確認する。最後にデータリセットで初期モックへ戻す。
    func test05_friendApprove() throws {
        launchAndSettleOnCalendar()
        let friendsButton = app.buttons["calendarFriendsButton"]
        XCTAssertTrue(friendsButton.waitForExistence(timeout: 15),
                      "友達ボタンが見つかりませんでした")
        friendsButton.tap()
        XCTAssertTrue(app.navigationBars["友達"].waitForExistence(timeout: 15),
                      "友達画面が開きませんでした")

        // 自分のIDはタッチでコピーでき、「コピーしました」が出る
        let copyButton = app.buttons["IDをコピー"]
        XCTAssertTrue(copyButton.waitForExistence(timeout: 10),
                      "IDのコピーボタンが見つかりませんでした")
        copyButton.tap()
        XCTAssertTrue(app.staticTexts["コピーしました"].waitForExistence(timeout: 10),
                      "コピーの完了表示が出ませんでした")

        // シードの受信申請（ムギ）がある
        let approveButton = app.buttons["承認"]
        XCTAssertTrue(approveButton.waitForExistence(timeout: 10),
                      "ムギからの申請が見つかりませんでした")
        XCTAssertTrue(app.staticTexts["ムギ"].exists,
                      "申請者（ムギ）の行が見つかりませんでした")

        approveButton.tap()

        // 承認され、友達一覧側に移る（完了メッセージと友達行の「見せない」トグルで確認）
        XCTAssertTrue(app.staticTexts["ムギ さんと友達になりました"].waitForExistence(timeout: 10),
                      "承認の完了表示が出ませんでした")
        XCTAssertTrue(app.switches["見せない"].waitForExistence(timeout: 10),
                      "友達一覧にムギが表示されませんでした")
        XCTAssertFalse(app.buttons["承認"].waitForExistence(timeout: 3),
                       "承認後も申請が残っています")
        attachScreenshot("flow05-friend-approved")

        resetFriendStateForLaterTests()
    }

    // MARK: - フロー6：繰り返し予定の作成

    /// 予定追加フォームで「毎週」×3回を選び、プレビュー（全3回）を確認して保存 →
    /// 今日の日別一覧に反映され、開き直しても残っていることを確認する。
    /// 2回目・3回目の日付そのものの検証は単体テスト（RecurrenceGeneratorTests／
    /// PlanStoreSeriesTests）で担保し、ここではフォームと保存の配線を見る。
    func test06_createWeeklySeries() throws {
        launchAndSettleOnCalendar()
        openTodayDayPlans()

        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 場所：候補地検索で既存施設「ドッグウィズ」を選ぶ（フロー1と同じ経路）
        let placeField = app.textFields["場所を検索"]
        XCTAssertTrue(placeField.waitForExistence(timeout: 10),
                      "場所の検索欄が見つかりませんでした")
        placeField.tap()
        placeField.typeText("ドッグウィズ")
        let candidate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ'")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 10),
                      "施設の候補が出ませんでした")
        candidate.tap()

        // 繰り返し：「毎週」を選ぶ（回数はデフォルトの3回のまま）
        let weeklySegment = app.buttons["毎週"]
        var attempts = 0
        while !weeklySegment.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(weeklySegment.exists && weeklySegment.isHittable,
                      "繰り返しの「毎週」が見つかりませんでした")
        weeklySegment.tap()

        // プレビューに全3回分の日付が出る
        XCTAssertTrue(app.staticTexts["全3回"].waitForExistence(timeout: 10),
                      "繰り返しのプレビュー（全3回）が表示されませんでした")

        // 犬の名前（他のフロー・シードと被らない名前を使う）
        let dogField = app.textFields["犬の名前"]
        attempts = 0
        while !dogField.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(dogField.waitForExistence(timeout: 10),
                      "犬の名前欄が見つかりませんでした")
        dogField.tap()
        if let value = dogField.value as? String, !value.isEmpty {
            dogField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                     count: value.count))
        }
        dogField.typeText("ムサシ")

        // 保存 → 今日の日別一覧にシリーズの初回（犬名ムサシ）が出る
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ムサシ'")).firstMatch
            .waitForExistence(timeout: 10),
            "保存した繰り返し予定が日別一覧に反映されませんでした")
        attachScreenshot("flow06-weekly-series")

        // カレンダーに戻って開き直しても残っていること
        dismissTopSheetByDrag()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
        openTodayDayPlans()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ムサシ'")).firstMatch
            .waitForExistence(timeout: 10),
            "開き直した日別一覧に繰り返し予定が残っていませんでした")
        dismissTopSheetByDrag()
    }

    // MARK: - フロー7：愛ハス定例デモ（第1日曜日シリーズの永続保持）

    /// 愛ハス定例デモの通し確認。隔離した永続保存先（-UITestingPersistentPlans）で
    /// 起動し、「毎月第1日曜日」×3回を実フォームから登録 → 月表示・年表示・
    /// 日別一覧で確認 → 1回だけ時間帯を変更 → 地図で初回日を選ぶ →
    /// 終了・再起動しても登録と変更が残る → 1回を削除しても再起動で復活しない、
    /// までを実操作で通す。
    /// 固定日付（2026-12-06／2027-01-03／2027-02-07）の厳密な検証は単体テスト
    /// （AichiDemoAcceptanceTests）が担い、こちらは実行日から見た直近の
    /// 第1日曜日×3回を使う（DEMO_SPEC のハイブリッド構成）。
    func test07_aichiMonthlySeriesPersistence() throws {
        // このフローだけ起動引数を差し替える（シードは使わない）
        app.launchArguments = ["-UITestingPersistentPlans", "-UITestingPersistentPlansReset"]
            + Self.localeArguments

        let cal = Calendar.current
        let today = Date()
        let nextMonth = cal.date(byAdding: .month, value: 1, to: today)!
        let first1 = firstSunday(inMonthOf: nextMonth, calendar: cal)
        let first2 = firstSunday(inMonthOf: cal.date(byAdding: .month, value: 1, to: nextMonth)!,
                                 calendar: cal)
        let first3 = firstSunday(inMonthOf: cal.date(byAdding: .month, value: 2, to: nextMonth)!,
                                 calendar: cal)
        // カレンダーの表示月はテスト側でも追跡する（再起動すると今月へ戻る）
        var displayed = today

        // --- 登録：初回の日別一覧からフォームを開き、第○曜日×3回で保存する ---
        launchAndSettleOnCalendar()
        navigateCalendar(toMonthContaining: first1, displayedMonth: &displayed)
        openDayPlans(on: first1)

        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 場所：候補地検索で施設「ドッグウィズ」を選ぶ（フロー1と同じ経路）
        let placeField = app.textFields["場所を検索"]
        XCTAssertTrue(placeField.waitForExistence(timeout: 10),
                      "場所の検索欄が見つかりませんでした")
        placeField.tap()
        placeField.typeText("ドッグウィズ")
        let candidate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ'")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 10),
                      "施設の候補が出ませんでした")
        candidate.tap()

        // 繰り返し：「第○曜日」を選ぶ（初回日が第1日曜日なので「毎月第1日曜日」になる）
        let ordinalSegment = app.buttons["第○曜日"]
        var attempts = 0
        while !ordinalSegment.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(ordinalSegment.exists && ordinalSegment.isHittable,
                      "繰り返しの「第○曜日」が見つかりませんでした")
        ordinalSegment.tap()
        XCTAssertTrue(app.staticTexts["毎月第1日曜日"].waitForExistence(timeout: 10),
                      "繰り返しの読み（毎月第1日曜日）が表示されませんでした")
        XCTAssertTrue(app.staticTexts["全3回"].waitForExistence(timeout: 10),
                      "繰り返しのプレビュー（全3回）が表示されませんでした")

        // 犬の名前（他のフロー・シードと被らない名前を使う）
        let dogField = app.textFields["犬の名前"]
        attempts = 0
        while !dogField.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(dogField.waitForExistence(timeout: 10),
                      "犬の名前欄が見つかりませんでした")
        dogField.tap()
        if let value = dogField.value as? String, !value.isEmpty {
            dogField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                     count: value.count))
        }
        dogField.typeText("ハス太")

        // 保存 → 初回の日別一覧に反映される
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "保存した定例が初回の日別一覧に反映されませんでした")
        attachScreenshot("demo-aichi-01-register")
        dismissTopSheetByDrag()

        // --- 月表示：初回月に予定チップが出る ---
        // 月チップは round2 P0-4 で場所名テキストを無くしたため、確認は
        // 初回日のセルの読み上げラベル（場所名を含む）で行う
        // （CI run 175 の失敗で追随）。
        // 月グリッドの日別グルーピングは端末タイムゾーン基準のため、実行環境の
        // タイムゾーンによってはチップが前月末のセルへ寄ることがある。
        // その場合は前月側の前日セルも確認し、日の所属そのものは日別一覧と
        // 単体テストで担保する。
        let firstCell = dayCellElement(on: first1)
        _ = firstCell.waitForExistence(timeout: 5)
        if !firstCell.label.contains("ドッグウィズ") {
            navigateCalendar(toMonthContaining: cal.date(byAdding: .month, value: -1, to: first1)!,
                               displayedMonth: &displayed)
            let prevDayCell = dayCellElement(
                on: cal.date(byAdding: .day, value: -1, to: first1)!)
            _ = prevDayCell.waitForExistence(timeout: 5)
            XCTAssertTrue(prevDayCell.label.contains("ドッグウィズ")
                          || firstCell.label.contains("ドッグウィズ"),
                          "月表示に定例のチップが出ませんでした")
            navigateCalendar(toMonthContaining: first1, displayedMonth: &displayed)
        }
        attachScreenshot("demo-aichi-02-calendar-months")

        // --- 日別一覧：2回目・3回目にも同じ定例が出る ---
        navigateCalendar(toMonthContaining: first2, displayedMonth: &displayed)
        openDayPlans(on: first2)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "2回目の日別一覧に定例が出ませんでした")
        dismissTopSheetByDrag()
        navigateCalendar(toMonthContaining: first3, displayedMonth: &displayed)
        openDayPlans(on: first3)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "3回目の日別一覧に定例が出ませんでした")
        dismissTopSheetByDrag()

        // --- 年表示：対象年のグリッドが開く（印の厳密な照合は単体テスト側） ---
        let yearButton = app.buttons["年"]
        XCTAssertTrue(yearButton.waitForExistence(timeout: 10),
                      "年表示への切り替えが見つかりませんでした")
        yearButton.tap()
        let yearTitle = "\(cal.component(.year, from: first3))年"
        XCTAssertTrue(app.buttons[yearTitle].waitForExistence(timeout: 10),
                      "年表示（\(yearTitle)）が開きませんでした")
        attachScreenshot("flow07-year-view")
        app.buttons["月"].tap()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "月表示に戻れませんでした")

        // --- 1回だけ変更：2回目の時間帯だけを「夜」にする ---
        navigateCalendar(toMonthContaining: first2, displayedMonth: &displayed)
        openDayPlans(on: first2)
        // 行は List のセル経由でタップする（背後の月グリッドにも同じ場所名の
        // チップがあり、テキスト検索だとそちらを掴む恐れがあるため）
        let editCell = app.cells.firstMatch
        XCTAssertTrue(editCell.waitForExistence(timeout: 10),
                      "2回目の予定行が見つかりませんでした")
        editCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["予定を編集"].waitForExistence(timeout: 10),
                      "編集フォームが開きませんでした")
        // 編集範囲は「この回だけ／シリーズ全体」の2択で、初期値は「この回だけ」
        XCTAssertTrue(app.buttons["この回だけ"].waitForExistence(timeout: 10),
                      "編集範囲の選択肢が表示されませんでした")
        XCTAssertTrue(app.buttons["シリーズ全体"].exists,
                      "編集範囲の選択肢（シリーズ全体）が表示されませんでした")
        let nightSegment = app.buttons["夜"]
        attempts = 0
        while !nightSegment.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(nightSegment.exists && nightSegment.isHittable,
                      "時間帯の「夜」が見つかりませんでした")
        nightSegment.tap()
        app.buttons["保存"].tap()
        // 2回目の一覧では時間帯が「夜」に変わっている
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '夜' AND label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "2回目の時間帯が「夜」に変わりませんでした")
        attachScreenshot("demo-aichi-03-single-edit")
        dismissTopSheetByDrag()
        // 初回は元の時間帯（終日）のまま変わっていない
        navigateCalendar(toMonthContaining: first1, displayedMonth: &displayed)
        openDayPlans(on: first1)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '終日' AND label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "初回の時間帯が元のまま（終日）ではありませんでした")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '夜' AND label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 3),
            "初回まで「夜」に変わってしまいました")
        dismissTopSheetByDrag()

        // --- 地図：初回の日を選ぶと、友達レールに登録した犬が出る ---
        // 日付帯のスワイプ探索は1回の移動量が大きく対象日を飛び越すため
        // （CI #77〜#80で連続失敗。失敗時の画面録画で、帯が対象日を通り過ぎて
        // 範囲の末尾まで進んでいたことを確認）、DEBUG用の引数 -wmMapDate で
        // 地図を対象日から開く形に変えた。再起動を挟むため永続化の確認も兼ねる。
        let first1Components = Calendar.current.dateComponents([.year, .month, .day], from: first1)
        let first1Argument = String(format: "%04d-%02d-%02d",
                                    first1Components.year ?? 0,
                                    first1Components.month ?? 0,
                                    first1Components.day ?? 0)
        app.terminate()
        app.launchArguments = ["-UITestingPersistentPlans", "-wmMapDate", first1Argument] + Self.localeArguments
        launchAndSettleOnCalendar()
        app.tabBars.buttons["地図"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15),
                      "地図が表示されませんでした")
        Thread.sleep(forTimeInterval: 2)
        selectMapDay(on: first1)
        // 友達レール（今いる犬）は実時間の範囲だけを出す（本人の決定、2026-12-06）：
        // ハス太の予定は未来（来月以降）の定例だけなので、未来の日を選んでも
        // レールには出ない。従来は日付を絞らず出ていたのが不具合だった。
        XCTAssertFalse(app.buttons["ハス太"].waitForExistence(timeout: 3),
                       "未来の予定だけの犬が友達レールに出てしまいました")
        attachScreenshot("demo-aichi-04-map")

        // --- 再起動：終了してもう一度開くと、登録と単回変更がそのまま残る ---
        app.terminate()
        app.launchArguments = ["-UITestingPersistentPlans"] + Self.localeArguments  // リセットは付けない
        displayed = today
        launchAndSettleOnCalendar()
        navigateCalendar(toMonthContaining: first2, displayedMonth: &displayed)
        openDayPlans(on: first2)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '夜' AND label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "再起動後に2回目の変更（夜）が残っていませんでした")
        attachScreenshot("demo-aichi-05-after-restart")

        // --- 個別削除：2回目だけを消し、再起動しても復活しないことを確認する ---
        // 対象行は、削除する回そのものを指すテキスト要素（「夜」に変更済みの
        // 2回目で、犬名「ハス太」を含む StaticText）で一意に特定する。
        // セル要素のラベルには犬名が含まれず、cells のラベル検索では行を
        // 掴めなかったため（CI #39）、行の特定はテキスト要素に寄せ、
        // スワイプもその座標から行う（共通処理に委譲）。
        let targetRows = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '夜' AND label CONTAINS 'ハス太'"))
        XCTAssertEqual(targetRows.count, 1,
                       "削除対象の行が一意に特定できませんでした（\(targetRows.count) 件）")
        swipeDayPlanRowAndDeleteOccurrence(rowText: targetRows.firstMatch,
                                           evidenceName: "flow07-delete-not-reached")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 3),
            "削除した回がその場で消えていません")
        dismissTopSheetByDrag()

        app.terminate()
        app.launchArguments = ["-UITestingPersistentPlans"] + Self.localeArguments
        displayed = today
        launchAndSettleOnCalendar()
        navigateCalendar(toMonthContaining: first2, displayedMonth: &displayed)
        openDayPlans(on: first2)
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 3),
            "削除した回が再起動で復活しました")
        dismissTopSheetByDrag()
        // 初回は残っている（シリーズごと消えていない）
        navigateCalendar(toMonthContaining: first1, displayedMonth: &displayed)
        openDayPlans(on: first1)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '終日' AND label CONTAINS 'ハス太'")).firstMatch
            .waitForExistence(timeout: 10),
            "初回の定例まで消えてしまいました")
        dismissTopSheetByDrag()
    }

    // MARK: - フロー8：シリーズ1回のスワイプ削除（短い回帰テスト）

    /// 毎週シリーズ×3回を登録し、初回の日別シートで対象行を部分スワイプして
    /// 「この回だけ削除」→ その場で初回が消え、他の回が残ることだけを確認する
    /// 短い回帰テスト（CI #39 追補でフロー7の長い永続化フローから分離）。
    /// 再起動を伴う永続性（削除した回が復活しないか）はフロー7の担当で、
    /// ここには含めない。行の特定とスワイプはフロー7と共通処理・同一方式。
    func test08_swipeDeleteSeriesOccurrence() throws {
        launchAndSettleOnCalendar()
        openTodayDayPlans()

        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 場所：候補地検索で施設「ドッグウィズ」を選ぶ（フロー6と同じ経路）
        let placeField = app.textFields["場所を検索"]
        XCTAssertTrue(placeField.waitForExistence(timeout: 10),
                      "場所の検索欄が見つかりませんでした")
        placeField.tap()
        placeField.typeText("ドッグウィズ")
        let candidate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ'")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 10),
                      "施設の候補が出ませんでした")
        candidate.tap()

        // 繰り返し：「毎週」を選ぶ（回数はデフォルトの3回のまま。フロー6と同じ作り方）
        let weeklySegment = app.buttons["毎週"]
        var attempts = 0
        while !weeklySegment.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(weeklySegment.exists && weeklySegment.isHittable,
                      "繰り返しの「毎週」が見つかりませんでした")
        weeklySegment.tap()
        XCTAssertTrue(app.staticTexts["全3回"].waitForExistence(timeout: 10),
                      "繰り返しのプレビュー（全3回）が表示されませんでした")

        // 犬の名前（他のフロー・シードと被らない名前を使う）
        let dogField = app.textFields["犬の名前"]
        attempts = 0
        while !dogField.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(dogField.waitForExistence(timeout: 10),
                      "犬の名前欄が見つかりませんでした")
        dogField.tap()
        if let value = dogField.value as? String, !value.isEmpty {
            dogField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                     count: value.count))
        }
        dogField.typeText("ゴン太")

        // 保存 → 初回（今日）の日別一覧に反映される
        app.buttons["保存"].tap()
        let rowQuery = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ゴン太'"))
        XCTAssertTrue(rowQuery.firstMatch.waitForExistence(timeout: 10),
                      "保存した繰り返し予定が日別一覧に反映されませんでした")

        // 初回の行を部分スワイプして「この回だけ削除」まで進める（フロー7と共通）
        XCTAssertEqual(rowQuery.count, 1,
                       "削除対象の行が一意に特定できませんでした（\(rowQuery.count) 件）")
        swipeDayPlanRowAndDeleteOccurrence(rowText: rowQuery.firstMatch,
                                           evidenceName: "flow08-delete-not-reached")

        // 初回はその場で消える。要素待ちの前にアプリの生存を確認する
        // （アプリが終了していると waitForExistence は「存在しない」を返し、
        // 削除で消えたのかアプリ終了で見えないだけなのか区別できないため）。
        assertAppRunningForeground("flow08-before-row-disappearance-check")
        XCTAssertFalse(rowQuery.firstMatch.waitForExistence(timeout: 3),
                       "削除した回がその場で消えていません")
        attachScreenshot("flow08-swipe-delete-occurrence")
        dismissTopSheetByDrag()

        // 他の回（2回目＝来週の同じ曜日）は残っている。
        // こちらも要素待ちの前にアプリ状態を添付へ残す。
        let gregorian = Calendar(identifier: .gregorian)
        let nextWeek = gregorian.date(byAdding: .day, value: 7, to: Date())!
        var displayed = Date()
        navigateCalendar(toMonthContaining: nextWeek, displayedMonth: &displayed)
        openDayPlans(on: nextWeek)
        assertAppRunningForeground("flow08-before-other-occurrence-check")
        if !app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ゴン太'")).firstMatch
            .waitForExistence(timeout: 10) {
            attachFailureEvidence("flow08-other-occurrence-missing")
            XCTFail("シリーズの他の回（2回目）まで消えてしまいました")
        }
        dismissTopSheetByDrag()
    }

    // MARK: - フロー9：シリーズ1回のフォーム削除（診断用）

    /// test08 と同じ「毎週シリーズ×3回の初回を、この回だけ削除」を、
    /// スワイプではなく編集フォーム経由で行う診断テスト。目的は切り分け専用：
    /// 「削除確定後にアプリが落ちる」事象が、スワイプ操作を引き金として
    /// 必要とするのか（フォーム経由でも同じく落ちるのか）を見る。
    /// 登録の前段（シード起動・作り方は test08 と同一手順）と検証内容
    /// （初回が消え、他の回が残る）は test08 と同等で、違うのは削除経路だけ：
    /// 行タップ→編集フォーム→「この予定を削除」→範囲ダイアログで
    /// 「この回だけ削除」。test08 側には一切手を入れていない。
    func test09_formDeleteSeriesOccurrence() throws {
        launchAndSettleOnCalendar()
        openTodayDayPlans()

        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 場所：候補地検索で施設「ドッグウィズ」を選ぶ（フロー6・8と同じ経路）
        let placeField = app.textFields["場所を検索"]
        XCTAssertTrue(placeField.waitForExistence(timeout: 10),
                      "場所の検索欄が見つかりませんでした")
        placeField.tap()
        placeField.typeText("ドッグウィズ")
        let candidate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'ドッグウィズ'")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 10),
                      "施設の候補が出ませんでした")
        candidate.tap()

        // 繰り返し：「毎週」を選ぶ（回数はデフォルトの3回のまま。フロー8と同じ作り方）
        let weeklySegment = app.buttons["毎週"]
        var attempts = 0
        while !weeklySegment.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(weeklySegment.exists && weeklySegment.isHittable,
                      "繰り返しの「毎週」が見つかりませんでした")
        weeklySegment.tap()
        XCTAssertTrue(app.staticTexts["全3回"].waitForExistence(timeout: 10),
                      "繰り返しのプレビュー（全3回）が表示されませんでした")

        // 犬の名前（test08 と同じゴン太。シードは起動ごとに作り直されるため、
        // フローをまたいだ混線はしない）
        let dogField = app.textFields["犬の名前"]
        attempts = 0
        while !dogField.isHittable && attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(dogField.waitForExistence(timeout: 10),
                      "犬の名前欄が見つかりませんでした")
        dogField.tap()
        if let value = dogField.value as? String, !value.isEmpty {
            dogField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                     count: value.count))
        }
        dogField.typeText("ゴン太")

        // 保存 → 初回（今日）の日別一覧に反映される
        app.buttons["保存"].tap()
        let rowQuery = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ゴン太'"))
        XCTAssertTrue(rowQuery.firstMatch.waitForExistence(timeout: 10),
                      "保存した繰り返し予定が日別一覧に反映されませんでした")
        XCTAssertEqual(rowQuery.count, 1,
                       "削除対象の行が一意に特定できませんでした（\(rowQuery.count) 件）")

        // --- ここから test08 と経路が違う：スワイプせず、行タップで編集フォームを開く ---
        // 行内のテキスト要素の座標でタップする（openTodayDayPlans の肉球タップと
        // 同じ流儀。行全体に onTapGesture が付いており、テキスト上でも発火する）。
        rowQuery.firstMatch.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["予定を編集"].waitForExistence(timeout: 10),
                      "編集フォームが開きませんでした")

        // フォーム最下部の削除セクション「この予定を削除」を押す。
        // Form の末尾にあるため、必要に応じてスクロールして出す。
        let formDeleteButton = app.buttons["この予定を削除"]
        attempts = 0
        while !formDeleteButton.isHittable && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(formDeleteButton.exists && formDeleteButton.isHittable,
                      "フォームの削除ボタン（この予定を削除）が見つかりませんでした")
        formDeleteButton.tap()

        // 範囲ダイアログはスワイプ経路と共通の SeriesDeletionDialog
        // （タイトル「この予定は繰り返しの一部です」）。「この回だけ削除」を選ぶ。
        let deleteOccurrence = app.buttons["この回だけ削除"]
        XCTAssertTrue(deleteOccurrence.waitForExistence(timeout: 10),
                      "削除範囲のダイアログが出ませんでした")
        deleteOccurrence.tap()

        // 削除が成功すると onDeleted でフォームが自動的に閉じ、日別シートへ
        // 戻る（PlanFormView の既存挙動）。閉じるまで待ってから生存確認する。
        let formDeadline = Date().addingTimeInterval(10)
        while app.navigationBars["予定を編集"].exists && Date() < formDeadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertFalse(app.navigationBars["予定を編集"].exists,
                       "削除後に編集フォームが閉じませんでした")
        // 診断：フォーム経由の削除でもアプリが落ちるかを、この地点で切り分ける
        assertAppRunningForeground("flow09-after-form-delete")

        // 初回はその場で消える。要素待ちの前にアプリの生存を確認する
        // （test08 と同じ理由・同じ検証）。
        assertAppRunningForeground("flow09-before-row-disappearance-check")
        XCTAssertFalse(rowQuery.firstMatch.waitForExistence(timeout: 3),
                       "削除した回がその場で消えていません")
        attachScreenshot("flow09-form-delete-occurrence")
        dismissTopSheetByDrag()

        // 他の回（2回目＝来週の同じ曜日）は残っている（test08 と同じ検証）。
        let gregorian = Calendar(identifier: .gregorian)
        let nextWeek = gregorian.date(byAdding: .day, value: 7, to: Date())!
        var displayed = Date()
        navigateCalendar(toMonthContaining: nextWeek, displayedMonth: &displayed)
        openDayPlans(on: nextWeek)
        assertAppRunningForeground("flow09-before-other-occurrence-check")
        if !app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'ゴン太'")).firstMatch
            .waitForExistence(timeout: 10) {
            attachFailureEvidence("flow09-other-occurrence-missing")
            XCTFail("シリーズの他の回（2回目）まで消えてしまいました")
        }
        dismissTopSheetByDrag()
    }

    /// 指定した日を含む月の第1日曜日
    private func firstSunday(inMonthOf date: Date, calendar: Calendar) -> Date {
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
        let weekday = calendar.component(.weekday, from: first)
        return calendar.date(byAdding: .day, value: (1 - weekday + 7) % 7, to: first)!
    }

    /// カレンダーの表示月を target の月まで送る／戻し、見出しで到達を確認する。
    /// displayedMonth はテスト側で追跡する現在表示中の月（呼び出し側で更新する）。
    private func navigateCalendar(toMonthContaining target: Date, displayedMonth: inout Date) {
        let cal = Calendar.current
        let from = cal.dateComponents([.year, .month], from: displayedMonth)
        let to = cal.dateComponents([.year, .month], from: target)
        var delta = (to.year! - from.year!) * 12 + (to.month! - from.month!)
        while delta > 0 {
            app.buttons["calendarNextMonthButton"].tap()
            delta -= 1
        }
        while delta < 0 {
            app.buttons["calendarPrevMonthButton"].tap()
            delta += 1
        }
        displayedMonth = cal.date(from: to)!
        let title = "\(to.year!)年\(to.month!)月"
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10),
                      "カレンダーの見出しが \(title) になりませんでした")
    }

    /// 月表示で date の日のセルをタップし、日別予定シートが開くことを確認する。
    /// セルは CalendarView 側の日セル専用識別子（calendarDayCell-yyyy-MM-dd）で掴む。
    /// 以前はセル内の数字テキストを StaticText のラベル完全一致で探していたが、
    /// 数字だけの素のセルはコンテナ（タップジェスチャ付きVStack）への集約のされ方に
    /// 左右され、StaticText として安定して現れず CI で見つけられなかった。
    /// 識別子なら要素の種類に依存せず、セル全体がタップ対象になる。
    private func openDayPlans(on date: Date) {
        // 年月日の取り出しはアプリ側（Gregorian固定）に合わせる。
        // Calendar.current は端末設定で和暦等になり得るため使わない
        let gregorian = Calendar(identifier: .gregorian)
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        let identifier = String(format: "calendarDayCell-%04d-%02d-%02d",
                                c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let cell = app.descendants(matching: .any)
            .matching(identifier: identifier).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10),
                      "\(c.day ?? 0)日のセルが見つかりませんでした")
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let dayTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '月' AND label CONTAINS '日'")).firstMatch
        XCTAssertTrue(dayTitle.waitForExistence(timeout: 15),
                      "日別予定シートが開きませんでした")
    }

    /// 地図の日付ストリップを横スクロールしながら、対象日のボタンを選ぶ
    /// 地図の日付ストリップで対象日を選ぶ（フロー7の安定化A案）。
    /// 日付ボタンは表示ラベルでなく識別子（mapDayButton-yyyy-MM-dd）で特定し、
    /// スワイプするのはストリップ（mapDateStrip）だけに限る。以前の実装は
    /// `app.scrollViews.firstMatch` をスワイプしていたため、友達レール等の
    /// 別スクロールを誤って動かし、対象日が永遠に出ないことがあった。
    /// LazyHStack は画面外ボタンを階層に持たないことがあるので、存在と
    /// タップ可否を分けて見ながら少しずつ進め、上限まで見つからなければ
    /// タップせずに失敗させる。
    private func selectMapDay(on day: Date) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let identifier = String(format: "mapDayButton-%04d-%02d-%02d",
                                c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let strip = app.scrollViews["mapDateStrip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 10),
                      "地図の日付ストリップが見つかりませんでした")
        let button = app.buttons[identifier]
        var attempts = 0
        while attempts < 30 {
            if button.exists && button.isHittable {
                button.tap()
                return
            }
            strip.swipeLeft()
            attempts += 1
        }
        XCTFail("地図の日付ボタン \(identifier) がストリップ内に見つかりませんでした")
    }

    // MARK: - フロー10：自分の犬（犬種・毛色）とチップの種類

    /// 設定でチップの種類を「犬種アイコン」に変え、犬種を検索して柴犬を選び、
    /// 毛色（赤）を選ぶと、設定の要約が「柴犬・赤」になることを確認する。
    /// 最後にチップの種類を「頭文字」に戻す（後続の撮影に影響を残さない）。
    /// 犬種・毛色の選択自体は残してよい（自分の犬の設定は初期モックに含まれない）。
    func test10_breedSetting() throws {
        launchAndSettleOnCalendar()
        openSettings()

        // チップの種類を「犬種アイコン」へ（Picker はメニュー形式）。
        // ピッカーは「自分の犬」セクションの写真の項目の下にある
        // （2026-12-06に旧「地図の表示」セクションから移設）。List では
        // 画面外の行は階層に存在しないため、スクロールしながら出現を
        // 待つ（事例22・23）
        let chipPicker = app.buttons["markerChipStylePicker"]
        var pickerAttempts = 0
        while !(chipPicker.exists && chipPicker.isHittable) && pickerAttempts < 8 {
            app.swipeUp()
            pickerAttempts += 1
        }
        XCTAssertTrue(chipPicker.exists && chipPicker.isHittable,
                      "チップの種類のピッカーが見つかりませんでした")
        // 移設後のピッカーは初期表示で画面下端に引っ掛かる位置にある
        // （CI run 200の失敗時階層では枠 {{20, 868.3}, {362, 44}}／
        // 画面高さ874で、中心が画面外だった）。exists && isHittable でも
        // 中心が画面外ではタップがメニューを開かない（本テスト後片付け・
        // test17と同じ教訓。事例34）ため、下端に80ptの余裕ができる位置
        // までスクロールしてからタップする
        let pickerWindowFrame = app.windows.firstMatch.frame
        var marginScrolls = 0
        while chipPicker.exists
                && chipPicker.frame.maxY > pickerWindowFrame.maxY - 80
                && marginScrolls < 8 {
            app.swipeUp()
            marginScrolls += 1
        }
        chipPicker.tap()
        let breedIconItem = app.buttons["犬種アイコン"]
        // タップが空振りしていた場合に備え、選択肢が出なければ少し
        // スクロールして1回だけタップし直す（事例28真因2。
        // 無制限には繰り返さない）
        if !breedIconItem.waitForExistence(timeout: 5) {
            app.swipeUp()
            if chipPicker.isHittable {
                chipPicker.tap()
            }
        }
        XCTAssertTrue(breedIconItem.waitForExistence(timeout: 10),
                      "「犬種アイコン」の選択肢が出ませんでした")
        breedIconItem.tap()

        // 犬種選択画面へ。一覧（人気順）から柴犬を選ぶ。
        // 検索入力はこのフローでは経由しない（検索そのものの確認は単体テストと
        // 撮影テスト13が担う）。なお行タップが効かなかった件（CI #67〜#71）は
        // キーボードのせいではなく、行ボタンの .plain＋Spacer で中央が
        // タップ判定外になっていたのが原因で、アプリ側で修正済み
        let breedLink = app.buttons["breedPickerLink"]
        // 選択直後の画面では犬種の行は既に画面内にある（CI run
        // 47625099176の画面録画で、選択直後に画面中央の「未設定 ›」を
        // 確認済み）。ところがメニュー閉鎖直後は階層の再構築中で、
        // 待ちなしの即時判定（exists && isHittable）が一過性に外れる
        // ことがある。旧形はそこで swipeUp を6回繰り返してリスト末尾
        // まで行き過ぎ、上の行が階層から消えて二度と見つからなかった
        // （事例34追記）。まず待ちありでその場で出現を待つ
        _ = breedLink.waitForExistence(timeout: 10)
        // それでもタップ可能でなければスクロール探索するが、行き過ぎ
        // ても戻れる形にする：swipeUp は最大3回までにとどめ、無ければ
        // swipeDown で最大6回戻りながら探す（無制限には繰り返さない）
        var breedAttempts = 0
        while !(breedLink.exists && breedLink.isHittable) && breedAttempts < 3 {
            app.swipeUp()
            breedAttempts += 1
        }
        var breedReturnAttempts = 0
        while !(breedLink.exists && breedLink.isHittable) && breedReturnAttempts < 6 {
            app.swipeDown()
            breedReturnAttempts += 1
        }
        XCTAssertTrue(breedLink.exists && breedLink.isHittable,
                      "犬種の行が見つかりませんでした")
        breedLink.tap()
        XCTAssertTrue(app.navigationBars["犬種を選ぶ"].waitForExistence(timeout: 10),
                      "犬種選択画面が開きませんでした")
        let shibaRow = app.buttons["breedRow_shiba"]
        XCTAssertTrue(shibaRow.waitForExistence(timeout: 10),
                      "一覧に柴犬が出ませんでした")
        shibaRow.tap()
        // 遷移が遅い場合に備え、設定に戻らなければもう一度タップする
        if !app.navigationBars["設定"].waitForExistence(timeout: 8), shibaRow.exists {
            shibaRow.tap()
        }
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面に戻れませんでした")
        XCTAssertTrue(app.staticTexts["柴犬"].waitForExistence(timeout: 10),
                      "設定に犬種（柴犬）が反映されませんでした")

        // 毛色（赤）を選ぶと要約が「柴犬・赤」になる
        let redCell = app.buttons["breedColor_red"]
        XCTAssertTrue(redCell.waitForExistence(timeout: 10),
                      "毛色（赤）のマスが見つかりませんでした")
        var scrolls = 0
        while !redCell.isHittable && scrolls < 4 {
            app.swipeUp()
            scrolls += 1
        }
        redCell.tap()
        // 要約はセクション先頭のプレビュー行に出る。ピッカー探索で
        // リストを下げた分、プレビュー行は画面の上外へ出て階層に無い
        // ことがあるため、上へ戻しながら出現を待つ（事例22・23の同型。
        // 選択自体は反映されているのに要約だけ見つからない、が実際の落ち方）
        let summary = app.staticTexts["柴犬・赤"]
        var summaryScrolls = 0
        while !summary.exists && summaryScrolls < 4 {
            app.swipeDown()
            summaryScrolls += 1
        }
        XCTAssertTrue(summary.waitForExistence(timeout: 10),
                      "要約が「柴犬・赤」になりませんでした")
        attachScreenshot("flow10-breed-setting")

        // 後片付け（ベストエフォート）：チップの種類を「頭文字」に戻す。
        // 後続テストはこの設定に依存しない（フローは test10 が最後で、撮影テストは
        // 起動引数で上書きする）ため、戻し自体は失敗させない（フロー5の後片付けと同方針）。
        // 行が画面下端に半分出た状態では exists/hittable でもタップが効かない
        // （CI #72・#73：行の中心が画面外でメニューが開かなかった）ので、
        // 画面下端に余裕ができる位置までスクロールしてからタップする
        let window = app.windows.firstMatch
        var pickerScrolls = 0
        while chipPicker.exists
                && chipPicker.frame.maxY > window.frame.maxY - 80
                && pickerScrolls < 8 {
            app.swipeUp()
            pickerScrolls += 1
        }
        if chipPicker.isHittable {
            chipPicker.tap()
            let initialItem = app.buttons["頭文字"]
            if initialItem.waitForExistence(timeout: 10) {
                initialItem.tap()
            }
        }
        app.buttons["閉じる"].tap()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
    }

    // MARK: - フロー11：地図ピッカーが開くこと（実機クラッシュの再現確認）

    /// 予定追加フォームの「地図で選ぶ（検索もできます）」から地図ピッカーが
    /// 開くことを確認する。ビルド5の実機チェックで「開くと落ちる」と報告が
    /// あり（2026-11-19）、ASCにクラッシュレポートは届いていなかったため、
    /// シミュレータで再現するかを見るために追加した。従来のフローは
    /// ピッカーを開いていなかった（カバレッジの穴）。
    func test11_placeMapPickerOpens() throws {
        launchAndSettleOnCalendar()
        openTodayDayPlans()

        let addButton = app.buttons["dayPlansAddButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10),
                      "予定追加ボタンが見つかりませんでした")
        addButton.tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "予定追加フォームが開きませんでした")

        // 「地図で選ぶ」ボタンまでフォームをスクロールして出す
        let pickerButton = app.buttons["地図で選ぶ（検索もできます）"]
        var scrolls = 0
        while !pickerButton.exists && scrolls < 8 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(pickerButton.waitForExistence(timeout: 10),
                      "「地図で選ぶ」ボタンが見つかりませんでした")
        if !pickerButton.isHittable {
            pickerButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            pickerButton.tap()
        }

        // ピッカーが開くこと（クラッシュせず、地図画面の部品が見えること）
        XCTAssertTrue(app.navigationBars["地図で場所を選ぶ"].waitForExistence(timeout: 15),
                      "地図ピッカーが開きませんでした")
        XCTAssertTrue(app.buttons["ここにする"].waitForExistence(timeout: 10),
                      "ピッカーの確定ボタンが見えませんでした")
        attachScreenshot("flow11-place-map-picker")

        // キャンセルでフォームへ戻れること
        // （背後の予定フォームにも「キャンセル」があるため、ピッカーのバー内に絞る）
        app.navigationBars["地図で場所を選ぶ"].buttons["キャンセル"].tap()
        XCTAssertTrue(app.navigationBars["予定を追加"].waitForExistence(timeout: 10),
                      "ピッカーを閉じてフォームへ戻れませんでした")
    }

    // MARK: - フロー12〜14：第4ラウンド（ビルド6実機判定）の直し

    /// 地図で検索中に設定シートを開いて閉じた後、キーボードが残らないこと。
    /// 実機フィードバック第4ラウンド F2（2026-11-21）：実機では検索中に設定を
    /// 開くと検索状態が閉じなくなり、キーボードが残り続けたという報告の再現テスト。
    func test12_mapSearchSettingsKeyboard() throws {
        launchAndSettleOnCalendar()
        app.tabBars.buttons["地図"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15),
                      "地図が表示されませんでした")

        let searchField = app.textFields["施設名で検索"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 15),
                      "地図の検索欄が見つかりませんでした")
        searchField.tap()
        searchField.typeText("a")
        let keyboard = app.keyboards.element
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10),
                      "検索欄タップでキーボードが出ませんでした")

        let settingsButton = app.buttons["mapSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10),
                      "地図の設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        // 背後の地図検索欄にもボタンがあるため、設定シートのバー内に絞る
        // （test11 の「キャンセル」と同じ形。CI run 181・DEV_LESSONS事例31）
        app.navigationBars["設定"].buttons["閉じる"].tap()
        XCTAssertTrue(searchField.waitForExistence(timeout: 15),
                      "設定を閉じて地図へ戻れませんでした")

        let keyboardGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter().wait(for: [keyboardGone], timeout: 8), .completed,
                       "設定から戻った後もキーボードが残っています")
    }

    /// 予定の無い日の日別予定で「予定なし」が出て、右上の「閉じる」で閉じられること。
    /// 実機フィードバック第4ラウンド F1・F4（2026-11-21）：空の状態が真っ白で
    /// バグと勘違いされやすい／予定一覧にも「閉じる」が欲しい、への対応の検証。
    func test13_emptyDayPlansShowsEmptyState() throws {
        launchAndSettleOnCalendar()
        // 予定の無い日セル（読み上げラベルに「、予定なし」が付く）のうち、
        // 画面内にある（タップできる）ものを開く。前後の月セクションのセルは
        // 階層に存在しても画面外で、座標タップが別の場所に落ちてシートが
        // 開かないため、必ず hittable なセルを選ぶ（CI 2回で切り分け済み）
        let emptyDayCells = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '、予定なし'"))
        XCTAssertTrue(emptyDayCells.firstMatch.waitForExistence(timeout: 15),
                      "予定の無い日のセルが見つかりませんでした")
        var targetCell: XCUIElement?
        for index in 0..<emptyDayCells.count {
            let cell = emptyDayCells.element(boundBy: index)
            if cell.exists && cell.isHittable {
                targetCell = cell
                break
            }
        }
        let emptyDayCell = try XCTUnwrap(targetCell, "画面内に予定の無い日のセルがありませんでした")
        emptyDayCell.tap()
        // まずシート自体が開いたことを「閉じる」で確認する（開いていないのに
        // 空状態だけを探すと、原因の切り分けができないため）
        XCTAssertTrue(app.buttons["閉じる"].waitForExistence(timeout: 15),
                      "日別予定のシートが開きませんでした")
        XCTAssertTrue(app.staticTexts["予定なし"].waitForExistence(timeout: 15),
                      "予定の無い日で「予定なし」が表示されませんでした")

        let closeButton = app.buttons["閉じる"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10),
                      "日別予定に「閉じる」がありませんでした")
        closeButton.tap()
        let emptyStateGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.staticTexts["予定なし"])
        XCTAssertEqual(XCTWaiter().wait(for: [emptyStateGone], timeout: 8), .completed,
                       "「閉じる」で日別予定が閉じませんでした")
    }

    /// イベント（募集）の入口が初版では出ていないこと（P0-3、2026-12-05）。
    /// 以前はイベント一覧シートの開閉を確認していた（F4）が、入口ごと
    /// 隠す決定に伴い「入口が無いこと」の確認へ置き換えた。
    func test14_eventsEntryHidden() throws {
        launchAndSettleOnCalendar()
        XCTAssertFalse(app.buttons["calendarEventsButton"].exists,
                       "初版ではイベント（募集）の入口を出さないはずでした")
    }

    /// フロー15：設定から要望フォームを開くと、未サインインでは
    /// サインインの案内が出る（単位2-6。送信にはサインインが要る）
    func test15_feedbackFormShowsSignInNotice() throws {
        launchAndSettleOnCalendar()
        openSettings()
        tapSettingsButton("意見・要望を送る")
        XCTAssertTrue(app.navigationBars["ご意見・ご要望"].waitForExistence(timeout: 15),
                      "要望フォームが開きませんでした")
        let notice = app.staticTexts["feedbackSignInNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10),
                      "未サインインの案内が出ていませんでした")
    }

    /// フロー16：未サインインでは「アカウントを削除」が押せる見た目で
    /// 出ていないこと（round2 P1-4。従来は開くとサインイン案内が出る
    /// 導線だったが、未サインイン時は無効化した行＋理由表示に変えた）
    func test16_accountDeletionShowsSignInNotice() throws {
        launchAndSettleOnCalendar()
        openSettings()
        let deleteRow = app.buttons["deleteAccountRow"]
        var swipes = 0
        while !(deleteRow.exists && deleteRow.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(deleteRow.waitForExistence(timeout: 10),
                      "「アカウントを削除」の項目が見つかりませんでした")
        XCTAssertFalse(deleteRow.isEnabled,
                       "未サインインでは「アカウントを削除」が押せてはいけません")
        XCTAssertTrue(app.staticTexts["サインインすると表示されます"].exists,
                      "未サインイン時の理由表示が出ていませんでした")
    }

    // MARK: - フロー17：写真チップの設定（2026-12-01）

    /// 設定の「自分の犬」に写真の設定ボタンがあり、チップの種類に
    /// 「写真」を選べることを確認する。写真そのものの選択は端末の
    /// フォトピッカー依存のため、このフローでは導線の存在と種類の
    /// 切り替えまでを担う（加工・保存・同期は単体テストが担う）。
    /// 最後にチップの種類を「犬種アイコン」（アプリの既定）へ戻す。
    func test17_photoChipStyleSetting() throws {
        launchAndSettleOnCalendar()
        openSettings()

        // 自分の犬セクションの写真ボタン（List の遅延描画に合わせ、
        // スクロールしながら出現を待つ。事例22・23）
        let photoButton = app.buttons["dogPhotoSetButton"]
        var photoScrolls = 0
        while !photoButton.exists && photoScrolls < 6 {
            app.swipeUp()
            photoScrolls += 1
        }
        XCTAssertTrue(photoButton.exists, "写真の設定ボタンが見つかりませんでした")

        // チップの種類を「写真」へ。ピッカーは写真ボタンのさらに下に
        // あり、遅延描画で階層に無いことがあるため、まず写真ボタン側と
        // 同じ形でスクロールしながら出現を待つ（事例22・23）
        let chipPicker = app.buttons["markerChipStylePicker"]
        var appearScrolls = 0
        while !chipPicker.exists && appearScrolls < 6 {
            app.swipeUp()
            appearScrolls += 1
        }
        XCTAssertTrue(chipPicker.exists,
                      "チップの種類のピッカーが見つかりませんでした")
        // 行が画面下端に半分出た状態ではタップが効かない（フロー10の
        // 後片付けと同じ教訓）ため、下端に余裕ができる位置まで
        // スクロールしてからタップする
        let window = app.windows.firstMatch
        var pickerScrolls = 0
        while chipPicker.exists
                && chipPicker.frame.maxY > window.frame.maxY - 80
                && pickerScrolls < 8 {
            app.swipeUp()
            pickerScrolls += 1
        }
        XCTAssertTrue(chipPicker.waitForExistence(timeout: 10),
                      "チップの種類のピッカーが見つかりませんでした")
        chipPicker.tap()
        let photoItem = app.buttons["写真"]
        XCTAssertTrue(photoItem.waitForExistence(timeout: 10),
                      "「写真」の選択肢が出ませんでした")
        photoItem.tap()
        attachScreenshot("flow17-photo-chip-style")

        // 後片付け：チップの種類を「犬種アイコン」に戻す
        if chipPicker.isHittable {
            chipPicker.tap()
            let breedIconItem = app.buttons["犬種アイコン"]
            if breedIconItem.waitForExistence(timeout: 10) {
                breedIconItem.tap()
            }
        }
        app.buttons["閉じる"].tap()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 10),
                      "カレンダーに戻れませんでした")
    }

    // MARK: - フロー18：今日のセルの「＋N件」（round2 P0-2）

    /// 今日のセルで予定が3件以上ある時、隠れた件数「＋N件」が見えること。
    /// シードの今日は基本4件だが、「直近の土曜」分2件が土曜には今日へ
    /// 重なるため総件数は曜日で変わる（CI run 178／DEV_LESSONS 事例30）。
    /// 件数は固定せず、ラベルから読んだ総件数 N に対して、ラベルの
    /// 「ほか(N−2)件」と視覚表示の「＋(N−2)件」が一致することを確認する。
    func test18_todayCellShowsOverflowCount() throws {
        launchAndSettleOnCalendar()
        let cell = dayCellElement(on: Date())
        XCTAssertTrue(cell.waitForExistence(timeout: 10),
                      "今日のセルが見つかりませんでした")
        // 読み上げラベルから総件数 N（「予定N件」）を取り出す
        let label = cell.label
        let regex = try NSRegularExpression(pattern: "予定([0-9]+)件")
        let labelRange = NSRange(label.startIndex..., in: label)
        let match = regex.firstMatch(in: label, range: labelRange)
        let total = match.flatMap { m -> Int? in
            guard let r = Range(m.range(at: 1), in: label) else { return nil }
            return Int(label[r])
        }
        guard let total else {
            XCTFail("今日のセルの予定件数が読み上げに入っていません: \(label)")
            return
        }
        XCTAssertGreaterThanOrEqual(total, 3,
                      "今日の予定が3件未満では「＋N件」の確認になりません: \(label)")
        // ラベル側の隠れた件数と、視覚表示の「＋N件」が同じ N で一致すること
        XCTAssertTrue(label.contains("ほか\(total - 2)件"),
                      "今日のセルで隠れた件数が伝わりません: \(label)")
        XCTAssertTrue(app.staticTexts["＋\(total - 2)件"].waitForExistence(timeout: 10),
                      "今日のセルに「＋\(total - 2)件」が表示されませんでした")
    }

    // MARK: - 共通処理

    /// シード付きで起動し、カレンダー表示で落ち着かせる（画面撮影側と同じ手順）
    private func launchAndSettleOnCalendar() {
        app.launch()

        let calendarTab = app.tabBars.buttons["カレンダー"]
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 30),
                      "タブバーが表示されませんでした")
        Thread.sleep(forTimeInterval: 2)
        calendarTab.tap()

        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 15),
                      "カレンダー画面が表示されませんでした")
        Thread.sleep(forTimeInterval: 1)
    }

    /// 今日のセルをタップして日別予定シートを開く。
    /// セルは日セル専用識別子（calendarDayCell-yyyy-MM-dd）で掴む
    /// （round2 P0-2／P0-4で肉球が SF Symbol 化し、チップから場所名が
    /// 無くなったため、旧来の 🐾／場所名チップ経由は使わない）。
    /// 日セルを識別子で掴む共通ヘルパー（openDayPlans と同じ型：
    /// Gregorian固定＋descendants(.any)。Calendar.current は和暦等で年が
    /// ずれ、要素種別を .exists の即時分岐で選ぶと誤った種別を掴むため
    /// 使わない。CI run 175 の大量失敗で確定）
    private func dayCellElement(on date: Date) -> XCUIElement {
        let gregorian = Calendar(identifier: .gregorian)
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        let identifier = String(format: "calendarDayCell-%04d-%02d-%02d",
                                c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return app.descendants(matching: .any)
            .matching(identifier: identifier).firstMatch
    }

    private func openTodayDayPlans() {
        let cell = dayCellElement(on: Date())
        XCTAssertTrue(cell.waitForExistence(timeout: 10),
                      "今日のセルが見つかりませんでした")
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // 日別予定シートのタイトルは「M月d日（E）」形式。画面撮影側と同じ判定
        // （「月」と「日」を両方含むテキストはカレンダー画面側には無い）。
        let dayTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '月' AND label CONTAINS '日'")).firstMatch
        XCTAssertTrue(dayTitle.waitForExistence(timeout: 15),
                      "日別予定シートが開きませんでした")
    }

    /// 設定画面を開く（画面撮影側と同じ経路）
    private func openSettings() {
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
    }

    /// 設定リスト内のボタンを、画面内に出るまでスクロールしてからタップする。
    /// 設定に項目が増えると下の方の項目は初期表示の外に出る。List は遅延描画で
    /// 画面外の行は階層に存在すらしないため、先に存在確認で待つ形は使えない
    /// （事例22・23）。スクロールしながら出現を待つ。
    private func tapSettingsButton(_ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label]
        var attempts = 0
        while attempts < 10 {
            if button.exists && button.isHittable {
                button.tap()
                return
            }
            app.swipeUp()
            attempts += 1
        }
        XCTFail("\(label)が画面内に現れませんでした", file: file, line: line)
    }

    /// 一番上のシートを下ドラッグで閉じる（日別予定シートには閉じるボタンが無いため）
    private func dismissTopSheetByDrag() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
        let finish = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        start.press(forDuration: 0.15, thenDragTo: finish)
    }

    /// フロー5の後片付け（ベストエフォート）：設定の「データをリセット」で
    /// 友達状態を初期モック（ムギからの申請1件）に戻し、後続の画面撮影
    /// （設定画面の「見せない相手」欄）に影響を残さない。
    /// ここが失敗してもフロー自体の合否には影響させない。
    private func resetFriendStateForLaterTests() {
        let closeButton = app.buttons["閉じる"]
        guard closeButton.waitForExistence(timeout: 5) else { return }
        closeButton.tap()

        let settingsButton = app.buttons["calendarSettingsButton"]
        guard settingsButton.waitForExistence(timeout: 10) else { return }
        settingsButton.tap()
        guard app.navigationBars["設定"].waitForExistence(timeout: 10) else { return }

        let resetButton = app.buttons["データをリセット"]
        var attempts = 0
        while !resetButton.isHittable && attempts < 6 {
            app.swipeUp()
            attempts += 1
        }
        guard resetButton.exists && resetButton.isHittable else { return }
        resetButton.tap()

        let deleteButton = app.buttons["すべて消す"]
        guard deleteButton.waitForExistence(timeout: 5) else { return }
        deleteButton.tap()

        let closeSettings = app.buttons["閉じる"]
        if closeSettings.waitForExistence(timeout: 5) {
            closeSettings.tap()
        }
    }

    /// 要素の value が期待文字列と一致するまで短くポーリングする
    /// （日本語入力の確定が遅れて値へ反映されるまでの猶予。時間切れなら false）。
    private func waitForTextValue(of element: XCUIElement, toEqual expected: String,
                                  timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (element.value as? String) == expected { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return (element.value as? String) == expected
    }

    /// 日別シートの予定行を部分スワイプし、削除範囲ダイアログの
    /// 「この回だけ削除」を押すところまで進める共通処理（フロー7・フロー8）。
    ///
    /// 行の特定とスワイプは、行内のテキスト要素（StaticText）の座標に寄せる。
    /// セル要素のラベルには犬名が含まれず、cells のラベル検索では行を掴め
    /// なかったため（CI #39）。座標は要素の frame と app.frame から絶対座標で
    /// 計算する：開始＝要素の中心、終了＝同じ高さでウィンドウ幅の約40%左。
    /// 要素基準の正規化オフセットだと行幅に引きずられて移動量が変わるのと、
    /// フルスワイプ相当になって範囲ダイアログへ直行するのを避けるため
    /// （swipeLeft() は量を制御できないので使わない）。
    private func swipeDayPlanRowAndDeleteOccurrence(rowText: XCUIElement,
                                                    evidenceName: String) {
        XCTAssertTrue(rowText.waitForExistence(timeout: 10),
                      "削除対象の予定行が見つかりませんでした")

        let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        let rowFrame = rowText.frame
        let swipeStart = origin.withOffset(
            CGVector(dx: rowFrame.midX, dy: rowFrame.midY))
        let swipeEnd = origin.withOffset(
            CGVector(dx: rowFrame.midX - app.frame.width * 0.4, dy: rowFrame.midY))
        swipeStart.press(forDuration: 0.1, thenDragTo: swipeEnd)

        // スワイプ後の到達先は2通りある：OSの削除ボタンが出るか、
        // フルスワイプ扱いで削除範囲のダイアログへ直行するか。
        // どちらに着いたかを1つの待機予算（10秒）で判定し、
        // ボタンが出ていればタップしてダイアログへ進む。
        // 削除ボタンの表記はOS側の言語で変わるため日英両方を見る
        // （ロケール固定で日本語になる想定だが、効かない環境への保険）。
        let swipeDelete = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["削除", "Delete"])).firstMatch
        let deleteOccurrence = app.buttons["この回だけ削除"]
        let deadline = Date().addingTimeInterval(10)
        var reached = deleteOccurrence.exists
        while !reached && Date() < deadline {
            if deleteOccurrence.exists {
                reached = true
            } else if swipeDelete.exists && swipeDelete.isHittable {
                swipeDelete.tap()
                reached = true
            } else {
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        if !reached {
            attachFailureEvidence(evidenceName, element: rowText)
            XCTFail("スワイプ後に削除ボタンも削除範囲のダイアログも出ませんでした")
        }
        XCTAssertTrue(deleteOccurrence.waitForExistence(timeout: 10),
                      "削除範囲のダイアログが出ませんでした")
        deleteOccurrence.tap()
        // 診断（CI #40：フロー8で「この回だけ削除」タップ直後にアプリが
        // 存在しなくなった件の切り分け）：削除の反映（ストア更新→一覧の
        // 再描画）が走った直後のアプリ状態を、状態値つき添付で確認する。
        // ここで落ちていれば、呼び出し側の後段の要素待ちが空振りして
        // 失敗箇所がずれる前に、この地点で切り分けられる。
        // フロー7・8の共通処理内に入れてある（フロー7の検証内容は不変で、
        // 生存確認の追加のみ）。
        assertAppRunningForeground("\(evidenceName)-after-delete-tap")
    }

    // MARK: - 診断ヘルパー（アプリ状態）

    /// アプリの実行状態を人間可読な文字列にする（診断添付・失敗文言用）
    private func appStateDescription(_ state: XCUIApplication.State) -> String {
        switch state {
        case .unknown: return "unknown"
        case .notRunning: return "notRunning"
        case .runningBackgroundSuspended: return "runningBackgroundSuspended"
        case .runningBackground: return "runningBackground"
        case .runningForeground: return "runningForeground"
        default: return "その他(rawValue: \(state.rawValue))"
        }
    }

    /// アプリが画面を返せる状態（前面／背面で実行中）かどうか。
    /// 終了済み・状態不明の時に screenshot() や debugDescription を触ると
    /// 「アプリが存在しない」系のエラーになり、本来の失敗を上書きして
    /// しまう（CI #40 のフロー8がその形で表面化した）。証拠系ヘルパーは
    /// まずここで判定してから撮影・取得に進む。
    private var isAppRunning: Bool {
        app.state == .runningForeground || app.state == .runningBackground
    }

    /// アプリの現在状態をテキスト添付として残す
    /// （スクリーンショットに依存しない、アプリ終了時でも残せる証拠）。
    private func attachAppState(_ name: String) {
        let attachment = XCTAttachment(
            string: "アプリ状態: \(appStateDescription(app.state))")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// アプリが前面で動いていることを確認する診断 assertion。
    /// 状態が安定するまで短く待ってから判定し、状態値を添付に残す。
    /// 動いていなければその場で失敗させ、後続の要素待ちが空振りして
    /// 本当の異常発生地点を上書きしないようにする。
    private func assertAppRunningForeground(_ checkpoint: String) {
        let deadline = Date().addingTimeInterval(2)
        var state = app.state
        while state != .runningForeground && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            state = app.state
        }
        attachAppState("\(checkpoint)-app-state")
        XCTAssertEqual(state, .runningForeground,
                       "\(checkpoint)：アプリが前面で実行中ではありません"
                       + "（状態：\(appStateDescription(state))）")
    }

    /// 失敗時点の証拠を残す：画面のスクリーンショット（keepAlways）と、
    /// アプリ全体＋止まった対象要素の debugDescription（テキスト添付）。
    /// 成功時の節目撮影（attachScreenshot）と違い、失敗が確定した箇所からだけ呼ぶ。
    /// アプリが実行中でない場合は、撮影・debugDescription の取得自体が
    /// エラーになって本来の失敗を上書きするため、状態のテキスト添付に
    /// 切り替える（CI #40 のフロー8対策）。
    private func attachFailureEvidence(_ name: String, element: XCUIElement? = nil) {
        guard isAppRunning else {
            let stateNote = XCTAttachment(
                string: "アプリが実行中ではないため、スクリーンショットと "
                    + "debugDescription は取得しませんでした。"
                    + "アプリ状態：\(appStateDescription(app.state))")
            stateNote.name = "\(name)-app-state"
            stateNote.lifetime = .keepAlways
            add(stateNote)
            return
        }

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(name)-screenshot"
        shot.lifetime = .keepAlways
        add(shot)

        var text = "== app.debugDescription ==\n\(app.debugDescription)"
        if let element {
            text += "\n\n== 対象要素 debugDescription ==\n\(element.debugDescription)"
        }
        let desc = XCTAttachment(string: text)
        desc.name = "\(name)-debugDescription"
        desc.lifetime = .keepAlways
        add(desc)
    }

    /// スクリーンショットをテスト結果へ添付する（合格時も残すため keepAlways）。
    /// アプリが実行中でない場合は撮影を試みず、状態のテキスト添付に
    /// 切り替える（撮影側の例外で本来の失敗を上書きしないため。
    /// アプリの生存そのものは、要所の assertAppRunningForeground が担う）。
    private func attachScreenshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        guard isAppRunning else {
            attachAppState("\(name)-app-state-instead-of-screenshot")
            return
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
