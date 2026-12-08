import SwiftUI

struct AlbumsView: View {
    @State private var albums: [AlbumItem] = []
    @State private var showCreate = false
    @State private var newName = ""
    @State private var renamingAlbum: AlbumItem?
    @State private var renameText = ""

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                if albums.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text("Chưa có album nào")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 80)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(albums) { album in
                            NavigationLink {
                                GalleryView(viewMode: "album", albumId: album.id, title: album.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack {
                                        Color(.secondarySystemBackground)
                                        if let cover = album.cover {
                                            AuthImage(url: APIClient.shared.thumbURL(id: cover), contentMode: .fill)
                                        } else {
                                            Image(systemName: "photo.on.rectangle")
                                                .font(.largeTitle)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))

                                    Text(album.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(album.n) mục")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu {
                                if APIClient.shared.currentUser?.has("edit") == true {
                                    Button {
                                        renamingAlbum = album
                                        renameText = album.name
                                    } label: {
                                        Label("Đổi tên", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        Task {
                                            _ = await APIClient.shared.deleteAlbum(id: album.id)
                                            await reload()
                                        }
                                    } label: {
                                        Label("Xóa album", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Album")
            .refreshable { await reload() }
            .toolbar {
                if APIClient.shared.currentUser?.has("edit") == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            newName = ""
                            showCreate = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .alert("Tạo album mới", isPresented: $showCreate) {
                TextField("Tên album", text: $newName)
                Button("Hủy", role: .cancel) {}
                Button("Tạo") {
                    Task {
                        _ = await APIClient.shared.createAlbum(name: newName)
                        await reload()
                    }
                }
            }
            .alert("Đổi tên album", isPresented: Binding(
                get: { renamingAlbum != nil },
                set: { if !$0 { renamingAlbum = nil } }
            )) {
                TextField("Tên mới", text: $renameText)
                Button("Hủy", role: .cancel) {}
                Button("Lưu") {
                    if let alb = renamingAlbum {
                        Task {
                            _ = await APIClient.shared.renameAlbum(id: alb.id, name: renameText)
                            await reload()
                        }
                    }
                }
            }
            .task { await reload() }
        }
    }

    private func reload() async {
        albums = await APIClient.shared.fetchAlbums()
    }
}
