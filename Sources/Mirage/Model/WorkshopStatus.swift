import Foundation

/// The library owns the current request. Steam owns the actual transfer.
enum WorkshopStatus {
    case idle, checking, waiting, downloading
    case ready(WorkshopProject)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .waiting, .downloading: return true
        default: return false
        }
    }

    var project: WorkshopProject? {
        if case .ready(let project) = self { return project }
        return nil
    }

    /// A typed numeric ID is valid after its first digit. Wait for Return or
    /// Download unless a whole valid value arrived in one editing operation.
    static func isBulkEntry(from old: String, to new: String) -> Bool {
        guard old != new, WorkshopItem(new) != nil else { return false }
        let prefix = old.commonPrefix(with: new)
        let rest = new.dropFirst(prefix.count)
        let original = old.dropFirst(prefix.count)
        let suffix = zip(rest.reversed(), original.reversed()).prefix { $0 == $1 }.count
        return rest.count - suffix > 1
    }
}
