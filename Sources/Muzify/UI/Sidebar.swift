import SwiftUI

// MARK: - Cột bên trái: tìm kiếm · Trang chủ, Duyệt tìm · Thư viện · Cài đặt

struct LibrarySidebar: View {
    enum Sort: String, CaseIterable { case recent, alpha }

    @ObservedObject private var lib = MusicLibrary.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var router = Router.shared
    @ObservedObject private var ui = UIState.shared
    @State private var searching = false
    @State private var text = ""
    @AppStorage("librarySort") private var sort: Sort = .recent

    private var wide: Bool { ui.libraryWide }

    private var playlists: [Playlist] {
        var list = lib.playlists
        if !text.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(text) } }
        if sort == .alpha { list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        return list
    }

    private var artists: [Artist] {
        var list = lib.artists
        if !text.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(text) } }
        if sort == .alpha { list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                WindowDragArea()
                if wide { HStack { Spacer(); arrows }.padding(.trailing, 10) }
            }
            .frame(height: 44)
            if wide {
                SidebarSearchField().padding(.horizontal, 12).padding(.bottom, 10)
            } else {
                arrows.frame(maxWidth: .infinity).padding(.bottom, 8)
            }
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if wide { sectionTitle("Muzify") }
                    navigation
                    libraryHeader
                    if wide && searching { librarySearch }
                    if text.isEmpty || L("Bài hát đã thích").lowercased().contains(text.lowercased()) {
                        SidebarItem(selected: router.current == .liked, wide: wide, title: L("Bài hát đã thích"),
                                    playing: player.isPlaying && player.contextKey == "liked") {
                            navIcon("star")
                        } action: { router.go(.liked) }
                        .dropDestination(for: String.self) { ids, _ in
                            for t in ids.compactMap(UUID.init(uuidString:)).compactMap(lib.track) { lib.setLiked(t, true) }
                            return true
                        }
                    }
                    if !artists.isEmpty {
                        if wide { sectionTitle(L("Nghệ sĩ")) }
                        ForEach(artists) { a in
                            SidebarItem(selected: router.current == .remote(.artist(a.name)), wide: wide, title: a.name,
                                        playing: player.isPlaying && player.contextKey == HomeTarget.artist(a.name).key) {
                                ArtistAvatar(artist: a, size: 20).frame(width: 20)
                            } action: { router.go(.remote(.artist(a.name))) }
                            .contextMenu {
                                Button(L("Bỏ theo dõi"), systemImage: "person.badge.minus") { lib.toggleFollow(a.name, art: a.art) }
                            }
                        }
                    }
                    playlistHeader
                    ForEach(playlists) { p in
                        SidebarItem(selected: router.current == .playlist(p.id), wide: wide, title: p.name,
                                    playing: player.isPlaying && player.contextKey == "playlist:\(p.id)") {
                            navIcon("music.note.list")
                        } action: { router.go(.playlist(p.id)) }
                        .contextMenu {
                            Button(L("Phát"), systemImage: "play.fill") {
                                player.play(lib.tracks(in: p), context: ("playlist:\(p.id)", p.name))
                            }
                            Button(L("Thêm vào danh sách chờ"), systemImage: "text.badge.plus") { ui.addToQueue(lib.tracks(in: p)) }
                            Button(L("Tải xuống"), systemImage: "arrow.down.circle") { lib.downloadAll(lib.tracks(in: p)) }
                            Divider()
                            Button(L("Đổi tên…"), systemImage: "pencil") { ui.renaming = p }
                            Button(L("Xoá playlist"), systemImage: "trash", role: .destructive) { ui.deletePlaylist(p.id) }
                        }
                        .dropDestination(for: String.self) { ids, _ in
                            lib.add(ids: ids.compactMap(UUID.init(uuidString:)), to: p.id)
                            ui.show(toast: L("Đã thêm vào \(p.name)"))
                            return true
                        }
                    }
                    if wide && lib.playlists.isEmpty && lib.artists.isEmpty && text.isEmpty {
                        emptyHint
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            footer
        }
        .background(SidebarMaterial())
    }

    // MARK: Điều hướng

    private var arrows: some View {
        HStack(spacing: 2) {
            NavArrow(symbol: "chevron.left", enabled: router.canGoBack, action: router.back).help(L("Quay lại"))
            NavArrow(symbol: "chevron.right", enabled: router.canGoForward, action: router.forward).help(L("Tiến tới"))
        }
    }

    private var navigation: some View {
        Group {
            SidebarItem(selected: router.current == .home, wide: wide, title: L("Trang chủ"), playing: false) {
                navIcon("house")
            } action: { router.go(.home) }
            SidebarItem(selected: router.current == .search, wide: wide, title: L("Duyệt tìm"), playing: false) {
                navIcon("square.grid.2x2")
            } action: {
                SearchModel.shared.query = ""
                router.go(.search)
            }
        }
    }

    private func navIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Brand.accent).frame(width: 20, height: 20)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(MZ.subtext)
            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
    }

    @ViewBuilder
    private var libraryHeader: some View {
        if wide {
            HStack(spacing: 6) {
                Button { withAnimation(Brand.spring) { ui.libraryWide.toggle() } } label: {
                    Text(L("Thư viện")).font(.system(size: 11, weight: .semibold)).foregroundStyle(MZ.subtext).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Thu gọn Thư viện"))
                Spacer()
                Button { withAnimation(Brand.quick) { searching.toggle(); if !searching { text = "" } } } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(MZ.subtext)
                }
                .buttonStyle(.plain)
                .help(L("Tìm trong Thư viện"))
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 4)
        } else {
            VStack(spacing: 8) {
                Button { withAnimation(Brand.spring) { ui.libraryWide.toggle() } } label: {
                    Image(systemName: "books.vertical.fill").font(.system(size: 14)).foregroundStyle(MZ.subtext)
                }
                .buttonStyle(.plain)
                .help(L("Mở rộng Thư viện"))
                createMenu
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var playlistHeader: some View {
        if wide {
            HStack(spacing: 6) {
                Text("Playlist").font(.system(size: 11, weight: .semibold)).foregroundStyle(MZ.subtext)
                Spacer()
                sortMenu
                createMenu
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)
            .padding(.bottom, 4)
        }
    }

    private var createMenu: some View {
        Menu {
            Button(L("Tạo playlist mới"), systemImage: "music.note.list") { ui.newPlaylist() }
            Button(L("Nhập tệp nhạc từ máy…"), systemImage: "folder.badge.plus") { lib.importWithPanel() }
            Button(L("Tải bài hát từ link…"), systemImage: "link") {
                router.go(.search)
                NotificationCenter.default.post(name: .focusSearch, object: nil)
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(MZ.subtext)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Tạo playlist hoặc thêm nhạc"))
    }

    private var sortMenu: some View {
        Menu {
            Picker(L("Sắp xếp theo"), selection: $sort) {
                Text(L("Gần đây")).tag(Sort.recent)
                Text(L("Thứ tự chữ cái")).tag(Sort.alpha)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(MZ.subtext)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Sắp xếp theo"))
    }

    private var librarySearch: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(MZ.subtext)
            PlainTextField(placeholder: L("Tìm trong Thư viện"), text: $text, fontSize: 12,
                           onEscape: { text = ""; searching = false })
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(MZ.hover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.bottom, 4)
    }

    private var footer: some View {
        SettingsLink {
            HStack(spacing: 10) {
                Image(systemName: "gearshape").font(.system(size: 14)).frame(width: 24, height: 24)
                if wide { Text(L("Cài đặt")).font(.system(size: 13)) }
                if wide { Spacer(minLength: 0) }
            }
            .foregroundStyle(MZ.subtext)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .help(L("Cài đặt"))
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Tạo playlist đầu tiên của bạn")).font(.system(size: 13, weight: .semibold))
            Text(L("Rất dễ! Chúng tôi sẽ giúp bạn.")).font(.system(size: 12)).foregroundStyle(MZ.subtext)
            Button { ui.newPlaylist() } label: {
                Text(L("Tạo playlist")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(Brand.accent, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MZ.hover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.top, 8)
    }
}

private struct SidebarItem<Cover: View>: View {
    let selected: Bool
    let wide: Bool
    let title: String
    let playing: Bool
    @ViewBuilder let cover: Cover
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                cover
                if wide {
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(MZ.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if playing { Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(Brand.accent) }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            .background(selected ? MZ.selected : hovering ? MZ.hover : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(wide ? "" : title)
    }
}

private struct NavArrow: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? MZ.text : MZ.subtext.opacity(0.5))
                .frame(width: 26, height: 26)
                .background(hovering && enabled ? MZ.hover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

/// Ô tìm kiếm đầu cột trái — gõ để tìm, dán link để tải.
private struct SidebarSearchField: View {
    @ObservedObject private var search = SearchModel.shared
    @ObservedObject private var router = Router.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(MZ.subtext)
            PlainTextField(placeholder: L("Tìm kiếm"), text: $search.query, fontSize: 13,
                           focusOn: .focusSearch,
                           onBegin: { if router.current != .search { router.go(.search) } },
                           onSubmit: search.submit,
                           onEscape: { search.query = "" })
            if !search.query.isEmpty {
                if Catalog.looksLikeLink(search.query) {
                    Button(action: search.submit) {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 14)).foregroundStyle(Brand.accent)
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(L("Tải bài hát từ link này"))
                }
                Button { search.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(MZ.subtext)
                }
                .buttonStyle(PressScaleStyle())
                .help(L("Xoá"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(MZ.hover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(MZ.divider))
    }
}
