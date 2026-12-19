import Foundation
import Security

/// Uses the signed Steam client and its existing login. No account data is requested.
enum SteamWorkshopClient {
    enum Status: Sendable {
        case waiting, downloading, ready(WorkshopProject), failed(String)
    }

    struct Ticket: Sendable {
        let item: WorkshopItem
        var id: String { item.id }
        let logOffset: UInt64
        fileprivate let log: URL
        fileprivate let folder: URL
        fileprivate let hadManifest: Bool

        init(item: WorkshopItem, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
            self.item = item
            let root = home.resolvingSymlinksInPath().appendingPathComponent("Library/Application Support/Steam")
            log = root.appendingPathComponent("logs/workshop_log.txt")
            folder = root.appendingPathComponent("steamapps/workshop/content/431960/\(item.id)")
            hadManifest = FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.json").path)
            let file = SteamWorkshopClient.openLog(log)
            defer { try? file?.close() }
            logOffset = (try? file?.seekToEnd()) ?? 0
        }
    }

    enum ClientError: LocalizedError {
        case invalidApplication, launchFailed

        var errorDescription: String? {
            switch self {
            case .invalidApplication: return "Mirage couldn’t verify the Steam app. Open the official Steam client and try again."
            case .launchFailed: return "Mirage couldn’t send this download to Steam. Open Steam and try again."
            }
        }
    }

    static func arguments(for item: WorkshopItem) -> [String] {
        ["-console", "+workshop_download_item", "431960", item.id]
    }

    static func start(_ item: WorkshopItem, application: URL) async throws -> Ticket {
        let process = Process()
        process.executableURL = try validatedExecutable(in: application)
        process.arguments = arguments(for: item)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let ticket = Ticket(item: item)
        try Task.checkCancellation()
        do { try process.run() }
        catch { throw ClientError.launchFailed }
        // The forwarding process may exit immediately or become the Steam client.
        // Only a Workshop event or new local project confirms that Steam acted.
        return ticket
    }

    static func validatedExecutable(in application: URL) throws -> URL {
        let app = application.standardizedFileURL
        let executable = app.appendingPathComponent("Contents/MacOS/steam_osx")
        let rule = #"anchor apple generic and identifier "com.valvesoftware.steam" and certificate leaf[subject.OU] = "MXGJJ98X76""#
        var requirement: SecRequirement?
        var code: SecStaticCode?
        var info: CFDictionary?
        let checks = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        guard application.isFileURL, app.pathExtension == "app",
              executable.resolvingSymlinksInPath().path == executable.path,
              FileManager.default.isExecutableFile(atPath: executable.path),
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, checks, requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let signed = (info as? [String: Any])?[kSecCodeInfoMainExecutable as String] as? URL,
              signed.standardizedFileURL.path == executable.path else { throw ClientError.invalidApplication }
        return executable
    }

    static func status(_ ticket: Ticket) async -> Status {
        let event = latestEvent(ticket)
        if event == .failed { return .failed("Steam couldn’t download this item. Check Steam and try again.") }
        // Steam may finish moving the folder after logging success. If logging is
        // unavailable, accept only a manifest that appeared after dispatch.
        if event == .complete || (event == nil && !ticket.hadManifest),
           ticket.folder.resolvingSymlinksInPath().path == ticket.folder.path,
           let project = WorkshopProject.read(item: ticket.item, folder: ticket.folder) {
            return .ready(project)
        }
        return event == nil ? .waiting : .downloading
    }

    private static func openLog(_ url: URL) -> FileHandle? {
        guard url.resolvingSymlinksInPath().path == url.path,
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return try? FileHandle(forReadingFrom: url)
    }

    private enum Event { case requested, complete, failed }

    private static func latestEvent(_ ticket: Ticket) -> Event? {
        guard let file = openLog(ticket.log) else { return nil }
        defer { try? file.close() }
        let limit = 64 * 1024
        guard let end = try? file.seekToEnd(), end > ticket.logOffset else { return nil }
        let count = Int(min(end - ticket.logOffset, UInt64(limit)))
        guard (try? file.seek(toOffset: end - UInt64(count))) != nil,
              let data = try? file.read(upToCount: count),
              let last = data.lastIndex(of: 10) else { return nil }
        // Ignore partial trailing writes. Steam prefixes its CRLF entries with a timestamp.
        let lines = String(decoding: data[...last], as: UTF8.self).split(whereSeparator: \.isNewline)
        let prefix = "[AppID 431960] Download item \(ticket.id) "
        for raw in lines.reversed() {
            let line = raw.hasPrefix("[") && raw.dropFirst(20).hasPrefix("] ") ? raw.dropFirst(22) : raw
            guard line.hasPrefix(prefix) else { continue }
            let action = line.dropFirst(prefix.count)
            if action == "requested by app" { return .requested }
            if action == "result : OK" { return .complete }
            if action.hasPrefix("result : "), action.count > "result : ".count { return .failed }
        }
        return nil
    }
}
