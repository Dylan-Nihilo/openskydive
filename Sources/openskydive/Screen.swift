import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

struct Frame {
    let image: CGImage
    let display: CGRect

    func position(_ x: Int, _ y: Int) -> CGPoint {
        CGPoint(
            x: display.minX + CGFloat(x) * display.width / CGFloat(image.width),
            y: display.minY + CGFloat(y) * display.height / CGFloat(image.height))
    }

    func jpeg() throws -> Data {
        let bytes = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CueError(L("图像编码失败", "Image encoder unavailable"))
        }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw CueError(L("图像编码失败", "Could not encode screen")) }
        return bytes as Data
    }

    // A small patch catches moving buttons even when most of the desktop is unchanged.
    func matches(_ newer: Frame, x: Int, y: Int) -> Bool {
        guard display == newer.display, image.width == newer.image.width,
            image.height == newer.image.height
        else { return false }
        let area = CGRect(x: x - 44, y: y - 24, width: 88, height: 48)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        func patch(_ source: CGImage) -> [UInt8]? {
            guard let crop = source.cropping(to: area),
                let ctx = CGContext(
                    data: nil, width: 22, height: 12, bitsPerComponent: 8,
                    bytesPerRow: 22, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                let data = ctx.data
            else { return nil }
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 22, height: 12))
            return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 264))
        }
        guard let a = patch(image), let b = patch(newer.image) else { return false }
        return zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } < a.count * 6
    }

}

final class ScreenFeed: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "openskydive.frames", qos: .userInitiated)
    private var latest: CVPixelBuffer?
    private var stream: SCStream?
    private var bounds = CGRect.zero
    private var failed = false

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == id }),
            let ownApp = content.applications.first(where: { $0.processID == getpid() })
        else {
            throw CueError(L("主屏幕不可用", "Main screen unavailable"))
        }
        let filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: [])
        let config = SCStreamConfiguration()
        let ratio = min(1, 1440 / Double(max(display.width, display.height)))
        config.width = Int(Double(display.width) * ratio) & ~1
        config.height = Int(Double(display.height) * ratio) & ~1
        config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.queueDepth = 3
        bounds = CGDisplayBounds(id)
        let feed = SCStream(filter: filter, configuration: config, delegate: self)
        try feed.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try Task.checkCancellation()
        stream = feed
        try await feed.startCapture()
        for _ in 0..<80 {
            try Task.checkCancellation()
            if queue.sync(execute: { latest != nil }) { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw CueError(L("暂时没有画面，请检查录屏权限。", "No frames. Check Screen Recording permission."))
    }

    func stop() {
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        queue.sync { latest = nil }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.failed = true }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid,
            let entries = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]], let code = entries.first?[.status] as? Int,
            SCFrameStatus(rawValue: code) == .complete
        else { return }
        latest = sample.imageBuffer
    }

    func frame() throws -> Frame {
        var image: CGImage?
        guard bounds == CGDisplayBounds(CGMainDisplayID()), let buffer = queue.sync(execute: { failed ? nil : latest }),
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr,
            let image
        else { throw CueError(L("屏幕已变化，请重试。", "Screen changed. Try again.")) }
        return Frame(image: image, display: bounds)
    }

}
