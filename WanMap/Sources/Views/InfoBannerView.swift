import SwiftUI
import UIKit

/// バナー1件分（広告 or イベント告知）
struct BannerItem: Identifiable {
    let id = UUID()
    let text: String
    let systemImage: String
}

/// 広告／イベント告知バナー（地図・カレンダー画面の上部に置く枠）
/// 仕様：
/// - レイアウトフロー内・固定高（50pt＝バナー広告の標準サイズ 320×50 に合わせた高さ。
///   2026-11-15、本人の決定で 30pt から拡大）。地図のカメラには一切触らない。
/// - 中身は告知項目を数秒ごとに切り替える回転表示。
///   初版では告知項目が無いため枠ごと表示しない（P0-3でイベント告知を停止、
///   P0-4で仮置きを除去）。
/// - 切り替えはタイマーを張らず、表示中だけ生きる .task で回す（消えれば自動で止まる）。
/// - 読んでいる途中で情報が消えないように、Reduce Motion 中と VoiceOver
///   使用中は自動で送らない（第2単位2-C、2026-11-12）。
struct InfoBannerView: View {
    let items: [BannerItem]
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 告知が無い時は枠ごと出さない（仮置き文言・空の帯を残さない）
        if !items.isEmpty {
            ZStack {
                HStack(spacing: 6) {
                    Image(systemName: current.systemImage)
                        .foregroundStyle(WanStyle.coral)
                    Text(current.text)
                        .lineLimit(1)
                }
                .font(.subheadline)
                .id(index)
                .transition(.opacity)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                LinearGradient(colors: [WanStyle.apricot.opacity(0.6), WanStyle.apricot.opacity(0.25)],
                               startPoint: .leading, endPoint: .trailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: WanStyle.smallRadius))
        .task {
            guard items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { break }
                // 読み上げ・読解の途中で表示が差し替わらないようにする
                if reduceMotion || UIAccessibility.isVoiceOverRunning { continue }
                withAnimation(.easeInOut(duration: 0.35)) {
                    index = (index + 1) % items.count
                }
            }
        }
        }
    }

    private var current: BannerItem {
        items[min(index, items.count - 1)]
    }

    /// バナーの中身を組む。初版ではイベント（募集）の告知は出さない
    /// （P0-3：イベントは入口ごと隠す決定で、募集の告知だけが残ると
    /// 「参加できる」ように見えてしまう）。告知が無いため空を返し、
    /// バナー自体を表示しない（仮置き文言も出さない）。
    /// 引数は呼び出し側の形を保つために残してある（中身は使わない）。
    static func items(upcomingEvents: [Plan]) -> [BannerItem] {
        []
    }
}
