import SwiftUI

// MARK: - Thanh phát trên cùng: điều khiển · ô đang phát · âm lượng và công cụ

struct PlayerBar: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var ui = UIState.shared
    @State private var lastVolume: Float = 0.8
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = player.current
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                IconButton(symbol: "shuffle", active: player.shuffle, size: 13, help: L("Phát ngẫu nhiên")) { player.shuffle.toggle() }
                IconButton(symbol: "backward.fill", size: 16, help: L("Bài trước")) { player.previous() }
                CenterPlayButton(size: 28)
                IconButton(symbol: "forward.fill", size: 16, help: L("Bài tiếp")) { player.next() }
                IconButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat",
                           active: player.repeatMode != .off, size: 13,
                           help: player.repeatMode == .off ? L("Bật lặp lại") : player.repeatMode == .all ? L("Lặp lại một bài") : L("Tắt lặp lại")) {
                    player.cycleRepeat()
                }
            }
            .disabled(t == nil)
            .fixedSize()

            NowPlayingBox()
                .frame(minWidth: 220, maxWidth: 480)
                .frame(maxWidth: .infinity)

            HStack(spacing: 2) {
                IconButton(symbol: player.volume == 0 ? "speaker.slash.fill" : "speaker.fill", size: 11,
                           help: player.volume == 0 ? L("Bật tiếng") : L("Tắt tiếng"), action: toggleMute)
                ScrubBar(value: Double(player.volume),
                         onChanged: { player.volume = Float($0) },
                         onCommit: { player.volume = Float($0) },
                         barHeight: 3, showsKnob: true)
                    .frame(width: 84)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).foregroundStyle(MZ.subtext)
                    .padding(.leading, 6).padding(.trailing, 14)
                AirPlayButton().frame(width: 28, height: 28)
                IconButton(symbol: ui.showLyrics ? "quote.bubble.fill" : "quote.bubble", active: ui.showLyrics, size: 14, help: L("Lời bài hát")) { ui.toggleLyrics() }
                    .disabled(t == nil)
                IconButton(symbol: "list.bullet", active: ui.rightPanel == .queue, size: 14, help: L("Danh sách chờ")) {
                    ui.toggle(.queue)
                }
                Menu {
                    Button(L("Khung đang phát"), systemImage: "play.rectangle") { ui.toggle(.nowPlaying) }
                    Button(L("Cửa sổ nổi"), systemImage: "pip.enter") { openWindow(id: "mini") }
                    Button(L("Toàn màn hình"), systemImage: "arrow.up.left.and.arrow.down.right") {
                        withAnimation(.easeInOut(duration: 0.3)) { ui.fullScreen = true }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(MZ.subtext)
                        .frame(width: 28, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(t == nil)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(WindowDragArea())
        .background(MZ.panel)
    }

    private func toggleMute() {
        if player.volume > 0 { lastVolume = player.volume; player.volume = 0 } else { player.volume = max(lastVolume, 0.2) }
    }
}

/// Ô giữa thanh phát: ảnh bìa, tên bài, nghệ sĩ và tiến độ; rê chuột thì hiện thời gian.
private struct NowPlayingBox: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var ui = UIState.shared
    @State private var scrub: Double?
    @State private var hovering = false

    var body: some View {
        Group {
            if let t = player.current {
                HStack(spacing: 0) {
                    ArtworkView(track: t, size: 42, radius: 0)
                        .onTapGesture { ui.toggle(.nowPlaying) }
                        .help(L("Khung đang phát"))
                    VStack(spacing: 1) {
                        HStack(spacing: 6) {
                            Text(formatTime(scrub ?? player.time)).opacity(hovering ? 1 : 0)
                            Spacer(minLength: 0)
                            TitleLink(title: t.title) {
                                if let key = player.contextKey { open(key) }
                            }
                            Spacer(minLength: 0)
                            Text(formatTime(player.duration)).opacity(hovering ? 1 : 0)
                        }
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(MZ.subtext)
                        ArtistLink(name: t.artist, size: 11)
                        ScrubBar(value: player.duration > 0 ? (scrub ?? player.time) / player.duration : 0,
                                 onChanged: { scrub = $0 * player.duration },
                                 onCommit: { player.seek(to: $0 * player.duration); scrub = nil },
                                 barHeight: 3)
                    }
                    .padding(.horizontal, 10)
                    LikeButton(track: t, size: 14).padding(.trailing, 10)
                }
            } else {
                Image(systemName: "music.note").font(.system(size: 18)).foregroundStyle(MZ.subtext)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 42)
        .background(MZ.lcd)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .onHover { hovering = $0 }
    }

    private func open(_ key: String) {
        if key == "liked" { Router.shared.go(.liked) }
        else if key.hasPrefix("playlist:"), let id = UUID(uuidString: String(key.dropFirst(9))) { Router.shared.go(.playlist(id)) }
    }
}

private struct TitleLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MZ.text)
            .underline(hovering)
            .lineLimit(1)
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}

/// Nút phát không viền: rê chuột phóng to; đang lấy link thì hiện vòng xoay.
struct CenterPlayButton: View {
    @ObservedObject private var player = MusicPlayer.shared
    var size: CGFloat = 34
    @State private var hovering = false

    var body: some View {
        Button(action: player.toggle) {
            Group {
                if player.isResolving || (player.isBuffering && player.isPlaying) {
                    Spinner(color: MZ.text, size: size * 0.5)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.62))
                        .foregroundStyle(MZ.text)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(hovering ? 1.08 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(Brand.quick) { hovering = h } }
        .help(player.isPlaying ? L("Tạm dừng (Space)") : L("Phát (Space)"))
    }
}
