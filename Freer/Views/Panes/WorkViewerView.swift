import SwiftUI
import UIKit
import AVFoundation
import FCDomain
import FCUI

/// What the viewer shows: a work's own file, or a work's cover.
enum ViewedWork: Identifiable {
    case media(MediaKind, MediaRecord)
    case text(TextRecord)
    /// The FEIP24 Image a work's `cover` names (its id, not a DID).
    case cover(String)

    var id: String {
        switch self {
        case .media(_, let r): return "m:" + r.id
        case .text(let r): return "t:" + r.id
        case .cover(let id): return "c:" + id
        }
    }

    var title: String {
        switch self {
        case .media(_, let r):
            return r.title?.isEmpty == false ? r.title! : String(localized: "Untitled")
        case .text(let r):
            return r.title?.isEmpty == false ? r.title! : String(localized: "Untitled")
        case .cover:
            return String(localized: "Cover")
        }
    }
}

extension View {
    /// Presents ``WorkViewerView`` full screen while `item` is set.
    func workViewer(_ item: Binding<ViewedWork?>, session: ActiveSession) -> some View {
        fullScreenCover(item: item) { work in
            WorkViewerView(session: session, work: work)
        }
    }
}

/// A work's content on a screen of its own. Opening it is the request to
/// download: a row's thumbnail and the reader's open buttons lead here,
/// and nothing else fetches these bytes unasked.
/// Fetches a work (this device, then our DISK, the record's DISKs, the
/// publisher's), showing the download's progress, and then shows it: a
/// picture, a playing video, a sound, a document. A picture can be
/// zoomed, and a tap on it (or its ⛶ button) hides the title, the button
/// row and the status bar; a video has the player's own full-screen button.
struct WorkViewerView: View {
    let session: ActiveSession
    let work: ViewedWork
    @Environment(\.dismiss) private var dismiss

