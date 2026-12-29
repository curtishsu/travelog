import SwiftUI

/// A photo decoded at the size it's shown. Give it a frame, and it fills or fits that area.
struct RemotePhoto: View {
    private struct Request: Equatable {
        let url: String
        let target: PhotoTarget?
    }

    let url: String
    /// A smaller version to show while the main one loads.
    var previewURL: String?
    var contentMode: ContentMode = .fill
    @Environment(TripStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var shownURL: String?
    @State private var target: PhotoTarget?
    @State private var hasFailed = false

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                } else if hasFailed {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .contentShape(.rect)
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                guard size.width > 0, size.height > 0 else { return }
                let target = PhotoTarget(size: size, scale: displayScale, fills: contentMode == .fill)
                self.target = target
                // Photos already in memory appear without a flash of the placeholder.
                if image == nil, let cached = store.cachedPhoto(for: url, target: target) { show(cached, animated: false) }
            }
            .task(id: Request(url: url, target: target)) { await load() }
    }

    private func load() async {
        guard let target else { return }
        if shownURL != url { image = nil }
        hasFailed = false
        if let cached = store.cachedPhoto(for: url, target: target) { return show(cached, animated: false) }

        async let main = store.photo(for: url, target: target)
        if image == nil, let previewURL, let preview = await store.photo(for: previewURL, target: target), !Task.isCancelled {
            show(preview, animated: true)
        }
        let loaded = await main
        guard !Task.isCancelled else { return }
        if let loaded {
            show(loaded, animated: image == nil)
        } else if image == nil {
            hasFailed = true
        }
    }

    private func show(_ newImage: UIImage, animated: Bool) {
        shownURL = url
        withAnimation(animated ? .easeOut(duration: 0.2) : nil) { image = newImage }
    }
}

struct PhotoStrip: View {
    let photos: [TripPhoto]
    @State private var opened: TripPhoto?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(photos) { photo in
                    Button { opened = photo } label: {
                        RemotePhoto(url: photo.thumbnailURL)
                            .frame(width: 140, height: 140)
                            .clipShape(.rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open photo")
                }
            }
        }
        .frame(height: 140)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .fullScreenCover(item: $opened) { PhotoPager(photos: photos, selection: $0.id) }
    }
}

private struct PhotoPager: View {
    let photos: [TripPhoto]
    @State var selection: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(photos) { photo in
                    RemotePhoto(url: photo.fullURL, previewURL: photo.thumbnailURL, contentMode: .fit).tag(photo.id)
                }
            }
            .tabViewStyle(.page)
            .background(.black)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
