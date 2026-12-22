# GlassFloat — 多张可改内容的悬浮贴纸（iOS / iPhone 7 兼容）

**3 张（可扩展）内容可任意修改的悬浮贴纸**，iOS 真机可用，兼容 iPhone 7（iOS 15）。

## 两种"多浮窗"形态

| 场景 | 效果 | 数量 |
|------|------|------|
| **App 内** | 3 个真正独立的毛玻璃浮窗，各自可拖动、单独开关/关闭 | 3 个独立窗口 |
| **跨 App（画中画）** | 3 张贴纸合并渲染进同一个小窗，浮在所有 App / 主屏幕上层 | 1 个窗口（内含 3 张） |

> **为什么跨 App 只有 1 个？** iOS 规定：一个 App 同一时间只能显示一个画中画窗口，无法同时开 3 个 PiP。所以跨 App 时把 3 张贴纸叠在一张卡片里显示。App 内则没有这个限制，3 个浮窗完全独立。

## 先确认：iPhone 7 能用吗？

| iPhone 7 系统版本 | 跨 App 悬浮 |
|-------------------|------------|
| iOS 15 / 15.8（iPhone 7 最高可升到 15.8） | ✅ 可以 |
| iOS 14 或更低 | ❌ 不行，需先升级到 iOS 15（不越狱无其他办法） |

查看：设置 → 通用 → 关于本机 → iOS 版本。

## 关于"贴纸"形态的说明

iOS 不允许普通 App 把透明、任意形状的自定义窗口浮在其他 App 之上。跨 App 悬浮只能通过系统画中画（PiP）：

- ✅ 浮在任意 App / 主屏幕上层，可拖动位置
- ✅ 内容随时可改（回 App 编辑，小窗下一帧自动刷新）
- ✅ 3 张贴纸用不同颜色圆点区分，垂直排列在一张卡片里
- ❌ 不能透明、不能自由改窗口大小形状（系统固定）
- ❌ 不能在小窗里直接打字，点按会展开回 App
- ❌ 必须真机运行，模拟器不支持画中画

## 运行步骤

1. **Xcode 15+** 打开 `GlassFloat.xcodeproj`（部署目标 iOS 15.0，兼容 iPhone 7）。
2. Target `GlassFloat` → **Signing & Capabilities**：选 Development Team（免费 Apple ID 即可），改 Bundle Identifier 为唯一值。
3. 连 iPhone 7 真机 → ⌘R。首次安装需在 iPhone 上 **设置 → 通用 → VPN 与设备管理** 信任证书。
4. 使用：
   - 在「贴纸内容」区域改任意一张的文字；
   - 打开「App 内独立浮窗」的 3 个开关，得到 3 个可拖动浮窗；
   - 点「启动画中画悬浮」后回主屏幕，3 张贴纸合并浮在最上层。

> `Info.plist` 里的 `UIBackgroundModes = audio` 是画中画启动的必要条件，不要删。

## 项目结构

```
GlassFloat/
├── GlassFloat.xcodeproj/project.pbxproj   # Xcode 工程（iOS 15+）
└── GlassFloat/
    ├── GlassFloatApp.swift   # App 入口
    ├── Sticker.swift         # 贴纸数据模型（3 张，可增删）+ 颜色扩展
    ├── ContentView.swift     # 编辑 3 张内容 + 3 个独立浮窗开关
    ├── FloatingPanel.swift   # 单个毛玻璃浮窗（可拖动）
    ├── PiPManager.swift      # 画中画：把 3 张贴纸渲染成一张卡片帧
    ├── Info.plist            # 后台模式配置
    └── Assets.xcassets/      # 图标与主题色
```

## 常见问题

**Q：想改成 5 张或更多贴纸？**
在 `Sticker.swift` 的 `StickerStore.shared` 数组里增删 `Sticker(...)` 即可，App 内浮窗会自动跟着多/少。跨 App 小窗目前最多渲染前 3 张（`PiPManager` 里的 `prefix(3)`），空间有限，可自行调整布局。

**Q：改了内容但小窗没变？**
小窗内容由 `PiPManager` 监听 `StickerStore` 变化自动刷新；若 App 退到后台被系统暂停，回到前台后会恢复刷新。

**Q：想显示时间、电量等实时数据？**
用定时器周期性更新对应 `Sticker.content`，小窗会跟着渲染下一帧。

## 许可

自由使用，随意修改。