    @State private var url: URL?
    @State private var picture: NSImage?
    @State private var player: AVPlayer?
    @State private var loading = true
    @State private var failure: String?
    @State private var transfer: TransferProgress?
    /// For a cover: the Image it resolved to.
    @State private var coverRecord: MediaRecord?
    @State private var fullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            if !fullScreen {
                titleRow
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if url != nil && !fullScreen {
                Divider()
                HStack(spacing: 16) {
                    Button {
                        if let url { _ = FileOpening.open(url, named: suggestedName) }
                    } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                    Button { saveCopy() } label: { Label("Save a copy…", systemImage: "square.and.arrow.down") }
                    Spacer()
                }
                .padding(12)
            }
        }
        .background(fullScreen ? Color.black : Color.clear)
        .statusBarHidden(fullScreen)
        .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
        .animation(.easeInOut(duration: 0.2), value: fullScreen)
        .task { await load() }
    }

    private var titleRow: some View {
            HStack {
                Text(work.title).font(.headline).lineLimit(1)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2)
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Close"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Fetching…").foregroundStyle(.secondary)
                }
                if let transfer {
                    TransferProgressLine(progress: transfer).frame(maxWidth: 420)
                }
            }
            .padding(24)
        } else if let failure {
            VStack(spacing: 10) {
                CopyableLabel(String(localized: "Could not be fetched"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                CopyableText(failure, font: .caption).foregroundStyle(.secondary)
                Button("Try again") { Task { await load() } }
            }
            .padding(24)
            .frame(maxWidth: 520)
        } else if let url {
            switch shownKind {
            case .picture:
                if let picture {
                    ZoomableImage(Image(nsImage: picture), size: picture.size) { fullScreen.toggle() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black)
                        .overlay(alignment: .bottomTrailing) { fullScreenButton }
                } else {
                    undecodable
                }
            case .video:
                VideoPlayerView(player: player ?? Self.videoPlayer(url, format: format))
                    .background(Color.black)
            case .sound:
                AudioPlaybackView(url: url, format: format)
                    .padding(24)
                    .frame(maxWidth: 520)
            case .document:
                ScrollView {
                    PublishDocumentView(url: url, format: format, title: documentTitle)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var fullScreenButton: some View {
        Button { fullScreen.toggle() } label: {
            Image(systemName: fullScreen
                  ? "arrow.down.right.and.arrow.up.left"
                  : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.black.opacity(0.4)))
        }
        .accessibilityLabel(fullScreen ? Text("Exit full screen") : Text("Full screen"))
        .padding(16)
    }

    private var undecodable: some View {
        VStack(spacing: 6) {
            CopyableLabel(String(localized: "Fetched, but not something macOS can show"), systemImage: "questionmark.square")
                .foregroundStyle(.orange)
            Text("The bytes hash to the carved document ID, so this is the right file. Open it to hand it to another app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private enum Shown { case picture, video, sound, document }

    private var shownKind: Shown {
        switch work {
        case .media(.image, _), .cover: return .picture
        case .media(.video, _): return .video
        case .media(.sound, _): return .sound
        case .text: return .document
        }
    }

    private var format: String? {
        switch work {
        case .media(_, let r): return r.format
        case .text(let r): return r.format
        case .cover: return coverRecord?.format
        }
    }

    private var documentTitle: String {
        if case .text(let r) = work { return r.name }
        return work.title
    }

    private var suggestedName: String {
        if case .text(let r) = work { return r.name }
        let fallback: String
        switch shownKind {
        case .picture: fallback = "png"
        case .sound: fallback = "m4a"
        case .video: fallback = "mp4"
        case .document: fallback = "txt"
        }
        let ext = (url?.pathExtension).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        return "\(work.title).\(ext)"
    }

    private func load() async {
        loading = true
        failure = nil
        transfer = nil
        let body = session.publishBody
        let did: String
        let publisher: String?
        let locas: [String]?
        let hat: Hat?
        switch work {
        case .media(_, let r):
            guard let d = r.did, !d.isEmpty else { return fail(String(localized: "This record has no file.")) }
            (did, publisher, locas, hat) = (d, r.publisher, r.locas, try? Hat.fromMedia(r))
        case .text(let r):
            guard let d = r.did, !d.isEmpty else { return fail(String(localized: "This record has no body.")) }
            (did, publisher, locas, hat) = (d, r.publisher, r.locas, try? Hat.fromText(r))
        case .cover(let id):
            guard let r = await CoverRecords.shared.record(id, session: session),
                  let d = r.did, d.count == 64 else {
                return fail(String(localized: "The cover \(id.elidingMiddle(head: 8, tail: 6)) is not an image on chain."))
            }
            guard !r.isDeleted else { return fail(String(localized: "The cover image was deleted by its publisher.")) }
            coverRecord = r
            (did, publisher, locas, hat) = (d, r.publisher, r.locas, try? Hat.fromMedia(r))
        }
        let meter = TransferMeter { received, total in
            var t = transfer ?? TransferProgress()
            if let total {
                t.total = total
                t.received = 0
            } else if let received {
                t.received = received
            }
            transfer = t
        }
        fetchCover()
        do {
            let wasLocal = body.isLocal(did: did)
            if !wasLocal, let size = await body.diskSize(did: did) { meter.onTotal(size) }
            let fetched = try await body.fetchURL(
                did: did, publisher: publisher, locas: locas, work: hat, progress: meter.progress
            )
            let decoded: NSImage? = shownKind == .picture
                ? await Task.detached { NSImage(contentsOf: fetched) }.value
                : nil
            url = fetched
            picture = decoded
            if shownKind == .video {
                let p = Self.videoPlayer(fetched, format: format)
                player = p
                p.play()
            }
            transfer = nil
            loading = false
            // Rows on screen showing this work, or this cover, draw it
            // now rather than on their next reload.
            if !wasLocal { CoverRecords.shared.kept.insert(did) }
        } catch {
            fail(String(describing: error))
        }
    }

    /// Playing a Video (or reading a Text) fetches its cover too, so the
    /// list's row shows the cover from then on: the sign that the work is
    /// on this device. Runs beside the work's own download; rows already
    /// on screen pick it up through `CoverRecords.kept`.
    private func fetchCover() {
        let cover: String?
        switch work {
        case .media(.video, let r), .media(.sound, let r): cover = r.cover
        case .text(let r): cover = r.cover
        default: cover = nil
        }
        guard let cover, !cover.isEmpty else { return }
        let session = session
        Task {
            guard let r = await CoverRecords.shared.record(cover, session: session),
                  !r.isDeleted, let did = r.did, did.count == 64 else { return }
            let body = session.publishBody
            if !body.isLocal(did: did) {
                guard (try? await body.fetchURL(
                    did: did, publisher: r.publisher, locas: r.locas, work: try? Hat.fromMedia(r)
                )) != nil else { return }
            }
            CoverRecords.shared.kept.insert(did)
        }
    }

    private static func videoPlayer(_ url: URL, format: String?) -> AVPlayer {
        AVPlayer(playerItem: AVPlayerItem(asset: mediaAsset(url, format: format, fallback: "video/mp4")))
    }

    private func fail(_ why: String) {
        failure = why
        transfer = nil
        loading = false
    }

    private func saveCopy() {
        guard let source = url else { return }
        let name = suggestedName
        Task { @MainActor in
            _ = try? await FilePanel.export(named: name) { target in
                try FileManager.default.copyItem(at: source, to: target)
            }
        }
    }
}

/// The icon behind a reader's Document or Cover ID: it shows the work
/// (or the cover) on the viewer, which downloads it if need be.
struct WorkOpenButton: View {
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Open"))
    }
}
