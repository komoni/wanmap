import SwiftUI

/// その日の予定一覧シート（カレンダーの日タップで開く）
/// ここから予定の追加・編集・削除ができる。
/// 「今ここ」は地図側で管理するものなので、ここでは表示と削除だけ（編集フォームは開かない）。
struct DayPlansView: View {
    @Environment(PlanStore.self) private var planStore
    @Environment(FriendStore.self) private var friendStore
    @Environment(BreedStore.self) private var breedStore
    @Environment(\.dismiss) private var dismiss

    let day: Date

    @State private var editingPlan: Plan?
    @State private var showNewForm = false
    /// 削除範囲ダイアログの対象（シリーズの子をスワイプ削除する時だけ使う）
    @State private var deletionTarget: Plan?
    /// 削除範囲ダイアログの表示状態（対象とは分離して管理する。F1）
    @State private var showDeletionDialog = false
    /// 削除の保存に失敗した時の表示（失敗を成功として見せない）
    @State private var showDeleteFailure = false

    private var plans: [Plan] { planStore.plans(on: day) }

    private var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日（E）"
        var text = f.string(from: day)
        // 祝日は日付の横に名前も出す（2026-11-14、祝日表示の追加）
        if let holiday = HolidayCalendar.name(for: day) {
            text += "・\(holiday)"
        }
        return text
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(plans) { plan in
                    row(for: plan)
                        // 区切り線は全行とも文字の位置（アイコン幅34＋間隔10）
                        // から始めて揃える（round2 P2-3）
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 44 }
                        .listRowBackground(WanStyle.card)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 友達の予定（ownerUid あり）は表示専用で、編集を開かない
                            if !plan.isPresence, plan.ownerUid == nil { editingPlan = plan }
                        }
                        // 行の削除は .onDelete でなく .swipeActions 経由にする。
                        // .onDelete は List 側にスワイプ削除の内部状態が残ったまま、
                        // 範囲ダイアログ確定後にストア側で行が消えると行数が合わず
                        // アプリが落ちる事象があったため（CI #40 の切り分け）。
                        //
                        // シリーズ行のボタンは「確認（削除範囲ダイアログ）を開く」だけなので
                        // destructive role を付けない（案D）。destructive を付けると
                        // スワイプ側の削除機構が先に件数を進め、確認後のモデル削除と
                        // 件数が衝突して落ちる疑いがあるため、role はダイアログ側の
                        // 実削除ボタンだけに残す。赤い見た目は tint で維持する。
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if plan.ownerUid != nil {
                                // 友達の予定は削除できない（表示専用）
                                EmptyView()
                            } else if plan.seriesID != nil {
                                Button {
                                    // 対象を先に入れてから表示する（ダイアログ側はこの順序を前提とする）
                                    deletionTarget = plan
                                    showDeletionDialog = true
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                                .tint(.red)
                                .accessibilityHint("削除する範囲を選びます")
                            } else {
                                Button(role: .destructive) {
                                    delete(plan)
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                            }
                        }
                }
            }
            // シートの地は iOS標準の灰色でなく世界観のクリームにする
            // （round2 P2-3）
            .scrollContentBackground(.hidden)
            .background(WanStyle.canvas)
            // 予定が無い日は真っ白でバグと勘違いされやすいため、空状態を明示する
            // （実機フィードバック第4ラウンド F1、2026-11-21）
            .overlay {
                if plans.isEmpty {
                    ContentUnavailableView("予定なし", systemImage: "calendar",
                                           description: Text("この日の予定はまだありません"))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 右上は「閉じる」に寄せ、追加は一覧の下部に置く
                // （round2 P1-1。従来は＋と「閉じる」が右上に詰まっていた）
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    showNewForm = true
                } label: {
                    Text("予定を追加")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(WanPrimaryButtonStyle(fill: WanStyle.coral))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                // UIテストから確実に押せるよう識別子を付ける（見た目・挙動は不変）
                .accessibilityIdentifier("dayPlansAddButton")
            }
            .alert("削除できませんでした", isPresented: $showDeleteFailure) {
                Button("OK") {}
            } message: {
                Text("保存に失敗したため、削除は取り消されました。")
            }
            .sheet(item: $editingPlan) { plan in
                PlanFormView(editing: plan, defaultDate: day, defaultDogName: planStore.lastDogName)
            }
            .sheet(isPresented: $showNewForm) {
                PlanFormView(editing: nil, defaultDate: day, defaultDogName: planStore.lastDogName)
            }
        }
        // 削除範囲ダイアログは、削除で消える行を含む List ではなく
        // NavigationStack（安定したホスト）に付ける（F1）
        .seriesDeletionDialog(target: $deletionTarget, isPresented: $showDeletionDialog,
                              store: planStore,
                              onFailure: { showDeleteFailure = true })
    }

    /// スワイプ削除の振る舞い：繰り返しの回は、範囲（この回だけ／シリーズ全体）を
    /// 選んでから消す（フォーム内削除と共通のダイアログを使う）。
    /// それ以外はその場で削除し、保存に失敗したら成功として見せずアラートを出す。
    private func delete(_ plan: Plan) {
        if plan.seriesID != nil {
            // 対象を先に入れてから表示する（ダイアログ側はこの順序を前提とする）
            deletionTarget = plan
            showDeletionDialog = true
        } else if !planStore.remove(plan) {
            showDeleteFailure = true
        }
    }

    private func row(for plan: Plan) -> some View {
        HStack(spacing: 10) {
            ZStack {
                // 行頭は予定の種類を問わず犬種アイコンに統一する
                // （round2 P0-4：1行目だけイラスト・他は 🐶 絵文字という
                // 混在をやめる）。後ろの円は自分の予定／友達の予定の色分け
                // （修正バッチ4、2026-12-02。カレンダーのチップと揃える）
                Circle().fill(plan.ownerUid == nil
                              ? WanStyle.lavender.opacity(0.55)
                              : WanStyle.apricot.opacity(0.55))
                    .frame(width: 34, height: 34)
                BreedIconView(asset: dogIconAsset(for: plan), size: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(plan.placeName.isEmpty ? "今ここ" : plan.placeName)
                        .font(.headline)
                        .lineLimit(1)
                    // イベント予定の表現は記録だけに限定する（P0-3）。
                    // 「募集」とだけ出すと参加できるように見えるため、
                    // 募集・参加ができないことを明記した文言だけを使う
                    if plan.isEvent {
                        Text("イベントの予定（募集・参加はできません）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitle(for: plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // 編集できる行だけシェブロンを付け、タップで編集できることを
            // 見た目でも示す（round2 P2-2。友達の予定と「今ここ」は表示専用）
            if !plan.isPresence, plan.ownerUid == nil {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// 予定の犬アイコン：自分の「今ここ」は自分の犬、友達分はその人の犬
    private func dogIconAsset(for plan: Plan) -> String {
        if let own = planStore.ownPresence, own.id == plan.id {
            return breedStore.markerIconAsset(breedId: friendStore.me.breedId,
                                              colorId: friendStore.me.dogColorId)
        }
        let user = friendStore.relations.first { $0.user.displayName == plan.personName }?.user
        return breedStore.markerIconAsset(breedId: user?.breedId, colorId: user?.dogColorId)
    }

    private func subtitle(for plan: Plan) -> String {
        // 「今ここ」の行は、時間帯の「今」と紛らわしくしないよう
        // 副題を「今ここ（〜時まで）」にする（round2 P2-2。失効は
        // 作成から2時間＝Plan.isExpiredPresence と同じ境界）
        if plan.isPresence {
            let f = DateFormatter()
            f.locale = Locale(identifier: "ja_JP")
            f.dateFormat = "H:mm"
            let until = plan.createdAt.addingTimeInterval(2 * 60 * 60)
            var parts = ["今ここ（\(f.string(from: until))まで）"]
            if let dog = plan.dogName, !dog.isEmpty { parts.append(dog) }
            return parts.joined(separator: "・")
        }
        var parts = [plan.timeBand.rawValue, plan.level.rawValue]
        // 友達の予定には持ち主を出す（round2 P2-2）
        if plan.ownerUid != nil { parts.append("\(plan.personName)の予定") }
        if let dog = plan.dogName, !dog.isEmpty { parts.append(dog) }
        if let deadline = plan.eventDeadline {
            let f = DateFormatter()
            f.locale = Locale(identifier: "ja_JP")
            f.dateFormat = "M/d"
            parts.append("締切 \(f.string(from: deadline))")
        }
        return parts.joined(separator: "・")
    }
}
