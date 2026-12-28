import SwiftUI
#if os(iOS)
import LazyPager
#endif
import ImageIO
import UniformTypeIdentifiers
import ZulipAPI
import ZulipContent
import ZulipModel

struct ReaderMessage {
    let id: Int
    let sender: String
    let date: Date

    init(_ message: Message) {
        id = message.id
        sender = message.senderFullName
        date = Date(timeIntervalSince1970: TimeInterval(message.timestamp))
    }
}

extension EnvironmentValues {
    @Entry var readerMessage: ReaderMessage?
    @Entry var readerBlock = 0
}

struct ReaderItem: Identifiable {
    struct ID: Hashable {
        let message: Int?
        let block: Int
        let slot: Int
        let path: String
    }

    let message: ReaderMessage?
    let block: Int
    let slot: Int
    let node: ImageNode
    var id: ID {
        ID(message: message?.id, block: block, slot: slot, path: node.originalSrc ?? node.src)
    }
}

struct ReaderRequest: Identifiable {
    let id = UUID()
    let item: ReaderItem
    let thumbnail: PlatformImage?
    var source: Namespace.ID? = nil
}

extension View {
    func readerCover<Content: View>(
        _ request: Binding<ReaderRequest?>,
        @ViewBuilder content: @escaping (ReaderRequest) -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: request) { item in
            if let source = item.source {
                content(item).navigationTransition(.zoom(
                    sourceID: MessageAttachment.image(item.item.node).mediaId, in: source))
            } else {
                content(item)
            }
        }
        #else
        sheet(item: request) { item in
            content(item)
                .frame(minWidth: 440, idealWidth: 900, minHeight: 340, idealHeight: 680)
                .presentationSizing(.fitted)
        }
        #endif
    }
}

struct MediaReader: View {
    let request: ReaderRequest
    let items: [ReaderItem]
    let connection: ApiConnection
    let jump: ((Int) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var position: ReaderItem.ID?
    @State private var controls = true
    #if os(iOS)
    @State private var opacity: CGFloat = 1
    #else
    @State private var zoomed = false
    @State private var pull: CGFloat = 0
    #endif
    @State private var loaded: [String: ReaderAsset] = [:]
    @State private var failures: Set<String> = []
    @State private var attempts: [String: Int] = [:]
    private var file: URL? { loaded[current.id.path]?.file }
    private var paths: [String] {
        [index, index - 1, index + 1].compactMap { items[safe: $0]?.id.path }
    }
    @State private var exporting = false
    @State private var saveError: String?
    @FocusState private var focused: Bool

    init(request: ReaderRequest, items: [ReaderItem], connection: ApiConnection,
         jump: ((Int) -> Void)? = nil) {
        self.request = request
        self.items = items.contains(where: { $0.id == request.item.id }) ? items : [request.item]
        self.connection = connection
        self.jump = jump
        _position = State(initialValue: request.item.id)
    }

    private var index: Int { items.firstIndex { $0.id == position } ?? 0 }
    private var current: ReaderItem { items[index] }

    var body: some View {
        // Capture the current assets so hosted pages refresh when downloads finish.
        let image = { [loaded, failures, position] (item: ReaderItem) in
            ReaderImage(item: item, asset: loaded[item.id.path],
                        thumbnail: item.id == request.item.id ? request.thumbnail : nil,
                        active: item.id == position, failed: failures.contains(item.id.path)) {
                self.failures.remove(item.id.path)
                attempts[item.id.path, default: 0] += 1
            }
        }
        ZStack {
            #if os(iOS)
            Color.black.opacity(opacity).ignoresSafeArea()
            LazyPager(data: items, page: Binding(
                get: { index },
                set: { if let item = items[safe: $0] { position = item.id } }
            ), content: image)
            .zoomable(min: 1, max: 8)
            .onDismiss(backgroundOpacity: $opacity) { dismiss() }
            .onTap { controls.toggle() }
            // LazyPager retains its original index binding when the feed changes.
            .id(items.map(\.id))
            .contextMenu { actions }
            .ignoresSafeArea()
            #else
            Color.black.opacity(max(0.45, 1 - pull / 500)).ignoresSafeArea()
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { item in
                        ReaderPage(image: image(item), zoomed: $zoomed, controls: $controls,
                                   pull: $pull, close: { dismiss() })
                            .containerRelativeFrame([.horizontal, .vertical])
                            .clipped()
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .contextMenu { actions }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollDisabled(zoomed)
            .offset(y: pull)
            .ignoresSafeArea()
            #endif
            if controls { toolbar }
        }
        .preferredColorScheme(.dark)
        .presentationBackground(.clear)
        #if !os(iOS)
        .onChange(of: position) { _, _ in
            zoomed = false
        }
        #endif
        .background {
            // Keep only the focused original and its two immediate neighbors.
            // Stable path IDs let an in-flight prefetch become the visible load.
            ForEach(Array(Set(paths)), id: \.self) { path in
                Color.clear.task(id: attempts[path], priority: path == current.id.path ? .userInitiated : .utility) {
                    guard loaded[path] == nil, !failures.contains(path) else { return }
                    if path != current.id.path { try? await Task.sleep(for: .milliseconds(120)) }
                    guard !Task.isCancelled else { return }
                    if let url = await downloadMediaFile(path: path, connection: connection,
                                                         refresh: attempts[path] != nil),
                       !Task.isCancelled, let asset = await ReaderAsset.decode(url) {
                        if !Task.isCancelled { loaded[path] = asset }
                    } else if !Task.isCancelled {
                        failures.insert(path)
                    }
                }
            }
        }
        .onChange(of: paths) { _, keep in
            loaded = loaded.filter { keep.contains($0.key) }
            failures.formIntersection(keep)
            attempts = attempts.filter { keep.contains($0.key) }
        }
        .fileExporter(isPresented: $exporting, item: file.map(ReaderExport.init), contentTypes: [.data],
                      defaultFilename: file?.lastPathComponent) { result in
            if case .failure(let error) = result { saveError = error.localizedDescription }
        }
        .alert("Couldn’t Save Image", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) { Button("OK") { saveError = nil } } message: { Text(saveError ?? "") }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .onKeyPress(.space) { dismiss(); return .handled }
        .accessibilityAction(.escape) { dismiss() }
    }

    private func move(_ delta: Int) {
        guard let next = items[safe: index + delta] else { return }
        withAnimation(.snappy) { position = next.id }
    }

    @ViewBuilder private var actions: some View {
        if let file {
            ShareLink(item: file)
            Button("Save As…", systemImage: "square.and.arrow.down") { exporting = true }
            Button("Copy Image", systemImage: "doc.on.doc") {
                #if os(macOS)
                if let image = NSImage(contentsOf: file) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                }
                #else
                UIPasteboard.general.image = UIImage(contentsOfFile: file.path)
                #endif
            }
            #if os(macOS)
            Button("Open in Default App", systemImage: "arrow.up.forward.app") {
                _ = Platform.openFile(file)
            }
            #endif
        }
        if let jump, let message = current.message {
            Button("Go to Message", systemImage: "bubble.left") {
                dismiss()
                jump(message.id)
            }
        }
    }

    private var toolbar: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    readerIcon("Close", systemImage: "xmark")
                }
                Spacer()
                if let message = current.message {
                    VStack {
                        Text(message.sender).font(.headline).lineLimit(1)
                        Text(message.date.formatted()).font(.caption)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .readerPill()
                }
                Spacer()
                Menu {
                    actions
                } label: {
                    readerIcon("Actions", systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
            }
            .buttonStyle(.plain)
            Spacer()
            Text("\(index + 1) of \(items.count)")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .readerPill()
        }
        .labelStyle(.iconOnly)
        .padding([.top, .horizontal])
        .padding(.bottom, 8)
    }

