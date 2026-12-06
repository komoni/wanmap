import SwiftUI

/// 犬専用カレンダー（メイン画面）
/// 仕様：柔らかいパステル、日曜コーラル／土曜スカイ、今日はアクセント丸＋小さな肉球。
/// 各日はアイコン＋場所名だけ（件数や空状態メッセージは出さない。ただし
/// セルに収まらず隠れた予定の残件数「＋N件」だけは出す＝情報の欠落を伝える）。月／年 切り替えあり。
/// 予定は PlanStore の実データを表示し、日タップでその日の予定一覧シートを開く。
struct CalendarView: View {
    @Environment(PlanStore.self) private var planStore
    @Environment(FriendStore.self) private var friendStore
    @Environment(BreedStore.self) private var breedStore
    @Environment(ThemeStore.self) private var themeStore
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var displayedMonth: Date = Date()
    @State private var showYear = false
    @State private var daySelection: DaySelection?
    @State private var showFriends = false
    @State private var showSettings = false
    @State private var showStoryImport = false
    @State private var showNewPlanForm = false
    @State private var showMonthPicker = false
    /// 日タップのズーム遷移（iOS 18+）の名前空間
    @Namespace private var dayZoomNamespace

    // MARK: 月表示（月ブロックの縦スクロール、iPhone純正カレンダー方式）
    //
    // 経緯：2026-11-14 に週の連続ストリーム（月跨ぎで日付が一続きに流れる形）を
    // 入れたが、本人の実機所感で「全ての日付が並んだ状態は違う。月表示は
    // 月表示のまま、上下スライドで前月・次月へ移動する純正カレンダーと同じ形に」
    // と差し替え指示があり、月ブロック方式へ作り替えた（同日）。

    /// スクロール位置（先頭に見えている月の1日）。初期値は今月の1日で、
    /// ScrollView の初回構築前に決まる（onAppear の scrollTo は使わない）
    @State private var scrollMonthID: Date? = CalendarView.firstOfMonth(Date())
    /// ボタン操作の要求月。シェブロン連打は観測中の月ではなくこの値を基準に加減算する
    @State private var requestedMonth: Date = CalendarView.firstOfMonth(Date())
    /// 実行中のスクロール命令の到達目標月。命令の飛行中は観測で requestedMonth を
    /// 上書きしない（連打の加減算が途中の月でずれるのを防ぐ）
    @State private var commandedMonthID: Date?
    /// 表示ウィンドウ分の月（各月の1日の列）。今日の月を挟んで -12〜+24 か月分
    @State private var streamMonths: [Date] = CalendarView.makeStreamMonths()

    /// 週行の高さ。文字サイズに連動させる（旧・装飾フッター計算の最小高さと同値）
    @ScaledMetric(relativeTo: .subheadline) private var minRowHeight: CGFloat = 76

