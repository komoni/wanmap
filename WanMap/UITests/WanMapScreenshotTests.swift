import XCTest

/// 画面撮影用のUIテスト
///
/// 目的：実機（TestFlight）前に、クラウドMac上のシミュレータで実際のアプリ画面を
/// 撮影し、本人が目で見て確認できるようにすること。
/// 起動引数 -UITestingSeedData を付けて起動すると、仮想ユーザーのシード予定
/// （ソラ／ハル／モモ／コタロウ／ムギ／レオ、ドッグウィズ定例など）が表示された
/// 状態になる（RootView の DEBUG 専用分岐。実データには混ざらない）。
/// 撮影は XCTAttachment（lifetime = .keepAlways）に残し、CI が .xcresult から
/// 画像を取り出してアーティファクト（wanmap-screenshots）にする。
///
/// 対象外：施設シートの撮影。地図上のマーカーのタップは座標依存で不安定なため、
/// あえて撮らない（シート自体の確認は TestFlight 実機で行う）。
final class WanMapScreenshotTests: XCTestCase {

    private var app: XCUIApplication!
    /// 割り込みモニタのトークン（テスト中保持しておく）
    private var interruptionMonitor: NSObjectProtocol?

    override func setUpWithError() throws {
        continueAfterFailure = false

        app = XCUIApplication()
        // ロケールも日本語に固定し、撮影画面の表記をCI環境に左右されないようにする
        app.launchArguments += ["-UITestingSeedData",
                                "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]

        // 起動直後（RootView の .task → 位置情報リクエスト）に出る
        // システムの許可アラートを捌く。シミュレータの表示言語が
        // 英語／日本語どちらでも拾えるよう両方の表記を見る。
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

    // MARK: - 撮影対象の画面

    /// ① カレンダー（月表示・起動直後）
    func test01_calendarMonth() throws {
        launchAndSettleOnCalendar()
        attachScreenshot("01-calendar-month")
    }

    /// ② 地図タブ
    func test02_map() throws {
        launchAndSettleOnCalendar()
        app.tabBars.buttons["地図"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15),
                      "地図が表示されませんでした")
        // タイルとマーカーの描画が落ち着くまで待ってから撮る
        Thread.sleep(forTimeInterval: 4)
        attachScreenshot("02-map")
    }

    /// ③ イベント（募集）の入口が初版では出ていないこと（P0-3）。
    /// ヘッダーにイベントアイコンが無いことを確認し、カレンダーを撮る
    func test03_events() throws {
        launchAndSettleOnCalendar()
        XCTAssertFalse(app.buttons["calendarEventsButton"].exists,
                       "初版ではイベント（募集）の入口を出さないはずでした")
        attachScreenshot("03-events")
    }

    /// ④ カレンダーで予定のある日をタップした日別予定
    func test04_dayPlans() throws {
        launchAndSettleOnCalendar()
        // シードでは「今日」のセルに必ず SKドッグラン が出る。今日のセルを
        // 日セル専用識別子（calendarDayCell-yyyy-MM-dd）で直接掴む
        // （フローテストの openDayPlans と同じ形。識別子は実行日から
        // 組み立てるので月跨ぎに左右されない）。
        // 以前は「SK」で始まるテキストの先頭一致で探していたが、月初めは
        // 階層の先頭が前月ブロック末尾（昨日の終了イベント）のセルになり、
        // 画面外セルの座標タップが空振りしてシートが開かなかった
        // （2026-12-01 の CI で実発生した月跨ぎ起因の失敗）。
        let gregorian = Calendar(identifier: .gregorian)
        let c = gregorian.dateComponents([.year, .month, .day], from: Date())
        let identifier = String(format: "calendarDayCell-%04d-%02d-%02d",
                                c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let todayCell = app.descendants(matching: .any)
            .matching(identifier: identifier).firstMatch
        XCTAssertTrue(todayCell.waitForExistence(timeout: 15),
                      "今日のセル（\(identifier)）が見つかりませんでした")
        todayCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // 日別予定シートのタイトルは「M月d日（E）」形式（例：11月5日（水））。
        // ナビゲーションバーの label 属性での照合は実装依存で不安定なため、
        // タイトル文字列そのもので待つ。「月」と「日」を両方含むテキストは
        // カレンダー画面側には無い（年タイトルは「2026年11月」で「日」を含まず、
        // バナーは「11/8（日）」で「月」を含まない）ので、シート出現の判定に使える。
        let dayTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '月' AND label CONTAINS '日'")).firstMatch
        XCTAssertTrue(dayTitle.waitForExistence(timeout: 15),
                      "日別予定シートが開きませんでした")
        attachScreenshot("04-day-plans")
    }

    /// ⑤ 設定画面（カレンダーの歯車ボタンから）
    func test05_settings() throws {
        launchAndSettleOnCalendar()
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        attachScreenshot("05-settings")
        // 下部（プライバシー・安全）も撮影・存在確認する
        let blockedRow = app.buttons["blockedPeopleRow"]
        var swipes = 0
        while !blockedRow.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(blockedRow.waitForExistence(timeout: 5),
                      "「ブロックした人」の項目が見つかりませんでした")
        attachScreenshot("05-settings-lower")
        let deleteRow = app.buttons["deleteAccountRow"]
        swipes = 0
        while !deleteRow.exists && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(deleteRow.waitForExistence(timeout: 5),
                      "「アカウントを削除」の項目が見つかりませんでした")
        attachScreenshot("05-settings-bottom")
    }

    // MARK: - デザイン・気持ちよさ第一弾の比較撮影
    // 配色案（コーラル／ココア）とヘッダー段数は起動引数で確定的に切り替える
    // （RootView の DEBUG 分岐 → AppearanceStore の引数優先）。本人が見比べて選ぶための撮影。

    /// ⑥ カレンダー：配色案A（コーラル）
    func test06_designCalendarCoral() throws {
        app.launchArguments += ["-wmButtonVariant", "coral"]
        launchAndSettleOnCalendar()
        assertHeaderElementsInsideWindow("1段・コーラル")
        attachScreenshot("design-calendar-coral")
    }

    /// ⑦ カレンダー：配色案B（ココア）
    func test07_designCalendarCocoa() throws {
        app.launchArguments += ["-wmButtonVariant", "cocoa"]
        launchAndSettleOnCalendar()
        assertHeaderElementsInsideWindow("1段・ココア")
        attachScreenshot("design-calendar-cocoa")
    }

    /// ⑧ カレンダー：ヘッダー2段レイアウト（配色は案A）
    func test08_designCalendarStacked() throws {
        app.launchArguments += ["-wmHeaderLayout", "stacked"]
        launchAndSettleOnCalendar()
        assertHeaderElementsInsideWindow("2段")
        attachScreenshot("design-calendar-stacked")
    }

    /// ⑨ 設定画面：「見た目」「音と触覚」セクションが見える位置までスクロールして撮影
    func test09_designSettings() throws {
        app.launchArguments += ["-wmButtonVariant", "cocoa"]
        launchAndSettleOnCalendar()
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        // 「音と触覚」セクションの「効果を試す」が出るまでリストをスクロールする
        let previewButton = app.buttons["効果を試す"]
        var attempts = 0
        while !previewButton.exists && attempts < 6 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(previewButton.exists,
                      "設定の「効果を試す」ボタンが見つかりませんでした")
        attachScreenshot("design-settings")
    }

    // MARK: - 月表示の月ブロック（2026-11-14、純正カレンダー方式へ作り替え）

    /// ⑩ カレンダー：既定の見た目（2段＋コーラル）で、月表示が今月の
    /// 月ブロックから始まることの撮影。ここでは月のタイトルと初期表示を確認する。
    /// タイトルは実行日の年月から組み立てる（「2026年11月」固定だった頃は
    /// 月跨ぎで落ちたため相対化した）
    func test10_designCalendarMonthBlock() throws {
        launchAndSettleOnCalendar()
        let title = monthTitle(for: Date())
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10),
                      "\(title)のタイトルが見つかりませんでした")
        attachScreenshot("design-calendar-monthblock")
    }

