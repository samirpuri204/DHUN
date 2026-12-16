import SwiftUI

// MARK: - Điều hướng (có Quay lại / Tiến tới như trình duyệt)

enum Route: Hashable {
    case home, search, liked
    case playlist(UUID)
    case remote(HomeTarget)
}

@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    @Published private(set) var history: [Route] = [.home]
    @Published private(set) var position = 0

    var current: Route { history[position] }
    var canGoBack: Bool { position > 0 }
    var canGoForward: Bool { position + 1 < history.count }

    /// iPhone/iPad: đẩy trang vào ngăn điều hướng hiện tại thay cho lịch sử kiểu Mac.
    var handler: ((Route) -> Void)?

    func go(_ r: Route) {
        if let handler { handler(r); return }
        UIState.shared.showLyrics = false
        guard r != current else { return }
        history = Array(history.prefix(position + 1)) + [r]
        if history.count > 60 { history.removeFirst(history.count - 60) }
        position = history.count - 1
    }

    func back() {
        UIState.shared.showLyrics = false
        if canGoBack { position -= 1 }
    }

    func forward() {
        UIState.shared.showLyrics = false
        if canGoForward { position += 1 }
    }

    /// Trang không còn tồn tại (playlist bị xoá) → bỏ khỏi lịch sử.
    func forget(_ r: Route) {
        let wasCurrent = current == r
        let cur = current
        history.removeAll { $0 == r }
        if history.isEmpty { history = [.home] }
        position = wasCurrent ? history.count - 1 : (history.lastIndex(of: cur) ?? history.count - 1)
    }
}

// MARK: - Trạng thái giao diện

enum RightPanel: String { case none, nowPlaying, queue }

@MainActor
final class UIState: ObservableObject {
    static let shared = UIState()
    private let d = UserDefaults.standard

    @Published var rightPanel: RightPanel
    @Published var libraryWide: Bool { didSet { d.set(libraryWide, forKey: "libraryWide") } }
    @Published var showLyrics = false
    /// iPhone/iPad: màn Đang phát toàn màn hình.
    @Published var nowPlayingOpen = false
    @Published var fullScreen = false
    @Published var renaming: Playlist?
    @Published var editing: Track?
    @Published private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    private init() {
        rightPanel = .none
        libraryWide = d.object(forKey: "libraryWide") as? Bool ?? true
    }

    func toggle(_ p: RightPanel) {
        withAnimation(Brand.spring) { rightPanel = rightPanel == p ? .none : p }
    }

    func toggleLyrics() {
        guard MusicPlayer.shared.current != nil else { return }
        withAnimation(Brand.spring) { showLyrics.toggle() }
    }

    /// Thông báo nhỏ phía trên thanh phát ("Đã thêm vào Bài hát đã thích"…).
    func show(toast text: String) {
        toastTask?.cancel()
        withAnimation(Brand.spring) { toast = text }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(Brand.spring) { toast = nil }
        }
    }

    // MARK: Thao tác chung (kèm thông báo)

    func toggleLike(_ t: Track) {
        let lib = MusicLibrary.shared
        let was = lib.isLiked(t)
        lib.toggleLike(t)
        show(toast: was ? L("Đã xoá khỏi Bài hát đã thích") : L("Đã thêm vào Bài hát đã thích"))
    }

    func add(_ list: [Track], to p: Playlist) {
        MusicLibrary.shared.add(list, to: p.id)
        show(toast: L("Đã thêm vào \(p.name)"))
    }

    func newPlaylist(with list: [Track] = []) {
        let lib = MusicLibrary.shared
        let id = lib.newPlaylist(list.count == 1 ? list[0].title : nil)
        if !list.isEmpty { lib.add(list, to: id) }
        Router.shared.go(.playlist(id))
        renaming = lib.playlists.first { $0.id == id }
    }

    func deletePlaylist(_ id: UUID) {
        MusicLibrary.shared.deletePlaylist(id)
        Router.shared.forget(.playlist(id))
        show(toast: L("Đã xoá playlist"))
    }

    func playNext(_ t: Track) {
        MusicPlayer.shared.playNext(t)
        show(toast: L("Sẽ phát tiếp theo"))
    }

    func addToQueue(_ list: [Track]) {
        MusicPlayer.shared.addToQueue(list)
        show(toast: L("Đã thêm vào danh sách chờ"))
    }

    func download(_ t: Track) {
        MusicLibrary.shared.download(t)
        show(toast: L("Đang tải xuống “\(t.title)”"))
    }

    func openArtist(_ name: String) {
        guard !name.isEmpty, name != L("Không rõ") else { return }
        Router.shared.go(.remote(.artist(name)))
    }
}

