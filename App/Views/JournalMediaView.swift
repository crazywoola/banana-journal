import SwiftUI
import JournalCore
import AVKit
import ImageIO
import UniformTypeIdentifiers

/// Fixed-size, in-memory previews. Never resolve a Markdown URL or a secondary
/// movie reference. Even a cache hit must still point to a regular local file.
private actor MediaLoader {
    static let shared = MediaLoader()

    final class Frame: Sendable {
        let image: CGImage
        let duration: String?

        init(_ image: CGImage, duration: String? = nil) {
            self.image = image
            self.duration = duration
        }
    }

    private let cache = NSCache<NSString, Frame>()

    private init() {
        cache.countLimit = 160
        cache.totalCostLimit = 40 * 1024 * 1024
    }

    nonisolated static func asset(_ url: URL) -> AVURLAsset {
        var options: [String: Any] = [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetAllowsCellularAccessKey: false
        ]
        #if os(macOS)
        options[AVURLAssetShouldSupportAliasDataReferencesKey] = false
        #endif
        return AVURLAsset(url: url, options: options)
    }

    func videoURL(_ media: JournalMedia, folder: URL) -> URL? {
        guard media.isVideo, folder.isFileURL,
              let url = try? media.existingURL(in: folder),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Exclude renamed network playlists before handing the file to AVKit.
        guard let header = try? handle.read(upToCount: 8), header.count == 8,
              ["ftyp", "moov", "mdat", "wide", "free"].contains(String(decoding: header.suffix(4), as: UTF8.self))
        else { return nil }
        return url
    }

    func frame(_ media: JournalMedia, folder: URL, pixels requested: Int) async -> Frame? {
        guard !Task.isCancelled, folder.isFileURL else { return nil }
        let pixels = min(max(requested, 1), 4096)
        let url = media.isVideo ? videoURL(media, folder: folder) : try? media.existingURL(in: folder)
        guard let url, let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return nil
        }
        let key = "\(url.path)|\(stamp.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(stamp.fileSize ?? 0)|\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }

        let result: Frame
        if media.isVideo {
            let asset = Self.asset(url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.maximumSize = CGSize(width: pixels, height: pixels)
            generator.appliesPreferredTrackTransform = true
            let frame = await withTaskCancellationHandler {
                try? await generator.image(at: .zero)
            } onCancel: {
                generator.cancelAllCGImageGeneration()
            }
            guard let frame, !Task.isCancelled else { return nil }
            let seconds = try? await asset.load(.duration).seconds
            var duration: String?
            if let seconds, seconds.isFinite, (0...864_000).contains(seconds) {
                let total = Int(seconds.rounded(.up))
                duration = String(format: "%d:%02d", total / 60, total % 60)
            }
            result = Frame(frame.image, duration: duration)
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let type = CGImageSourceGetType(source) as String?,
                  let ext = UTType(type)?.preferredFilenameExtension,
                  JournalMedia.imageExtensions.contains(ext) else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            result = Frame(image)
        }
        guard !Task.isCancelled else { return nil }
        // Full-screen images should disappear with the viewer.
        if pixels <= 1024 {
            cache.setObject(result, forKey: key, cost: result.image.bytesPerRow * result.image.height)
        }
        return result
    }
}

/// Shared by timeline, calendar and editor. The enclosing view provides bounds
/// and corner radius. Sharing uses load() before entering the synchronous renderer.
struct JournalMediaThumbnail: View {
    let media: JournalMedia
    var maxPixelSize: Int = 300
    var showVideoBadge = true
    @Environment(Notebook.self) private var book
    @State private var frame: MediaLoader.Frame?
    @State private var failed = false

    nonisolated static func load(_ media: JournalMedia, folder: URL, maxPixelSize: Int) async -> CGImage? {
        await MediaLoader.shared.frame(media, folder: folder, pixels: maxPixelSize)?.image
    }

