import SwiftUI
import AVKit
import AppKit
import UniformTypeIdentifiers

struct PhotosView: View {
    @ObservedObject var model: AppModel
    @State private var viewingIndex: Int?
    @State private var marquee: CGRect?
    @State private var marqueeBase: Set<String> = []
    @State private var frames: [String: CGRect] = [:]

    /// Drag a rectangle over photos to select them (hold shift to add to the current selection).
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("grid"))
            .onChanged { v in
                if marquee == nil { marqueeBase = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command) ? model.selectedMedia : [] }
                let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                               width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                marquee = r
                model.selectedMedia = marqueeBase.union(frames.filter { $0.value.intersects(r) }.map(\.key))
            }
            .onEnded { _ in marquee = nil }
    }
    private var photoList: [MediaItem] { model.media }

    private var groups: [(String, [MediaItem])] {
        let g = Dictionary(grouping: model.media) { $0.date.formatted(.dateTime.month(.wide).year()) }
        return g.map { ($0.key, $0.value) }.sorted { ($0.1.first?.date ?? .distantPast) > ($1.1.first?.date ?? .distantPast) }
    }

    var body: some View {
        photosBody
            .task {   // test hook: open the viewer on the second photo
                if ProcessInfo.processInfo.environment["PARITY_SELECT_DEMO"] != nil {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    if model.media.count > 8 { model.tapSelect(model.media[1].id, shift: false); model.tapSelect(model.media[3].id, shift: true); model.tapSelect(model.media[7].id, shift: false) }
                }
                guard ProcessInfo.processInfo.environment["PARITY_OPEN_VIEWER"] != nil else { return }
                try? await Task.sleep(nanoseconds: 800_000_000)
                if photoList.count > 2 { viewingIndex = Int(ProcessInfo.processInfo.environment["PARITY_OPEN_VIEWER"] ?? "") ?? 1 }
            }
    }

    private var photosBody: some View {
        ZStack {
            VStack(spacing: 0) {
                PageHeader(title: model.selectedAlbum?.name ?? "Photos",
                           subtitle: model.selectedAlbum != nil ? "\(model.selectedAlbum!.count) items" : (model.media.isEmpty ? "" : "\(model.media.count)\(model.mediaDone ? "" : "+") recent photos and videos")) {
                    HStack(spacing: 8) {
                        Button(model.selecting ? "Done" : "Select") { if model.selecting { model.clearSelection() } else { model.selecting = true } }
                            .disabled(model.media.isEmpty)
                        Button { model.refreshAlbums(); model.refreshMedia(reset: true) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(RoundStyle(size: 34)).help("Refresh").accessibilityLabel("Refresh photos")
                    }
                }
                if model.selecting { SelectionBar(model: model) }
                else if !model.albums.isEmpty { AlbumStrip(model: model) }
                if model.media.isEmpty {
                    if model.mediaLoading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                    else { EmptyState(icon: "photo.on.rectangle", title: "No photos yet", subtitle: model.connected ? "Allow photo access on your phone, then tap refresh." : "Connect your phone to see its gallery.") }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16, pinnedViews: .sectionHeaders) {
                            ForEach(groups, id: \.0) { title, items in
                                Section {
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 12)], spacing: 12) {
                                        ForEach(items) { it in
                                            Thumb(model: model, item: it, selecting: model.selecting, selected: model.selectedMedia.contains(it.id))
                                                .background { if model.selecting { GeometryReader { g in
                                                    Color.clear.preference(key: ThumbFrames.self, value: [it.id: g.frame(in: .named("grid"))])
                                                } } }
                                                .onTapGesture {
                                                    let f = NSEvent.modifierFlags
                                                    if f.contains(.shift) || f.contains(.command) || model.selecting { model.tapSelect(it.id, shift: f.contains(.shift)) }
                                                    else { open(it) }
                                                }
                                                .onAppear { if it.id == model.media.last?.id && !model.mediaDone { model.refreshMedia(reset: false) } }
                                        }
                                    }
                                } header: {
                                    Text(title).pbSection().padding(.vertical, 8).padding(.horizontal, 4)
                                        .frame(maxWidth: .infinity, alignment: .leading).background(Color.pbTop)
                                }
                            }
                        }.padding(.horizontal, 28).padding(.bottom, 24)
                        .coordinateSpace(name: "grid")
                        .overlay(alignment: .topLeading) {
                            if let r = marquee {
                                Rectangle().fill(Color.pbAccent.opacity(0.3))
                                    .overlay(Rectangle().strokeBorder(Color.pbDark, lineWidth: 1))
                                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
                            }
                        }
                        .onPreferenceChange(ThumbFrames.self) { frames = $0 }
                        .gesture(model.selecting ? marqueeGesture : nil)
                    }
                }
            }
            if viewingIndex == nil {
                Button("") { model.selectAll() }.keyboardShortcut("a", modifiers: .command).opacity(0).frame(width: 0, height: 0)
                if model.selecting { Button("") { model.clearSelection() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0) }
            }
            if viewingIndex != nil, !photoList.isEmpty {
                PhotoViewer(model: model, items: photoList, index: Binding(get: { min(viewingIndex ?? 0, photoList.count - 1) }, set: { viewingIndex = $0 })) { viewingIndex = nil }
                    .transition(.opacity)
            }
        }
    }

    func open(_ it: MediaItem) {
        viewingIndex = photoList.firstIndex { $0.id == it.id }
    }
}