    private func readerIcon(_ title: LocalizedStringKey, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 44)
            .readerPill()
            .contentShape(Circle())
    }
}

private struct ReaderImage: View {
    let item: ReaderItem
    let asset: ReaderAsset?
    let thumbnail: PlatformImage?
    let active: Bool
    let failed: Bool
    let retry: () -> Void

    var body: some View {
        ZStack {
            Group {
                if let animation = asset?.animation, active {
                    TimelineView(.animation) { context in
                        Image(decorative: animation.frame(at: context.date.timeIntervalSinceReferenceDate),
                              scale: 1).resizable()
                    }
                } else if let image = asset?.image {
                    Image(decorative: image, scale: 1).resizable()
                } else if let thumbnail {
                    Image(platform: thumbnail).resizable()
                }
            }
            .scaledToFit()
            .accessibilityLabel(item.node.alt ?? "Image")
            if failed {
                Button("Retry", systemImage: "arrow.clockwise") { retry() }
                    .readerButtonStyle()
            } else if asset == nil && thumbnail == nil {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

#if !os(iOS)
private struct ReaderPage: View {
    let image: ReaderImage
    @Binding var zoomed: Bool
    @Binding var controls: Bool
    @Binding var pull: CGFloat
    let close: () -> Void
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            image
                .scaleEffect(max(1, scale * magnification))
                .offset(x: offset.width + translation.width, y: offset.height + translation.height)
                .onTapGesture(count: 2) { setScale(scale > 1 ? 1 : 2.5) }
                .onTapGesture { controls.toggle() }
                .simultaneousGesture(MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = value.magnification }
                    .onEnded { setScale(scale * $0.magnification) })
                .simultaneousGesture(drag(in: geometry.size))
        }
        .onChange(of: image.active) { _, visible in
            if !visible { scale = 1; offset = .zero }
        }
    }

    private func setScale(_ value: CGFloat) {
        scale = min(8, max(1, value))
        zoomed = scale > 1
        offset = .zero
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture().updating($translation) { value, state, _ in
            if scale > 1 { state = value.translation }
        }.onChanged { value in
            if image.active && scale == 1 && value.translation.height > abs(value.translation.width) {
                pull = value.translation.height
            }
        }.onEnded { value in
            if scale > 1 {
                let width = CGFloat(image.asset?.image.width ?? 1)
                let height = CGFloat(image.asset?.image.height ?? 1)
                let fit = min(size.width / width, size.height / height)
                let x = max(0, (width * fit * scale - size.width) / 2)
                let y = max(0, (height * fit * scale - size.height) / 2)
                offset.width = min(x, max(-x, offset.width + value.translation.width))
                offset.height = min(y, max(-y, offset.height + value.translation.height))
            } else if pull > 100 {
                close()
            }
            withAnimation(.snappy) { pull = 0 }
        }
    }
}
#endif

private nonisolated struct ReaderAsset: Sendable {
    let image: CGImage
    let animation: AnimatedFrames?
    let file: URL

    @concurrent static func decode(_ url: URL) async -> ReaderAsset? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return ReaderAsset(image: image, animation: AnimatedFrames.load(data), file: mediaHandoffCopy(of: url))
    }
}


private nonisolated struct ReaderExport: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { SentTransferredFile($0.url) }
    }
}

private extension View {
    func readerPill() -> some View {
        #if os(visionOS)
        background(.regularMaterial, in: Capsule())
        #else
        glassEffect(.regular, in: Capsule())
        #endif
    }

    func readerButtonStyle() -> some View {
        #if os(visionOS)
        buttonStyle(.bordered)
        #else
        buttonStyle(.glass)
        #endif
    }
}
