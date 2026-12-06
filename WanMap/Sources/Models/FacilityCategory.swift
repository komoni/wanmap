import Foundation

/// 施設マーカーのカテゴリ（5種）。本人の判定（2026-12-06、v5でOK）に基づく確定仕様。
/// 設計メモ：agent_notes/FACILITY_MARKER_DESIGN_2026-12-06.md §2.3／§6／§10／§11。
enum FacilityCategory: String, CaseIterable, Equatable {
    case dogRun
    case cafe
    case lodging
    case park
    case shop

    /// 主要の優先順位（小さいほど主要側）。
    /// ドッグランがあれば主要、無ければ 宿泊＞カフェ＞公園＞店（設計メモ §10／§11 の既定案）。
    var primaryPriority: Int {
        switch self {
        case .dogRun: return 0
        case .lodging: return 1
        case .cafe: return 2
        case .park: return 3
        case .shop: return 4
        }
    }

    /// カテゴリ色の16進値（単独ピンの地色と一致させる）。
    var colorHex: UInt32 {
        switch self {
        case .dogRun: return 0xEE7869   // コーラル
        case .cafe: return 0xFFC879     // アプリコット
        case .lodging: return 0x709DC6  // 土曜ブルー
        case .park: return 0x7FB069     // リーフグリーン（本人が承認済み）
        case .shop: return 0xDCD5F2     // ラベンダー
        }
    }

    /// SF Symbol 名（複合ピンのシンボル描画用）。
    /// 宿泊＝家＋肉球／店＝買い物袋＋肉球 は、ビュー側で肉球を重ねる。
    var symbolName: String {
        switch self {
        case .dogRun: return "dog.fill"
        case .cafe: return "cup.and.saucer.fill"
        case .lodging: return "house.fill"
        case .park: return "tree.fill"
        case .shop: return "bag.fill"
        }
    }

    /// 肉球バッジを重ねるカテゴリか（宿泊＝家＋肉球／店＝買い物袋＋肉球）。
    var hasPawBadge: Bool {
        switch self {
        case .lodging, .shop: return true
        default: return false
        }
    }

    /// 単独ピン画像のリソース名（拡張子なし、Bundle.main のファイルリソース）。
    var pinResourceName: String {
        switch self {
        case .dogRun: return "facility-pin-dogrun"
        case .cafe: return "facility-pin-cafe"
        case .lodging: return "facility-pin-lodging"
        case .park: return "facility-pin-park"
        case .shop: return "facility-pin-shop"
        }
    }

    /// 文面キーワード（設計メモ §6 の判定が正本）。
    var keywords: [String] {
        switch self {
        case .dogRun: return []  // dogRun フィールドで判定するため文面は使わない
        case .cafe: return ["カフェ", "喫茶", "レストラン", "飲食", "食堂", "ベーカリー", "パン"]
        case .lodging: return ["宿泊", "ホテル", "コテージ", "グランピング", "旅館", "ペンション", "ヴィラ", "民宿", "泊"]
        case .park: return ["公園", "パーク"]
        case .shop: return ["トリミング", "サロン", "病院", "ショップ", "ストア", "グッズ", "物販", "販売"]
        }
    }
}

/// 複合ピンの形（種類数で決まる。本人の確定仕様 2026-12-06）。
enum FacilityMarkerShape: Equatable {
    /// 1種：生成済み単独ピン画像をそのまま使う
    case single
    /// 2種：通常ピン（しずく形）を2分割（上＝主要を大きく、下＝第2）
    case twoSplit
    /// 3種以上：四角マークを要素数で分割
    case square(count: Int)
}

extension Facility {
    /// この施設が該当するカテゴリ（主要の優先順でソート済み）。
    /// ドッグランは dogRun フィールド、他は名前・memo等の文面キーワードで判定する（設計メモ §6）。
    /// どれにも該当しない場合は「店・その他」を受け皿にする。
    var markerCategories: [FacilityCategory] {
        var result: [FacilityCategory] = []
        if isDogRun { result.append(.dogRun) }
        let text = [name, displayName, memo ?? "", shopsMemo ?? "", notes ?? ""]
            .joined(separator: " ")
        for category in [FacilityCategory.cafe, .lodging, .park, .shop] {
            if category.keywords.contains(where: { text.contains($0) }) {
                result.append(category)
            }
        }
        if result.isEmpty { result.append(.shop) }
        return result.sorted { $0.primaryPriority < $1.primaryPriority }
    }

    /// 主要カテゴリ（ドッグランがあればそれ、無ければ 宿泊＞カフェ＞公園＞店）。
    var primaryCategory: FacilityCategory {
        markerCategories.first ?? .shop
    }

    /// ピンの形（種類数で決まる）。
    var markerShape: FacilityMarkerShape {
        FacilityMarkerLayout.shape(forCategoryCount: markerCategories.count)
    }
}

extension UserPlaceKind {
    /// ユーザー追加場所のカテゴリ（単独ピンとして描く）。
    var facilityCategory: FacilityCategory {
        switch self {
        case .dogRun: return .dogRun
        case .dogCafe: return .cafe
        case .other: return .shop
        }
    }
}

/// マーカーの形と表示カテゴリの純粋ロジック（テストで固定する）。
enum FacilityMarkerLayout {
    static func shape(forCategoryCount count: Int) -> FacilityMarkerShape {
        switch count {
        case ...1: return .single
        case 2: return .twoSplit
        default: return .square(count: max(count, 3))
        }
    }

    /// 表示に使うカテゴリ。
    /// 2分割は上＝主要／下＝第2の2つまで。四角は全要素（3種以上）。
    static func displayCategories(from sorted: [FacilityCategory]) -> [FacilityCategory] {
        switch shape(forCategoryCount: sorted.count) {
        case .single: return Array(sorted.prefix(1))
        case .twoSplit: return Array(sorted.prefix(2))
        case .square: return sorted
        }
    }
}