struct AlbumStrip: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button("All photos") { model.selectAlbum(nil) }.buttonStyle(ChipStyle(on: model.selectedAlbum == nil))
                ForEach(model.albums) { a in
                    Button("\(a.name)  \(a.count)") { model.selectAlbum(a) }.buttonStyle(ChipStyle(on: model.selectedAlbum?.id == a.id))
                }
            }.padding(.horizontal, 28).padding(.vertical, 8)
        }
    }
}

struct ThumbFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct Thumb: View {
    @ObservedObject var model: AppModel
    let item: MediaItem
    var selecting = false
    var selected = false
    @State private var image: NSImage?
    @State private var hover = false

    private var tile: some View {
        let r: CGFloat = 18
        return Color.pbWell
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFill().transition(.opacity) }
                else { ProgressView().controlSize(.small) }
            }
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(selected ? Color.pbDark : Color.pbHair, lineWidth: selected ? 3 : 0.75))
            .overlay(alignment: .bottomLeading) {
                if item.video {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        Text(durationText(item.duration)).font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.pbDarkInk).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.pbDark)).padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Selection check: always visible while selecting, appears on hover otherwise (click it to start selecting).
                if selecting || hover || selected {
                    ZStack {
                        Circle().fill(selected ? Color.pbDark : Color.pbCard.opacity(0.9))
                        Circle().strokeBorder(selected ? Color.clear : Color.pbDark.opacity(0.6), lineWidth: 1.5)
                        if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.pbDarkInk) }
                    }
                    .frame(width: 24, height: 24).padding(8)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .scaleEffect(selected ? 0.94 : 1)
            .animation(.snappy(duration: 0.18), value: selected)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }

    var body: some View {
        Group {
            // While selecting, dragging draws a selection rectangle instead of dragging a file out.
            if selecting { tile } else {
                tile
                .onDrag {
                // Drag to Finder, the Desktop, Mail, Slack, a browser... The original is pulled from the phone when the drop happens.
                let p = NSItemProvider()
                p.suggestedName = (item.name as NSString).deletingPathExtension
                let type = UTType(filenameExtension: (item.name as NSString).pathExtension) ?? (item.video ? .movie : .image)
                let m = model, it = item
                p.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
                    DispatchQueue.main.async {
                        m.fullMedia(it) { url in
                            if let url {
                                // hand over a copy with the real file name so the drop lands as "IMG_1234.jpg"
                                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                                try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                                let dest = tmp.appendingPathComponent(it.name)
                                try? FileManager.default.copyItem(at: url, to: dest)
                                completion(dest, false, nil)
                            } else { completion(nil, false, NSError(domain: "Parity", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn't fetch the original from your phone"])) }
                        }
                    }
                    return nil
                }
                return p
            } preview: {
                Group { if let image { Image(nsImage: image).resizable().scaledToFill() } else { Color.gray } }
                    .frame(width: 110, height: 110).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            }
        }
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .onAppear { model.thumbnail(item.id) { image = $0 } }
    }
}

/// Full-screen viewer. Two-finger swipe on the trackpad drags the photos sideways with your fingers and snaps to the
/// next or previous one; arrow keys and the side buttons work too.
struct PhotoViewer: View {
    @ObservedObject var model: AppModel
    let items: [MediaItem]
    @Binding var index: Int
    let close: () -> Void

    @State private var drag: CGFloat = 0
    @State private var width: CGFloat = 900
    @State private var tracking = false
    @State private var monitor: Any?
    @State private var url: URL?
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var basePan: CGSize = .zero
    @State private var area: CGSize = CGSize(width: 900, height: 600)
    @FocusState private var focused: Bool

    private var current: MediaItem? { items.indices.contains(index) ? items[index] : nil }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                ZStack {
                    ForEach(max(0, index - 1)...min(items.count - 1, index + 1), id: \.self) { i in
                        ViewerPage(model: model, item: items[i], isCurrent: i == index, zoom: i == index ? zoom : 1, pan: i == index ? pan : .zero)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .offset(x: CGFloat(i - index) * geo.size.width + drag)
                    }
                    HStack {
                        arrow("chevron.left", enabled: index > 0) { go(index - 1) }
                        Spacer()
                        arrow("chevron.right", enabled: index < items.count - 1) { go(index + 1) }
                    }.padding(.horizontal, 16)
                }
                .clipped()
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .onChanged { v in setZoom(baseZoom * v.magnification) }
                    .onEnded { _ in baseZoom = zoom; if zoom <= 1.02 { resetZoom() } })
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    if zoom > 1.02 { withAnimation(.easeOut(duration: 0.2)) { resetZoom() } } else { withAnimation(.easeOut(duration: 0.2)) { setZoom(2.5); baseZoom = 2.5 } }
                })
                .simultaneousGesture(DragGesture(minimumDistance: 3)
                    .onChanged { v in if zoom > 1.02 { pan = clampPan(CGSize(width: basePan.width + v.translation.width, height: basePan.height + v.translation.height)) } }
                    .onEnded { _ in basePan = pan })
                .onAppear { width = geo.size.width; area = geo.size }
                .onChange(of: geo.size) { _, z in width = z.width; area = z }
            }
        }
        .background(Color.black.onTapGesture(perform: close))
        .preferredColorScheme(.dark)
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.leftArrow) { go(index - 1); return .handled }
        .onKeyPress(.rightArrow) { go(index + 1); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "+=")) { _ in withAnimation(.easeOut(duration: 0.15)) { stepZoom(1.5) }; return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "-_")) { _ in withAnimation(.easeOut(duration: 0.15)) { stepZoom(1 / 1.5) }; return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "0")) { _ in withAnimation(.easeOut(duration: 0.15)) { resetZoom() }; return .handled }
        .onExitCommand(perform: close)
        .onAppear { focused = true; installMonitor(); loadURL() }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
        .onChange(of: index) { _, _ in resetZoom(); loadURL() }
        .onReceive(NotificationCenter.default.publisher(for: .pbMediaReady)) { _ in loadURL() }
    }

    // MARK: layout

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30) }
                .buttonStyle(.plain).background(Circle().fill(.white.opacity(0.16))).keyboardShortcut(.cancelAction)
            VStack(spacing: 1) {
                Text(current?.name ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text("\(index + 1) of \(items.count)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity).padding(.horizontal, 8).layoutPriority(-1)
            if current?.video == false {
                HStack(spacing: 0) {
                    zoomButton("minus") { withAnimation(.easeOut(duration: 0.15)) { stepZoom(1 / 1.5) } }
                    Button { withAnimation(.easeOut(duration: 0.15)) { resetZoom() } } label: {
                        Text("\(Int((zoom * 100).rounded()))%").font(.system(size: 12, weight: .medium)).monospacedDigit().frame(width: 48, height: 30)
                    }.buttonStyle(.plain).help("Fit to window (0)")
                    zoomButton("plus") { withAnimation(.easeOut(duration: 0.15)) { stepZoom(1.5) } }
                }.background(Capsule().fill(.white.opacity(0.16))).fixedSize()
            }
            if let url {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Circle().fill(.white.opacity(0.16)))
                }.buttonStyle(.plain).help("Share")
            }
            pill("Save", "square.and.arrow.down") { if let url { save(url) } }.opacity(url == nil ? 0.4 : 1).disabled(url == nil).fixedSize()
            pill("Show in Finder", "folder") { if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }.opacity(url == nil ? 0.4 : 1).disabled(url == nil).fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Color.black)
        .zIndex(1)
    }

    private func zoomButton(_ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 32, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(icon == "plus" ? "Zoom in (+)" : "Zoom out (-)")
    }

    // MARK: zoom

    private func setZoom(_ z: CGFloat) { zoom = min(max(z, 0.8), 8); pan = clampPan(pan) }
    private func stepZoom(_ f: CGFloat) { let z = min(max(zoom * f, 1), 8); setZoom(z); baseZoom = zoom; if zoom <= 1.02 { resetZoom() } }
    private func resetZoom() { zoom = 1; baseZoom = 1; pan = .zero; basePan = .zero }
    /// Keeps the picture from being dragged completely out of view.
    private func clampPan(_ p: CGSize) -> CGSize {
        let mx = max(0, area.width * (zoom - 1) / 2), my = max(0, area.height * (zoom - 1) / 2)
        return CGSize(width: min(max(p.width, -mx), mx), height: min(max(p.height, -my), my))
    }

    private func arrow(_ name: String, enabled: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: name).font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38) }
            .buttonStyle(.plain).background(Circle().fill(.white.opacity(0.14))).foregroundStyle(.white)
            .opacity(enabled ? 1 : 0).disabled(!enabled)
    }

    private func pill(_ t: String, _ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Label(t, systemImage: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(.white.opacity(0.16)))
        }.buttonStyle(.plain)
    }

    // MARK: paging

    private func go(_ i: Int) {
        let t = min(max(0, i), items.count - 1)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { index = t; drag = 0 }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) {   // ⌘ or ⌥ + scroll = zoom
                let f = 1 + e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.05)
                setZoom(zoom * f); baseZoom = zoom
                if e.phase.contains(.ended) && zoom <= 1.02 { resetZoom() }
                return nil
            }
            if zoom > 1.02 {                                                                    // zoomed in: scrolling moves the picture
                if e.hasPreciseScrollingDeltas { pan = clampPan(CGSize(width: pan.width + e.scrollingDeltaX, height: pan.height + e.scrollingDeltaY)); basePan = pan; return nil }
                return e
            }
            guard e.hasPreciseScrollingDeltas else { return e }
            if e.phase.contains(.began) { tracking = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) }
            guard tracking else { return e }
            if e.phase.contains(.changed) || e.phase.contains(.began) {
                var dx = e.scrollingDeltaX
                if (drag > 0 && index == 0) || (drag < 0 && index == items.count - 1) { dx *= 0.35 }   // rubber band at the ends
                drag += dx
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
                tracking = false
                let flick = e.scrollingDeltaX
                if (drag > width * 0.18 || flick > 6) && index > 0 { go(index - 1) }
                else if (drag < -width * 0.18 || flick < -6) && index < items.count - 1 { go(index + 1) }
                else { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { drag = 0 } }
            }
            return nil
        }
    }

    private func loadURL() {
        url = nil
        guard let it = current else { return }
        if it.video { url = model.cachedMedia(it); return }   // videos are fetched only when you press play
        model.fullMedia(it) { u in if current?.id == it.id { url = u } }
    }

    private func save(_ u: URL) {
        guard let it = current else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Parity")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(it.name)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: u, to: dest)
        model.flashToast("Saved to Downloads")
        NSWorkspace.shared.activateFileViewerSelecting([dest])
    }
}

