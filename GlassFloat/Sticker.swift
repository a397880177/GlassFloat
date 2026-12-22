import SwiftUI

/// 一张贴纸的数据：内容、大小倍率、独立坐标。
struct Sticker: Identifiable, Codable, Hashable {
    let id: UUID
    var content: String
    var scale: CGFloat   // 字体与贴纸大小倍率，0.6 ~ 1.6
    var posX: CGFloat    // 独立 X 坐标（相对屏幕顶部中央）
    var posY: CGFloat    // 独立 Y 坐标

    init(id: UUID = UUID(), content: String, scale: CGFloat = 1.0,
         posX: CGFloat = 0, posY: CGFloat = 130) {
        self.id = id
        self.content = content
        self.scale = scale
        self.posX = posX
        self.posY = posY
    }
}

/// 管理贴纸：可自由增删，数量不限，位置/内容/大小自动持久化。
final class StickerStore: ObservableObject {
    static let shared = StickerStore()

    @Published var stickers: [Sticker] {
        didSet { save() }
    }

    private let storageKey = "glassfloat_stickers_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([Sticker].self, from: data) {
            stickers = decoded
        } else {
            stickers = [
                Sticker(content: "贴纸 1 · 内容可任意修改", posX: -90, posY: 130),
                Sticker(content: "贴纸 2 · 随时回到 App 编辑", posX: -20, posY: 240),
                Sticker(content: "贴纸 3 · 浮在其他 App 上层", posX: 50, posY: 350)
            ]
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(stickers) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func addSticker() {
        stickers.append(Sticker(
            content: "新贴纸 \(stickers.count + 1) · 点这里编辑",
            posX: 0,
            posY: 130 + CGFloat(stickers.count % 5) * 110
        ))
    }

    func removeSticker(_ id: UUID) {
        guard stickers.count > 1 else { return }
        stickers.removeAll { $0.id == id }
    }
}
