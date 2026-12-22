import SwiftUI

/// 黑底白字的毛玻璃悬浮贴纸，可拖动到任意坐标、可关闭。字体跟随系统动态字体。
struct FloatingPanel: View {
    let sticker: Sticker
    @Binding var position: CGPoint
    let onClose: () -> Void

    @GestureState private var dragOffset = CGSize.zero

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("贴纸")
                    .font(.headline)
                    .foregroundColor(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭贴纸")
            }

            Text(sticker.content)
                // 系统动态字体（跟随手机「字体大小」设置），再乘以每张贴纸的倍率
                .font(.system(size: 17 * sticker.scale, weight: .semibold))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 260 * sticker.scale, alignment: .leading)
        .background(
            Color.black.opacity(0.85),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.25), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 16, x: 0, y: 8)
        .offset(
            x: position.x + dragOffset.width,
            y: position.y + dragOffset.height
        )
        .gesture(
            DragGesture()
                .updating($dragOffset) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    // 拖动结束时把最终坐标写回，自动持久化
                    position.x += value.translation.width
                    position.y += value.translation.height
                }
        )
        .zIndex(999)
        .padding(.horizontal, 16)
    }
}