    /// ⑪ カレンダー：前月ボタン×3の連打で3か月前へ正しく移動し、
    /// 月ブロックで表示されることの撮影（連打は要求月の加減算で処理する設計の担保）。
    /// 移動先のタイトルは実行日から3か月前を組み立てる（「2026年8月」固定
    /// だった頃は月跨ぎで落ちたため相対化し、関数名・撮影名も実態に合わせた）
    func test11_designCalendarMinus3MonthsBlock() throws {
        launchAndSettleOnCalendar()
        let prevButton = app.buttons["calendarPrevMonthButton"]
        XCTAssertTrue(prevButton.waitForExistence(timeout: 15),
                      "前月ボタンが見つかりませんでした")
        for _ in 0..<3 {
            prevButton.tap()
        }
        let gregorian = Calendar(identifier: .gregorian)
        let target = gregorian.date(byAdding: .month, value: -3, to: Date()) ?? Date()
        let title = monthTitle(for: target)
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10),
                      "\(title)のタイトルが見つかりませんでした")
        attachScreenshot("design-calendar-minus3months")
    }

    // MARK: - 犬種アイコン（自分の犬の設定とチップの種類）

    /// ⑫ 設定画面：自分の犬セクション（プレビュー・名前・犬種の行）が見える位置で撮影
    func test12_breedSettings() throws {
        launchAndSettleOnCalendar()
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        // 「自分の犬」セクションの犬種の行がタップできる位置までスクロールする
        // （exists だけでは画面外の行を掴んでタップが空振りする。事例23）
        let breedLink = app.buttons["breedPickerLink"]
        var attempts = 0
        while !(breedLink.exists && breedLink.isHittable) && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(breedLink.exists && breedLink.isHittable,
                      "「自分の犬」の犬種の行が見つかりませんでした")
        attachScreenshot("breed-settings")
    }

    /// ⑬ 犬種選択画面：人気順の一覧と、検索（しば）の結果を撮影
    func test13_breedPicker() throws {
        launchAndSettleOnCalendar()
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        let breedLink = app.buttons["breedPickerLink"]
        var attempts = 0
        while !(breedLink.exists && breedLink.isHittable) && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(breedLink.exists && breedLink.isHittable,
                      "「自分の犬」の犬種の行が見つかりませんでした")
        breedLink.tap()
        // 設定シートの表示直後は、行が hittable でもタップが遷移に
        // つながらないことがある（CI run 176 で実発生＝事例28）。
        // 遷移しなければ少しスクロールしてから1回だけタップし直す
        if !app.navigationBars["犬種を選ぶ"].waitForExistence(timeout: 5) {
            app.swipeUp()
            if breedLink.exists && breedLink.isHittable {
                breedLink.tap()
            }
        }
        XCTAssertTrue(app.navigationBars["犬種を選ぶ"].waitForExistence(timeout: 15),
                      "犬種選択画面が開きませんでした")
        attachScreenshot("breed-picker-popularity")
        let searchField = app.textFields["breedSearchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 10),
                      "犬種の検索欄が見つかりませんでした")
        searchField.tap()
        searchField.typeText("しば")
        XCTAssertTrue(app.buttons["breedRow_shiba"].waitForExistence(timeout: 10),
                      "検索結果に柴犬が出ませんでした")
        attachScreenshot("breed-picker-search")
    }

    /// ⑭ 地図：チップの種類＝犬種アイコン（起動引数で強制）で、
    /// 友達レールとマーカーが犬の顔アイコンになることを撮影
    func test14_mapBreedIcons() throws {
        app.launchArguments += ["-wmChipStyle", "breedIcon"]
        launchAndSettleOnCalendar()
        app.tabBars.buttons["地図"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 15),
                      "地図が表示されませんでした")
        Thread.sleep(forTimeInterval: 4)
        attachScreenshot("map-breed-icons")
    }

    // MARK: - 雰囲気テーマ（設定・カレンダーバッチ単位3）
    // テーマは起動引数で確定的に切り替える（RootView の DEBUG 分岐 →
    // ThemeStore の引数優先）。本人が見比べて選ぶための撮影。

    /// ⑮ カレンダー：テーマ「ダーク」
    func test15_themeDarkCalendar() throws {
        app.launchArguments += ["-wmTheme", "dark"]
        launchAndSettleOnCalendar()
        attachScreenshot("theme-calendar-dark")
    }

    /// ⑯ カレンダー：テーマ「クール」
    func test16_themeCoolCalendar() throws {
        app.launchArguments += ["-wmTheme", "cool"]
        launchAndSettleOnCalendar()
        attachScreenshot("theme-calendar-cool")
    }

    /// ⑰ カーテン方式タブ切り替えの試作（第3ラウンド項目4、2026-11-18）：
    /// カレンダーを左へ半分強スライドさせた固定状態で撮影し、後ろの面
    /// （「地図へ」＋シェブロン＋恐竜ハスキー）が覗く形を目視確認する。
    /// 実ジェスチャの追従・バネの感触はシミュレータ撮影では判定できないため
    /// 実機（TestFlight）での評価に回す。ここでは表示の形だけを担保する。
    /// プレビューではタブバーごと左へずれてタブボタンが画面外へ出るため、
    /// 通常の launchAndSettleOnCalendar（タブのタップで位置情報アラートを
    /// 捌く）は使えない。タブは叩かず、無害な位置のタップで割り込み
    /// モニタだけを働かせる（run 44266324885 の失敗を受けて変更）。
    func test17_curtainPreview() throws {
        app.launchArguments += ["-wmCurtainPreview"]
        app.launch()
        let calendarTab = app.tabBars.buttons["カレンダー"]
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 30),
                      "タブバーが表示されませんでした")
        Thread.sleep(forTimeInterval: 2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.45)).tap()
        Thread.sleep(forTimeInterval: 1)
        attachScreenshot("curtain-preview-calendar")
    }

    // MARK: - 写真チップ（2026-12-01）

    /// ⑱ 設定画面：チップの種類＝写真（起動引数で強制）で、
    /// 「自分の犬」の写真の設定導線が見える位置で撮影する。
    /// 写真未設定の初期状態（犬種アイコンのプレビュー＋「設定する」）を写す
    func test18_settingsPhotoChip() throws {
        app.launchArguments += ["-wmChipStyle", "photo"]
        launchAndSettleOnCalendar()
        let settingsButton = app.buttons["calendarSettingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15),
                      "設定ボタンが見つかりませんでした")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["設定"].waitForExistence(timeout: 15),
                      "設定画面が開きませんでした")
        let photoButton = app.buttons["dogPhotoSetButton"]
        var attempts = 0
        while !photoButton.exists && attempts < 4 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(photoButton.exists, "写真の設定ボタンが見つかりませんでした")
        attachScreenshot("settings-photo-chip")
    }

    // MARK: - タイトル固定幅（2026-12-06、build 20実機確認の指摘）

    /// ⑲ 2段レイアウト：12月と1月でタイトル幅が変わらず、両月とも
    /// ヘッダー要素が画面内に収まること
    func test19_calendarTitleFixedWidthStacked() throws {
        launchAndSettleOnCalendar()
        verifyTitleFixedWidth(layout: "2段")
    }

    /// ⑳ 1段レイアウト：同上（起動引数で1段を強制）
    func test20_calendarTitleFixedWidthStandard() throws {
        app.launchArguments += ["-wmHeaderLayout", "standard"]
        launchAndSettleOnCalendar()
        verifyTitleFixedWidth(layout: "1段")
    }

    // MARK: - カスタム画像の表示サイズ（2026-12-06、build 22実機確認の指摘）

    /// ㉑ カスタム画像：撮影用サンプル（横長4:3）を飾りにしたカレンダー。
    /// カスタム画像が恐竜ハスキー（表示枠 約85.5×76pt）と同程度以上の
    /// 大きさで出ることを、要素の実寸で確認して撮影する
    func test21_customDecorationImageSize() throws {
        app.launchArguments += ["-wmDecorationCustomSample"]
        launchAndSettleOnCalendar()
        // フッターは装飾扱いで accessibilityHidden のため、要素の frame
        // では測れない（DEV_LESSONS 事例32の同型）。大きさの数値担保は
        // 単体テスト（DecorationCustomImageLayoutTests：表示箱176×100・
        // 切り取りなし・恐竜の表示枠との面積比較）が担い、ここでは
        // 実画面の撮影で「サンプル画像がフッターに大きく出ている」ことを
        // CI確認runがピクセルで目視確認する。
        // サンプル800×600（4:3）の表示は約133×100pt（恐竜は約85.5×76pt）
        attachScreenshot("21-custom-decoration")
    }

    /// 表示中の月を12月→1月へ送り、タイトルまわりのレイアウトが
    /// 変わらないことと、両月でヘッダー要素が画面内に収まることを確認する。
    ///
    /// 測定対象の注意（2026-12-06、CI run 47599931488 の切り分け）：
    /// `app.buttons["calendarTitleButton"].frame` は固定幅の表示領域でなく
    /// 文字内容の幅を返す（12月は固定幅と一致したが、1月は1桁分狭かった）。
    /// 一方スクショでは前後月シェブロンの位置は月で変わらず、1月の文字は
    /// 固定幅領域の中央に置かれていた。つまり固定幅は見た目で効いており、
    /// ボタンの frame 幅では固定領域を測れない。そのためここでは
    /// 固定領域を実際に表す量＝シェブロン間のクラスタ幅・各シェブロンの
    /// 位置・タイトル中心位置で 12月と1月を比較する（許容誤差は広げない）。
    private func verifyTitleFixedWidth(layout: String) {
        let gregorian = Calendar(identifier: .gregorian)
        let year = gregorian.component(.year, from: Date())
        var displayed = Date()

        navigateCalendarTitle(toMonth: 12, year: year, displayedMonth: &displayed)
        assertHeaderElementsInsideWindow("\(layout)・12月")
        let decemberPrev = app.buttons["calendarPrevMonthButton"].frame
        let decemberNext = app.buttons["calendarNextMonthButton"].frame
        let decemberTitle = app.buttons["calendarTitleButton"].frame
        attachScreenshot("calendar-title-december-\(layout == "1段" ? "standard" : "stacked")")

        navigateCalendarTitle(toMonth: 1, year: year, displayedMonth: &displayed)
        assertHeaderElementsInsideWindow("\(layout)・1月")
        let januaryPrev = app.buttons["calendarPrevMonthButton"].frame
        let januaryNext = app.buttons["calendarNextMonthButton"].frame
        let januaryTitle = app.buttons["calendarTitleButton"].frame
        attachScreenshot("calendar-title-january-\(layout == "1段" ? "standard" : "stacked")")

        // クラスタ全体の幅（前月ボタンの左端〜次月ボタンの右端）
        let decemberClusterWidth = decemberNext.maxX - decemberPrev.minX
        let januaryClusterWidth = januaryNext.maxX - januaryPrev.minX
        XCTAssertEqual(januaryClusterWidth, decemberClusterWidth, accuracy: 1.0,
                       "タイトルまわりのクラスタ幅が月で変わっています（\(layout)）: 12月 \(decemberClusterWidth) / 1月 \(januaryClusterWidth)")
        // 前後月シェブロンの位置そのもの
        XCTAssertEqual(januaryPrev.minX, decemberPrev.minX, accuracy: 1.0,
                       "前月ボタンの位置が月で変わっています（\(layout)）: 12月 \(decemberPrev.minX) / 1月 \(januaryPrev.minX)")
        XCTAssertEqual(januaryNext.minX, decemberNext.minX, accuracy: 1.0,
                       "次月ボタンの位置が月で変わっています（\(layout)）: 12月 \(decemberNext.minX) / 1月 \(januaryNext.minX)")
        // タイトルの中心位置（内容幅が変わっても、固定領域の中央に
        // 置かれていれば中心は動かない）
        XCTAssertEqual(januaryTitle.midX, decemberTitle.midX, accuracy: 1.0,
                       "タイトルの中心位置が月で変わっています（\(layout)）: 12月 \(decemberTitle.midX) / 1月 \(januaryTitle.midX)")
        // タイトル中心はクラスタ中心とも一致する（固定領域の中央配置）
        XCTAssertEqual(decemberTitle.midX, (decemberPrev.minX + decemberNext.maxX) / 2, accuracy: 1.0,
                       "12月のタイトルがクラスタ中央にありません（\(layout)）: 中心 \(decemberTitle.midX)")
        XCTAssertEqual(januaryTitle.midX, (januaryPrev.minX + januaryNext.maxX) / 2, accuracy: 1.0,
                       "1月のタイトルがクラスタ中央にありません（\(layout)）: 中心 \(januaryTitle.midX)")
    }

    /// カレンダーの表示月を target の月まで送る／戻し、見出しで到達を確認する
    /// （フローテストの navigateCalendar と同じ型）
    private func navigateCalendarTitle(toMonth month: Int, year: Int, displayedMonth: inout Date) {
        let gregorian = Calendar(identifier: .gregorian)
        let from = gregorian.dateComponents([.year, .month], from: displayedMonth)
        var delta = (year - (from.year ?? year)) * 12 + (month - (from.month ?? month))
        while delta > 0 {
            app.buttons["calendarNextMonthButton"].tap()
            delta -= 1
        }
        while delta < 0 {
            app.buttons["calendarPrevMonthButton"].tap()
            delta += 1
        }
        displayedMonth = gregorian.date(from: DateComponents(year: year, month: month, day: 1)) ?? displayedMonth
        let title = "\(year)年\(month)月"
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10),
                      "カレンダーの見出しが \(title) になりませんでした")
    }

    // MARK: - 共通処理

    /// 実行日の年月から、カレンダーの年月タイトル（例「2026年12月」）を
    /// 組み立てる。アプリ側の表記（DateFormatter「yyyy年M月」）に合わせ、
    /// 暦は Gregorian 固定で取り出す（端末設定の和暦等に左右されないため）
    private func monthTitle(for date: Date) -> String {
        let gregorian = Calendar(identifier: .gregorian)
        let c = gregorian.dateComponents([.year, .month], from: date)
        return "\(c.year ?? 0)年\(c.month ?? 0)月"
    }

    /// ヘッダー要素が画面（window）の内側に収まっていることの回帰ガード。
    /// CI #49 で、1段では今日ボタンが左端で切れ設定ボタンが画面外へ出て、
    /// 両レイアウトでタイトルが省略されハスキー顔が幅0に潰れる崩れがあった。
    /// タイトルの省略（「202…」）自体はラベルでは検出できないため、
    /// フレームの収まり＋タイトル幅の下限で「押し出し・圧縮」を検出し、
    /// 全文表示そのものは目視スクショで担保する。
    private func assertHeaderElementsInsideWindow(_ layout: String) {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10),
                      "windowが見つかりませんでした")
        // 座標の丸め誤差を1ptだけ許容する
        let bounds = window.frame.insetBy(dx: -1, dy: -1)

        func assertInside(_ element: XCUIElement, _ name: String) {
            XCTAssertTrue(element.waitForExistence(timeout: 10),
                          "\(name)が見つかりませんでした（\(layout)）")
            XCTAssertTrue(bounds.contains(element.frame),
                          "\(name)が画面外にはみ出しています（\(layout)）: \(element.frame)")
        }

        assertInside(app.buttons["今日"], "今日ボタン")
        assertInside(app.buttons["calendarPrevMonthButton"], "前月ボタン")
        assertInside(app.buttons["calendarNextMonthButton"], "次月ボタン")
        assertInside(app.buttons["calendarSettingsButton"], "設定ボタン")
        assertInside(app.buttons["calendarStoryImportButton"], "取り込みボタン")
        assertInside(app.buttons["calendarFriendsButton"], "友達ボタン")

        // 年月タイトル（例「2026年11月」）。タイトルは年月ピッカーを開く
        // ボタンになった（2026-11-19）ためボタンとして探す。カレンダー画面で
        // 「年」と「月」を両方含むボタンはタイトルだけ
        let title = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '年' AND label CONTAINS '月'")).firstMatch
        assertInside(title, "年月タイトル")
        // 全文は 1段（subheadline）でも約75ptある。潰れて省略されると
        // 40〜60pt台まで縮むため、幅の下限でも圧縮を検出する
        XCTAssertGreaterThan(title.frame.width, 60,
                             "年月タイトルが圧縮されている可能性があります（\(layout)）: 幅 \(title.frame.width)")
    }

    /// シード付きで起動し、位置情報アラートを捌いてカレンダー表示で落ち着かせる
    private func launchAndSettleOnCalendar() {
        app.launch()

        let calendarTab = app.tabBars.buttons["カレンダー"]
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 30),
                      "タブバーが表示されませんでした")
        // 位置情報アラートが出るなら、このタップ試行のタイミングで
        // 割り込みモニタが処理する（既に選択中のタブなので、素通りしても無害）
        Thread.sleep(forTimeInterval: 2)
        calendarTab.tap()

        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 15),
                      "カレンダー画面が表示されませんでした")
        // バナー切り替わりやレイアウトが落ち着いてから撮る
        Thread.sleep(forTimeInterval: 1)
    }

    /// スクリーンショットをテスト結果へ添付する（合格時も残すため keepAlways）
    private func attachScreenshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.5)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
