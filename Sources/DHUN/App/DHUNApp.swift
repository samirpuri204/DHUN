import AppKit
import SwiftUI

@main
struct DHUNApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("menuBarPlayer") private var menuBarPlayer = true

    var body: some Scene {
        Window("DHUN", id: "main") {
            RootView()
                .frame(minWidth: 1000, minHeight: 640)
                .tint(Brand.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 880)
        .commands { DHUNCommands() }

        // Cửa sổ nổi (mini player) — mở từ thanh phát hoặc thanh menu.
        Window("DHUN Mini", id: "mini") {
            MiniPlayerView(style: .window).tint(Brand.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)

        MenuBarExtra(isInserted: $menuBarPlayer) {
            MiniPlayerView(style: .menuBar).tint(Brand.accent)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().tint(Brand.accent)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            NSApp.appearance = NSAppearance(named: .darkAqua)
            _ = MusicLibrary.shared
            _ = MusicPlayer.shared
            Presence.shared.start()
            _ = AccountState.shared // đã đăng nhập YouTube → bắt đầu đồng bộ
        }
        // Kiểm thử thủ công: DHUN_PLAY_ID=<videoID> phát thẳng một bài YouTube (bỏ qua thư viện).
        if let vid = (try? String(contentsOfFile: "/tmp/dhun_play_id", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines), !vid.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let page = "https://music.youtube.com/watch?v=\(vid)"
                let t = Track(title: "probe-\(vid)", artist: "probe", file: "", source: page,
                              remoteURL: "ytdlp:\(page)", catalog: "YouTube")
                MusicPlayer.shared.play([t], startAt: t.id)
            }
        }
        // Kiểm thử thủ công: DHUN_PLAY="tên bài" tự phát bài đầu tiên khớp tên.
        if let q = ProcessInfo.processInfo.environment["DHUN_PLAY"] {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let all = MusicLibrary.shared.tracks
                let local = ProcessInfo.processInfo.environment["DHUN_PLAY_LOCAL"] == "1"
                let pool = local ? all.filter { !$0.isRemote } : all.filter { $0.isRemote }
                if let t = pool.first(where: { $0.title.localizedCaseInsensitiveContains(q) }) ?? pool.first {
                    Log.write("devplay: \(t.title) remote=\(t.isRemote)") // l10n:skip
                    MusicPlayer.shared.play([t], startAt: t.id)
                } else {
                    Log.write("devplay: missing '\(q)' pool=\(pool.count)") // l10n:skip
                }
            }
        }
        // Phím cách = phát/tạm dừng (khi không gõ chữ), như các app nhạc khác.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            guard e.keyCode == 49, mods.isEmpty, !(NSApp.keyWindow?.firstResponder is NSText),
                  NSApp.keyWindow?.attachedSheet == nil else { return e }
            MainActor.assumeIsolated { MusicPlayer.shared.toggle() }
            return nil
        }
    }

    /// Đóng cửa sổ vẫn phát nhạc; bấm icon trên Dock thì mở lại.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// MARK: - Menu

struct DHUNCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(L("Playlist mới")) { UIState.shared.newPlaylist() }
                .keyboardShortcut("n")
            Button(L("Nhập tệp nhạc…")) { MusicLibrary.shared.importWithPanel() }
                .keyboardShortcut("o")
        }

        CommandMenu(L("Phát lại")) {
            Button(L("Phát / Tạm dừng")) { MusicPlayer.shared.toggle() }
                .keyboardShortcut(.space, modifiers: .option)
            Button(L("Bài tiếp")) { MusicPlayer.shared.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button(L("Bài trước")) { MusicPlayer.shared.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button(L("Tua tới 10 giây")) { MusicPlayer.shared.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
            Button(L("Tua lùi 10 giây")) { MusicPlayer.shared.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
            Divider()
            Button(L("Tăng âm lượng")) { MusicPlayer.shared.changeVolume(by: 0.1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button(L("Giảm âm lượng")) { MusicPlayer.shared.changeVolume(by: -0.1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Button(L("Trộn bài")) { MusicPlayer.shared.shuffle.toggle() }
                .keyboardShortcut("s")
            Button(L("Lặp lại")) { MusicPlayer.shared.cycleRepeat() }
                .keyboardShortcut("r")
            Divider()
            Button(L("Thích bài đang phát")) {
                if let t = MusicPlayer.shared.current { UIState.shared.toggleLike(t) }
            }
            .keyboardShortcut("b", modifiers: [.option, .shift])
        }

        CommandMenu(L("Đi tới")) {
            Button(L("Trang chủ")) { Router.shared.go(.home) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button(L("Tìm kiếm")) {
                Router.shared.go(.search)
                NotificationCenter.default.post(name: .focusSearch, object: nil)
            }
            .keyboardShortcut("k")
            Button(L("Bài hát đã thích")) { Router.shared.go(.liked) }
                .keyboardShortcut("s", modifiers: [.option, .shift])
            Divider()
            Button(L("Quay lại")) { Router.shared.back() }
                .keyboardShortcut("[")
            Button(L("Tiến tới")) { Router.shared.forward() }
                .keyboardShortcut("]")
            Divider()
            Button(L("Lời bài hát")) { UIState.shared.toggleLyrics() }
                .keyboardShortcut("l", modifiers: [.option, .command])
            Button(L("Danh sách chờ")) { UIState.shared.toggle(.queue) }
                .keyboardShortcut("q", modifiers: [.option, .command])
            Button(L("Khung đang phát")) { UIState.shared.toggle(.nowPlaying) }
                .keyboardShortcut("r", modifiers: [.option, .shift])
            Button(L("Thu gọn / mở rộng Thư viện")) { withAnimation(Brand.spring) { UIState.shared.libraryWide.toggle() } }
                .keyboardShortcut("l", modifiers: [.option, .shift])
        }
    }
}