/// One photo in the viewer: the small thumbnail shows instantly, the original replaces it when the current page has it.
extension Notification.Name { static let pbMediaReady = Notification.Name("pbMediaReady") }

struct ViewerPage: View {
    let model: AppModel
    let item: MediaItem
    let isCurrent: Bool
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    @State private var thumb: NSImage?
    @State private var full: NSImage?
    @State private var url: URL?
    @State private var videoURL: URL?
    @State private var fetching = false
    @State private var unplayable = false

    var body: some View {
        ZStack {
            if item.video { videoBody }
            else if let full {
                if zoom > 1.02 {
                    Image(nsImage: full).resizable().scaledToFit().scaleEffect(zoom).offset(pan)
                } else {
                    Image(nsImage: full).resizable().scaledToFit().scaleEffect(zoom).offset(pan)
                        .onDrag { url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                            preview: { Image(nsImage: full).resizable().scaledToFit().frame(width: 140, height: 140) }
                }
            } else if let thumb {
                Image(nsImage: thumb).resizable().scaledToFit().overlay(alignment: .bottom) {
                    if isCurrent { ProgressView().controlSize(.small).padding(8).background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 16) }
                }
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .padding(.horizontal, 72).padding(.bottom, 20)
        .onAppear {
            model.thumbnail(item.id) { thumb = $0 }
            if item.video { videoURL = model.cachedMedia(item) } else if isCurrent { loadFull() }
        }
        .onChange(of: isCurrent) { _, now in if now && !item.video { loadFull() } }
    }

    /// Poster with a play button; the original is fetched when you press it, then plays right here.
    @ViewBuilder private var videoBody: some View {
        if let videoURL, !unplayable {
            InlineVideo(url: videoURL, active: isCurrent, onUnplayable: { unplayable = true })
        } else {
            ZStack {
                if let thumb { Image(nsImage: thumb).resizable().scaledToFit() } else { Color.white.opacity(0.05) }
                if unplayable, let videoURL {
                    VStack(spacing: 12) {
                        Text("macOS can't play this format here").font(.system(size: 14, weight: .semibold))
                        Text(item.name).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        Button("Open in default player") { NSWorkspace.shared.open(videoURL) }.buttonStyle(.borderedProminent)
                    }.padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Button { play() } label: {
                        VStack(spacing: 8) {
                            if fetching { ProgressView().controlSize(.large) }
                            else { Image(systemName: "play.fill").font(.system(size: 26)).frame(width: 68, height: 68).background(.ultraThinMaterial, in: Circle()) }
                            Text(fetching ? "Loading from your phone…" : "\(durationText(item.duration)) · \(sizeText(item.size))").font(.system(size: 12, weight: .medium))
                        }.foregroundStyle(.white)
                    }.buttonStyle(.plain).disabled(fetching)
                }
            }
        }
    }

    private func play() {
        fetching = true
        model.fullMedia(item) { u in
            fetching = false
            if let u { videoURL = u; NotificationCenter.default.post(name: .pbMediaReady, object: nil) }
            else { model.flashToast("Couldn't load the video from your phone", icon: "exclamationmark.circle.fill") }
        }
    }

    private func loadFull() {
        guard full == nil else { return }
        model.fullMedia(item) { u in url = u; if let u { DispatchQueue.global(qos: .userInitiated).async { let i = NSImage(contentsOf: u); _ = i?.cgImage(forProposedRect: nil, context: nil, hints: nil); DispatchQueue.main.async { full = i } } } }
    }

    private func sizeText(_ b: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }
}

/// Native macOS player (scrubber, volume, full screen). Pauses when you swipe to another item.
struct InlineVideo: NSViewRepresentable {
    let url: URL
    let active: Bool
    let onUnplayable: () -> Void

    final class Coord { var loaded: URL? }
    func makeCoordinator() -> Coord { Coord() }
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.controlsStyle = .floating; v.showsFullScreenToggleButton = true
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if context.coordinator.loaded != url {
            context.coordinator.loaded = url
            let asset = AVURLAsset(url: url)
            Task { @MainActor in
                let ok = (try? await asset.load(.isPlayable)) ?? false
                if ok { v.player = AVPlayer(playerItem: AVPlayerItem(asset: asset)); if active { v.player?.play() } }
                else { onUnplayable() }
            }
        }
        if !active { v.player?.pause() }
    }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: Coord) { v.player?.pause(); v.player = nil }
}

