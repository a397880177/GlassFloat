import AVFoundation
import AVKit
import Combine
import CoreMedia
import CoreVideo
import SwiftUI
import UIKit

/// 承载 AVSampleBufferDisplayLayer 的宿主视图。
/// 关键点：AVKit 只会为“真正挂在可见窗口视图层级里”的图层启动画中画，
/// 脱离视图层级的孤立 AVSampleBufferDisplayLayer 会让 isPictureInPicturePossible 一直为 false。
final class PiPHostView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var sampleBufferDisplayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }
}

/// 通过系统画中画（Picture-in-Picture）实现"悬浮在所有 App 上层"。
/// iOS 限制：一个 App 同一时间只能显示一个 PiP 窗口，因此多条内容合并渲染在一帧里。
final class PiPManager: NSObject, ObservableObject {
    static let shared = PiPManager()

    @Published private(set) var isPiPActive = false
    @Published var statusMessage = "尚未启动画中画"

    private let store = StickerStore.shared
    private let hostView = PiPHostView(frame: CGRect(x: 0, y: 0, width: 4, height: 4))
    private var displayLayer: AVSampleBufferDisplayLayer { hostView.sampleBufferDisplayLayer }
    private var pipController: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    private var frameTimer: Timer?
    private var frameCount: Int64 = 0
    private var wantsToStart = false
    private var startAttemptToken = 0
    private var cancellable: AnyCancellable?

    override init() {
        super.init()
        hostView.isUserInteractionEnabled = false
        hostView.backgroundColor = .clear
        hostView.clipsToBounds = true
        hostView.accessibilityElementsHidden = true
        displayLayer.videoGravity = .resizeAspect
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

        // 1. 必须先把 displayLayer 所在的宿主视图挂到可见窗口上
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
            controller.requiresLinearPlayback = true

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
        guard hostView.superview == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let windowScene = scene,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first
        else { return }

        // 放在窗口左下角，4x4 点的小块：必须在屏幕内且可见，但几乎不可察觉
        let side: CGFloat = 4
        let y = max(window.bounds.height - side, 0)
        hostView.frame = CGRect(x: 0, y: y, width: side, height: side)
        hostView.isHidden = false
        hostView.alpha = 1
        window.insertSubview(hostView, at: 0)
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
        return "图层已挂载=\(attached)，possible=\(possible)，音频类别=\(audio.category.rawValue)，音频会话活跃=\(audio.isActive)"
    }

    // MARK: - 帧渲染

    private func startFeedingFrames() {
        guard frameTimer == nil else { return }
        frameTimer = Timer.scheduledTimer(
            timeInterval: 0.5,
            target: self,
            selector: #selector(feedFrame),
            userInfo: nil,
            repeats: true
        )
        frameTimer?.tolerance = 0.1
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

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: CMTime(value: frameCount, timescale: 2),
            decodeTimeStamp: .invalid
        )
        frameCount += 1

        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        ) == noErr, let format = formatDescription else { return }

        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sample = sampleBuffer else { return }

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

        displayLayer.enqueue(sample)
        if displayLayer.status == .failed {
            displayLayer.flush()
        }
    }

    /// 把所有内容画成一张 640x360 的卡片帧（黑底白字，数量自适应，字体跟随系统动态字体）。
    private func makePixelBuffer(stickers: [Sticker]) -> CVPixelBuffer? {
        let width = 640
        let height = 360
        var buffer: CVPixelBuffer?
        let options: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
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

        // 黑色背景
        UIColor.black.setFill()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        // 系统动态字体基准字号（跟随手机「字体大小」设置）
        let dynamicBase = UIFont.preferredFont(forTextStyle: .body).pointSize
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(14, dynamicBase - 1), weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.7)
        ]
        NSString(string: "✦ GlassFloat · \(stickers.count) 项")
            .draw(at: CGPoint(x: 24, y: 16), withAttributes: titleAttributes)

        // 根据数量自适应卡片高度，最多显示 6 条（再多会太挤）
        let visible = Array(stickers.prefix(6))
        let top: CGFloat = 48
        let bottom: CGFloat = 16
        let gap: CGFloat = 10
        let availableHeight = CGFloat(height) - top - bottom
        let cardHeight = (availableHeight - gap * CGFloat(max(visible.count - 1, 0)))
            / CGFloat(max(visible.count, 1))

        for (index, sticker) in visible.enumerated() {
            let y = top + CGFloat(index) * (cardHeight + gap)
            let rect = CGRect(x: 20, y: y, width: CGFloat(width - 40), height: cardHeight)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 18)
            UIColor.black.withAlphaComponent(0.9).setFill()
            path.fill()
            UIColor.white.withAlphaComponent(0.25).setStroke()
            path.lineWidth = 1.5
            path.stroke()

            // 字号 = 系统动态字号 × 该条目的倍率，并限制在卡片高度内
            let fontSize = min(dynamicBase * sticker.scale, cardHeight * 0.62)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: max(11, fontSize), weight: .semibold),
                .foregroundColor: UIColor.white
            ]
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            var textAttributes = attributes
            textAttributes[.paragraphStyle] = paragraph
            NSString(string: sticker.content)
                .draw(in: rect.insetBy(dx: 18, dy: 6), withAttributes: textAttributes)
        }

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
            self.statusMessage = "已启动：\(self.store.stickers.count) 条内容合并在小窗中悬浮"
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
        // 画面由帧定时器持续刷新，无需响应播放/暂停控制
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        // 当作直播画面：无限时长
        CMTimeRange(start: .zero, duration: .positiveInfinity)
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
        completionHandler()
    }
}