// MARK: - Tìm kiếm

@MainActor
final class SearchModel: ObservableObject {
    static let shared = SearchModel()

    @Published var query = "" { didSet { if query != oldValue { schedule() } } }
    @Published private(set) var results: [Track] = []
    @Published private(set) var searching = false
    @Published private(set) var error: String?
    @Published private(set) var lastQuery = ""
    @Published private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []
    private var task: Task<Void, Never>?

    /// Số ký tự tối thiểu mới tự tìm — gõ một hai chữ cái không gọi mạng.
    static let minChars = 3

    private func schedule() {
        task?.cancel()
        let q = query.trimmed
        #if os(macOS)
        if !q.isEmpty, Router.shared.current != .search { Router.shared.go(.search) }
        #endif
        guard !q.isEmpty, !Catalog.looksLikeLink(q), MusicSettings.shared.provider != .off else {
            clearSoon()
            return
        }
        // Chưa đủ chữ → không tự tìm (tránh mỗi chữ cái là một lần gọi API).
        guard q.count >= Self.minChars else {
            clearSoon()
            return
        }
        task = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await run(q)
        }
    }

    /// Xoá kết quả cũ, nhưng KHÔNG đổi state ngay trong lượt cập nhật của SwiftUI
    /// (đổi @Published trong didSet của binding làm giao diện treo).
    private func clearSoon() {
        task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            guard self.query.trimmed.count < SearchModel.minChars else { return }
            if !self.results.isEmpty { self.results = [] }
            if !self.lastQuery.isEmpty { self.lastQuery = "" }
            if self.error != nil { self.error = nil }
            if self.searching { self.searching = false }
        }
    }

    func submit() {
        let q = query.trimmed
        guard !q.isEmpty else { return }
        let lib = MusicLibrary.shared
        if Catalog.looksLikeLink(q) {
            lib.importLink(q)
            query = ""
            Router.shared.go(.liked)
            return
        }
        guard MusicSettings.shared.provider != .off else {
            lib.message = L("Bật kho nhạc online trong Cài đặt để tìm bài hát, hoặc dán link để tải.")
            return
        }
        remember(q)
        task?.cancel()
        Router.shared.go(.search)
        task = Task { await run(q) }
    }

    func search(_ q: String) {
        query = q
        submit()
    }

    func remember(_ q: String) {
        let q = q.trimmed
        guard !q.isEmpty else { return }
        recent.removeAll { $0.lowercased() == q.lowercased() }
        recent.insert(q, at: 0)
        if recent.count > 10 { recent.removeLast(recent.count - 10) }
        UserDefaults.standard.set(recent, forKey: "recentSearches")
    }

    func forget(_ q: String) {
        recent.removeAll { $0 == q }
        UserDefaults.standard.set(recent, forKey: "recentSearches")
    }

    private func run(_ q: String) async {
        lastQuery = q
        searching = true
        error = nil
        // Ngoại tuyến: chỉ tìm trong bài đã tải về máy.
        if Connectivity.shared.offline {
            let words = q.folding(options: .diacriticInsensitive, locale: .current).lowercased()
            results = MusicLibrary.shared.downloaded.filter { t in
                let hay = "\(t.title) \(t.artist)".folding(options: .diacriticInsensitive, locale: .current).lowercased()
                return hay.contains(words)
            }
            searching = false
            return
        }
        do {
            let found = try await Catalog.search(q)
            guard q == lastQuery, !Task.isCancelled else { return }
            MusicLibrary.shared.remember(found)
            // Nepal trước, Hindi sau — giữ nguyên thứ tự gốc trong từng nhóm.
            results = Regional.rank(found, query: q)
        } catch {
            guard q == lastQuery, !Task.isCancelled else { return }
            results = []
            self.error = error.localizedDescription
        }
        searching = false
    }
}