    var body: some View {
        let folder = book.mediaFolder
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.panel
                if let frame {
                    Image(decorative: frame.image, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                    if media.isVideo && showVideoBadge {
                        Image(systemName: "play.fill")
                            .font(.system(size: min(20, size.width * 0.15), weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: min(size.width, size.height, 84) * 0.5,
                                   height: min(size.width, size.height, 84) * 0.5)
                            .background(.black.opacity(0.46), in: Circle())
                        if let duration = frame.duration, size.width >= 88, size.height >= 75 {
                            Text(duration).font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.5), in: Capsule())
                                .padding(6)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                    }
                } else {
                    Image(systemName: failed ? "icloud.slash" : (media.isVideo ? "video" : "photo"))
                        .font(.system(size: min(22, size.width * 0.4)))
                        .foregroundStyle(Color.hint)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .accessibilityHidden(true)
        .task(id: Request(media: media, folder: folder, pixels: maxPixelSize, retry: failed ? book.lastSync : nil)) {
            let next = await MediaLoader.shared.frame(media, folder: folder, pixels: maxPixelSize)
            guard !Task.isCancelled else { return }
            frame = next
            failed = next == nil
        }
        .onDisappear { frame = nil }
    }

    private struct Request: Hashable {
        let media: JournalMedia
        let folder: URL
        let pixels: Int
        let retry: Date?
    }
}

/// Opaque photos hide the standard action background. Draw feedback over the
/// image, leaving a selected cover or filmstrip item's outline in place.
struct MediaThumbnailStyle: ButtonStyle {
    var radius = JournalStyle.Radius.tool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .contentShape(shape)
            .overlay {
                shape.fill(enabled && configuration.isPressed ? Color.pressed : .clear)
                    .overlay(shape.strokeBorder(enabled && hovering ? Color.leaf.opacity(0.55) : .clear, lineWidth: 2))
                    .animation(reduceMotion ? nil : JournalStyle.hoverAnimation, value: hovering)
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

struct JournalMediaView: View {
    let media: [JournalMedia]
    var onRemove: ((Int) -> Void)?
    @State private var preview: Selection?

    struct Selection: Identifiable {
        let id: Int
        let remaining: Int
        let playVideo: Bool

        init(_ index: Int, in media: [JournalMedia], editing: Bool, isMosaic: Bool = true) {
            id = index
            remaining = isMosaic && !editing && index == 3 ? media.count - 4 : 0
            // Only a direct tap on a play tile starts playback. The +N tile
            // opens the gallery, and editing a draft must stay silent.
            playVideo = !editing && media[index].isVideo && remaining == 0
        }
    }

    var body: some View {
        if !media.isEmpty {
            Group {
                if let onRemove {
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: JournalStyle.Space.small) {
                                ForEach(media.indices, id: \.self) { index in
                                    tile(index, pixels: 240)
                                        .frame(width: 88, height: 80)
                                        .overlay(alignment: .topTrailing) { remove(index, using: onRemove) }
                                }
                            }
                        }
                        .scrollIndicators(.never)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .onChange(of: media.count) { before, after in
                            if after > before { reader.scrollTo(after - 1, anchor: .trailing) }
                        }
                    }
                    .frame(height: 80)
                } else {
                    mosaic
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $preview) { MediaViewer(media: media, start: $0) }
            #else
            .sheet(item: $preview) { MediaViewer(media: media, start: $0) }
            #endif
        }
    }

    private var mosaic: some View {
        let count = min(4, media.count)
        return Color.clear
            .aspectRatio(count == 1 ? 1.65 : count == 2 ? 2.1 : count == 3 ? 1.75 : 1.52, contentMode: .fit)
            .frame(maxWidth: count == 1 ? 424 : 464)
            .overlay {
                switch count {
                case 1:
                    tile(0, pixels: 1024)
                case 2:
                    HStack(spacing: 6) {
                        tile(0, pixels: 560)
                        tile(1, pixels: 560)
                    }
                case 3:
                    GeometryReader { proxy in
                        HStack(spacing: 6) {
                            tile(0, pixels: 740).frame(width: (proxy.size.width - 6) * 0.61)
                            VStack(spacing: 6) {
                                tile(1, pixels: 420)
                                tile(2, pixels: 420)
                            }
                        }
                    }
                default:
                    VStack(spacing: 6) {
                        HStack(spacing: 6) { tile(0, pixels: 560); tile(1, pixels: 560) }
                        HStack(spacing: 6) { tile(2, pixels: 560); tile(3, pixels: 560) }
                    }
                }
            }
    }

    private func tile(_ index: Int, pixels: Int) -> some View {
        let item = media[index]
        let selection = Selection(index, in: media, editing: onRemove != nil)
        let remaining = selection.remaining
        let action: String
        if remaining > 0 { action = "查看更多附件" }
        else if selection.playVideo { action = "播放视频" }
        else { action = item.isVideo ? "预览视频" : "预览照片" }
        let label = "\(action)，第 \(index + 1) 项，共 \(media.count) 项"
        let shape = RoundedRectangle(cornerRadius: JournalStyle.Radius.button, style: .continuous)
        return Button {
            preview = selection
        } label: {
            JournalMediaThumbnail(media: item, maxPixelSize: pixels, showVideoBadge: remaining == 0)
                .id(item)
                .overlay {
                    if remaining > 0 {
                        Color.black.opacity(0.44)
                        Text("+\(remaining)").font(.title3.bold()).foregroundStyle(.white)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.hairline.opacity(0.5)).allowsHitTesting(false))
        }
        .buttonStyle(MediaThumbnailStyle(radius: JournalStyle.Radius.button)).help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("media.open.\(index)")
    }

    private func remove(_ index: Int, using action: @escaping (Int) -> Void) -> some View {
        let label = "移除第 \(index + 1) 个附件"
        return Button { action(index) } label: {
            Image(systemName: JournalIcon.close)
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(.black.opacity(0.62), in: Circle())
                .padding(5)
                .journalHover(.white.opacity(0.28)).clipShape(Circle())
                #if os(iOS)
                .frame(width: 44, height: 44, alignment: .topTrailing)
                #endif
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(label)
        .accessibilityLabel(label).accessibilityIdentifier("media.remove.\(index)")
    }
}

struct MediaViewer: View {
    @Environment(Notebook.self) private var book
    @Environment(\.dismiss) private var dismiss
    let media: [JournalMedia]
    @State private var index: Int
    @State private var playVideo: Bool
    @State private var zoom: CGFloat = 1

    init(media: [JournalMedia], start: JournalMediaView.Selection) {
        self.media = media
        _index = State(initialValue: start.id)
        _playVideo = State(initialValue: start.playVideo)
    }

    var body: some View {
        VStack(spacing: 0) {
            if media.indices.contains(index) {
                let current = media[index]
                HStack(spacing: JournalStyle.Space.tight) {
                    Text("\(index + 1) / \(media.count)")
                        .font(JournalStyle.TypeStyle.action.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel("第 \(index + 1) 项，共 \(media.count) 项")
                    Spacer(minLength: 4)
                    if !current.isVideo {
                        control(JournalIcon.smaller, "缩小照片", "zoomOut", disabled: zoom <= 1) { zoom = max(1, zoom / 2) }
                        control(JournalIcon.larger, "放大照片", "zoomIn", disabled: zoom >= 5) { zoom = min(5, zoom * 2) }
                    }
                    if media.count > 1 {
                        control(JournalIcon.back, "上一项", "previous", disabled: index == 0) { select(index - 1) }
                            #if os(macOS)
                            .keyboardShortcut(.leftArrow, modifiers: [])
                            #endif
                        control(JournalIcon.forward, "下一项", "next", disabled: index == media.count - 1) { select(index + 1) }
                            #if os(macOS)
                            .keyboardShortcut(.rightArrow, modifiers: [])
                            #endif
                    }
                    control(JournalIcon.close, "关闭预览", "close") { dismiss() }
                        #if os(macOS)
                        .keyboardShortcut(.cancelAction)
                        #endif
                }
                .padding(.horizontal, JournalStyle.Space.medium).padding(.vertical, JournalStyle.Space.small)
                GeometryReader { proxy in
                    VStack(spacing: JournalStyle.Space.medium) {
                        Group {
                            if current.isVideo {
                                GeometryReader { viewport in
                                    LocalMovie(media: current, folder: book.mediaFolder, startPlaying: $playVideo)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        #if os(iOS)
                                        .simultaneousGesture(DragGesture().onEnded { drag in
                                            if let step = MediaSwipe.step(drag.translation, videoStart: drag.startLocation,
                                                                          in: viewport.size) {
                                                select(index + step)
                                            }
                                        })
                                        #endif
                                }
                            } else {
                                ZoomablePhoto(media: current, folder: book.mediaFolder, zoom: $zoom) { delta in
                                    select(index + delta)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(current)
                        if media.count > 1 && proxy.size.height > 300 {
                            filmstrip
                        }
                    }
                }
            }
        }
        .foregroundStyle(Color.ink)
        .background(Color.canvas)
        #if os(macOS)
        .frame(width: min(900, (NSScreen.main?.visibleFrame.width ?? 1120) * 0.8),
               height: min(690, (NSScreen.main?.visibleFrame.height ?? 800) * 0.8))
        #endif
    }

    private var filmstrip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: JournalStyle.Space.small) {
                    ForEach(media.indices, id: \.self) { slot in
                        let selected = slot == index
                        let shape = RoundedRectangle(cornerRadius: JournalStyle.Radius.tool)
                        Button { select(slot) } label: {
                            JournalMediaThumbnail(media: media[slot], maxPixelSize: 160)
                                .frame(width: 48, height: 48)
                                .clipShape(shape)
                                .opacity(selected ? 1 : 0.7)
                                .padding(3)
                                .overlay(shape.strokeBorder(selected ? Color.leaf : .clear, lineWidth: 2))
                        }
                        .buttonStyle(MediaThumbnailStyle()).id(slot)
                        .accessibilityLabel("\(media[slot].isVideo ? "视频" : "照片") \(slot + 1)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, JournalStyle.Space.medium)
            }
            .scrollIndicators(.never).frame(height: 54)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .defaultScrollAnchor(.center)
            .onChange(of: index, initial: true) { reader.scrollTo(index, anchor: .center) }
        }
        .padding(.bottom, JournalStyle.Space.medium)
    }

    private func control(_ icon: String, _ title: String, _ id: String,
                         disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: JournalStyle.rowHeight, height: JournalStyle.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(JournalActionStyle()).disabled(disabled).opacity(disabled ? 0.5 : 1).help(title)
        .accessibilityLabel(title).accessibilityIdentifier("media." + id)
    }

    private func select(_ newIndex: Int) {
        guard media.indices.contains(newIndex), newIndex != index else { return }
        zoom = 1
        playVideo = false
        index = newIndex
    }
}

private struct MissingMedia: View {
    var body: some View {
        VStack(spacing: JournalStyle.Space.medium) {
            Image(systemName: "photo.badge.exclamationmark").font(.title)
            Text("暂时无法打开附件").font(JournalStyle.TypeStyle.section)
            Text("请检查文件是否已下载或格式是否受支持。")
                .font(JournalStyle.TypeStyle.body).multilineTextAlignment(.center)
        }
        .foregroundStyle(Color.quiet).padding()
    }
}

private struct LocalMovie: View {
    let media: JournalMedia
    let folder: URL
    @Binding var startPlaying: Bool
    @Environment(\.scenePhase) private var phase
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                MissingMedia()
            } else if let player, let item = player.currentItem {
                VideoPlayer(player: player)
                    .accessibilityIdentifier("media.player")
                    .onAppear {
                        guard startPlaying else { return }
                        startPlaying = false
                        if phase == .active { player.play() }
                    }
                    .onReceive(item.publisher(for: \.status)) { status in
                        if status == .failed { failed = true; player.pause() }
                    }
            } else {
                ProgressView()
            }
        }
        .task(id: media) {
            guard let url = await MediaLoader.shared.videoURL(media, folder: folder), !Task.isCancelled else {
                if !Task.isCancelled { failed = true }
                return
            }
            let asset = MediaLoader.asset(url)
            guard (try? await asset.load(.isPlayable)) == true,
                  let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                if !Task.isCancelled { failed = true }
                return
            }
            guard !Task.isCancelled else { return }
            let local = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            local.allowsExternalPlayback = false
            player = local
        }
        .onChange(of: phase) { if phase != .active { player?.pause() } }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}

enum MediaSwipe {
    static func step(_ translation: CGSize, videoStart: CGPoint? = nil, in size: CGSize = .zero) -> Int? {
        let dx = translation.width
        guard abs(dx) > max(48, abs(translation.height) * 1.5) else { return nil }
        if let start = videoStart {
            // Reserve the middle and the transport controls for AVKit scrubbing.
            // Only swipes inward from the two side edges turn a video page.
            guard start.y > 64, start.y < size.height - 80,
                  dx > 0 ? start.x <= 32 : start.x >= size.width - 32 else { return nil }
        }
        return dx < 0 ? 1 : -1
    }
}

private struct ZoomablePhoto: View {
    let media: JournalMedia
    let folder: URL
    @Binding var zoom: CGFloat
    var step: (Int) -> Void
    @State private var image: CGImage?
    @State private var failed = false
    @State private var pan = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                if let image {
                    let scale = min(5, max(1, zoom * pinch))
                    let translation = CGSize(width: pan.width + drag.width, height: pan.height + drag.height)
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(scale)
                        .offset(bounded(translation, image: image, size: size, zoom: scale))
                        .contentShape(Rectangle())
                        .gesture(magnify)
                        .onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
                        .accessibilityElement()
                        .accessibilityLabel("照片")
                        .accessibilityValue("\(Int(scale * 100))%")
                        .onChange(of: zoom) { pan = bounded(pan, image: image, size: size, zoom: zoom) }
                        .onChange(of: size) { pan = bounded(pan, image: image, size: size, zoom: zoom) }
                } else if failed { MissingMedia() }
                else { ProgressView() }
            }
            .frame(width: size.width, height: size.height)
            .clipped().contentShape(Rectangle())
            // Pan in viewport coordinates even when the image is scaled and
            // offset. A missing or still-loading image must not trap swipes.
            .simultaneousGesture(move(size: size))
        }
        .task(id: media) {
            let next = await JournalMediaThumbnail.load(media, folder: folder, maxPixelSize: 4096)
            guard !Task.isCancelled else { return }
            image = next
            failed = next == nil
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .updating($pinch) { event, amount, _ in amount = event.magnification }
            .onEnded { zoom = min(5, max(1, zoom * $0.magnification)) }
    }

    private func move(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: zoom > 1 ? 2 : 10)
            .updating($drag) { event, amount, _ in amount = event.translation }
            .onEnded { value in
                if zoom <= 1 {
                    if pinch == 1, let delta = MediaSwipe.step(value.translation) { step(delta) }
                } else if let image {
                    pan = bounded(CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height),
                                  image: image, size: size, zoom: zoom)
                }
            }
    }

    private func bounded(_ value: CGSize, image: CGImage, size: CGSize, zoom: CGFloat) -> CGSize {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let factor = min(size.width / width, size.height / height) * zoom
        let horizontal = max(0, (width * factor - size.width) / 2)
        let vertical = max(0, (height * factor - size.height) / 2)
        return CGSize(width: max(-horizontal, min(value.width, horizontal)),
                      height: max(-vertical, min(value.height, vertical)))
    }
}
