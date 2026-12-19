import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct UninstallView: View {
    private enum Phase { case scanning, review, confirmation, removing, failed }
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @LocalState private var phase = Phase.scanning
    @LocalState private var attempt = 0
    @LocalState private var plan: UninstallPlan? = nil
    @LocalState private var selected: Set<String> = []
    @LocalState private var error = ""
    @LocalState private var pickerError = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch phase {
            case .scanning:
                progress("Checking Mirage, Downloads and Wallpaper Engine files…")
            case .review, .confirmation:
                if let plan { review(plan) }
            case .removing:
                progress("Uninstalling Mirage…")
            case .failed:
                ScrollView {
                    Text(verbatim: error).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }
            if phase != .removing {
                Divider()
                actions
            }
        }
        .frame(width: 572, height: 492)
        .interactiveDismissDisabled(phase == .removing)
        .onExitCommand { if phase != .removing { dismiss() } }
        .task(id: attempt) { await scan() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: phase == .failed ? "exclamationmark.triangle" : "trash")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(phase == .confirmation ? "Uninstall Mirage?" : "Uninstall Mirage")
                    .font(.title2.weight(.semibold))
                Text(summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    private var summary: String {
        switch phase {
        case .scanning: return "Review the files before making any changes."
        case .review:
            return "Live wallpaper will stop on every display. Mirage will move to the Trash. Its data and any extra files you select will be permanently deleted."
        case .confirmation:
            let extras = plan?.entries.filter { $0.kind != .mirage && selected.contains($0.id) } ?? []
            let downloads = extras.filter { $0.kind == .download }.count
            let workshops = extras.count - downloads
            var scope = ["the listed Mirage data"]
            if downloads > 0 { scope.append(downloads == 1 ? "1 original download" : "\(downloads) original downloads") }
            if workshops > 0 { scope.append(workshops == 1 ? "1 Workshop folder" : "\(workshops) Workshop folders") }
            let kept = plan?.entries.filter { $0.kind != .mirage && !selected.contains($0.id) }.count ?? 0
            let reminder = kept == 0 ? "" : " You’re keeping \(kept) unselected \(kept == 1 ? "item" : "items") outside Mirage."
            return "This will permanently delete \(scope.formatted(.list(type: .and))). Only the app goes to the Trash." + reminder
        case .removing: return "Removing the files you approved. Mirage will close when finished."
        case .failed: return "Retry to scan again and review the remaining files."
        }
    }

    private func progress(_ title: String) -> some View {
        ProgressView(title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func review(_ plan: UninstallPlan) -> some View {
        let final = phase == .confirmation
        let entries = final ? plan.entries.filter { selected.contains($0.id) } : plan.entries
        let names = library.wallpapers.reduce(into: [String: String]()) { result, wallpaper in
            if let id = wallpaper.workshopID { result[id] = wallpaper.name }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(plan.warnings.indices, id: \.self) { i in
                    Label {
                        Text(verbatim: plan.warnings[i]).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                }
                RemovalGroup(title: "Mirage library and settings",
                             detail: "Both login items will be removed. Privacy permissions for Mirage and Mirage Engine will reset. Desktops using a deleted file will switch to the macOS default wallpaper.",
                             entries: entries.filter { $0.kind == .mirage },
                             selected: $selected, canSelect: false, expanded: final)
                if !final { SectionHeader("Optional files · Unselected items stay on your Mac") }
                let downloads = entries.filter { $0.kind == .download }
                if !downloads.isEmpty || !final {
                    RemovalGroup(title: "Original downloads",
                                 detail: "Check the files in Downloads carefully. These may be your only originals.",
                                 entries: downloads, selected: $selected, canSelect: !final, expanded: final)
                    if !final {
                        Button("Choose other wallpaper downloads…") { chooseDownloads(plan) }
                        if !pickerError.isEmpty {
                            Text(pickerError).font(.callout).foregroundStyle(.red)
                        }
                    }
                }
                let workshop = entries.filter { $0.kind == .workshop }
                if !workshop.isEmpty || !final {
                    RemovalGroup(title: "Wallpaper Engine Workshop",
                                 detail: "Steam and other games stay on your Mac. Steam may download subscribed wallpapers again.",
                                 entries: workshop, selected: $selected, canSelect: !final, expanded: final, names: names)
                }
            }
            .padding(20)
        }
        .id(final)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if phase == .confirmation {
                Button("Back") { phase = .review }
            }
            if let plan, phase == .review || phase == .confirmation {
                let size = plan.entries.filter { selected.contains($0.id) }.removalSize
                Text("\(selected.count) \(selected.count == 1 ? "item" : "items") · \(size)")
                    .monospacedDigit()
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // Return and Escape are safe in both review stages.
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.defaultAction)
            if phase == .failed {
                Button("Retry") {
                    phase = .scanning
                    attempt += 1
                }
            } else if phase == .review {
                Button("Review Removal…") { phase = .confirmation }
            } else if phase == .confirmation, let plan {
                Button("Uninstall Mirage", role: .destructive) { uninstall(plan) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func chooseDownloads(_ current: UninstallPlan) {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.message = "Choose individual wallpapers in Downloads from any website. Review the selected files before uninstalling."
        panel.prompt = "Add to Review"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.allowedContentTypes = Importer.linkDownloadExtensions.union(["pkg"]).compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        do {
            let updated = try current.addingDownloads(panel.urls)
            selected.formUnion(updated.downloadIDs(for: panel.urls))
            plan = updated
            pickerError = ""
        } catch {
            pickerError = error.localizedDescription
        }
    }

    private func scan() async {
        guard phase == .scanning else { return }
        plan = nil
        pickerError = ""
        selected.removeAll()
        let wallpapers = library.wallpapers
        let worker = Task.detached(priority: .userInitiated) {
            try UninstallPlan.scan(wallpapers: wallpapers)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            selected = Set(result.entries.filter { $0.kind == .mirage }.map(\.id))
            plan = result
            phase = .review
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            phase = .failed
        }
    }

    private func uninstall(_ plan: UninstallPlan) {
        guard phase == .confirmation else { return }
        let approved = selected
        phase = .removing
        Task { @MainActor in
            do {
                try await MirageUninstaller.run(plan: plan, selected: approved, model: model)
            } catch {
                self.error = error.localizedDescription
                phase = .failed
            }
        }
    }
}

private struct RemovalGroup: View {
    let title: String
    let detail: String
    let entries: [UninstallPlan.Entry]
    @Binding var selected: Set<String>
    let canSelect: Bool
    @LocalState var expanded: Bool
    var names: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entries.isEmpty {
                Text(title).font(.headline)
                Text("No files listed").font(.callout).foregroundStyle(.secondary)
            } else {
                DisclosureGroup(isExpanded: $expanded) {
                    fileList.padding(.top, 6)
                } label: {
                    HStack {
                        Text(title).font(.headline)
                        Spacer()
                        Text(status).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .miragePanel()
    }

    private var status: String {
        let count = entries.lazy.filter { selected.contains($0.id) }.count
        let label = canSelect ? "\(count) of \(entries.count) selected" : (entries.first?.kind == .mirage ? "Required" : "\(count) selected")
        return "\(label) · \(entries.removalSize)"
    }

    private var fileList: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            if canSelect {
                let all = entries.allSatisfy { selected.contains($0.id) }
                Button(all ? "Clear selection" : "Select all") {
                    if all { selected.subtract(entries.map(\.id)) }
                    else { selected.formUnion(entries.map(\.id)) }
                }
                .buttonStyle(.link)
                .accessibilityLabel((all ? "Clear selection in " : "Select all in ") + title)
            }
            ForEach(entries) { entry in
                Divider()
                let filename = entry.url.lastPathComponent
                let name = entry.kind == .workshop ? names[filename].map { "\($0) · \(filename)" } ?? filename : filename
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if canSelect {
                        Toggle(name, isOn: Binding(get: { selected.contains(entry.id) }, set: { enabled in
                            if enabled { selected.insert(entry.id) }
                            else { selected.remove(entry.id) }
                        }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .accessibilityLabel(name)
                    }
                    DisclosureGroup {
                        Text(verbatim: entry.url.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    } label: {
                        HStack {
                            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .help(entry.url.path)
                }
            }
        }
    }
}

private extension Array where Element == UninstallPlan.Entry {
    var removalSize: String {
        let bytes = reduce(Int64.zero) { total, entry in
            total + Swift.min(Int64.max - total, Swift.max(0, entry.bytes))
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
