import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import JournalCore

@MainActor @Observable
final class MediaPickerState {
    fileprivate var showPhotos = false
    fileprivate var showFiles = false
    fileprivate var photos: [PhotosPickerItem] = []
    fileprivate var requestedDraft: UUID?
    fileprivate var failed = false
    fileprivate var importing = false
}

/// Picker presentation lives on the editor, not on transient menu items or
/// individual ViewThatFits alternatives. A picker may outlive its original draft.
struct MediaPicker: ViewModifier {
    @Bindable var state: MediaPickerState
    let book: Notebook
    let workspace: UUID
    @Binding var media: [JournalMedia]
    let draftID: () -> UUID?
    var didChange: () -> Void = {}

    private var available: Bool {
        workspace == book.workspaceID && !book.resettingWorkspace && !book.readOnly &&
            !book.importing && !book.savingBatch && book.mediaImports == 0 && draftID() != nil
    }

    var sources: some View {
        Group {
            Button("从照片中选择", systemImage: "photo.on.rectangle") {
                state.requestedDraft = draftID()
                state.showPhotos = true
            }
            Button("从文件中选择", systemImage: JournalIcon.folder) {
                state.requestedDraft = draftID()
                state.showFiles = true
            }
        }.disabled(!available)
    }

    var button: some View {
        Menu { sources } label: {
            if state.importing {
                ProgressView().controlSize(.small).frame(width: JournalStyle.tool, height: JournalStyle.tool)
            } else {
                JournalMenuIcon(icon: "photo.badge.plus", size: 17)
            }
        }
        .quietMenu().disabled(!available)
        .accessibilityIdentifier("add-media")
        .accessibilityLabel(state.importing ? "正在添加照片或视频" : "添加照片或视频")
        .help("添加照片或视频")
    }

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $state.showPhotos, selection: $state.photos,
                          selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                          preferredItemEncoding: .current)
            .onChange(of: state.photos) { _, photos in
                guard !photos.isEmpty else { return }
                state.photos = []
                add(photos.map(MediaSource.photo), to: state.requestedDraft)
            }
            .fileImporter(isPresented: $state.showFiles, allowedContentTypes: [.image, .movie, .video],
                          allowsMultipleSelection: true) { result in
                switch result {
                case let .success(files):
                    add(files.map { .editor(.file($0)) }, to: state.requestedDraft)
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled { state.failed = true }
                }
            }
            .alert("未能添加照片或视频", isPresented: $state.failed) {
                Button("好", role: .cancel) {}
            } message: {
                Text("本次选择的文件均未添加。请检查原件是否可用及本机剩余空间，选择常用图片或 MOV、MP4、M4V 视频重试。")
            }
    }

    func remove(_ index: Int) {
        guard available, media.indices.contains(index) else { return }
        let removed = media.remove(at: index)
        didChange()
        book.discardUnpublished(removed)
    }

    func receive(_ inputs: [EditorMediaInput]) {
        add(inputs.map(MediaSource.editor), to: draftID())
    }

    private func add(_ items: [MediaSource], to id: UUID?) {
        guard let id, id == draftID(), !items.isEmpty, available else { return }
        state.importing = true
        book.mediaImports += 1
        let folder = book.mediaFolder
        Task { @MainActor in
            defer {
                book.mediaImports -= 1
                state.importing = false
            }
            var imported = [JournalMedia]()
            do {
                // Process one original at a time so a batch of movies does not
                // require space for multiple simultaneous temporary copies.
                for item in items {
                    try Task.checkCancellation()
                    imported.append(try await item.store(in: folder))
                }
                guard !Task.isCancelled, workspace == book.workspaceID, id == draftID(),
                      !book.readOnly, !book.resettingWorkspace else { throw CancellationError() }
                book.markUnpublished(imported)
                media.append(contentsOf: imported)
                didChange()
            } catch {
                // These generated files never reached a draft. Only roll back
                // this batch, in the folder where this task created it.
                for item in imported { try? item.discard(in: folder) }
                if !(error is CancellationError), workspace == book.workspaceID { state.failed = true }
            }
        }
    }
}

private enum MediaSource {
    case photo(PhotosPickerItem)
    case editor(EditorMediaInput)

    // Nonisolated async work runs outside the main actor. Use file representations
    // even for iCloud Photos and videos. No UIImage/NSImage re-encoding.
    func store(in folder: URL) async throws -> JournalMedia {
        switch self {
        case .photo(let item):
            guard let file = try await item.loadTransferable(type: ReceivedMedia.self) else {
                throw CocoaError(.fileReadUnknown)
            }
            return try file.store(in: folder)
        case .editor(.file(let url)):
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            return try JournalMedia.importFile(url, into: folder)
        #if os(macOS)
        case let .editor(.image(data, format)):
            let url = try ReceivedMedia.temporaryURL(extension: format.preferredFilenameExtension)
            try data.write(to: url, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: url) }
            return try JournalMedia.importFile(url, into: folder)
        #else
        case let .editor(.provider(provider, type)):
            let file: ReceivedMedia = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    continuation.resume(with: Result {
                        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                        return try ReceivedMedia(url, fallback: type)
                    })
                }
            }
            return try file.store(in: folder)
        #endif
        }
    }
}

// A provider's URL expires as soon as its callback returns. Keep a file copy
// only until the original has been validated and imported (or the task fails).
private final class ReceivedMedia: Transferable, Sendable {
    private let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try ReceivedMedia($0.file) }
        FileRepresentation(importedContentType: .image) { try ReceivedMedia($0.file) }
    }

    static func temporaryURL(extension ext: String?) throws -> URL {
        guard let ext, JournalMedia.imageExtensions.contains(ext) || JournalMedia.videoExtensions.contains(ext)
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        return URL.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension(ext)
    }

    init(_ source: URL, fallback: UTType? = nil) throws {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
        let ext = source.pathExtension.lowercased()
        let supported = JournalMedia.imageExtensions.contains(ext) || JournalMedia.videoExtensions.contains(ext)
        url = try Self.temporaryURL(extension: supported ? ext : fallback?.preferredFilenameExtension)
        try FileManager.default.copyItem(at: source, to: url)
    }

    func store(in folder: URL) throws -> JournalMedia {
        try JournalMedia.importFile(url, into: folder)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}