    private struct DaySelection: Identifiable {
        let id = UUID()
        let day: Date
    }

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ja_JP")
        c.firstWeekday = 1  // 日曜始まりで固定（端末設定でズレないように）
        return c
    }()

    /// ※ヘッダーのハスキー顔は 2026-11-07 に本人の指示で表示を取りやめた
    /// （月タイトル横の装飾は不要との判断）。画像ファイル自体は将来の再利用に
    /// 備えてバンドルに残してある（同梱の回帰ガードは HuskyFaceResourceTests）。

    /// 強調色トークン（round2 P0-7）：今日ボタン・矢印・ヘッダーアイコン・
    /// 今日の丸・＋ボタン・月の見出し・曜日の色は全てこの1色に揃える。
    /// パステルでは「強調色（旧・ボタンの色）」の選択が効き、ダーク／クールでは
    /// テーマ側のアクセントを使う。
    private var effectiveAccent: Color {
        themeStore.appTheme == .pastel
            ? appearanceStore.primaryColor : themeStore.accentColor
    }

    /// ヘッダーアイコンの色。ダークでは強調色が暗い地で沈むため白を使う
    /// （従来の headerIconColor の判断を維持し、それ以外は強調色トークンに従う）
    private var headerAccentColor: Color {
        themeStore.appTheme == .dark ? themeStore.headerIconColor : effectiveAccent
    }

    /// カーテンのプレビュー表示中か（RootView が環境値で伝える）。
    /// プレビュー中はカレンダー側の恐竜ハスキーを隠す（round2 P0-8：
    /// 同じ絵が2回映るのを避ける）
    @Environment(\.wanCurtainActive) private var curtainActive

    /// 日（startOfDay）→ その日の予定。月表示・年表示の両方で使う
    private var plansByDay: [Date: [Plan]] {
        Dictionary(grouping: planStore.activePlans) { calendar.startOfDay(for: $0.date) }
    }

    var body: some View {
        VStack(spacing: 8) {
            // 広告／イベント告知バナー（地図画面と共通の枠。フロー内・固定高で操作の邪魔にならない）
            InfoBannerView(items: InfoBannerView.items(upcomingEvents: planStore.upcomingEvents()))
            header
            if showYear {
                yearGrid
            } else {
                // 月表示は月ごとのブロック（月表示の形は維持し、上下スライドで
                // 前月・次月へ移動する。iPhone純正カレンダーと同じ考え方）。
                // 曜日見出しだけ固定し、月ブロックがその下を流れる。
                // 1ブロック分の高さを超えた余白には装飾フッター（恐竜ハスキー＋
                // 波帯）を出す。旧・月グリッド時代の設計の月ブロックへの移植で、
                // 週ストリーム時代に外れていたフッターの復活（2026-11-14）
                VStack(spacing: 6) {
                    weekdayHeader
                    GeometryReader { _ in
                        // フッターはスクロールの下端に重ねて出す。最後の月ブロックが
                        // フッターに隠れずスクロールし切れるよう、スクロール側に
                        // 下マージン（110pt）を持たせてある。
                        // 恐竜ハスキーは従来、余白（スラック）の段階判定で出し分け
                        // していたが、本人の端末では段階が下がって犬が出なかった
                        // （実機フィードバック B2、2026-11-19）ため、固定高さで
                        // 常時出す形に寄せた。段階判定の仕組み（MonthDecorationLayout）
                        // は当面残置する
                        ZStack(alignment: .bottom) {
                            monthBlocks
                            // フッターはセルの上に半透明で重ねず、地色で
                            // 不透明な帯として置く（round2 P0-5：ハスキーと
                            // 帯が次月のセルに重なって日付が隠れる問題）。
                            // 高さも 56〜64pt の範囲に抑える。
                            // カーテンのプレビュー中は隠す（round2 P0-8）
                            if !curtainActive {
                                // 飾りは設定で変えられる（既定は恐竜
                                // ハスキー。穏やかな顔と波だけも選べる。
                                // 2026-12-06 実機確認の指摘で既定を恐竜
                                // ハスキーへ戻した）。カスタム画像を選ぶと
                                // 利用者の画像に差し替わる（出す画像の解決は
                                // AppearanceStore.decorationImageChoice が
                                // カーテン背面と共通で担う）
                                DecorationFooterView(
                                    stage: appearanceStore.decorationStyle == .waveOnly
                                        ? .waveOnly : .full,
                                    height: appearanceStore.decorationStyle.footerHeight,
                                    imageResourceName: appearanceStore.decorationImageChoice.bundledResourceName
                                        ?? "husky-dino-peek",
                                    customImage: appearanceStore.decorationImageChoice == .custom
                                        ? appearanceStore.customImage : nil)
                                    .background(themeStore.canvasColor)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            addPlanFloatingButton
                                .padding(.trailing, 2)
                                // フッターの上に逃がす（恐竜64pt時は従来
                                // どおり88pt。カスタム画像でフッターが
                                // 104ptに広がった時はその分も逃がす）
                                .padding(.bottom, appearanceStore.decorationStyle.footerHeight + 24)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .background(themeStore.canvasColor)
        // ダークテーマではタブバーの未選択項目が暗い地に沈むため、
        // タブバーだけ配色スキームをテーマに合わせる（単位3の撮影検品で発見）
        .toolbarColorScheme(themeStore.appTheme == .dark ? .dark : .light, for: .tabBar)
        .sheet(item: $daySelection) { selection in
            DayPlansView(day: selection.day)
                .modifier(DayZoomDestination(
                    dayID: calendar.startOfDay(for: selection.day),
                    namespace: dayZoomNamespace,
                    reduceMotion: reduceMotion))
        }
        .sheet(isPresented: $showFriends) { FriendsView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showStoryImport) { StoryImportView() }
        .sheet(isPresented: $showNewPlanForm) {
            PlanFormView(editing: nil, defaultDate: fabDefaultDay,
                         defaultDogName: planStore.lastDogName)
        }
        .sheet(isPresented: $showMonthPicker) {
            MonthPickerView(currentMonth: displayedMonth,
                            monthRange: (streamMonths.first ?? displayedMonth)...(streamMonths.last ?? displayedMonth)) { picked in
                setMonth(picked)
                showYear = false
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        // ヘッダーの帯だけに淡いギンガムを敷く（他の画面・セルには広げない）。
        // 「透明度を下げる」設定時は柄を消して無地（ミルク）にする。
        // レイアウトは AppearanceStore の比較案で切り替わる：
        // 1段／2段（補助操作を下段へ）。既定は2段＋コーラル（2026-11-07に本人が選択）。
        //
        // 幅の予算（iPhone 16 Pro＝402pt、画面の横余白12を引いた帯の内寸は
        // 1段＝374pt／2段・1行目＝366pt）：全要素を並べると簡単に溢れ、圧縮抵抗の低い
        // タイトルから潰れて消える（CI #49で確認。顔画像は後に本人の指示で撤去）。
        // タイトルは CalendarTitleLayout の固定幅（2桁月の実寸）＋layoutPriority で
        // 保護し、幅の調整はヘッダー内に限る（タップ枠は高さ44pt維持で幅だけ詰める、
        // Picker幅、帯の内側余白、今日ボタンの内側余白）。
        // 固定幅化でタイトルが従来の縮小表示より広がる分は、シェブロン／補助の
        // タップ枠幅・Picker幅・Spacer最小幅・内側余白を詰めて吸収する
        // （2026-12-06、build 20実機確認の指摘）。
        // 1段の内訳目安：今日約46＋クラスタ約178＋Picker 52＋補助約82＋余白＝約362pt。
        Group {
            if appearanceStore.headerLayout == .stacked {
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        todayButton
                        Spacer(minLength: 4)
                        monthNavCluster(compact: false)
                        Spacer(minLength: 4)
                        monthYearPicker(width: 72)
                    }
                    HStack(spacing: 8) {
                        // 2段目の左側は飾りの空き地にせず、今日の予定の
                        // 要約を置く（round2 P1-7）
                        Text("今日の予定 \(todayPlanCount)件")
                            .font(.caption)
                            .foregroundStyle(themeStore.dayTextColor)
                            .lineLimit(1)
                        Spacer()
                        auxButtons(compact: false)
                    }
                }
                .padding(.horizontal, 6)
            } else {
                HStack(spacing: 0) {
                    todayButton
                    Spacer(minLength: 4)
                    monthNavCluster(compact: true)
                    Spacer(minLength: 4)
                    monthYearPicker(width: 52)
                    auxButtons(compact: true)
                }
                .padding(.horizontal, 2)
            }
        }
        // ヘッダーカードの幅は月によって変えない（round2 P0-6）：
        // 左右余白は外側の 12pt で固定し、カード自体は常に全幅にする。
        // タイトルは縮小させず、表示領域自体を2桁月の実寸幅で固定する
        // （CalendarTitleLayout。2026-12-06、build 20実機確認の指摘）
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background {
            if reduceTransparency {
                themeStore.canvasColor
            } else {
                GinghamBand(base: themeStore.cardColor,
                            stripe: themeStore.ginghamStripeColor,
                            stripeOpacity: themeStore.ginghamStripeOpacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    /// 「今日」ボタンは主ボタン表現（配色案の地色＋白文字）にする。
    /// テーマがパステル以外の時は、配色案ではなくテーマのアクセントを使う
    private var todayButton: some View {
        Button("今日") { setMonth(Date()); showYear = false }
            .buttonStyle(WanPrimaryButtonStyle(
                fill: effectiveAccent,
                horizontalPadding: 6, verticalPadding: 6))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// 予定追加のフローティングボタン（実機フィードバック第3ラウンド C4、
    /// 2026-11-19。表現ライブラリ部品カタログのFAB：右下・丸・1画面に1つ、
    /// タップで予定フォームを直接開く）。恐竜フッター（72pt）の上に逃がし、
    /// 重ならないようにしてある
    private var addPlanFloatingButton: some View {
        Button {
            showNewPlanForm = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 56, height: 56)
                .background(effectiveAccent, in: Circle())
                .shadow(color: WanStyle.cocoa.opacity(0.35), radius: 4, x: 0, y: 2)
        }
        .buttonStyle(WanPressButtonStyle())
        // 初見の主ボタンは地図の「場所を追加」とラベルで区別する
        // （round2 P1-12）
        .accessibilityLabel("犬とのお出かけを追加")
        .accessibilityIdentifier("calendarAddPlanButton")
    }

    /// 今日の予定件数（ヘッダー2段目の要約。round2 P1-7）
    private var todayPlanCount: Int {
        plansByDay[calendar.startOfDay(for: Date())]?.count ?? 0
    }

    /// FABで開く予定フォームの初期日：表示中の月が今月なら今日、
    /// それ以外なら表示中の月の1日
    private var fabDefaultDay: Date {
        if calendar.isDate(displayedMonth, equalTo: Date(), toGranularity: .month) {
            return Date()
        }
        return Self.firstOfMonth(displayedMonth)
    }

    /// 年月タイトル＋前後月。
    /// compact＝1段用（タップ枠の幅・タイトルを詰める）。
    /// タイトルは固定幅＋layoutPriority で圧縮から守る
    /// （潰れるくらいなら周りの余白が先に詰まるようにする）。
    private func monthNavCluster(compact: Bool) -> some View {
        // 年月表示と前後マークは本人の指示で従来の1.5倍サイズ（2026-11-14）
        HStack(spacing: 2) {
            Button { shift(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: compact ? 23 : 26))
                    .foregroundStyle(headerAccentColor)
            }
            .buttonStyle(WanPressButtonStyle())
            .modifier(HeaderTapTarget(compact: compact))
            // アイコンのみのボタンはUIテストから確実に押せるよう識別子を付ける（見た目・挙動は不変）
            .accessibilityIdentifier("calendarPrevMonthButton")
            Button { showMonthPicker = true } label: {
                // 表示領域は2桁月の実寸幅で固定し、縮小はしない
                // （CalendarTitleLayout。表示文字列は1桁月は1桁のまま）
                Text(headerTitle)
                    .font(.system(size: CalendarTitleLayout.fontSize(compact: compact), weight: .semibold))
                    .foregroundStyle(themeStore.dayTextColor)
                    .lineLimit(1)
                    .frame(width: CalendarTitleLayout.reservedWidth(compact: compact))
            }
            .buttonStyle(WanPressButtonStyle())
            .layoutPriority(2)
            .accessibilityIdentifier("calendarTitleButton")
            .accessibilityHint("年月を選ぶ画面が開きます")
            Button { shift(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: compact ? 23 : 26))
                    .foregroundStyle(headerAccentColor)
            }
            .buttonStyle(WanPressButtonStyle())
            .modifier(HeaderTapTarget(compact: compact))
            .accessibilityIdentifier("calendarNextMonthButton")
        }
    }

    private func monthYearPicker(width: CGFloat) -> some View {
        Picker("", selection: $showYear) {
            Text("月").tag(false)
            Text("年").tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: width)
        .fixedSize(horizontal: true, vertical: false)
        // 月／年切替にはトラックの地を必ず敷く（round2 P0-1：
        // ダークで「年」側の地が消えて見えた）
        .background(themeStore.cardColor.opacity(0.9),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    /// 補助操作（取り込み・友達・設定）。タップ領域の高さは44ptを維持し、
    /// 1段（compact）では幅だけ30ptに詰める。
    /// イベント（募集）の入口は初版では置かない（P0-3、2026-12-04の
    /// 本人の決定：入口ごと隠す。旧タブ→ヘッダーボタンと変遷した入口を外し、
    /// 補助操作は3つになる）
    private func auxButtons(compact: Bool) -> some View {
        // round2 P1-1：ヘッダーのアイコンは3つとも線画に揃え、意味が
        // 絵から分からない物には小さなラベルを付ける。取り込みは
        // 書類＋虫眼鏡（doc.text.viewfinder）に寄せる（従来の
        // doc.on.clipboard は塗りの印象が強く意味も伝わらなかった）。
        // 1段（compact）では幅の予算がないためアイコンだけにし、
        // 読み上げラベルで名前を担保する
        HStack(spacing: compact ? 2 : 8) {
            Button { showStoryImport = true } label: {
                auxButtonLabel(systemName: "doc.text.viewfinder", text: "取り込み", compact: compact)
            }
            .buttonStyle(WanPressButtonStyle())
            .modifier(HeaderTapTarget(compact: compact))
            // アイコンのみのボタンはUIテストから確実に押せるよう識別子を付ける（見た目・挙動は不変）
            .accessibilityIdentifier("calendarStoryImportButton")
            .accessibilityLabel("取り込み")
            Button { showFriends = true } label: {
                auxButtonLabel(systemName: "person.2", text: "友達", compact: compact)
            }
            .buttonStyle(WanPressButtonStyle())
            .modifier(HeaderTapTarget(compact: compact))
            .accessibilityIdentifier("calendarFriendsButton")
            .accessibilityLabel("友達")
            Button { showSettings = true } label: {
                auxButtonLabel(systemName: "gearshape", text: "設定", compact: compact)
            }
            .buttonStyle(WanPressButtonStyle())
            .modifier(HeaderTapTarget(compact: compact))
            .accessibilityIdentifier("calendarSettingsButton")
            .accessibilityLabel("設定")
        }
    }

    /// ヘッダー補助操作のラベル（アイコン＋小さな文字。compact 時はアイコンのみ）
    private func auxButtonLabel(systemName: String, text: String, compact: Bool) -> some View {
        VStack(spacing: 1) {
            Image(systemName: systemName)
                .font(.system(size: compact ? 25 : 22))
                .foregroundStyle(headerAccentColor)
            if !compact {
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(headerAccentColor)
            }
        }
    }

    private var headerTitle: String {
        if showYear {
            return "\(calendar.component(.year, from: displayedMonth))年"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月"
        return f.string(from: displayedMonth)
    }

    private func shift(by value: Int) {
        if showYear {
            // 年表示は表示年を送るだけ（月表示のスクロール位置は観測側に任せる）
            if let next = calendar.date(byAdding: .year, value: value, to: displayedMonth) {
                displayedMonth = next
            }
            return
        }
        // 連打は「最新の要求月」を基準に加減算する（観測中の月で計算すると
        // スクロール途中の月を掴んで行き先がずれる。設計相談 2026-11-14）
        guard let next = calendar.date(byAdding: .month, value: value, to: requestedMonth)
        else { return }
        requestedMonth = clampedToWindow(next)
        commandScroll(toMonth: requestedMonth)
    }

    /// 「今日」ボタン・年表示の月タップからの移動はここを通す。
    /// タイトルは即座に新しい月を示し、月表示のスクロールは対象月の
    /// ブロックへ即時ジャンプする
    private func setMonth(_ date: Date) {
        displayedMonth = date
        requestedMonth = clampedToWindow(Self.firstOfMonth(date))
        commandScroll(toMonth: requestedMonth)
    }

    /// 対象月のブロックへスクロールを命令する
    private func commandScroll(toMonth month: Date) {
        let target = Self.firstOfMonth(month)
        commandedMonthID = target
        scrollMonthID = target
    }

    /// ウィンドウ（streamMonths の範囲）の外の月は端の月へ寄せる
    private func clampedToWindow(_ month: Date) -> Date {
        guard let first = streamMonths.first, let last = streamMonths.last else { return month }
        if month < first { return first }
        if month > last { return last }
        return month
    }

    private var weekdayHeader: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
            ForEach(["日", "月", "火", "水", "木", "金", "土"], id: \.self) { label in
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(label == "日" ? themeStore.sundayColor
                                     : label == "土" ? themeStore.saturdayFixedColor
                                     : themeStore.weekdayLabelColor)
            }
        }
    }

    /// 月表示の本体：月ブロックの縦スクロール。上下スライドで月ブロック単位に
    /// 吸着して前月・次月へ移動する（viewAligned）。先頭に見えているブロックの
    /// 月がヘッダーの月になる
    private var monthBlocks: some View {
        let grouped = plansByDay
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 20) {
                ForEach(streamMonths, id: \.self) { month in
                    monthSection(month, grouped: grouped)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrollMonthID, anchor: .top)
        // 下端に重なる装飾フッターの分だけ余白を持ち、最後のブロックも
        // フッターの上までスクロールし切れるようにする
        .contentMargins(.bottom, 110, for: .scrollContent)
        .onChange(of: scrollMonthID) { _, newValue in
            guard let newValue else { return }
            let observed = Self.firstOfMonth(newValue)
            if !calendar.isDate(observed, equalTo: displayedMonth, toGranularity: .month) {
                displayedMonth = observed
            }
            if commandedMonthID == observed {
                // 命令が到達した。要求月を観測月に合わせて確定させる
                commandedMonthID = nil
                requestedMonth = observed
            } else if commandedMonthID == nil {
                // 手動スクロール。次のシェブロンの基準を観測月へ寄せておく
                requestedMonth = observed
            }
        }
    }

    /// 月ブロック：月名の見出し＋その月だけの週グリッド。月外の日は空白マスに
    /// して週を月と月で共有しない（純正カレンダーと同じ。週ストリーム版への
    /// 本人の差し替え指示、2026-11-14）。
    /// 全ブロックを必ず6週分の高さに揃える（5週の月は空白週を足す）。
    /// LazyVStack は未表示セクションの高さを推定してジャンプ先を計算するため、
    /// 高さが月ごとに違うと推定誤差で初期表示・長距離ジャンプが手前の月に
    /// ズレて着地する（CI run 43563554435 で初期表示が2か月ズレ＋UIテスト
    /// 5件失敗として実発生）。高さ均一化がその対策
    private func monthSection(_ month: Date, grouped: [Date: [Plan]]) -> some View {
        let weeks = weeksIn(month)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(calendar.component(.month, from: month))月")
                .font(.headline)
                .foregroundStyle(effectiveAccent)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                ForEach(0..<6, id: \.self) { weekIndex in
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { dayIndex in
                            if weekIndex < weeks.count, let day = weeks[weekIndex][dayIndex] {
                                dayCell(day, height: minRowHeight,
                                        plans: grouped[calendar.startOfDay(for: day)] ?? [])
                            } else {
                                // 空マスも薄いセルの枠で埋める（round2 P0-5：
                                // 6週目の空白が「余白」でなく「枠」に見えるように。
                                // 高さ均一化そのものは崩さない＝事例16の対策を維持）
                                RoundedRectangle(cornerRadius: WanStyle.cardRadius)
                                    .fill(themeStore.cardColor.opacity(0.45))
                                    .overlay(RoundedRectangle(cornerRadius: WanStyle.cardRadius)
                                        .stroke(themeStore.cellBorderColor, lineWidth: 0.5))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: minRowHeight)
                            }
                        }
                    }
                    .frame(height: minRowHeight)
                }
            }
        }
    }

    private func dayCell(_ day: Date, height: CGFloat, plans dayPlans: [Plan]) -> some View {
        let isToday = calendar.isDateInToday(day)
        // 日セルは本物の Button にする（事例29：VStack＋onTapGesture＋
        // accessibilityElement(children:.combine) の手付け結合では、CIで
        // 今日セルが StaticText（ラベル＝日付数字だけ）に解決され、
        // 修飾子の順序を変えても直らなかった。Button は子を自動で
        // 1要素にまとめ、識別子・ラベルはボタン自身に付く）
        return Button {
            daySelection = DaySelection(day: day)
        } label: {
        VStack(spacing: 2) {
            // 今日の印は日付の横に並べ、縦の行を増やさない（round2 P0-2：
            // 🐾 の行が入る分だけチップ＋「＋N件」が高さからはみ出して
            // 消えていた）。肉球は絵文字でなく SF Symbol の塗りで出し、
            // ダークテーマでも見える色にする（round2 P0-1）
            HStack(spacing: 3) {
                ZStack {
                    if isToday {
                        Circle().fill(effectiveAccent).frame(width: 24, height: 24)
                    }
                    Text("\(calendar.component(.day, from: day))")
                        .font(.subheadline)
                        .foregroundStyle(isToday ? Color.white : color(for: day))
                }
                if isToday {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(effectiveAccent)
                }
            }
            // チップの中身は「犬種アイコン＋時間帯の1文字」に統一する
            // （round2 P0-4：場所名の頭1〜2文字では読めず、🐶 絵文字と
            // 犬種イラストが混在していた。場所名は日別シートに任せ、
            // セルの読み上げラベルには従来どおり場所名を含める）
            ForEach(dayPlans.prefix(2)) { plan in
                HStack(spacing: 2) {
                    BreedIconView(asset: dogIconAsset(for: plan), size: 14)
                    Text(String(plan.timeBand.rawValue.prefix(1)))
                        .font(.caption2)
                        .foregroundStyle(themeStore.chipTextColor)
                        .lineLimit(1)
                    if plan.isPresence {
                        Text("今ここ")
                            .font(.caption2)
                            .foregroundStyle(themeStore.chipTextColor)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(chipBackground(for: plan), in: Capsule())
            }
            // 3件目以降はセルに収まらない。隠れていること自体を伝える
            // （第2単位の追加点、2026-11-12。情報の欠落は演出より先に直す）
            if dayPlans.count > 2 {
                Text("＋\(dayPlans.count - 2)件")
                    .font(.caption2)
                    .foregroundStyle(themeStore.dayTextColor.opacity(0.75))
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        // 高さは週行の高さに固定する（中身は末尾の Spacer と alignment で上寄せを維持）
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
        .background(themeStore.cardColor)
        .clipShape(RoundedRectangle(cornerRadius: WanStyle.cardRadius))
        // セルと地の差が小さくグリッドがぼやけるため 0.5pt の枠を付ける
        // （round2 P1-6。影は使わない）
        .overlay(RoundedRectangle(cornerRadius: WanStyle.cardRadius)
            .stroke(themeStore.cellBorderColor, lineWidth: 0.5))
        // 枠全体をタップ可能範囲にする（旧 onTapGesture 時の当たり判定と揃える）
        .contentShape(RoundedRectangle(cornerRadius: WanStyle.cardRadius))
        }
        .buttonStyle(.plain)
        .modifier(DayZoomSource(dayID: calendar.startOfDay(for: day),
                                namespace: dayZoomNamespace))
        // UIテストが日セル自体を一意に掴むための識別子。
        // セル内の数字テキストは中身やOSの表現に左右され、ラベル検索が安定しないため
        .accessibilityIdentifier(dayCellIdentifier(day))
        // 読み上げは日付・今日・予定の内訳を1つにまとめる（事例29：
        // 結合は Button の標準挙動に任せ、手付けの combine／isButton
        // 特性は付けない）
        .accessibilityLabel(dayCellAccessibilityLabel(day: day, plans: dayPlans))
        .accessibilityHint("予定一覧が開きます")
    }

    /// 予定チップの地色：自分の予定は設定で選んだチップ色、友達の予定は
    /// アプリコットで色分けする（修正バッチ4、2026-12-02）。
    /// 友達の予定は ownerUid が付いていることで判別する（自分の予定は nil）。
    private func chipBackground(for plan: Plan) -> Color {
        if plan.ownerUid == nil {
            // 自分の予定はテーマ対応のチップ色（ダークでは暗い版。round2 P0-1）
            return themeStore.chipBackgroundColor
        }
        // 友達の予定はアプリコット系。ダークでは明色文字が読める暗い版にする
        return themeStore.appTheme == .dark
            ? Color(hex: 0x6B4A2A) : WanStyle.apricot.opacity(0.55)
    }

    /// 日セルの読み上げラベル（例：「11月15日（土）、予定3件：ドッグウィズ、sea、ほか1件」）
    /// 予定の犬アイコン：自分の「今ここ」は自分の犬、友達分はその人の犬。
    /// 犬種・毛色が未登録なら汎用アイコンになる
    private func dogIconAsset(for plan: Plan) -> String {
        if let own = planStore.ownPresence, own.id == plan.id {
            return breedStore.markerIconAsset(breedId: friendStore.me.breedId,
                                              colorId: friendStore.me.dogColorId)
        }
        let user = friendStore.relations.first { $0.user.displayName == plan.personName }?.user
        return breedStore.markerIconAsset(breedId: user?.breedId, colorId: user?.dogColorId)
    }

    private func dayCellAccessibilityLabel(day: Date, plans: [Plan]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日（E）"
        var label = f.string(from: day)
        if calendar.isDateInToday(day) { label += "、今日" }
        if let holiday = HolidayCalendar.name(for: day) { label += "、祝日：\(holiday)" }
        if plans.isEmpty {
            label += "、予定なし"
        } else {
            let names = plans.prefix(2).map { plan in
                plan.isPresence ? "今ここ" : (plan.placeName.isEmpty ? "場所未定" : plan.placeName)
            }
            label += "、予定\(plans.count)件：" + names.joined(separator: "、")
            if plans.count > 2 { label += "、ほか\(plans.count - 2)件" }
        }
        return label
    }

    /// 日セルの識別子（例：calendarDayCell-2026-12-06）。月表示の日ごとに一意
    private func dayCellIdentifier(_ day: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "calendarDayCell-%04d-%02d-%02d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: - 年表示（12か月のミニカレンダー。予定のある日に印。タップでその月の月表示へ）

    private var yearGrid: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(1..<4, id: \.self) { col in
                            miniMonth(month: row * 3 + col)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func miniMonth(month: Int) -> some View {
        let year = calendar.component(.year, from: displayedMonth)
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? displayedMonth
        let weeks = weeksIn(first)
        return VStack(spacing: 2) {
            Text("\(month)月")
                .font(.caption)
                .bold()
                .foregroundStyle(themeStore.dayTextColor)
            ForEach(weeks.indices, id: \.self) { weekIndex in
                HStack(spacing: 1) {
                    ForEach(weeks[weekIndex].indices, id: \.self) { dayIndex in
                        miniDayCell(weeks[weekIndex][dayIndex])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(6)
        .background(themeStore.cardColor)
        .clipShape(RoundedRectangle(cornerRadius: WanStyle.cardRadius))
        .onTapGesture {
            setMonth(first)
            showYear = false
        }
    }

    private func miniDayCell(_ day: Date?) -> some View {
        ZStack {
            if let day {
                if let plans = plansByDay[calendar.startOfDay(for: day)], !plans.isEmpty {
                    Circle().fill(themeStore.chipBackgroundColor)
                }
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 8))
                    .foregroundStyle(calendar.isDateInToday(day) ? effectiveAccent : color(for: day))
                    .bold(calendar.isDateInToday(day))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 13)
    }

    /// 月を週ごとのマス（空マスは nil）に並べる
    private func weeksIn(_ month: Date) -> [[Date?]] {
        let days = daysIn(month)
        guard let first = days.first else { return [] }
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead) + days.map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }

    // MARK: - 日付ユーティリティ

    private func daysIn(_ month: Date) -> [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month))
        else { return [] }
        return range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: first) }
    }

    private func color(for day: Date) -> Color {
        // 曜日の色はテーマで変えず固定にする（round2 P1-5：従来は
        // 強調色／土曜色を 0.75 倍で薄くし、実測コントラスト比が
        // 日曜2.13／土曜2.12 と基準未満だった。クールでは日曜・土曜が
        // どちらも青系になり区別も消えていた）
        if HolidayCalendar.isHoliday(day) {
            return themeStore.sundayColor
        }
        switch calendar.component(.weekday, from: day) {
        case 1: return themeStore.sundayColor           // 日曜＝固定の赤系
        case 7: return themeStore.saturdayFixedColor    // 土曜＝固定の青系
        default: return themeStore.dayTextColor         // 本文＝テーマの本文色
        }
    }

    // MARK: - 月ブロックの日付ユーティリティ（静的。@State の初期値からも使う）

    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ja_JP")
        c.firstWeekday = 1  // インスタンス側 calendar と同じ日曜始まり固定
        return c
    }()

    /// 月の1日（startOfDay）
    private static func firstOfMonth(_ date: Date) -> Date {
        gregorian.date(from: gregorian.dateComponents([.year, .month], from: date)) ?? date
    }

    /// 今日の月を挟んで -12〜+24 か月分の月（各月の1日の列）
    private static func makeStreamMonths() -> [Date] {
        let anchor = firstOfMonth(Date())
        var months: [Date] = []
        for offset in -12...24 {
            if let month = gregorian.date(byAdding: .month, value: offset, to: anchor) {
                months.append(month)
            }
        }
        return months.isEmpty ? [anchor] : months
    }
}

/// ヘッダー専用のタップ領域。共通の wanTapTarget（44×44pt）は地図画面でも
/// 使うため変えず、ヘッダーでは幅だけ詰める（高さ44ptは維持）。
/// 幅はタイトル固定幅化（2026-12-06）に合わせて再配分した：
/// 1段＝26pt／2段＝36pt。アイコン自体の幅（25〜26pt）より狭くはしない。
private struct HeaderTapTarget: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        content
            .frame(minWidth: compact ? 26 : 36, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// 年月ピッカー（ヘッダーのタイトルタップで開くシート）。年を送って月を選ぶと
/// その月へジャンプする。月は上下スライドで送れるのに年単位の移動手段が
/// 無かった、という実機フィードバック（第3ラウンド A、2026-11-19）への対応
private struct MonthPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int
    private let currentMonth: Date
    /// 月表示が実際に表示できる範囲（月初の日付）。範囲外の月は選べない
    /// （ちゃぴ検品の指摘、2026-11-19：選べても表示先が丸められ、
    /// 選んだ月と違う月が表示される食い違いがあった）
    private let monthRange: ClosedRange<Date>
    private let onSelect: (Date) -> Void

    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ja_JP")
        c.firstWeekday = 1
        return c
    }()

    init(currentMonth: Date, monthRange: ClosedRange<Date>, onSelect: @escaping (Date) -> Void) {
        self.currentMonth = currentMonth
        self.monthRange = monthRange
        self.onSelect = onSelect
        _year = State(initialValue: Self.gregorian.component(.year, from: currentMonth))
    }

    private var currentYear: Int { Self.gregorian.component(.year, from: currentMonth) }
    private var currentMonthNumber: Int { Self.gregorian.component(.month, from: currentMonth) }
    private var earliestYear: Int { Self.gregorian.component(.year, from: monthRange.lowerBound) }
    private var latestYear: Int { Self.gregorian.component(.year, from: monthRange.upperBound) }

    private func monthStart(_ month: Int) -> Date? {
        Self.gregorian.date(from: DateComponents(year: year, month: month, day: 1))
    }

    private func isInRange(_ month: Int) -> Bool {
        guard let start = monthStart(month) else { return false }
        return monthRange.contains(start)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                HStack {
                    Button { year -= 1 } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(year <= earliestYear ? Color.primary.opacity(0.3) : Color.primary)
                    }
                    .buttonStyle(WanPressButtonStyle())
                    .disabled(year <= earliestYear)
                    .accessibilityIdentifier("monthPickerPrevYearButton")
                    Spacer()
                    // シートの背景は端末のダーク設定に追随するため、年表示と
                    // 年送りは固定色でなく .primary で描く（ちゃぴ検品の指摘）
                    Text("\(year)年")
                        .font(.title3.bold())
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Button { year += 1 } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(year >= latestYear ? Color.primary.opacity(0.3) : Color.primary)
                    }
                    .buttonStyle(WanPressButtonStyle())
                    .disabled(year >= latestYear)
                    .accessibilityIdentifier("monthPickerNextYearButton")
                }
                // 小さい画面や大きい文字でも全月へ届くようグリッドはスクロール可能に
                // （ちゃぴ検品の指摘、2026-11-19）
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                        ForEach(1...12, id: \.self) { month in
                            let isCurrent = year == currentYear && month == currentMonthNumber
                            let enabled = isInRange(month)
                            Button {
                                select(month)
                            } label: {
                                Text("\(month)月")
                                    .font(.body.weight(isCurrent ? .bold : .regular))
                                    .foregroundStyle(isCurrent ? Color.white
                                                      : (enabled ? WanStyle.cocoa : WanStyle.cocoa.opacity(0.35)))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(isCurrent ? WanStyle.coral : WanStyle.card,
                                                in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(WanPressButtonStyle())
                            .disabled(!enabled)
                        }
                    }
                }
            }
            .padding()
            .navigationTitle("年月を選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func select(_ month: Int) {
        if let date = monthStart(month) {
            onSelect(date)
        }
        dismiss()
    }
}

/// 日タップのズーム遷移（実機フィードバック第3ラウンド項目1、2026-11-19）。
/// 日セルからその日の予定シートが広がる、iPhone標準に近い動きにする。
/// 遷移APIは iOS 18+ のため、17では通常のシート表示に倒れる。
/// 「動きを減らす」設定時は行き先側で遷移を付けない
private struct DayZoomSource: ViewModifier {
    let dayID: Date
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18.0, *) {
                content.matchedTransitionSource(id: dayID, in: namespace)
            } else {
                content
            }
        }
    }
}

private struct DayZoomDestination: ViewModifier {
    let dayID: Date
    let namespace: Namespace.ID
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18.0, *), !reduceMotion {
                content.navigationTransition(.zoom(sourceID: dayID, in: namespace))
            } else {
                content
            }
        }
    }
}

#if DEBUG
#Preview {
    CalendarView()
        .environment(FacilityStore())
        .environment(PlanStore(samplePlans: SeedData.samplePlans()))
        .environment(ThemeStore())
        .environment(AppearanceStore())
}
#endif
