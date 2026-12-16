import Foundation

// MARK: - Lấy link phát YouTube trực tiếp (không cần yt-dlp) — chạy được cả trên iOS
//
// Thứ tự thử:
//  1. Đã đăng nhập Google → gọi /youtubei/v1/player với client WEB_REMIX + cookie + SAPISIDHASH.
//     YouTube biết người dùng là ai nên không hỏi "Sign in to confirm you're not a bot".
//  2. Chưa đăng nhập (hoặc bước 1 lỗi) → client thiết bị: visionOS → iOS → Android VR, không cookie.
//     Nhớ: yêu cầu lấy link phải KHÔNG gửi cookie phiên web, nếu không YouTube trả LOGIN_REQUIRED.

actor YouTubeStream {
    static let shared = YouTubeStream()

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    /// Phiên riêng, không cookie, không cache — tránh lẫn phiên đăng nhập Google.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    struct Audio {
        var url: URL
        var headers: [String: String]
        var title: String?
        var author: String?
        var duration: Double?
        var thumbnail: String?
        /// Độ lệch so với độ to chuẩn của YouTube (−14 LUFS), dB — dùng để cân âm lượng giống YouTube/Spotify.
        var gainDB: Double?
        /// Link HLS (m3u8) — AVPlayer phát được, nhưng khi tải phải ghép từng đoạn.
        var hls: Bool = false
        /// Playlist gốc (nhiều biến thể) để tải về.
        var master: URL?
    }

    /// Cách gọi player. `host`/client lấy từ đây.
    private struct Request {
        var host: String
        var name: String
        var version: String
        var number: String
        var context: [String: Any]
        var userAgent: String
        var origin: String
        /// Đăng nhập Google: gửi cookie + SAPISIDHASH.
        var authenticated: Bool
    }

    private static var guestRequests: [Request] {
        [
            Request(host: "www.youtube.com", name: "VISIONOS", version: "1.02", number: "101",
                    context: ["clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple",
                              "deviceModel": "RealityDevice17,1", "userAgent": userAgent,
                              "osName": "visionOS", "osVersion": "26.5.23O471", "hl": "en"],
                    userAgent: userAgent, origin: "https://www.youtube.com", authenticated: false),
            Request(host: "www.youtube.com", name: "IOS", version: "20.10.4", number: "5",
                    context: ["clientName": "IOS", "clientVersion": "20.10.4", "deviceMake": "Apple",
                              "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.19D52", "hl": "en"],
                    userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;) gzip, deflate",
                    origin: "https://www.youtube.com", authenticated: false),
            Request(host: "www.youtube.com", name: "ANDROID_VR", version: "1.62.27", number: "28",
                    context: ["clientName": "ANDROID_VR", "clientVersion": "1.62.27", "deviceMake": "Oculus",
                              "deviceModel": "Quest 3", "osName": "Android", "osVersion": "12",
                              "androidSdkVersion": 32, "hl": "en"],
                    userAgent: "com.google.android.apps.youtube.vr.oculus/1.62.27 (Linux; U; Android 12; GB) gzip",
                    origin: "https://www.youtube.com", authenticated: false),
        ]
    }

    private static var memberRequests: [Request] {
        let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        return [
            Request(host: "www.youtube.com", name: "WEB", version: "2.20241202.01.00", number: "1",
                    context: ["clientName": "WEB", "clientVersion": "2.20241202.01.00", "hl": "en",
                              "gl": "NP", "userAgent": ua],
                    userAgent: ua, origin: "https://www.youtube.com", authenticated: true),
            Request(host: "www.youtube.com", name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER", version: "2.0", number: "85",
                    context: ["clientName": "TVHTML5_SIMPLY_EMBEDDED_PLAYER", "clientVersion": "2.0", "hl": "en",
                              "clientScreen": "EMBED"],
                    userAgent: ua, origin: "https://www.youtube.com", authenticated: true),
            Request(host: "music.youtube.com", name: "WEB_REMIX", version: "1.20241023.01.00", number: "67",
                    context: ["clientName": "WEB_REMIX", "clientVersion": "1.20241023.01.00", "hl": "en",
                              "gl": "NP", "userAgent": ua],
                    userAgent: ua, origin: "https://music.youtube.com", authenticated: true),
        ]
    }

    private var visitor: (id: String, at: Date)?

    /// ID khách (lưu 6 giờ). Lấy từ `sw.js_data` — chuỗi `Cg…` nằm trong bản ghi đầu tiên.
    /// Đây là cách YouTube.js lấy visitor: thiếu nó, client VISIONOS bị chặn "xác minh bot".
    private func visitorData(refresh: Bool = false) async throws -> String {
        if !refresh, let v = visitor, Date().timeIntervalSince(v.at) < 6 * 3600 { return v.id }
        var req = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("PREF=hl=en&tz=UTC; SOCS=CAI", forHTTPHeaderField: "Cookie")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 15
        let (data, _) = try await Self.session.data(for: req)
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: #""(Cg[A-Za-z0-9_%\-]{20,})""#, options: .regularExpression) else {
            throw MusicError.message(L("YouTube: không lấy được mã khách."))
        }
        let id = String(text[r].dropFirst().dropLast())
        visitor = (id, .now)
        return id
    }

    /// Link âm thanh m4a tốt nhất của một video.
    func audio(videoID: String) async throws -> Audio {
        var lastReason: String?
        let vis = (try? await visitorData()) ?? ""

        // 1. Khách (VISIONOS…): trả link đã ký hoặc playlist HLS — không cần đăng nhập,
        //    không bị hỏi xác minh bot khi đã có visitor từ sw.js_data.
        for round in 0..<2 {
            for req in Self.guestRequests {
                if let a = try? await fetch(videoID: videoID, req, visitorID: round == 0 ? vis : ((try? await visitorData(refresh: true)) ?? vis)) {
                    return a
                }
                if let f = lastFailure { lastReason = f }
            }
            if round == 0 { try? await Task.sleep(for: .milliseconds(600)) }
        }

        // 2. Phiên đăng nhập (dự phòng): YouTube trả HLS cho tài khoản đã đăng nhập.
        if YTAccount.isSignedIn {
            for req in Self.memberRequests {
                if let a = try? await fetch(videoID: videoID, req, visitorID: vis) { return a }
                lastReason = lastReason ?? lastFailure
            }
        }

        if let r = lastReason, !r.isEmpty {
            throw MusicError.message(r)
        }
        throw MusicError.message(L("YouTube từ chối phát video này."))
    }

    /// Lý do của lần gọi lỗi gần nhất (trong lượt `audio` hiện tại).
    private var lastFailure: String?

    /// Một lần gọi player; trả về link phát nếu có, nil nếu không.
    private func fetch(videoID: String, _ c: Request, visitorID: String) async throws -> Audio? {
        var body: [String: Any] = [
            "context": ["client": c.context],
            "videoId": videoID, "contentCheckOk": true, "racyCheckOk": true,
            "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
        ]
        if !visitorID.isEmpty {
            var client = c.context
            client["visitorData"] = visitorID
            body["context"] = ["client": client, "user": ["lockedSafetyMode": false]]
        }
        var req = URLRequest(url: URL(string: "https://\(c.host)/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(c.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(c.number, forHTTPHeaderField: "X-Youtube-Client-Name")
        req.setValue(c.version, forHTTPHeaderField: "X-Youtube-Client-Version")
        req.setValue(c.origin, forHTTPHeaderField: "Origin")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        if !visitorID.isEmpty { req.setValue(visitorID, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if c.authenticated, let auth = YTAccount.authHeaders(origin: c.origin) {
            for (k, v) in auth { req.setValue(v, forHTTPHeaderField: k) }
        }

        guard let (data, resp) = try? await Self.session.data(for: req) else {
            lastFailure = L("YouTube: không kết nối được.")
            return nil
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            lastFailure = "YouTube HTTP \(code)"
            return nil
        }
        let ps = obj["playabilityStatus"] as? [String: Any]
        let status = ps?["status"] as? String
        if let reason = ps?["reason"] as? String, status != "OK" { lastFailure = reason }

        let sd = obj["streamingData"] as? [String: Any]
        let adaptive = (sd?["adaptiveFormats"] as? [[String: Any]]) ?? []
        let progressive = (sd?["formats"] as? [[String: Any]]) ?? []
        let all = adaptive + progressive
        func url(_ f: [String: Any]) -> String? {
            if let u = f["url"] as? String, !u.isEmpty { return u }
            // signatureCipher: chỉ dùng được khi không có tham số chữ ký.
            if let c = f["signatureCipher"] as? String ?? f["cipher"] as? String,
               let items = URLComponents(string: "?" + c)?.queryItems {
                let s = items.first { $0.name == "s" }?.value ?? ""
                if s.isEmpty, let u = items.first(where: { $0.name == "url" })?.value { return u }
            }
            return nil
        }
        let mime = { (f: [String: Any]) in (f["mimeType"] as? String) ?? "" }
        let audioMP4 = all.filter { mime($0).hasPrefix("audio/mp4") && url($0) != nil }
        let audioAny = all.filter { mime($0).hasPrefix("audio/") && url($0) != nil }
        let muxed = progressive.filter { mime($0).hasPrefix("video/mp4") && url($0) != nil }
        let ciphers = all.filter { ($0["signatureCipher"] ?? $0["cipher"]) != nil }.count
        if audioMP4.isEmpty && audioAny.isEmpty && muxed.isEmpty {
            Log.write("player \(c.name) auth=\(c.authenticated) status=\(status ?? "?") formats=\(all.count) cipher=\(ciphers) reason=\(ps?["reason"] as? String ?? "-")")
            // Ghi lại phản hồi để xem YouTube trả định dạng gì (chỉ khi chạy self-test).
            if ProcessInfo.processInfo.environment["DHUN_SELFTEST"] == "1" {
                let keys = all.first.map { $0.keys.sorted().joined(separator: ",") } ?? "-"
                Log.write("  format keys: \(keys)")
                Log.write("  streamingData keys: \((sd?.keys.map(\.description).sorted().joined(separator: ",")) ?? "-")")
                if let raw = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
                    let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("player-\(c.name).json")
                    try? raw.write(to: u)
                }
            }
            return nil
        }
        let best = audioMP4.max(by: { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) })
            ?? audioAny.max(by: { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) })
            ?? muxed.first
        guard let best, let s = url(best), let link = URL(string: s) else { return nil }
        let d = obj["videoDetails"] as? [String: Any]
        let thumbs = ((d?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]) ?? []
        let ac = (obj["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any]
        let loudness = (ac?["trackAbsoluteLoudnessLkfs"] as? Double) ?? (ac?["perceptualLoudnessDb"] as? Double)
        let target = ac?["loudnessTargetLkfs"] as? Double ?? -14
        Log.write("player \(c.name) auth=\(c.authenticated) ok \(videoID) mime=\(mime(best)) cipher=\(ciphers)")
        lastFailure = nil
        // Giữ luôn playlist HLS để dự phòng: link trực tiếp của WEB đôi khi bị 403 khi tải.
        let master = (sd?["hlsManifestUrl"] as? String).flatMap(URL.init(string:))
        return Audio(url: link, headers: ["User-Agent": c.userAgent, "Accept-Language": "en-US,en;q=0.9"],
                     title: d?["title"] as? String, author: d?["author"] as? String,
                     duration: Double(d?["lengthSeconds"] as? String ?? ""), thumbnail: thumbs.last?["url"] as? String,
                     gainDB: loudness.map { target - $0 }, hls: false, master: master)
    }

    // MARK: HLS

    /// Chọn biến thể HLS có âm thanh tốt mà dung lượng nhỏ (ưu tiên ≤ 360p).
    static func hlsVariant(master: URL) async throws -> URL {
        var req = URLRequest(url: master)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, _) = try await session.data(for: req)
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.components(separatedBy: .newlines)
        // Bản âm thanh riêng (itag 233/234) — luôn tải được và nhẹ hơn nhiều so với bản ghép hình.
        var audioOnly: String?
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            guard let start = line.range(of: "URI=\"") else { continue }
            let rest = line[start.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { continue }
            let uri = String(rest[..<end])
            guard uri.hasPrefix("http") else { continue }
            if uri.contains("/itag/234/") { audioOnly = uri; break }
            if audioOnly == nil || uri.contains("/itag/233/") { audioOnly = uri }
        }
        if let a = audioOnly, let u = URL(string: a) { return u }

        var best: (bandwidth: Int, height: Int, url: String)?
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard i + 1 < lines.count else { continue }
            let next = lines[i + 1].trimmingCharacters(in: .whitespaces)
            guard next.hasPrefix("http"), line.contains("mp4a") else { continue }
            func number(_ key: String) -> Int {
                guard let r = line.range(of: key + "=") else { return 0 }
                return Int(line[r.upperBound...].prefix(while: { $0.isNumber })) ?? 0
            }
            var height = 0
            if let r = line.range(of: "RESOLUTION=") {
                let res = line[r.upperBound...].prefix(while: { $0.isNumber || $0 == "x" })
                let parts = res.split(separator: "x")
                height = Int(parts.last.map(String.init) ?? "") ?? 0
            }
            let candidate = (number("BANDWIDTH"), height, next)
            guard let cur = best else { best = candidate; continue }
            // Ưu tiên biến thể ≤ 360p (âm thanh AAC tốt, tệp nhỏ); không có thì lấy băng thông thấp nhất.
            func score(_ bandwidth: Int, _ h: Int) -> Int {
                (h > 360 ? 100_000_000 : 0) + (h <= 0 ? 50_000_000 : 0) + bandwidth
            }
            if score(candidate.0, candidate.1) < score(cur.bandwidth, cur.height) { best = candidate }
        }
        guard let b = best, let u = URL(string: b.url) else { throw MusicError.message(L("YouTube từ chối phát video này.")) }
        return u
    }

    /// Tải toàn bộ đoạn HLS rồi ghép thành một tệp phát được (MPEG-TS).
    static func downloadHLS(master: URL, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        let playlist = try await hlsVariant(master: master)
        var req = URLRequest(url: playlist)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, _) = try await session.data(for: req)
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
        let parts = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !parts.isEmpty else { throw MusicError.message(L("Không tải được bài này.")) }

        // Tải song song 8 đoạn một lúc: mỗi đoạn là một yêu cầu mạng riêng, tải lần lượt
        // mất 2–4 giây/đoạn nên một bài 35 đoạn từng mất vài phút.
        let parallel = 8
        var chunks = [Data?](repeating: nil, count: parts.count)
        var done = 0
        let total = parts.count
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            func url(_ i: Int) -> URL? { URL(string: parts[i].trimmingCharacters(in: .whitespaces)) }
            var next = 0
            while next < min(parallel, total) {
                let idx = next            // phải chốt giá trị: closure chạy sau khi vòng lặp đổi `next`
                if let u = url(idx) { group.addTask { (idx, try await Self.fetchSegment(u)) } }
                next += 1
            }
            while let (i, data) = try await group.next() {
                chunks[i] = data
                done += 1
                progress(Double(done) / Double(total))
                if next < total {
                    let idx = next
                    if let u = url(idx) { group.addTask { (idx, try await Self.fetchSegment(u)) } }
                    next += 1
                }
            }
        }

        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: dest) else {
            throw MusicError.message(L("Không tải được bài này."))
        }
        defer { try? out.close() }
        var written = 0
        for c in chunks {
            if let c { try out.write(contentsOf: c); written += 1 }
        }
        guard written == total, total > 0 else {
            throw MusicError.message(L("Không tải được bài này."))
        }
    }

    /// Tải tệp bằng nhiều yêu cầu `Range` song song.
    /// googlevideo bóp băng thông từng kết nối (một bài có thể mất 5 phút), nhưng nhiều
    /// yêu cầu range cùng lúc thì nhanh gấp nhiều lần. Trả về nil nếu máy chủ không hỗ trợ range.
    static func downloadRanged(_ url: URL, headers: [String: String], to dest: URL,
                               parallel: Int = 5, progress: @escaping (Double) -> Void) async throws -> Bool {
        var probe = URLRequest(url: url)
        for (k, v) in headers { probe.setValue(v, forHTTPHeaderField: k) }
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        probe.timeoutInterval = 20
        let (first, resp) = try await session.data(for: probe)
        guard let http = resp as? HTTPURLResponse,
              let cr = http.value(forHTTPHeaderField: "Content-Range"),
              let slash = cr.lastIndex(of: "/"),
              let total = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces)),
              total > 0 else {
            Log.write("ranged: no range support (status \((resp as? HTTPURLResponse)?.statusCode ?? 0), cr=\((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") ?? "-"))")
            return false
        }

        let chunk: Int64 = 1_000_000
        var ranges: [(Int64, Int64)] = []
        var start: Int64 = 0
        while start < total {
            ranges.append((start, min(start + chunk - 1, total - 1)))
            start += chunk
        }
        _ = first   // chỉ dùng để lấy tổng dung lượng; tải lại khúc đầu cho đủ byte
        var parts = [Data?](repeating: nil, count: ranges.count)
        progress(0)

        // googlevideo hay trả 403 khi mở quá nhiều kết nối cùng lúc → giảm số luồng rồi thử lại.
        var attempt = 0
        while true {
            var done = 0
            do {
                try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                    var next = 0
                    let lanes = max(1, parallel - attempt * 2)
                    while next < min(lanes, ranges.count) {
                        let i = next
                        group.addTask { (i, try await Self.fetchRange(url, headers: headers, range: ranges[i])) }
                        next += 1
                    }
                    while let (i, data) = try await group.next() {
                        parts[i] = data
                        done += 1
                        progress(Double(done) / Double(ranges.count))
                        if next < ranges.count {
                            let idx = next
                            group.addTask { (idx, try await Self.fetchRange(url, headers: headers, range: ranges[idx])) }
                            next += 1
                        }
                    }
                }
                break
            } catch {
                attempt += 1
                Log.write("ranged: lỗi \(error.localizedDescription) — thử lại với \(max(1, parallel - attempt * 2)) luồng") // l10n:skip
                if attempt >= 2 { throw error }
                parts = [Data?](repeating: nil, count: ranges.count)
                try? await Task.sleep(for: .milliseconds(600))
            }
        }

        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: dest) else {
            throw MusicError.message(L("Không tải được bài này."))
        }
        defer { try? out.close() }
        var written = 0
        for p in parts {
            if let p { try out.write(contentsOf: p); written += 1 }
        }
        guard written == ranges.count, let size = try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64,
              size == total else {
            Log.write("ranged: size mismatch written=\(written)/\(ranges.count) total=\(total)")
            return false
        }
        return true
    }

    private static func fetchRange(_ url: URL, headers: [String: String], range: (Int64, Int64)) async throws -> Data {
        var last: Error?
        for attempt in 0..<3 {
            var r = URLRequest(url: url)
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            r.setValue("bytes=\(range.0)-\(range.1)", forHTTPHeaderField: "Range")
            r.timeoutInterval = 25
            do {
                let (data, resp) = try await session.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if (code == 206 || code == 200), !data.isEmpty { return data }
                last = MusicError.message(L("Máy chủ trả về lỗi \(code)."))
            } catch {
                last = error
            }
            try? await Task.sleep(for: .milliseconds(300 * (attempt + 1)))
        }
        throw last ?? MusicError.message(L("Không tải được bài này."))
    }

    /// Một đoạn HLS; thử lại một lần nếu mạng chập chờn.
    private static func fetchSegment(_ u: URL) async throws -> Data {
        var last: Error?
        for _ in 0..<2 {
            var r = URLRequest(url: u)
            r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            r.timeoutInterval = 20
            do {
                let (data, resp) = try await session.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if code < 300, !data.isEmpty { return data }
                last = MusicError.message(L("YouTube từ chối phát video này."))
            } catch {
                last = error
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        throw last ?? MusicError.message(L("Không tải được bài này."))
    }

    /// ID video từ link YouTube / YouTube Music (watch?v=, youtu.be/, shorts/, embed/).
    nonisolated static func videoID(from link: String) -> String? {
        guard let u = URL(string: link), let host = u.host?.lowercased() else { return nil }
        var id: String?
        if host.hasSuffix("youtu.be") { id = u.pathComponents.dropFirst().first }
        else if host.contains("youtube.com") {
            if let v = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value { id = v }
            else if let i = u.pathComponents.firstIndex(where: { ["shorts", "embed", "live"].contains($0) }), i + 1 < u.pathComponents.count {
                id = u.pathComponents[i + 1]
            }
        }
        guard let id, id.count == 11 else { return nil }
        return id
    }
}
