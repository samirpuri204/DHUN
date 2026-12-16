import Foundation

// MARK: - Ưu tiên khu vực khi tìm kiếm
//
// Người dùng ở Nepal: kết quả tiếng Nepal (nghệ sĩ Nepal, chữ Devanagari Nepal) lên trước,
// rồi tới nhạc Hindi, rồi mới tới phần còn lại. Không đổi gì khi người dùng gõ chính
// tên nghệ sĩ / từ khoá của thị trường khác (vd "arijit singh", "kpop").

enum Regional {
    /// Nghệ sĩ Nepal quen thuộc — so khớp không dấu, không phân biệt hoa thường.
    static let nepaliArtists: [String] = [
        "sajjan raj vaidya", "bartika eam rai", "ankit shrestha", "yabesh thapa", "aryan magar",
        "sushant kc", "sabin rai", "nabin k bhattarai", "1974 ad", "cobweb", "albatross",
        "the edge band", "bipul chettri", "anju panta", "sunita dulal", "komal oli",
        "rohit john chettri", "samir shrestha", "ekdev limbu", "pratap das", "melina rai",
        "indira joshi", "sugam pokharel", "narayan gopal", "arun thapa", "bhakta raj acharya",
        "ram krishna dhakal", "deepak bajracharya", "uday sotang", "manila sotang", "karna das",
        "pramod kharel", "astha raut", "jyoti magar", "bishnu majhi", "sindhu malla",
        "pahenlo batti muni", "jerusha rai", "nhyoo bajracharya", "lochan rimal",
        "sajjan raj", "sabin rai", "nepathya", "mantra band", "axis band", "x-mantra",
        "shreya shrestha", "sajina rai", "bimala rai", "raju lama", "kishor gurung"
    ]

    /// Nghệ sĩ Hindi phổ biến — ưu tiên thứ hai sau Nepal.
    static let hindiArtists: [String] = [
        "arijit singh", "jubin nautiyal", "shreya ghoshal", "atif aslam", "neha kakkar",
        "armaan malik", "pritam", "amit trivedi", "a. r. rahman", "sonu nigam", "kk",
        "darshan raval", "guru randhawa", "badshah", "raftaar", "divine", "anuv jain",
        "lauv", "jasleen royal", "akasa", "diljit dosanjh", "b praak", "sachet tandon",
        "parampara tandon", "mohit chauhan", "udit narayan", "kumar sanu", "alka yagnik",
        "lata mangeshkar", "kishore kumar", "mukesh", "tulsi kumar", "palak muchhal"
    ]

    /// Từ khoá cho thấy người dùng đang muốn thị trường khác → không ưu tiên gì.
    private static let optOut = ["kpop", "k-pop", "japanese", "anime", "tamil", "telugu",
                                 "malayalam", "kannada", "spanish", "latin", "english", "edm"]

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
    }

    private static func hasDevanagari(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
    }

    /// Điểm ưu tiên của một kết quả: càng cao càng lên trước.
    private static func score(_ t: Track) -> Int {
        let hay = fold("\(t.title) \(t.artist) \(t.catalog ?? "")")
        var s = 0
        if nepaliArtists.contains(where: { hay.contains($0) }) { s += 40 }
        if hay.contains("nepali") || hay.contains("nepal") || hay.contains("kathmandu") { s += 24 }
        if hay.contains("lok geet") || hay.contains("adhunik") || hay.contains("nepathya") { s += 12 }
        if hasDevanagari("\(t.title) \(t.artist)") { s += 10 }
        if hindiArtists.contains(where: { hay.contains($0) }) { s += 8 }
        if hay.contains("hindi") || hay.contains("bollywood") { s += 2 }
        return s
    }

    /// Sắp xếp lại kết quả tìm kiếm: Nepal trước, Hindi sau, phần còn lại giữ nguyên thứ tự.
    static func rank(_ tracks: [Track], query: String) -> [Track] {
        let q = fold(query)
        guard !optOut.contains(where: { q.contains($0) }) else { return tracks }
        // Người dùng đã gõ tên miền khác (Hindi, Punjabi…) → tôn trọng đúng truy vấn.
        let queryWantsOther = ["hindi", "bollywood", "punjabi", "tamil", "telugu", "korean"]
            .contains(where: { q.contains($0) })
        if queryWantsOther { return tracks }
        let scored = tracks.enumerated().map { (i: $0.offset, t: $0.element, s: score($0.element)) }
        guard scored.contains(where: { $0.s > 0 }) else { return tracks }
        return scored.sorted { a, b in
            a.s == b.s ? a.i < b.i : a.s > b.s
        }.map(\.t)
    }

    /// Bài gợi ý (home / radio) cũng ưu tiên Nepal.
    static func rank(_ tracks: [Track]) -> [Track] { rank(tracks, query: "") }
}
