import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import SwiftUI
import UIKit
import os

@MainActor
final class FloatingPlayer: NSObject, ObservableObject, AVPictureInPictureControllerDelegate,
    AVPictureInPictureSampleBufferPlaybackDelegate {

    @Published private(set) var isPossible = false
    @Published private(set) var isActive = false
    @Published private(set) var isStarting = false
    @Published private(set) var errorMessage: String?

    var onPlaybackRequest: ((Bool) -> Void)?
    let displayLayer = AVSampleBufferDisplayLayer()
    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    private static let frameSize = CGSize(width: 720, height: 320)
    private var controller: AVPictureInPictureController?
    private var possibilityObservation: NSKeyValueObservation?
    private nonisolated let playbackPaused = OSAllocatedUnfairLock(initialState: true)
    private var audioSessionActive = false
    private var stopWhenStarted = false

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        if isSupported {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            let source = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: displayLayer,
                playbackDelegate: self
            )
            let controller = AVPictureInPictureController(contentSource: source)
            controller.delegate = self
            controller.requiresLinearPlayback = true
            self.controller = controller
            possibilityObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) {
                [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.isPossible = self?.controller?.isPictureInPicturePossible == true
                }
            }
        }
    }

    func toggle() {
        guard let controller, !isStarting else { return }
        errorMessage = nil
        if controller.isPictureInPictureActive {
            stop()
            return
        }
        guard controller.isPictureInPicturePossible else { return }

        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audio.setActive(true)
            audioSessionActive = true
            isStarting = true
            controller.startPictureInPicture()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        stopWhenStarted = isStarting
        if controller?.isPictureInPictureActive == true {
            controller?.stopPictureInPicture()
        }
    }

    func setPaused(_ paused: Bool) {
        let changed = playbackPaused.withLock { previous in
            guard previous != paused else { return false }
            previous = paused
            return true
        }
        if changed { controller?.invalidatePlaybackState() }
    }

    struct Frame {
        let previous: String?
        let current: String
        let next: String?
        let theme: LyricTheme
        let lyricFont: LyricFont
        let settings: DisplaySettings
        let artwork: AlbumArt?
        let title: String?
        let highlight: KaraokeHighlight?
        let fraction: Double
    }

    func render(_ frame: Frame) {
        guard let buffer = Self.makeFrame(frame) else { return }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(buffer)
    }

    private static func makeFrame(_ frame: Frame) -> CMSampleBuffer? {
        let width = Int(frameSize.width)
        let height = Int(frameSize.height)
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { return nil }

        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                      width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap) else { return nil }

        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }

        draw(frame, in: context)

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: pixelBuffer,
                                                           formatDescriptionOut: &format) == noErr,
              let format else { return nil }

        var timing = CMSampleTimingInfo(duration: .invalid,
                                       presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                       imageBuffer: pixelBuffer,
                                                       formatDescription: format,
                                                       sampleTiming: &timing,
                                                       sampleBufferOut: &sample) == noErr,
              let sample else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           let item = CFArrayGetValueAtIndex(attachments, 0) {
            let dictionary = unsafeBitCast(item, to: CFMutableDictionary.self)
            let displayImmediately: CFBoolean = kCFBooleanTrue
            CFDictionarySetValue(dictionary,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(displayImmediately).toOpaque())
        }
        return sample
    }

    private static func draw(_ frame: Frame, in context: CGContext) {
        let settings = frame.settings
        let themed = settings.window == .theme
        let foreground = themed ? UIColor(lyricHex: frame.theme.text) : .white
        let secondary = themed ? UIColor(lyricHex: frame.theme.muted) : UIColor.white.withAlphaComponent(0.72)
        let bounds = CGRect(origin: .zero, size: frameSize)
        (themed ? frame.theme.panelColor : .black).setFill()
        context.fill(bounds)
        if settings.window == .album {
            let top = frame.artwork?.primary ?? UIColor(lyricHex: frame.theme.accent)
            let bottom = frame.artwork?.secondary ?? UIColor(lyricHex: frame.theme.accent2)
            let colors = [top.withAlphaComponent(0.45).cgColor, bottom.withAlphaComponent(0.2).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: nil) {
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: bounds.maxX, y: bounds.maxY), options: [])
            }
        }

        let showProgress = settings.layout == .immersive && frame.title != nil
        let showHeader = showProgress && settings.showPipHeader
        if showHeader, let title = frame.title {
            var x: CGFloat = 38
            if let image = frame.artwork?.image {
                let rect = CGRect(x: x, y: 16, width: 40, height: 40)
                context.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: 8).addClip()
                image.draw(in: rect)
                context.restoreGState()
                x += 52
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            (title as NSString).draw(in: CGRect(x: x, y: 21, width: frameSize.width - x - 38, height: 32),
                                     withAttributes: [.font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                                                      .foregroundColor: secondary, .paragraphStyle: style])
        }
        if showProgress {
            secondary.withAlphaComponent(0.22).setFill()
            context.fill(CGRect(x: 0, y: bounds.maxY - 6, width: bounds.width, height: 6))
            foreground.setFill()
            context.fill(CGRect(x: 0, y: bounds.maxY - 6, width: bounds.width * CGFloat(frame.fraction), height: 6))
        }

        let width = frameSize.width - 76
        let top: CGFloat = showHeader ? 64 : 12
        let available = frameSize.height - top - 14
        let previous = settings.lines == 3 ? frame.previous : nil
        let next = settings.lines >= 2 ? frame.next : nil
        let contextHeight: CGFloat = settings.lines == 3 ? 46 : 64
        var rows: [(text: NSAttributedString, height: CGFloat)] = []
        func add(_ text: String?, current: Bool = false) {
            guard let text, !text.isEmpty else { return }
            let maxSize: CGFloat = current ? (settings.lines == 1 ? 64 : 52) : 30
            let budget = available - CGFloat(settings.lines - 1) * (contextHeight + 10)
            var row = fittedLine(text, width: width, maxHeight: current ? budget : contextHeight,
                                   maxSize: Int(maxSize * settings.size.scale), minSize: current ? 25 : 19,
                                   font: frame.lyricFont, weight: current ? .semibold : .medium,
                                   color: current ? foreground : secondary, centered: settings.centered)
            if current, let highlight = frame.highlight {
                // Change only color after fitting. Word transitions must never reflow a row.
                let colored = NSMutableAttributedString(attributedString: row.text)
                var offset = 0
                for run in highlight.runs(theme: frame.theme, darkWindow: !themed) {
                    let length = run.text.utf16.count
                    colored.addAttribute(.foregroundColor, value: run.color,
                                         range: NSRange(location: offset, length: length))
                    offset += length
                }
                row.text = colored
            }
            rows.append(row)
        }
        add(previous)
        add(frame.current, current: true)
        add(next)
        let height = rows.reduce(CGFloat.zero) { $0 + $1.height + 10 } - 10
        var y = top + (available - height) / 2
        for row in rows {
            row.text.draw(with: CGRect(x: 38, y: y, width: width, height: row.height),
                          options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], context: nil)
            y += row.height + 10
        }
    }

    private static func fittedLine(_ text: String, width: CGFloat, maxHeight: CGFloat,
                                   maxSize: Int, minSize: Int, font: LyricFont, weight: UIFont.Weight,
                                   color: UIColor, centered: Bool) -> (text: NSAttributedString, height: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = centered ? .center : .natural

        for size in stride(from: maxSize, through: minSize, by: -1) {
            let line = NSAttributedString(string: text, attributes: [
                .font: font.uiFont(size: CGFloat(size), weight: weight),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ])
            let bounds = line.boundingRect(with: CGSize(width: width, height: 5000),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading],
                                           context: nil)
            let height = ceil(bounds.height)
            if height <= maxHeight || size == minSize {
                return (line, min(height, maxHeight))
            }
        }

        return (NSAttributedString(string: text), maxHeight)
    }

    private func releaseAudioSession() {
        guard audioSessionActive else { return }
        audioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.isStarting = false
            self?.isActive = true
            if self?.stopWhenStarted == true { self?.stop() }
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.isStarting = false
            self?.isActive = false
            self?.stopWhenStarted = false
            self?.releaseAudioSession()
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        let message = "Couldn’t start Picture in Picture. \(error.localizedDescription)"
        Task { @MainActor [weak self] in
            self?.isStarting = false
            self?.isActive = false
            self?.stopWhenStarted = false
            self?.releaseAudioSession()
            self?.errorMessage = message
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.isActive else { return }
            self.onPlaybackRequest?(playing)
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        playbackPaused.withLock { $0 }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

struct LyricsPreview: UIViewRepresentable {
    let player: FloatingPlayer
    let theme: LyricTheme

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(displayLayer: player.displayLayer)
        view.backgroundColor = theme.panelColor
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.backgroundColor = theme.panelColor
    }

    final class PreviewView: UIView {
        private let displayLayer: AVSampleBufferDisplayLayer

        init(displayLayer: AVSampleBufferDisplayLayer) {
            self.displayLayer = displayLayer
            super.init(frame: .zero)
            layer.addSublayer(displayLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