// MARK: - Multi-select actions

struct SelectionBar: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.selectedMedia.isEmpty ? "Select photos" : "\(model.selectedMedia.count) selected").font(.system(size: 15, weight: .semibold))
                if model.selectedMedia.isEmpty { Text("Click or drag over photos. Shift-click selects a range. ⌘A selects all.").font(.system(size: 12)).foregroundStyle(Color.pbSub) }
            }
            Spacer()
            if let b = model.bulk {
                ProgressView(value: Double(b.done), total: Double(max(1, b.total))).tint(Color.pbDark).frame(width: 120)
                Text("Saving \(min(b.done + 1, b.total)) of \(b.total)").font(.system(size: 12)).foregroundStyle(Color.pbSub)
            } else {
                Button(model.selectedMedia.count == model.media.count ? "Deselect all" : "Select all") {
                    if model.selectedMedia.count == model.media.count { model.selectedMedia = [] } else { model.selectAll() }
                }.buttonStyle(.pbGhostSmall)
                Button("Save to Downloads") { model.saveToDownloads(model.selectedItems) { model.clearSelection() } }
                    .buttonStyle(.pbInkSmall).disabled(model.selectedMedia.isEmpty)
                DragHandle(model: model).opacity(model.selectedMedia.isEmpty ? 0.4 : 1)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .raised(26, small: true).padding(.horizontal, 28).padding(.bottom, 8)
    }
}

