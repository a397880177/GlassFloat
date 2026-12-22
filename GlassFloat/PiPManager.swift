import AVFoundation
import AVKit
import Combine
import CoreMedia
import CoreVideo
import ObjectiveC
import QuartzCore
import SwiftUI
import UIKit

/// 通过系统画中画（Picture-in-Picture）实现"悬浮在所有 App 上层"。
/// iOS 限制：一个 App 同一时间只能显示一个 PiP 窗口，因此把多条内容按各自坐标分开渲染在同一帧画布里。
final class PiPManager: NSObject, ObservableObject {
    static let shared = PiPManager()

    @Published private(set) var isPiPActive = false
    @Published var statusMessage = "尚未启动画中画"

    private let store = StickerStore.shared
    /// 承载 AVSampleBufferDisplayLayer 的透明宿主视图：必须挂在可见窗口的视图层级里，
    /// 且图层尺寸与窗口一致（参考 UIPiPView 的做法，alpha=0 不影响画中画取帧）。
    private let hostView = UIView()
    private let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    private var frameTimer: Timer?
    private var wantsToStart = false
    private var startAttemptToken = 0
    private var cancellable: AnyCancellable?

    override init() {
        super.init()
        hostView.isUserInteractionEnabled = false
        hostView.backgroundColor = .clear
        hostView.alpha = 0
        hostView.clipsToBounds = true
        hostView.accessibilityElementsHidden = true
        displayLayer.videoGravity = .resizeAspect
        hostView.layer.addSublayer(displayLayer)
        // 任意内容变化 → 立刻重新渲染下一帧
        cancellable = store.$stickers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.renderFrame()
            }
    }

    var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    // MARK: - 生命周期

    func start() {
        guard isSupported else {
            statusMessage = "此设备或系统版本不支持画中画"
            return
        }

        // 1. 先把图层宿主挂到可见窗口上（全窗口尺寸、透明、不可交互）
        attachHostView()

        // 2. 配置音频会话（playback + moviePlayback），失败时如实显示原因
        configureAudioSession()

        // 3. 创建画中画控制器
        if pipController == nil {
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer,
                playbackDelegate: self
            )
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = self
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            // 隐藏播放/暂停、快进快退、进度条等播放器控件，只保留关闭/返回窗口按钮，
            // 让画中画呈现为干净的悬浮内容小窗，而不是视频播放器。
            applyHiddenControlsStyle(to: controller)

            observation = controller.observe(
                \.isPictureInPicturePossible,
                options: [.initial, .new]
            ) { [weak self] controller, _ in
                guard let self else { return }
                if controller.isPictureInPicturePossible && self.wantsToStart {
                    self.tryStartIfPossible()
                }
            }
            pipController = controller
        }

        guard let controller = pipController else { return }
        if controller.isPictureInPictureActive {
            statusMessage = "画中画已在运行"
            return
        }

        renderFrame()
        startFeedingFrames()
        wantsToStart = true
        startAttemptToken += 1
        let token = startAttemptToken
        statusMessage = controller.isPictureInPicturePossible ? "正在启动画中画…" : "正在准备画中画…"

        // 4. 排一层“阶梯式重试”：图层挂载/首帧渲染完成前 possible 可能短暂为 false
        let delays: [Double] = [0.3, 0.8, 1.5, 2.5, 4.0, 6.0]
        for (index, delay) in delays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wantsToStart, self.startAttemptToken == token else { return }
                guard let controller = self.pipController, !controller.isPictureInPictureActive else { return }
                if controller.isPictureInPicturePossible || index == delays.count - 1 {
                    controller.startPictureInPicture()
                }
            }
        }

        // 5. 兜底超时：带诊断信息，避免无意义的猜测提示
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.wantsToStart, self.startAttemptToken == token else { return }
            self.wantsToStart = false
            self.stopFeedingFrames()
            self.statusMessage = "启动超时：画中画未进入（\(self.diagnosticSummary())）"
        }
    }

    func stop() {
        wantsToStart = false
        startAttemptToken += 1
        stopFeedingFrames()
        if let controller = pipController, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        }
        statusMessage = "画中画已关闭"
    }

    // MARK: - 启动辅助

    private func attachHostView() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let windowScene = scene,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first
        else { return }

        if hostView.superview !== window {
            hostView.removeFromSuperview()
            window.insertSubview(hostView, at: 0)
        }
        hostView.frame = window.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = hostView.bounds
        CATransaction.commit()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            statusMessage = "音频会话配置失败：\(error.localizedDescription)"
        }
    }

    /// 通过 AVKit 已有的 controlsStyle 属性隐藏播放/暂停、快进快退、进度条等播放控件。
    /// 仅当 setter 或实例变量确实存在时才写入，避免在未知系统版本上因 KVC 未定义键而崩溃。
    private func applyHiddenControlsStyle(to controller: AVPictureInPictureController) {
        let key = "controlsStyle"
        let setter = NSSelectorFromString("setControlsStyle:")
        if controller.responds(to: setter) {
            controller.setValue(1, forKey: key)
            return
        }
        // KVC 也可以直接访问 _controlsStyle 实例变量
        var cls: AnyClass? = type(of: controller)
        while let current = cls {
            var count: UInt32 = 0
            if let ivars = class_copyIvarList(current, &count) {
                var found = false
                for i in 0..<Int(count) {
                    if let cName = ivar_getName(ivars[i]) {
                        let name = String(cString: cName)
                        if name == "_controlsStyle" || name == "controlsStyle" {
                            found = true
                            break
                        }
                    }
                }
                free(ivars)
                if found {
                    controller.setValue(1, forKey: key)
                    return
                }
            }
            cls = class_getSuperclass(current)
        }
    }

    private func tryStartIfPossible() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsToStart,
                  let controller = self.pipController,
                  !controller.isPictureInPictureActive else { return }
            if controller.isPictureInPicturePossible {
                controller.startPictureInPicture()
            }
        }
    }

    private func diagnosticSummary() -> String {
        let audio = AVAudioSession.sharedInstance()
        let attached = hostView.superview != nil
        let possible = pipController?.isPictureInPicturePossible ?? false
        let layerStatus = displayLayer.status == .failed ? "failed" : (displayLayer.status == .rendering ? "rendering" : "ready")
        return "图层已挂载=\(attached)，possible=\(possible)，图层状态=\(layerStatus)，音频类别=\(audio.category.rawValue)"
    }

    // MARK: - 帧渲染

    private func startFeedingFrames() {
        guard frameTimer == nil else { return }
        // 加入 .common 模式：拖动/滚动等跟踪状态下也持续补帧，静态内容刷新不中断
        let timer = Timer(
            timeInterval: 0.5,
            target: self,
            selector: #selector(feedFrame),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopFeedingFrames() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    @objc private func feedFrame() {
        renderFrame()
    }

    private func renderFrame() {
        guard let pixelBuffer = makePixelBuffer(stickers: store.stickers) else { return }

        // 关键：时间戳用当前媒体时间（与图层默认的 mach_absolute_time 时间线一致），
        // 不能从 0 开始累加，否则帧会被安排在“过去”而不显示。
        let now = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 60)
        let timing = CMSampleTimingInfo(
            duration: CMTime(seconds: 1, preferredTimescale: 60),
            presentationTimeStamp: now,
            decodeTimeStamp: now
        )

        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        ) == noErr, let format = formatDescription else { return }

        guard let sample = try? CMSampleBuffer(
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: timing
        ) else { return }

        // 标记立即显示，避免首帧因时间戳调度延迟导致 possible 迟迟不置位
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.enqueue(sample)
    }

    /// 把所有内容画成一张 640x360 的卡片帧（黑底白字，数量自适应，字体跟随系统动态字体）。
    /// 文字/圆角卡片必须用 UIKit 的 UIGraphicsImageRenderer 绘制（它会把绘图文境设为当前上下文）；
    /// 直接在裸 CGContext 上调用 NSString.draw / UIBezierPath.fill 会因为当前 UIKit 上下文为空而静默不画，只剩黑底。
    private func makePixelBuffer(stickers: [Sticker]) -> CVPixelBuffer? {
        let width = 640
        let height = 360
        let size = CGSize(width: width, height: height)

        let renderFormat = UIGraphicsImageRendererFormat()
        renderFormat.scale = 1
        renderFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: renderFormat)
        let image = renderer.image { renderContext in
            let cg = renderContext.cgContext
            UIColor.black.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // 系统动态字体基准字号（跟随手机「字体大小」设置）
            let dynamicBase = UIFont.preferredFont(forTextStyle: .body).pointSize
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: max(14, dynamicBase - 1), weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.7)
            ]
            NSString(string: "✦ GlassFloat · \(stickers.count) 条内容")
                .draw(at: CGPoint(x: 24, y: 16), withAttributes: titleAttributes)

            // iOS 系统同一时刻只允许一个画中画窗口，无法创建多个系统级 PiP；
            // 因此在一个 PiP 画布里按每条内容各自的 (posX, posY) 独立坐标分开摆放卡片，
            // 把 App 内拖动好的相对位置原样映射进来，而不是把内容堆成一张居中列表。
            let visible = Array(stickers.prefix(6))
            let phoneWidth: CGFloat = 390
            let posScaleX: CGFloat = 0.62
            let posScaleY: CGFloat = 0.40
            let cardWidth: CGFloat = 190
            let cardHeight: CGFloat = 78
            let margin: CGFloat = 8

            for sticker in visible {
                let scaledWidth = min(max(cardWidth * sticker.scale, 120), 300)
                let scaledHeight = min(max(cardHeight * sticker.scale, 58), 104)
                // App 内 posX 是相对屏幕顶部中央的偏移，posY 是距屏幕顶部的距离
                var centerX = CGFloat(width) / 2 + sticker.posX * posScaleX
                var topY = 46 + (sticker.posY - 130) * posScaleY
                centerX = min(max(centerX, margin + scaledWidth / 2), CGFloat(width) - margin - scaledWidth / 2)
                topY = min(max(topY, 38), CGFloat(height) - margin - scaledHeight)
                let rect = CGRect(
                    x: centerX - scaledWidth / 2,
                    y: topY,
                    width: scaledWidth,
                    height: scaledHeight
                )

                let path = UIBezierPath(roundedRect: rect, cornerRadius: 14)
                UIColor.black.withAlphaComponent(0.92).setFill()
                path.fill()
                UIColor.white.withAlphaComponent(0.3).setStroke()
                path.lineWidth = 1.5
                path.stroke()

                // 字号 = 系统动态字号 × 该条目的倍率，并限制在卡片高度内
                let fontSize = min(dynamicBase * sticker.scale * 0.9, scaledHeight * 0.5)
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                let textAttributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: max(12, fontSize), weight: .semibold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph
                ]
                NSString(string: sticker.content)
                    .draw(in: rect.insetBy(dx: 14, dy: 8), withAttributes: textAttributes)
            }
        }

        guard let cgImage = image.cgImage else { return nil }

        var buffer: CVPixelBuffer?
        // 关键：必须带 kCVPixelBufferIOSurfacePropertiesKey，否则画中画窗口只显示灰色占位
        let options: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            options as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }

        // 把带文字的 CGImage 画进像素缓冲（位图上下文直接绘制，无需翻转）
        context.draw(cgImage, in: CGRect(origin: .zero, size: size))
        return pixelBuffer
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PiPManager: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        wantsToStart = false
        DispatchQueue.main.async { self.statusMessage = "画中画正在启动…" }
    }

    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        wantsToStart = false
        DispatchQueue.main.async {
            self.isPiPActive = true
            self.statusMessage = "已启动：\(self.store.stickers.count) 条内容按各自位置分开显示在画中画小窗"
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        wantsToStart = false
        stopFeedingFrames()
        let ns = error as NSError
        let reason = ns.localizedFailureReason ?? ""
        DispatchQueue.main.async {
            var text = "启动失败：\(ns.localizedDescription)（\(ns.domain) \(ns.code)）"
            if !reason.isEmpty { text += " \(reason)" }
            self.statusMessage = text
        }
    }

    func pictureInPictureControllerWillStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        DispatchQueue.main.async { self.statusMessage = "画中画正在关闭…" }
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        stopFeedingFrames()
        DispatchQueue.main.async {
            self.isPiPActive = false
            self.statusMessage = "画中画已关闭"
        }
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension PiPManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        // 忽略播放/暂停状态：内容由帧定时器持续刷新，不因系统播放状态而停更
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        // 用有限的超长时间线（24 小时）代替 .positiveInfinity：
        // 无限时长会被系统判定为“直播”，出现“直播”角标；有限时长则是普通内容样式。
        CMTimeRange(start: .zero, duration: CMTime(value: 3600 * 24, timescale: 1))
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        // 小窗尺寸变化时无需额外处理（画面由帧定时器持续刷新）
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping @Sendable () -> Void
    ) {
        // 不做任何跳转；立即回调完成，避免系统等待
        completionHandler()
    }
}