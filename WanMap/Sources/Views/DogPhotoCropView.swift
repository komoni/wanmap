import SwiftUI
import UIKit

/// 犬の写真の正方形切り抜き（写真チップ、2026-12-01）。
/// 選んだ写真をドラッグとピンチで位置・拡大を決め、円のガイドに合わせて
/// 切り抜く。確定時は切り抜き範囲（元の画像のポイント座標）を返すだけで、
/// 実際の加工（256px JPEG 化）は DogPhotoProcessor が担う。
struct DogPhotoCropView: View {
    let image: UIImage
    /// 確定：切り抜き範囲（image.size のポイント座標系の正方形）
    let onConfirm: (CGRect) -> Void
    let onCancel: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height) - 32
                ZStack {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: displayedSize(side: side).width,
                               height: displayedSize(side: side).height)
                        .offset(offset)
                        .gesture(dragGesture(side: side))
                        .simultaneousGesture(magnifyGesture(side: side))
                    // 円のガイド（チップは丸く表示されるため、残る範囲を示す）
                    Circle()
                        .stroke(Color.white.opacity(0.9), lineWidth: 2)
                        .frame(width: side, height: side)
                        .allowsHitTesting(false)
                    Rectangle()
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
                        .frame(width: side, height: side)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { lastSide = side }
                .onChange(of: side) { _, newValue in lastSide = newValue }
            }
            .navigationTitle("写真の位置を調整")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("この写真にする") {
                        onConfirm(cropRect(side: lastSide))
                    }
                    .bold()
                }
            }
        }
    }

    /// 直近に描画した正方形の一辺（確定時の換算に使う）
    @State private var lastSide: CGFloat = 0

    /// 画像を正方形いっぱいに覆う基本倍率（短辺が side に一致する倍率）
    private func fillScale(side: CGFloat) -> CGFloat {
        guard image.size.width > 0, image.size.height > 0 else { return 1 }
        return side / min(image.size.width, image.size.height)
    }

    private func displayedSize(side: CGFloat) -> CGSize {
        let scale = fillScale(side: side) * zoom
        return CGSize(width: image.size.width * scale,
                      height: image.size.height * scale)
    }

    /// はみ出しを抑えたオフセット（画像が常に正方形を覆う範囲に収める）
    private func clamped(_ value: CGSize, side: CGFloat) -> CGSize {
        let size = displayedSize(side: side)
        let maxX = max(0, (size.width - side) / 2)
        let maxY = max(0, (size.height - side) / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX),
                      height: min(max(value.height, -maxY), maxY))
    }

    private func dragGesture(side: CGFloat) -> some Gesture {
        DragGesture()
            .onChanged { value in
                lastSide = side
                offset = clamped(CGSize(width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height),
                                 side: side)
            }
            .onEnded { _ in lastOffset = offset }
    }

    private func magnifyGesture(side: CGFloat) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                lastSide = side
                zoom = min(max(lastZoom * value.magnification, 1), 5)
                offset = clamped(offset, side: side)
            }
            .onEnded { _ in
                lastZoom = zoom
                lastOffset = offset
            }
    }

    /// 現在の表示状態から、元の画像のポイント座標での切り抜き正方形を逆算する
    private func cropRect(side: CGFloat) -> CGRect {
        let scale = fillScale(side: side) * zoom
        guard scale > 0, side > 0 else {
            let short = min(image.size.width, image.size.height)
            return CGRect(x: (image.size.width - short) / 2,
                          y: (image.size.height - short) / 2,
                          width: short, height: short)
        }
        let size = displayedSize(side: side)
        let originX = (size.width - side) / 2 - offset.width
        let originY = (size.height - side) / 2 - offset.height
        return CGRect(x: originX / scale, y: originY / scale,
                      width: side / scale, height: side / scale)
    }
}
