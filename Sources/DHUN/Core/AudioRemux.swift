import Foundation

// MARK: - Bóc âm thanh khỏi luồng HLS của YouTube (không cần ffmpeg)
//
// Đoạn HLS âm thanh của YouTube là AAC thô: mỗi đoạn mở đầu bằng thẻ ID3 rồi tới các khung ADTS.
// Có đoạn lại là MPEG-TS (188 byte/gói). AVFoundation phát được .aac thô, nên chỉ cần bỏ vỏ
// (ID3 / TS) là có tệp phát được — trước đây bước này cần ffmpeg nên iPhone báo lỗi.

enum AudioRemux {
    /// Trả về true nếu đã ghi được tệp .aac phát được từ `src`.
    static func extractAAC(from src: URL, to dest: URL) -> Bool {
        guard let data = try? Data(contentsOf: src), data.count > 2048 else { return false }
        let bytes = [UInt8](data)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)

        if bytes.count > 188, bytes[0] == 0x47 {
            guard extractFromTS(bytes, into: &out) else { return false }
        } else {
            stripID3(bytes, into: &out)
        }

        guard out.count > 2048, out[0] == 0xFF, (out[1] & 0xF0) == 0xF0 else { return false }
        guard (try? Data(out).write(to: dest)) != nil else { return false }
        return true
    }

    /// Bỏ mọi thẻ ID3 (đầu tệp và giữa các đoạn), giữ nguyên khung ADTS.
    private static func stripID3(_ bytes: [UInt8], into out: inout [UInt8]) {
        var i = 0
        let n = bytes.count
        while i < n {
            if i + 10 <= n, bytes[i] == 0x49, bytes[i + 1] == 0x44, bytes[i + 2] == 0x33 {
                let size = (Int(bytes[i + 6] & 0x7F) << 21) | (Int(bytes[i + 7] & 0x7F) << 14)
                    | (Int(bytes[i + 8] & 0x7F) << 7) | Int(bytes[i + 9] & 0x7F)
                i += 10 + size
                continue
            }
            out.append(bytes[i])
            i += 1
        }
    }

    /// Lấy payload âm thanh từ luồng MPEG-TS.
    private static func extractFromTS(_ bytes: [UInt8], into out: inout [UInt8]) -> Bool {
        let packet = 188
        let count = bytes.count / packet
        guard count > 2 else { return false }
        var audioPID: Int?
        // Lượt 1: tìm PID có khung ADTS bắt đầu ở payload.
        for p in 0..<count {
            let base = p * packet
            guard bytes[base] == 0x47 else { continue }
            let pid = (Int(bytes[base + 1] & 0x1F) << 8) | Int(bytes[base + 2])
            let offset = payloadOffset(bytes, base)
            guard offset < packet - 2 else { continue }
            let start = base + offset
            if bytes[start] == 0xFF, (bytes[start + 1] & 0xF0) == 0xF0 { audioPID = pid; break }
        }
        guard let pid = audioPID else { return false }
        for p in 0..<count {
            let base = p * packet
            guard bytes[base] == 0x47 else { continue }
            let cur = (Int(bytes[base + 1] & 0x1F) << 8) | Int(bytes[base + 2])
            guard cur == pid else { continue }
            let offset = payloadOffset(bytes, base)
            guard offset < packet else { continue }
            out.append(contentsOf: bytes[(base + offset)..<(base + packet)])
        }
        return true
    }

    /// Bỏ 4 byte tiêu đề (+ phần adaptation field nếu có) để tới payload.
    private static func payloadOffset(_ b: [UInt8], _ base: Int) -> Int {
        let afc = (b[base + 3] >> 4) & 0x3
        if afc == 2 || afc == 3 { return min(188, 5 + Int(b[base + 4])) }
        return 4
    }

    /// Độ dài thật của tệp ADTS: số khung × 1024 mẫu / tần số lấy mẫu.
    /// (AVURLAsset báo sai ~15% với tệp .aac thô.)
    static func adtsDuration(_ url: URL) -> Double? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        let b = [UInt8](data)
        guard b.count > 7 else { return nil }
        var i = 0, frames = 0, rate = 44100
        let rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
        while i + 7 < b.count {
            guard b[i] == 0xFF, (b[i + 1] & 0xF0) == 0xF0 else { i += 1; continue }
            if frames == 0 {
                let idx = Int((b[i + 2] >> 2) & 0x0F)
                if idx < rates.count { rate = rates[idx] }
            }
            let len = (Int(b[i + 3] & 0x03) << 11) | (Int(b[i + 4]) << 3) | Int(b[i + 5] >> 5)
            if len < 7 { i += 1; continue }
            frames += 1
            i += len
        }
        guard frames > 0 else { return nil }
        return Double(frames) * 1024.0 / Double(rate)
    }
}
