import Foundation

/// Accept only a numeric ID or an item page, never pass the pasted URL to SteamCMD.
struct WorkshopItem: Identifiable, Equatable, Sendable {
    let id: String

    init?(_ input: String) {
        guard input.utf8.count <= 4096 else { return nil }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Self.number(text) {
            id = number
            return
        }

        let address = text.contains("://") ? text : "https://" + text
        guard let parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.host?.lowercased(), ["steamcommunity.com", "www.steamcommunity.com"].contains(host),
              ["/sharedfiles/filedetails", "/sharedfiles/filedetails/",
               "/workshop/filedetails", "/workshop/filedetails/"].contains(parts.path.lowercased()),
              let query = parts.queryItems,
              query.allSatisfy({ $0.name != "appid" || $0.value == "431960" }) else { return nil }

        let ids = query.filter { $0.name == "id" }
        guard ids.count == 1, let raw = ids.first?.value, let number = Self.number(raw) else { return nil }
        id = number
    }

    private static func number(_ text: String) -> String? {
        guard (1...20).contains(text.utf8.count),
              text.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = UInt64(text), number > 0 else { return nil }
        return String(number)
    }

    var url: URL { URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")! }
    var downloadCommand: String { "workshop_download_item 431960 \(id)" }
}

// MARK: - SteamCMD handoff

/// Mirage never runs an installer or a shell. The user can review and paste this
/// line in Terminal. Only a known launcher path and a canonical decimal ID vary.
enum SteamCMD: String, CaseIterable, Sendable {
    case steam = "~/Steam/steamcmd.sh"
    case standalone = "~/steamcmd/steamcmd.sh"
    case applicationSupport = "~/Library/Application Support/SteamCMD/steamcmd.sh"
    case homebrew = "/opt/homebrew/bin/steamcmd"
    case intelHomebrew = "/usr/local/bin/steamcmd"

    static func installed() -> SteamCMD? {
        allCases.first { tool in
            let file = (tool.rawValue as NSString).expandingTildeInPath
            let values = try? URL(fileURLWithPath: file).resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey])
            return values?.isRegularFile == true && FileManager.default.isExecutableFile(atPath: file)
        }
    }

    func terminalCommand(for item: WorkshopItem) -> String {
        let executable = rawValue.replacingOccurrences(of: "~/", with: "$HOME/")
        // Prompt in Terminal so even the account name stays out of Mirage and shell history.
        // Reject SteamCMD options in place of a username. SteamCMD handles authentication.
        return #"/bin/bash -c 'read -r -p "Steam account name: " account && [[ "$account" =~ ^[A-Za-z0-9_][A-Za-z0-9_@.-]*$ ]] && exec "\#(executable)" +@sSteamCmdForcePlatformType windows +force_install_dir "$HOME/Steam/ws" +login "$account" +\#(item.downloadCommand) +quit'"#
    }
}

// MARK: - Local Workshop projects

struct WorkshopProject: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case video, web, scene, unsupported
    }

    let item: WorkshopItem
    let folder: URL
    let title: String
    let kind: Kind
    var id: String { item.id }

    private struct Summary: Decodable {
        let type: String
        let title: String?
    }

    /// Check only Steam's known Wallpaper Engine directories and their immediate children.
    /// For custom libraries the folder picker also accepts a project or a whole 431960 folder.
    static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) async -> [WorkshopProject] {
        let steam = "Library/Application Support/Steam"
        let installs = [steam, "Steam/ws", "Steam", "steamcmd", "steamcmd/ws", "Library/Application Support/SteamCMD"]
        let roots = installs.map { $0 + "/steamapps/workshop/content/431960" }
            + [steam + "/steamapps/common/wallpaper_engine/projects/backup"]
        var found = [String: WorkshopProject]()
        for path in roots {
            let root = home.appendingPathComponent(path, isDirectory: true)
            guard let folders = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for folder in folders {
                if Task.isCancelled { return [] }
                guard let item = WorkshopItem(folder.lastPathComponent), item.id == folder.lastPathComponent,
                      found[item.id] == nil,
                      let project = read(item: item, folder: folder) else { continue }
                found[item.id] = project
            }
        }
        return found.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func read(item: WorkshopItem, folder: URL) -> WorkshopProject? {
        let file = folder.appendingPathComponent("project.json", isDirectory: false)
        guard let dir = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              dir.isDirectory == true, dir.isSymbolicLink == false,
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, size > 0, size <= 2 * 1024 * 1024,
              let data = try? Data(contentsOf: file),
              let summary = try? JSONDecoder().decode(Summary.self, from: data) else { return nil }
        // Keep unsupported items identifiable so a paste doesn't offer the same download again.
        let kind = Kind(rawValue: summary.type.lowercased()) ?? .unsupported
        let name = summary.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = name.isEmpty ? "Workshop item \(item.id)" : String(name.prefix(160))
        return WorkshopProject(item: item, folder: folder, title: title, kind: kind)
    }
}
