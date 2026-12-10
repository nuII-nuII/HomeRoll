import SwiftUI
import UIKit

struct GoogleAlbumView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewerModel = AppModel()
    @State private var grid = GridController()
    @State private var columns = 5
    @State private var link = ""
    @State private var isLoading = false
    @State private var error: String?
    @State private var assets: [Asset] = []
    @State private var cells: [GridItemRef] = []
    @State private var hasMore = false
    @State private var skippedItems = 0
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            Color.appBackground.ignoresSafeArea()
            if assets.isEmpty { entry }
            else {
                albumGrid
                header
            }
        }
        .interactiveDismissDisabled()
        .onDisappear {
            // A full-screen photo viewer can also make this view disappear temporarily.
            if viewerModel.viewer == nil { reset() }
        }
        .onChange(of: viewerModel.zoomID) { _, id in
            guard viewerModel.viewer != nil, let index = assets.firstIndex(where: { $0.id == id }) else { return }
            viewerModel.zoomRect = grid.frame(of: index, reveal: true)
        }
        .fullScreenCover(item: $viewerModel.viewer, onDismiss: { viewerModel.zoomRect = nil }) { request in
            ViewerView(assets: request.assets, start: request.index, from: request.from)
                .environment(viewerModel)
                .preferredColorScheme(.dark)
                .presentationBackground(.clear)
        }
    }

    private var entry: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 50))
                Text("Google Photos").font(.largeTitle.bold())
                Text("Open a link-shared album. Anyone with its link can view the album.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                SecureField("Shared album link", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding()
                    .glassEffect(.regular, in: .capsule)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Button("Open album", systemImage: "arrow.right") { openAlbum() }
                    .buttonStyle(.glassProminent)
                    .disabled(isLoading || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if isLoading { ProgressView() }
                Button("Back to HomeRoll", action: close)
                    .buttonStyle(.glass)
            }
            .frame(maxWidth: 460)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var albumGrid: some View {
        PhotoGrid(items: cells, columns: columns, topInset: 125, controller: grid, fit: false,
                  selection: nil, highlight: nil, hiddenID: viewerModel.viewer == nil ? nil : viewerModel.zoomID, me: "",
                  onTop: { _ in }, onShow: { _ in }, onColumns: { columns = $0 },
                  onOpen: { index, rect in viewerModel.open(assets, at: index, from: rect) },
                  onToggle: { _ in }, onSelect: { _ in }, menu: { _ in UIMenu(children: []) },
                  autoplay: false, showsScrollIndicator: true,
                  scrubLabel: { index in
                      guard assets.indices.contains(index), assets[index].date != .distantPast else { return nil }
                      return Fmt.monthYear.string(from: assets[index].date)
                  }, readOnly: true)
            .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Google Photos").font(.title2.bold())
                if hasMore { Text("First page of this shared album").font(.footnote) }
                if skippedItems > 0 { Text("Some items could not be read.").font(.footnote) }
            }
            Spacer()
            Button("Change album", systemImage: "link") { reset() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 24)
        .background(alignment: .top) { TopBlur() }
    }

    private func openAlbum() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        let input = link
        loadTask = Task { @MainActor in
            do {
                let album = try await SharedGoogleAlbum.load(input)
                try Task.checkCancellation()
                let loaded = GoogleAlbumImages.shared.install(album.items)
                assets = loaded
                cells = loaded.map { .asset($0, bucket: "") }
                hasMore = album.hasMore
                skippedItems = album.skippedItems
                link = ""
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? SharedGoogleAlbum.ReadError)?.errorDescription
                    ?? String(localized: "Could not connect to Google Photos. Try again.")
            }
            isLoading = false
            loadTask = nil
        }
    }

    private func reset() {
        loadTask?.cancel()
        loadTask = nil
        isLoading = false
        GoogleAlbumImages.shared.remove(assets.map(\.id))
        assets = []
        cells = []
        link = ""
        error = nil
    }

    private func close() {
        reset()
        dismiss()
    }
}
