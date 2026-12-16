import Foundation
import Network

// MARK: - Trạng thái mạng
//
// Ngoại tuyến → trang chủ chuyển sang danh sách nhạc đã tải, tìm kiếm chỉ tìm trong máy.

@MainActor
final class Connectivity: ObservableObject {
    static let shared = Connectivity()

    @Published private(set) var offline = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "dhun.connectivity")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let off = path.status != .satisfied
            Task { @MainActor in
                if let self, self.offline != off { self.offline = off }
            }
        }
        monitor.start(queue: queue)
    }
}