// MARK: - Thể loại (trang Duyệt tìm)

struct Genre: Identifiable {
    let title: String
    let query: String
    let color: UInt32
    let symbol: String
    var id: String { title }

    static let all: [Genre] = [
        // Nepal trước — thị trường chính của DHUN.
        .init(title: "Nepali Hits", query: "nepali hit songs new", color: 0xE13300, symbol: "music.mic"),
        .init(title: "Nepali Pop", query: "nepali pop songs", color: 0x8D67AB, symbol: "star.fill"),
        .init(title: "Nepali Indie", query: "nepali indie songs", color: 0x608108, symbol: "leaf.fill"),
        .init(title: "Nepali Folk", query: "nepali lok geet folk songs", color: 0xBA5D07, symbol: "music.quarternote.3"),
        .init(title: "Nepali Rock", query: "nepali rock band songs", color: 0x503750, symbol: "bolt.fill"),
        .init(title: "Nepali Sad", query: "nepali sad songs", color: 0x477D95, symbol: "cloud.rain.fill"),
        .init(title: "Nepali Old", query: "nepali old songs classics", color: 0x1E3264, symbol: "clock.arrow.circlepath"),
        // Ấn Độ / Hindi.
        .init(title: "Hindi Hits", query: "hindi hit songs bollywood", color: 0xE8115B, symbol: "sparkles"),
        .init(title: "Bollywood", query: "bollywood songs", color: 0xAF2896, symbol: "film.fill"),
        .init(title: "Hindi Indie", query: "hindi indie songs", color: 0x27856A, symbol: "guitars.fill"),
        .init(title: "Punjabi", query: "punjabi songs hits", color: 0xD84000, symbol: "party.popper.fill"),
        .init(title: "Ghazal", query: "ghazal hindi songs", color: 0x7358FF, symbol: "moon.stars.fill"),
        .init(title: "Hindi Old", query: "hindi old songs 90s classics", color: 0xB02897, symbol: "heart.fill"),
        // Còn lại: dùng chung.
        .init(title: "Lo-fi", query: "lofi chill beats", color: 0x477D95, symbol: "cloud.rain.fill"),
        .init(title: "Acoustic", query: "acoustic cover", color: 0x27856A, symbol: "guitars.fill"),
        .init(title: "EDM", query: "edm dance hits", color: 0x0D73EC, symbol: "waveform"),
        .init(title: "K-Pop", query: "kpop hits", color: 0xE8115B, symbol: "sparkles"),
        .init(title: "US-UK", query: "us uk top hits", color: 0x1E3264, symbol: "globe.americas.fill"),
        .init(title: L("Tập trung"), query: "focus music instrumental", color: 0x503750, symbol: "brain.head.profile"),
        .init(title: L("Ngủ ngon"), query: "sleep music piano", color: 0x1E3264, symbol: "bed.double.fill"),
        .init(title: L("Tình yêu"), query: "love songs", color: 0xE91429, symbol: "heart.circle.fill"),
        .init(title: L("Tập luyện"), query: "workout music", color: 0x777777, symbol: "figure.run"),
        .init(title: "Piano", query: "piano instrumental", color: 0x7358FF, symbol: "pianokeys"),
        .init(title: "Jazz", query: "jazz", color: 0x8D67AB, symbol: "music.note.house.fill"),
        .init(title: "Rock", query: "rock", color: 0xE91429, symbol: "bolt.fill"),
    ]
}
