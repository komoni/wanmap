import SwiftUI
import UIKit

/// 施設マーカーの描画（本人の確定仕様 2026-12-06、v5でOK／複合は生成画像へ差し替え 2026-12-06）。
/// - 1種：生成済みの単独ピン画像をそのまま使う
/// - 2種以上：ちゃぴ生成の1枚シートから切り出した複合ピン画像を使う
///   （2種＝通常ピンの2分割、3種以上＝四角マークを要素数で分割。枠は黒、中は白地、
///   シンボルはカテゴリ色＋細い黒線の枠）。コード描画は画像が読めない時のフォールバックとして残す
/// クラスタ表示は対象外（現状維持）。
struct FacilityMarkerView: View {
    /// 主要の優先順でソート済みのカテゴリ
    let categories: [FacilityCategory]

    var body: some View {
        let display = FacilityMarkerLayout.displayCategories(from: categories)
        switch FacilityMarkerLayout.shape(forCategoryCount: categories.count) {
        case .single:
            singlePin(display.first ?? .shop)
        case .twoSplit:
            compositePin(display, width: 36, height: 44) { twoSplitPin(display) }
        case .square:
            compositePin(display, width: 46, height: 46) { squarePin(display) }
        }
    }

    // MARK: - 単独ピン（生成画像）

    private func singlePin(_ category: FacilityCategory) -> some View {
        Group {
            if let image = Self.pinImage(for: category) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                // 画像が読めない時のフォールバック：カテゴリ色の円＋白シンボル
                ZStack {
                    Circle().fill(Color(hex: category.colorHex))
                    Image(systemName: category.symbolName)
                        .foregroundStyle(.white)
                        .font(.system(size: 16, weight: .bold))
                }
            }
        }
        .frame(width: 40, height: 40)
        .shadow(color: WanStyle.cocoa.opacity(0.28), radius: 2, x: 0, y: 1)
    }

    private static var pinImageCache: [String: UIImage] = [:]

    static func pinImage(for category: FacilityCategory) -> UIImage? {
        let name = category.pinResourceName
        if let cached = pinImageCache[name] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        pinImageCache[name] = image
        return image
    }

    // MARK: - 複合ピン（生成画像。読めない時はコード描画へフォールバック）

    private func compositePin<Fallback: View>(
        _ display: [FacilityCategory], width: CGFloat, height: CGFloat,
        @ViewBuilder fallback: () -> Fallback
    ) -> some View {
        Group {
            if let name = FacilityMarkerLayout.compositePinResourceName(for: display),
               let image = Self.compositeImage(named: name) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: width, height: height)
                    .shadow(color: WanStyle.cocoa.opacity(0.28), radius: 2, x: 0, y: 1)
            } else {
                fallback()
            }
        }
    }

    private static var compositeImageCache: [String: UIImage] = [:]

    static func compositeImage(named name: String) -> UIImage? {
        if let cached = compositeImageCache[name] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        compositeImageCache[name] = image
        return image
    }

    // MARK: - 複合ピン（コード側で組み立て）

    private func twoSplitPin(_ display: [FacilityCategory]) -> some View {
        ZStack {
            TeardropShape()
                .fill(Color.white)
            TeardropShape()
                .stroke(Color.black, lineWidth: 2)
            VStack(spacing: 0) {
                symbol(display.first ?? .shop, size: 17)
                    .frame(height: 24)
                Rectangle()
                    .fill(Color.black)
                    .frame(height: 1.5)
                    .padding(.horizontal, 5)
                symbol(display.count > 1 ? display[1] : .shop, size: 12)
                    .frame(height: 15)
                Spacer(minLength: 6)
            }
            .padding(.top, 3)
        }
        .frame(width: 36, height: 44)
        .shadow(color: WanStyle.cocoa.opacity(0.28), radius: 2, x: 0, y: 1)
    }

    private func squarePin(_ display: [FacilityCategory]) -> some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white)
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.black, lineWidth: 2)
                squareCells(display)
            }
            .frame(width: 46, height: 40)
            // 下の小さな尖端（四角マークの地点指示）
            Rectangle()
                .fill(Color.white)
                .frame(width: 10, height: 10)
                .overlay(
                    Rectangle().stroke(Color.black, lineWidth: 2)
                )
                .rotationEffect(.degrees(45))
                .offset(y: -6)
                .zIndex(-1)
        }
        .frame(width: 46, height: 48)
        .shadow(color: WanStyle.cocoa.opacity(0.28), radius: 2, x: 0, y: 1)
    }

    /// 四角マークの分割セル。3種＝上1＋下2、4種＝2×2、5種＝上2＋下3。
    private func squareCells(_ display: [FacilityCategory]) -> some View {
        let rows: [[FacilityCategory]] = switch display.count {
        case 3: [[display[0]], [display[1], display[2]]]
        case 4: [[display[0], display[1]], [display[2], display[3]]]
        case 5: [[display[0], display[1]], [display[2], display[3], display[4]]]
        default: [display]
        }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                if rowIndex > 0 {
                    Rectangle().fill(Color.black).frame(height: 1.5)
                }
                HStack(spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { colIndex, category in
                        if colIndex > 0 {
                            Rectangle().fill(Color.black).frame(width: 1.5)
                        }
                        symbol(category, size: 13)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(3)
    }

    // MARK: - シンボル（カテゴリ色＋細い黒線の枠）

    private func symbol(_ category: FacilityCategory, size: CGFloat) -> some View {
        ZStack {
            // 黒を少し大きく後ろに置き、細い黒線の枠として見せる
            Image(systemName: category.symbolName)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Color.black)
                .scaleEffect(1.22)
            Image(systemName: category.symbolName)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Color(hex: category.colorHex))
            if category.hasPawBadge {
                // 宿泊＝家＋肉球／店＝買い物袋＋肉球：右下に小さな肉球を重ねる
                Image(systemName: "pawprint.fill")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(Color(hex: category.colorHex))
                    .background(Circle().fill(Color.white).frame(width: size * 0.55, height: size * 0.55))
                    .offset(x: size * 0.55, y: size * 0.5)
            }
        }
    }
}

/// しずく型（上が丸く下が尖る）。ベジェ曲線だけで組み、弧の向きに依存しない。
struct TeardropShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cx = rect.midX
        let tip = CGPoint(x: cx, y: rect.maxY)
        let top = CGPoint(x: cx, y: rect.minY)
        path.move(to: tip)
        path.addCurve(
            to: top,
            control1: CGPoint(x: rect.maxX, y: rect.maxY * 0.74),
            control2: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.16)
        )
        path.addCurve(
            to: tip,
            control1: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.16),
            control2: CGPoint(x: rect.minX, y: rect.maxY * 0.74)
        )
        path.closeSubpath()
        return path
    }
}
