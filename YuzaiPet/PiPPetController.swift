import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import SwiftUI
import UIKit

/// Live Picture-in-Picture (PiP) floating companion controller using AVPictureInPictureController
/// + AVSampleBufferDisplayLayer with IOSurface-backed CVPixelBuffers (required by SpringBoard PiP).
@MainActor
final class PiPPetController: NSObject, ObservableObject {
    @Published var isPiPActive: Bool = false
    @Published var isPiPPossible: Bool = false
    @Published var isPiPSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    @Published var lastError: String? = nil

    let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var possibleObserver: NSKeyValueObservation?
    private var renderTimer: Timer?
    private var frameTick: Double = 0
    private var isLayerAttached = false

    // Live state read on each rendered PiP frame
    var currentState: PetAnimState = .idle
    var petName: String = "鱼嘟嘟"
    var subtitleText: String = "点恢复键跟我对话"
    var isDark: Bool = false

    var onRestoreForChat: (() -> Void)?
    var onPiPPlayPauseTapped: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        configureTimebase()
    }

    private func configureTimebase() {
        var tb: CMTimebase?
        if CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &tb
        ) == noErr, let timebase = tb {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(timebase, rate: 1.0)
            displayLayer.controlTimebase = timebase
        }
    }

    /// Called once `displayLayer` is actually attached to a visible on-screen UIView in the key window.
    func attachToWindowIfNeeded() {
        guard !isLayerAttached else { return }
        isLayerAttached = true
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        prepareAudioSessionForPiP()
        enqueueFrame()

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let ctrl = AVPictureInPictureController(contentSource: contentSource)
        ctrl.delegate = self
        ctrl.canStartPictureInPictureAutomaticallyFromInline = true
        pipController = ctrl

        possibleObserver = ctrl.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let possible = controller.isPictureInPicturePossible
            Task { @MainActor in
                self?.isPiPPossible = possible
            }
        }
        startRenderLoop()
    }

    func setAutoPiP(_ enabled: Bool) {
        pipController?.canStartPictureInPictureAutomaticallyFromInline = enabled
    }

    func togglePiP() {
        attachToWindowIfNeeded()
        guard let ctrl = pipController else {
            onStatusMessage?("当前设备暂不支持系统画中画")
            return
        }
        if ctrl.isPictureInPictureActive {
            ctrl.stopPictureInPicture()
        } else {
            startPiP()
        }
    }

    func startPiP() {
        attachToWindowIfNeeded()
        guard let ctrl = pipController else {
            onStatusMessage?("画中画控制器尚未就绪")
            return
        }
        guard !ctrl.isPictureInPictureActive else { return }

        prepareAudioSessionForPiP()
        enqueueFrame()
        ctrl.invalidatePlaybackState()

        if ctrl.isPictureInPicturePossible {
            ctrl.startPictureInPicture()
        } else {
            // Feed a few fresh frames and retry briefly after SpringBoard registers the visible layer
            Task {
                for _ in 0..<6 {
                    enqueueFrame()
                    ctrl.invalidatePlaybackState()
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    if ctrl.isPictureInPicturePossible {
                        ctrl.startPictureInPicture()
                        return
                    }
                }
                ctrl.startPictureInPicture()
                if !ctrl.isPictureInPictureActive {
                    self.lastError = "系统未弹出画中画，请检查 iPad 设置 → 通用 → 画中画 是否已开启"
                    self.onStatusMessage?(self.lastError!)
                }
            }
        }
    }

    func stopPiP() {
        pipController?.stopPictureInPicture()
    }

    /// CRITICAL iOS rule: AVAudioSession MUST use `.playback` WITHOUT `.mixWithOthers`,
    /// otherwise SpringBoard refuses to start or immediately dismisses Picture-in-Picture.
    private func prepareAudioSessionForPiP() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            lastError = "音频会话准备失败：\(error.localizedDescription)"
        }
    }

    private func startRenderLoop() {
        renderTimer?.invalidate()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.frameTick += 1.0 / 15.0
                if self.isPiPActive || Int(self.frameTick * 15) % 5 == 0 {
                    self.enqueueFrame()
                }
            }
        }
        if let t = renderTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    private func enqueueFrame() {
        if displayLayer.status == .failed {
            displayLayer.flush()
            configureTimebase()
        }
        guard let pixelBuffer = renderPetPixelBuffer(width: 480, height: 320, t: frameTick) else { return }
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let desc = formatDesc else { return }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 15),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sb = sampleBuffer else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        displayLayer.enqueue(sb)
    }

    /// Renders Yududu + live subtitle card into an IOSurface-backed BGRA CVPixelBuffer
    /// (kCVPixelBufferIOSurfacePropertiesKey is mandatory for cross-process SpringBoard PiP!).
    private func renderPetPixelBuffer(width: Int, height: Int, t: Double) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: base, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: bpr, space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let bgColors: [CGColor] = isDark
            ? [UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1).cgColor, UIColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1).cgColor]
            : [UIColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 1).cgColor, UIColor(red: 0.85, green: 0.92, blue: 0.98, alpha: 1).cgColor]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }

        let bobY: CGFloat
        let tilt: CGFloat
        switch currentState {
        case .happy:
            bobY = -abs(CGFloat(sin(t * 6.5))) * 16
            tilt = CGFloat(sin(t * 6.5)) * 0.08
        case .music:
            bobY = CGFloat(sin(t * 4.2)) * 5
            tilt = CGFloat(sin(t * 4.2)) * 0.12
        case .walk:
            bobY = -abs(CGFloat(sin(t * 5.2))) * 8
            tilt = CGFloat(sin(t * 5.2)) * 0.06
        case .talk:
            bobY = CGFloat(sin(t * 7.0)) * 4
            tilt = 0
        case .sleep:
            bobY = CGFloat(sin(t * 1.8)) * 3
            tilt = -0.05
        case .idle:
            bobY = CGFloat(sin(t * 2.6)) * 6
            tilt = CGFloat(sin(t * 1.4)) * 0.03
        }

        ctx.saveGState()
        ctx.translateBy(x: 118, y: 168 + bobY)
        ctx.rotate(by: tilt)
        Self.drawYududu(in: ctx, state: currentState, t: t, scale: 1.08)
        ctx.restoreGState()

        let cardRect = CGRect(x: 215, y: 34, width: 244, height: 252)
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 24)
        (isDark ? UIColor(white: 1, alpha: 0.09) : UIColor(white: 1, alpha: 0.86)).setFill()
        cardPath.fill()

        let accent = isDark ? UIColor(red: 0.49, green: 0.62, blue: 0.97, alpha: 1) : UIColor(red: 0.23, green: 0.40, blue: 0.96, alpha: 1)
        let titleColor = isDark ? UIColor(red: 0.95, green: 0.95, blue: 0.93, alpha: 1) : UIColor(red: 0.09, green: 0.10, blue: 0.11, alpha: 1)
        let bodyColor = isDark ? UIColor(red: 0.88, green: 0.88, blue: 0.85, alpha: 1) : UIColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1)

        let header = "\(petName) · \(currentState.label)"
        header.draw(in: CGRect(x: 233, y: 52, width: 208, height: 28), withAttributes: [
            .font: UIFont.systemFont(ofSize: 20, weight: .bold),
            .foregroundColor: titleColor,
        ])

        let bodyText = subtitleText.isEmpty ? "点右上角恢复键跟我聊天～" : subtitleText
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        para.lineBreakMode = .byTruncatingTail
        bodyText.draw(in: CGRect(x: 233, y: 90, width: 208, height: 146), withAttributes: [
            .font: UIFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: bodyColor,
            .paragraphStyle: para,
        ])

        "点恢复键秒进对话 · 悬浮陪伴中".draw(in: CGRect(x: 233, y: 248, width: 210, height: 24), withAttributes: [
            .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: accent,
        ])

        return buffer
    }

    static func drawYududu(in ctx: CGContext, state: PetAnimState, t: Double, scale: CGFloat) {
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)

        let outline = UIColor(red: 0.24, green: 0.30, blue: 0.34, alpha: 1)
        let bodyColor = UIColor(red: 0.56, green: 0.68, blue: 0.74, alpha: 1)
        let finColor = UIColor(red: 0.49, green: 0.61, blue: 0.67, alpha: 1)
        let bellyColor = UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1)
        let blushColor = UIColor(red: 0.95, green: 0.64, blue: 0.50, alpha: 0.72)

        let tailWag = CGFloat(sin(t * (state == .walk || state == .happy ? 9 : 3))) * 5
        let tail = UIBezierPath()
        tail.move(to: CGPoint(x: 42, y: 18))
        tail.addQuadCurve(to: CGPoint(x: 78, y: 8 + tailWag), controlPoint: CGPoint(x: 68, y: -4 + tailWag))
        tail.addQuadCurve(to: CGPoint(x: 75, y: 36 + tailWag), controlPoint: CGPoint(x: 70, y: 22 + tailWag))
        tail.addQuadCurve(to: CGPoint(x: 38, y: 34), controlPoint: CGPoint(x: 56, y: 42 + tailWag))
        tail.close()
        finColor.setFill(); tail.fill()
        outline.setStroke(); tail.lineWidth = 3.5; tail.stroke()

        let dorsal = UIBezierPath()
        dorsal.move(to: CGPoint(x: 24, y: -56))
        dorsal.addQuadCurve(to: CGPoint(x: 56, y: 4), controlPoint: CGPoint(x: 58, y: -36))
        dorsal.addLine(to: CGPoint(x: 36, y: 0))
        dorsal.close()
        finColor.setFill(); dorsal.fill()
        outline.setStroke(); dorsal.lineWidth = 3.2; dorsal.stroke()

        for fx in [-20.0, 20.0] {
            let foot = UIBezierPath(ovalIn: CGRect(x: fx - 13, y: 54, width: 26, height: 12))
            finColor.setFill(); foot.fill()
            outline.setStroke(); foot.lineWidth = 3; foot.stroke()
        }

        let body = UIBezierPath(ovalIn: CGRect(x: -54, y: -64, width: 108, height: 124))
        bodyColor.setFill(); body.fill()
        outline.setStroke(); body.lineWidth = 4; body.stroke()

        let belly = UIBezierPath(ovalIn: CGRect(x: -36, y: 0, width: 72, height: 54))
        bellyColor.setFill(); belly.fill()

        blushColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: -44, y: -2, width: 20, height: 13)).fill()
        UIBezierPath(ovalIn: CGRect(x: 24, y: -2, width: 20, height: 13)).fill()

        let blink = state != .sleep && fmod(t, 4.0) > 3.85
        if state == .sleep || blink {
            outline.setStroke()
            for ex in [-20.0, 20.0] {
                let lid = UIBezierPath()
                lid.move(to: CGPoint(x: ex - 12, y: -14))
                lid.addQuadCurve(to: CGPoint(x: ex + 12, y: -14), controlPoint: CGPoint(x: ex, y: -6))
                lid.lineWidth = 3.6; lid.lineCapStyle = .round; lid.stroke()
            }
        } else if state == .happy {
            outline.setStroke()
            for ex in [-20.0, 20.0] {
                let arc = UIBezierPath()
                arc.move(to: CGPoint(x: ex - 12, y: -12))
                arc.addQuadCurve(to: CGPoint(x: ex + 12, y: -12), controlPoint: CGPoint(x: ex, y: -24))
                arc.lineWidth = 4; arc.lineCapStyle = .round; arc.stroke()
            }
        } else {
            for ex in [-20.0, 20.0] {
                let sclera = UIBezierPath(ovalIn: CGRect(x: ex - 14, y: -27, width: 28, height: 26))
                UIColor(red: 1, green: 0.99, blue: 0.97, alpha: 1).setFill(); sclera.fill()
                outline.setStroke(); sclera.lineWidth = 3; sclera.stroke()

                let pupil = UIBezierPath(ovalIn: CGRect(x: ex - 7, y: -20, width: 15, height: 15))
                UIColor(red: 0.15, green: 0.20, blue: 0.22, alpha: 1).setFill(); pupil.fill()

                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(x: ex - 2, y: -18, width: 5, height: 5)).fill()

                let lid = UIBezierPath()
                lid.move(to: CGPoint(x: ex - 14, y: -18))
                lid.addQuadCurve(to: CGPoint(x: ex + 14, y: -18), controlPoint: CGPoint(x: ex, y: -26))
                lid.addLine(to: CGPoint(x: ex + 13, y: -28))
                lid.addQuadCurve(to: CGPoint(x: ex - 13, y: -28), controlPoint: CGPoint(x: ex, y: -33))
                lid.close()
                bodyColor.setFill(); lid.fill()
                outline.setStroke(); lid.lineWidth = 2.6; lid.stroke()
            }
        }

        outline.setStroke()
        if state == .talk {
            let openH = 6 + abs(CGFloat(sin(t * 14))) * 8
            let m = UIBezierPath(ovalIn: CGRect(x: -7, y: -2, width: 14, height: openH))
            UIColor(red: 0.89, green: 0.52, blue: 0.46, alpha: 1).setFill(); m.fill()
            m.lineWidth = 2.6; m.stroke()
        } else {
            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: -8, y: 1))
            mouth.addQuadCurve(to: CGPoint(x: 8, y: 1), controlPoint: CGPoint(x: 0, y: state == .happy ? 11 : 7))
            mouth.lineWidth = 3.2; mouth.lineCapStyle = .round; mouth.stroke()
        }

        let cord = UIBezierPath()
        cord.move(to: CGPoint(x: -48, y: -4))
        cord.addQuadCurve(to: CGPoint(x: 48, y: -4), controlPoint: CGPoint(x: 0, y: 34))
        UIColor(red: 0.29, green: 0.18, blue: 0.15, alpha: 1).setStroke()
        cord.lineWidth = 3.2; cord.stroke()

        let gearCenter = CGPoint(x: 0, y: 24)
        let goldFill = UIColor(red: 0.88, green: 0.72, blue: 0.38, alpha: 1)
        let goldStroke = UIColor(red: 0.43, green: 0.30, blue: 0.12, alpha: 1)
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4.0 + (state == .music ? t * 1.4 : 0)
            let tx = gearCenter.x + CGFloat(cos(angle)) * 13
            let ty = gearCenter.y + CGFloat(sin(angle)) * 13
            let tooth = UIBezierPath(ovalIn: CGRect(x: tx - 3.5, y: ty - 3.5, width: 7, height: 7))
            goldFill.setFill(); tooth.fill()
            goldStroke.setStroke(); tooth.lineWidth = 1.6; tooth.stroke()
        }
        let ring = UIBezierPath(ovalIn: CGRect(x: gearCenter.x - 11, y: gearCenter.y - 11, width: 22, height: 22))
        goldFill.setFill(); ring.fill()
        goldStroke.setStroke(); ring.lineWidth = 2; ring.stroke()
        let hole = UIBezierPath(ovalIn: CGRect(x: gearCenter.x - 4.5, y: gearCenter.y - 4.5, width: 9, height: 9))
        bellyColor.setFill(); hole.fill()
        goldStroke.setStroke(); hole.lineWidth = 1.6; hole.stroke()

        ctx.restoreGState()
    }
}

