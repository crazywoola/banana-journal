import SwiftUI
import JournalCore
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// No real notebook, keychain, defaults or iCloud container.
@MainActor @Observable final class Notebook {
    let mediaFolder: URL
    var lastSync: Date?
    init(mediaFolder: URL) { self.mediaFolder = mediaFolder }
}

@main
struct MediaChecks {
    private enum Failure: Error { case missing(String) }

    private static func check(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure.missing(description) }
    }

    private static func makePhoto(_ url: URL, orientation: Int = 1) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.25, green: 0.53, blue: 0.39, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
        let type = url.pathExtension == "jpg" ? UTType.jpeg : .png
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try check(CGImageDestinationFinalize(destination), "Fixture image")
    }

    /// A silent, two-frame solid color movie generated entirely on the test host.
    private static func makeMovie(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 160, AVVideoHeightKey: 96
        ])
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        try check(writer.startWriting(), "Movie encoder")
        writer.startSession(atSourceTime: .zero)
        for step in 0...1 {
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard status == kCVReturnSuccess, let buffer else { throw Failure.missing("Video frame") }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), step == 0 ? 95 : 175, CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            for _ in 0..<100 where !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(20))
            }
            try check(input.isReadyForMoreMediaData, "Writer ready")
            try check(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(step), timescale: 2)),
                      "Writer frame")
        }
        input.markAsFinished()
        await writer.finishWriting()
        try check(writer.status == .completed, "Movie written")
    }

    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        func media(_ ext: String) -> JournalMedia { JournalMedia(filename: UUID().uuidString + "." + ext)! }
        func preview(_ item: JournalMedia, _ pixels: Int = 200) async -> CGImage? {
            await JournalMediaThumbnail.load(item, folder: folder, maxPixelSize: pixels)
        }
        let photo = media("png"), portrait = media("jpg")
        let url = photo.url(in: folder)
        try check(await preview(photo) == nil, "Missing file")
        try makePhoto(url)
        try makePhoto(portrait.url(in: folder), orientation: 6)
        let small = await preview(photo)
        try check(small?.width == 200 && small?.height == 100, "Bounded aspect-preserving decode")
        let rotated = await preview(portrait)
        try check(rotated?.width == 100 && rotated?.height == 200, "JPEG orientation")
        try check(await preview(photo, 600)?.width == 600, "Preview size is part of cache key")
        try check(await preview(photo) === small, "In-memory thumbnail cache")
        let outside = folder.appendingPathComponent("moved.png")
        try manager.moveItem(at: url, to: outside)
        try check(await preview(photo) == nil, "Deleted item never resurrected from cache")
        try manager.createSymbolicLink(at: url, withDestinationURL: outside)
        try check(await preview(photo) == nil, "Symbolic link")
        try manager.removeItem(at: url)
        try manager.linkItem(at: outside, to: url)
        try check(await preview(photo) == nil, "Hard link")
        let malformed = media("jpg"), playlist = media("mp4")
        try Data("not an image".utf8).write(to: malformed.url(in: folder))
        try Data("#EXTM3U\n#EXTINF:3,\nmissing.ts".utf8).write(to: playlist.url(in: folder))
        try check(await preview(malformed) == nil, "Invalid image")
        try check(await preview(playlist) == nil, "Renamed playlist")
        let video = media("mov")
        try await makeMovie(video.url(in: folder))
        let videoFrame = await preview(video, 80)
        try check(videoFrame?.height == 80 && videoFrame?.width == 48, "Rotated movie thumbnail")
        let gallery = [video, portrait, photo, video, portrait]
        typealias Selection = JournalMediaView.Selection
        try check(Selection(0, in: gallery, editing: false).playVideo, "Direct video taps play")
        try check(!Selection(0, in: gallery, editing: true).playVideo, "Draft previews stay silent")
        try check(!Selection(1, in: gallery, editing: false).playVideo, "Photos do not request playback")
        try check(Selection(3, in: gallery, editing: false, isMosaic: false).playVideo,
                  "A fourth film roll video is a direct tap")
        let more = Selection(3, in: gallery, editing: false)
        try check(more.remaining == 1 && !more.playVideo, "Opening the +N overlay stays silent")
        try check(Selection(3, in: gallery, editing: true).remaining == 0, "Show all draft attachments")
        let left = CGSize(width: -80, height: 8)
        let right = CGSize(width: 80, height: 8)
        try check(MediaSwipe.step(left) == 1 && MediaSwipe.step(right) == -1, "Photo swipe direction")
        try check(MediaSwipe.step(CGSize(width: 80, height: 75)) == nil, "Ignore diagonal swipes")
        func movieSwipe(_ delta: CGSize, _ x: CGFloat, _ y: CGFloat) -> Int? {
            MediaSwipe.step(delta, videoStart: CGPoint(x: x, y: y), in: CGSize(width: 360, height: 480))
        }
        try check(movieSwipe(left, 344, 220) == 1 && movieSwipe(right, 15, 220) == -1, "Video edge swipes")
        try check(movieSwipe(left, 180, 220) == nil && movieSwipe(left, 344, 435) == nil,
                  "Do not page when seeking in the movie or on its timeline")
        let notebook = Notebook(mediaFolder: folder)
        for count in 1...5 {
            let items = (0..<count).map { _ in media("jpg") }
            let view = JournalMediaView(media: items).environment(notebook).frame(width: 340)
            let snapshot = ImageRenderer(content: view).cgImage
            try check(snapshot?.width == 340 && (snapshot?.height ?? 0) > 130, "Gallery layout \(count)")
        }
        let strip = JournalMediaView(media: [video, portrait], onRemove: { _ in }).environment(notebook).frame(width: 320)
        try check(ImageRenderer(content: strip).cgImage?.height == 80, "Editor strip height")
        print("Native media checks passed (images, videos, file boundaries, gallery and editor layout)")
    }
}
