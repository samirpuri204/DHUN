import SwiftUI
import AVFoundation

// MARK: - Kiểm tra tự động (chỉ chạy khi đặt DHUN_SELFTEST=1)
//
// Dùng để kiểm chứng trên máy thật: tìm kiếm YouTube Music, lấy link phát, tải một bài.
// Kết quả hiện ngay trên màn hình và ghi vào Documents/selftest.txt.

@MainActor
final class SelfTest: ObservableObject {
    static let shared = SelfTest()
    static var isRequested: Bool { ProcessInfo.processInfo.environment["DHUN_SELFTEST"] == "1" }
    static var downloadRequested: Bool { ProcessInfo.processInfo.environment["DHUN_SELFTEST_DOWNLOAD"] == "1" }

    @Published private(set) var lines: [String] = []
    @Published private(set) var done = false

    private var started = false

    func log(_ s: String) {
        lines.append(s)
        print("[SELFTEST] \(s)")
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("selftest.txt")
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    func runOnce() {
        guard !started else { return }
        started = true
        Task { await run() }
    }

    private func run() async {
        log("DHUN self-test") // l10n:skip
        log("signed in: \(YTAccount.isSignedIn)") // l10n:skip

        // 1. Tìm kiếm trực tiếp InnerTube
        var probe: Track?
        do {
            let t0 = Date()
            let found = try await YTM.songs(of: "parelima 1974 ad")
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log("YTM.songs: \(found.count) kết quả trong \(ms) ms") // l10n:skip
            for f in found.prefix(3) {
                log("  · \(f.title) — \(f.artist)") // l10n:skip
            }
            if let f = found.first {
                probe = f
                log("  source: \(f.source ?? "nil")") // l10n:skip
            }
        } catch {
            log("YTM.songs LỖI: \(error.localizedDescription)") // l10n:skip
        }

        // 2. Tìm kiếm qua Catalog (nguồn gộp: YouTube + máy)
        do {
            let found = try await Catalog.search("parelima")
            log("Catalog.search: \(found.count) kết quả, online đầu tiên: \(found.first?.isRemote == true)") // l10n:skip
            for f in found.prefix(3) { log("  · \(f.title) — \(f.artist) [\(f.isRemote ? "online" : "máy")]") } // l10n:skip
            if probe == nil { probe = found.first(where: { $0.isRemote }) }
        } catch {
            log("Catalog.search LỖI: \(error.localizedDescription)") // l10n:skip
        }

        // 3. Lấy link phát trực tiếp
        if let p = probe, let src = p.source, let vid = YouTubeStream.videoID(from: src) {
            do {
                let t0 = Date()
                let a = try await YouTubeStream.shared.audio(videoID: vid)
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                log("player OK \(vid) trong \(ms) ms") // l10n:skip
                log("  host: \(a.url.host ?? "?") · \(Int(a.duration ?? 0))s · gain \(a.gainDB.map { String(format: "%.1f", $0) } ?? "-")") // l10n:skip
            } catch {
                log("player LỖI \(vid): \(error.localizedDescription)") // l10n:skip
            }
        } else {
            log("player: không có video để thử") // l10n:skip
        }

        // 4. streamInfo (đường phát thật của app)
        if let p = probe {
            let t0 = Date()
            let info = await MusicLibrary.shared.streamInfo(p)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log("streamInfo: \(info == nil ? "nil" : (info!.url.host ?? "ok")) · hls=\(info?.hls ?? false) trong \(ms) ms") // l10n:skip
            if info == nil { log("  lý do: \(MusicLibrary.shared.lastStreamError ?? "-")") } // l10n:skip

            // 4a. Vì sao tải bị 403 trên iPhone: thử từng kiểu yêu cầu và ghi mã trả về.
            if let info {
                let sess = URLSession(configuration: .ephemeral)
                func code(_ label: String, _ range: String, _ extra: [String: String]) async {
                    var r = URLRequest(url: info.url)
                    for (k, v) in info.headers { r.setValue(v, forHTTPHeaderField: k) }
                    for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
                    r.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
                    r.timeoutInterval = 20
                    do {
                        let (d, resp) = try await sess.data(for: r)
                        let h = resp as? HTTPURLResponse
                        log("dl \(label): \(h?.statusCode ?? -1) \(d.count)B cr=\(h?.value(forHTTPHeaderField: "Content-Range") ?? "-")")
                    } catch { log("dl \(label): ERR \(error.localizedDescription)") }
                }
                await code("probe0-0", "0-0", [:])
                await code("chunk-1000000", "0-1000000", [:])
                await code("chunk+identity", "0-1000000", ["Accept-Encoding": "identity"])
                await code("chunk+referer", "0-1000000", ["Referer": "https://www.youtube.com/"])
                await code("chunk2", "1000001-2000001", [:])
                // 3 yêu cầu song song
                await withTaskGroup(of: Void.self) { g in
                    for i in 0..<3 { g.addTask { await code("par\(i)", "\(i * 1000000)-\(i * 1000000 + 999999)", [:]) } }
                }
            }

            // 4b. Thử PHÁT thật: tạo AVPlayerItem đúng như Player làm rồi xem trạng thái.
            if let info {
                var lastStatus = "?"
                let t1 = Date()
                for attempt in 1...3 {
                    let asset = AVURLAsset(url: info.url, options: info.headers.isEmpty ? nil
                                           : ["AVURLAssetHTTPHeaderFieldsKey": info.headers])
                    let item = AVPlayerItem(asset: asset)
                    if attempt > 1 { Equalizer.attach(to: item, gainDB: -3.4) }
                    let pl = AVPlayer(playerItem: item)
                    pl.play()
                    try? await Task.sleep(for: .milliseconds(2500))
                    lastStatus = "attempt \(attempt): status=\(item.status.rawValue) err=\(item.error?.localizedDescription ?? "-")"
                    log("play \(lastStatus) sau \(Int(Date().timeIntervalSince(t1) * 1000)) ms") // l10n:skip
                    pl.pause()
                    if item.status == .readyToPlay { break }
                }
            }
        }

        // 5. Bảng xếp hạng Nepal
        if let c = try? await YTM.call("browse", ["browseId": "FEmusic_charts", "formData": ["selectedValues": ["NP"]]]) {
            let shelves = YTM.all("musicCarouselShelfRenderer", in: c)
            log("charts NP: \(shelves.count) kệ") // l10n:skip
        } else {
            log("charts NP: LỖI") // l10n:skip
        }

        // 6. Tải thử một bài (tuỳ chọn) — dùng bài chưa có trong máy
        if SelfTest.downloadRequested {
            if let p = try? await YTM.songs(of: "sajjan raj vaidya hataarindai"), let song = p.first(where: { !MusicLibrary.shared.isDownloaded($0) }) {
                log("bắt đầu tải: \(song.title)") // l10n:skip
                let lib = MusicLibrary.shared
                let before = Set(lib.tracks.filter { !$0.file.isEmpty }.map(\.id))
                lib.download(song)
                for _ in 0..<90 {
                    try? await Task.sleep(for: .milliseconds(1000))
                    if let j = lib.jobs.first(where: { $0.trackID == song.id }) {
                        if j.status == .failed {
                            log("  job LỖI: \(j.error ?? "-")") // l10n:skip
                            break
                        }
                        log("  job: \(j.status)") // l10n:skip
                    } else if lib.jobs.isEmpty {
                        log("  không còn job") // l10n:skip
                        break
                    }
                }
                let added = lib.tracks.filter { !$0.file.isEmpty && !before.contains($0.id) }
                if let t = added.first {
                    let url = lib.tracksDir.appendingPathComponent(t.file)
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                    log("tải xong: OK · \(t.file) · \(size / 1024) KB") // l10n:skip
                } else {
                    log("tải xong: KHÔNG (không có tệp mới)") // l10n:skip
                }
            } else {
                log("tải: không tìm được bài để thử") // l10n:skip
            }
        }

        done = true
        log("— hết —") // l10n:skip
    }
}

struct SelfTestScreen: View {
    @ObservedObject private var t = SelfTest.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(t.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(line.contains("nil") ? Color.red : Color.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .background(Color.black)
        .onAppear { t.runOnce() }
    }
}
