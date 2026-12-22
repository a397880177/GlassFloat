import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var pip: PiPManager
    @ObservedObject private var store = StickerStore.shared
    @State private var visibleIDs: Set<UUID> = []

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 28) {
                    hero
                    editorSection
                    inAppCard
                    pipCard
                    if !pip.isSupported {
                        Text("当前设备或系统版本不支持画中画，App 内独立浮窗仍可正常使用。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 40)
                }
                .padding(24)
            }
            .navigationBarTitle("GlassFloat", displayMode: .inline)
            .overlay(alignment: .top) {
                StickerOverlay(
                    store: store,
                    indices: visibleStickerIndices,
                    visibleIDs: $visibleIDs
                )
            }
        }
    }

    private var visibleStickerIndices: [Int] {
        store.stickers.indices.filter { visibleIDs.contains(store.stickers[$0].id) }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("悬浮窗 · 自由增删", systemImage: "sparkles.rectangle.stack")
                .font(.largeTitle.bold())
            Text("黑底白字，字体跟随手机。可任意增删改内容、调整大小。App 内每条内容独立浮窗；跨 App 时合并进画中画小窗。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var editorSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("内容 · 可增删改")
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation { store.addSticker() }
                } label: {
                    Label("添加", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }

            ForEach($store.stickers) { $sticker in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        TextEditor(text: $sticker.content)
                            .frame(height: 60)
                            .padding(8)
                            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundColor(.white)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.25), lineWidth: 1)
                            }
                        Button {
                            withAnimation { store.removeSticker(sticker.id) }
                        } label: {
                            Image(systemName: "trash.circle.fill")
                                .foregroundStyle(.red)
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                        .disabled(store.stickers.count <= 1)
                    }

                    HStack(spacing: 10) {
                        Text("大小")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $sticker.scale, in: 0.6...1.6, step: 0.05)
                        Text("\(Int(sticker.scale * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var inAppCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("App 内独立浮窗", systemImage: "rectangle.on.rectangle")
                .font(.headline)
            Text("每条内容可单独开关、独立拖动，数量不限。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(store.stickers.indices, id: \.self) { index in
                Toggle(isOn: stickerToggleBinding(for: store.stickers[index])) {
                    Text("内容 \(index + 1)")
                }
                .toggleStyle(.switch)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func stickerToggleBinding(for sticker: Sticker) -> Binding<Bool> {
        Binding(
            get: { visibleIDs.contains(sticker.id) },
            set: { on in
                withAnimation(.spring(response: 0.3)) {
                    if on {
                        visibleIDs.insert(sticker.id)
                    } else {
                        visibleIDs.remove(sticker.id)
                    }
                }
            }
        )
    }

    private var pipCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("跨 App 悬浮（画中画）", systemImage: "pip")
                .font(.headline)
            Text("iOS 同一时间只允许一个画中画窗口：多条内容会按各自拖动好的位置分开显示在同一个画中画布里，浮在其他 App / 主屏幕上层。编辑内容、拖动位置或调整大小后小窗自动刷新（最多显示前 6 条）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    pip.start()
                } label: {
                    Label(pip.isPiPActive ? "重新启动" : "启动画中画悬浮", systemImage: "pip.enter")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!pip.isSupported)

                Button {
                    pip.stop()
                } label: {
                    Label("关闭", systemImage: "pip.exit")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!pip.isPiPActive)
            }
            Text(pip.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// 叠放在页面顶部的 App 内独立浮窗层。
private struct StickerOverlay: View {
    @ObservedObject var store: StickerStore
    let indices: [Int]
    @Binding var visibleIDs: Set<UUID>

    var body: some View {
        ForEach(indices, id: \.self) { index in
            StickerOverlayPanel(
                sticker: store.stickers[index],
                index: index,
                store: store,
                visibleIDs: $visibleIDs
            )
        }
    }
}

/// 单张可拖动浮窗及其位置/关闭绑定。
private struct StickerOverlayPanel: View {
    let sticker: Sticker
    let index: Int
    @ObservedObject var store: StickerStore
    @Binding var visibleIDs: Set<UUID>

    var body: some View {
        FloatingPanel(
            sticker: sticker,
            position: Binding(
                get: { CGPoint(x: sticker.posX, y: sticker.posY) },
                set: { point in
                    store.stickers[index].posX = point.x
                    store.stickers[index].posY = point.y
                }
            )
        ) {
            withAnimation(.spring(response: 0.3)) {
                _ = visibleIDs.remove(sticker.id)
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

#Preview {
    ContentView()
        .environmentObject(PiPManager.shared)
}