/// "Drag N to Finder": starts a real multi-file drag (file promises) so all selected originals can be dropped anywhere at once.
struct DragHandle: View {
    let model: AppModel
    var body: some View {
        Label("Drag to Finder", systemImage: "hand.draw").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.pbAccentInk)
            .padding(.horizontal, 16).frame(height: 34).background(Capsule().fill(Color.pbAccent))
            .overlay(DragSourceView(model: model))
            .help("Drag the selected photos out of the app")
    }
}

struct DragSourceView: NSViewRepresentable {
    let model: AppModel
    func makeNSView(context: Context) -> DragNSView { let v = DragNSView(); v.model = model; return v }
    func updateNSView(_ v: DragNSView, context: Context) { v.model = model }
}

final class DragNSView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var model: AppModel?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let model, !model.selectedMedia.isEmpty else { return }
        let items = model.selectedItems
        var dragItems: [NSDraggingItem] = []
        for (i, it) in items.enumerated() {
            let type = UTType(filenameExtension: (it.name as NSString).pathExtension) ?? (it.video ? .movie : .image)
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = it
            let di = NSDraggingItem(pasteboardWriter: provider)
            let icon = NSWorkspace.shared.icon(for: type); icon.size = NSSize(width: 48, height: 48)
            di.setDraggingFrame(NSRect(x: CGFloat(i % 5) * 6, y: CGFloat(i % 5) * -6, width: 48, height: 48), contents: icon)
            dragItems.append(di)
        }
        beginDraggingSession(with: dragItems, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (filePromiseProvider.userInfo as? MediaItem)?.name ?? "photo.jpg"
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        guard let it = filePromiseProvider.userInfo as? MediaItem else { return completionHandler(CocoaError(.fileNoSuchFile)) }
        DispatchQueue.main.async { [weak self] in
            guard let model = self?.model else { return completionHandler(CocoaError(.fileNoSuchFile)) }
            model.fullMedia(it) { src in
                guard let src else { return completionHandler(NSError(domain: "Parity", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn't fetch \(it.name) from your phone"])) }
                do {
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.copyItem(at: src, to: url)
                    completionHandler(nil)
                } catch { completionHandler(error) }
            }
        }
    }
}