extension PiPPetController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.lastError = nil
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.onStatusMessage?("画中画已弹出！现在切到主屏幕或小红书也会一直浮在最前面")
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.isPiPActive = false
            self.lastError = "画中画启动失败：\(error.localizedDescription)"
            self.onStatusMessage?(self.lastError!)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = false
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            self.onRestoreForChat?()
            completionHandler(true)
        }
    }
}

extension PiPPetController: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor in
            self.onPiPPlayPauseTapped?()
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            self.onPiPPlayPauseTapped?()
            completionHandler()
        }
    }
}

/// Real on-screen UIView host (alpha = 1.0, attached to key window) so iOS SpringBoard
/// immediately marks `isPictureInPicturePossible = true` and animates PiP out cleanly.
final class PiPLayerHostUIView: UIView {
    var displayLayer: AVSampleBufferDisplayLayer?
    var onAttachedToWindow: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        displayLayer?.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onAttachedToWindow?()
        }
    }
}

struct PiPHostView: UIViewRepresentable {
    let controller: PiPPetController

    func makeUIView(context: Context) -> PiPLayerHostUIView {
        let v = PiPLayerHostUIView(frame: CGRect(x: 0, y: 0, width: 60, height: 40))
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.clipsToBounds = true
        v.layer.cornerRadius = 8
        let dl = controller.displayLayer
        dl.frame = v.bounds
        v.displayLayer = dl
        v.layer.addSublayer(dl)
        v.onAttachedToWindow = { [weak controller] in
            Task { @MainActor in
                controller?.attachToWindowIfNeeded()
            }
        }
        return v
    }

    func updateUIView(_ uiView: PiPLayerHostUIView, context: Context) {
        controller.displayLayer.frame = uiView.bounds
        if uiView.window != nil {
            controller.attachToWindowIfNeeded()
        }
    }
}
