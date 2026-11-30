import Foundation
import CryptoKit
import FCDomain

/// Which main FIDs were entered most recently, so the chooser can put the
/// last one where the thumb is — the bottom row — as Android's
/// `RecentMainFids` does.
///
/// In UserDefaults, which is readable before any vault is open, so it keeps
/// SHA-256 hashes of the FIDs, never the FIDs: the list of identities itself
/// stays in the password-locked Configure. The hash is salted the same way as
/// Android's, though nothing crosses between the two.
enum RecentMainFids {
    private static let key = "ios.recentMainFids.v1"   // hashes, most recent first
    private static let max = 50

    /// `fid` has just been opened as the main FID.
    static func touch(_ fid: String) {
        guard !fid.isEmpty else { return }
        let h = hash(fid)
        var order = load()
        order.removeAll { $0 == h }
        order.insert(h, at: 0)
        UserDefaults.standard.set(Array(order.prefix(max)), forKey: key)
    }

    /// `mains` in chooser order: never-entered identities first, in the order
    /// given, then entered ones oldest to newest, so the last-entered FID is
    /// the bottom row. Also returns that FID, or nil if none was entered before.
    static func sortedForChooser(_ mains: [KeyInfo]) -> (mains: [KeyInfo], last: String?) {
        let order = load()
        var rank: [String: Int] = [:]                 // fid -> recency, 0 = latest
        for m in mains {
            if let i = order.firstIndex(of: hash(m.fid)) { rank[m.fid] = i }
        }
        let never = mains.filter { rank[$0.fid] == nil }
        let used = mains.filter { rank[$0.fid] != nil }
            .sorted { rank[$0.fid]! > rank[$1.fid]! }   // older above newer
        let sorted = never + used
        return (sorted, used.last?.fid)
    }

    private static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    private static func hash(_ fid: String) -> String {
        SHA256.hash(data: Data("freer-recent-main:\(fid)".utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
