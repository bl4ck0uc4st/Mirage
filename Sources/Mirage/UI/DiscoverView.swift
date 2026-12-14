import AppKit
import SwiftUI

struct DiscoverView: View {
    @EnvironmentObject private var model: AppModel

    private let columns = [GridItem(.adaptive(minimum: 270, maximum: 440), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                DiscoverHero()
                DownloadsPanel()
                VStack(alignment: .leading, spacing: 14) {
                    Text("Where to find live wallpapers")
                        .font(.system(size: 18, weight: .semibold))
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(WallpaperSource.all) { source in
                            SourceCard(source: source)
                        }
                    }
                }
                TipsPanel()
            }
            .padding(28)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Discover")
        .task { @MainActor in
            if Pref.bool(Pref.hasScannedDownloads) && model.downloadsState == .idle {
                model.scanDownloads()
            }
        }
    }
}

private struct DiscoverHero: View {
    var body: some View {
        ZStack(alignment: .leading) {
            Theme.brand
            // Soft light blobs for depth.
            Circle()
                .fill(Color.white.opacity(0.16))
                .frame(width: 260, height: 260)
                .blur(radius: 30)
                .offset(x: 520, y: -70)
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 200, height: 200)
                .blur(radius: 24)
                .offset(x: 360, y: 80)
            VStack(alignment: .leading, spacing: 10) {
                Text("Get live wallpapers from anywhere")
                    .font(.system(size: 26, weight: .bold))
                Text("Download an MP4 from any site below, then drop it into Mirage. Everything stays on your Mac and plays offline.")
                    .font(.system(size: 14))
                    .opacity(0.9)
                    .frame(maxWidth: 520, alignment: .leading)
                HStack(spacing: 18) {
                    HeroStep(number: 1, text: "Pick a site")
                    HeroStep(number: 2, text: "Download the MP4")
                    HeroStep(number: 3, text: "Drop it here")
                }
                .padding(.top, 6)
            }
            .foregroundStyle(Color.white)
            .padding(28)
        }
        .frame(height: 196)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color(red: 0.5, green: 0.3, blue: 0.9).opacity(0.25), radius: 18, x: 0, y: 10)
    }
}

private struct HeroStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(0.25)))
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
        }
    }
}

// MARK: - Downloads

private struct DownloadsPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label("From your Downloads", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Spacer()
                if model.downloadsState == .scanning {
                    ProgressView().controlSize(.small)
                }
                if model.downloads.count > 1 {
                    Button("Add All \(model.downloads.count)") {
                        model.importFiles(model.downloads.map { $0.url })
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(model.downloadsState == .idle ? "Look in Downloads" : "Refresh") {
                    model.scanDownloads()
                }
            }
            panelBody
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    @ViewBuilder
    private var panelBody: some View {
        switch model.downloadsState {
        case .idle:
            Text("Mirage can spot wallpapers you've downloaded in the last two months (MP4, MOV, WebM, GIF) and add them in one click. macOS will ask once for access to Downloads.")
                .font(.callout)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .denied:
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(Color.orange)
                Text("Mirage doesn't have access to your Downloads folder. Allow it under Privacy & Security → Files & Folders, or just drag files in.")
                    .font(.callout)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Open Settings") { model.openFilesAndFoldersPrivacy() }
            }
        case .scanning, .done:
            if model.downloads.isEmpty {
                Text(model.downloadsState == .scanning ? "Looking…" : "No new wallpapers in Downloads. Grab one from a site below and it shows up here.")
                    .font(.callout)
                    .foregroundStyle(Color.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(model.downloads) { candidate in
                            DownloadTile(candidate: candidate)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

private struct DownloadTile: View {
    let candidate: DownloadCandidate
    @EnvironmentObject private var model: AppModel
    @LocalState private var thumbnail: NSImage? = nil
    @LocalState private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.black
                .frame(width: 184, height: 104)
                .overlay {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").font(.system(size: 20)).foregroundStyle(Color.secondary)
                    }
                }
                .overlay {
                    if hovering {
                        ZStack {
                            Color.black.opacity(0.35)
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(Color.white)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                .onTapGesture { model.importFiles([candidate.url]) }
                .onHover { hovering = $0 }
                .help("Add to Mirage")
            Text(candidate.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondary)
        }
        .frame(width: 184, alignment: .leading)
        .task(id: candidate.url) { @MainActor in
            thumbnail = await QuickThumbnail.image(for: candidate.url, size: CGSize(width: 368, height: 208))
        }
    }

    private var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: candidate.size, countStyle: .file)
        let format = candidate.url.pathExtension.uppercased()
        let age = candidate.modified.formatted(.relative(presentation: .named))
        return "\(format) · \(size) · \(age)"
    }
}

// MARK: - Sources

private struct SourceCard: View {
    let source: WallpaperSource
    @Environment(\.openURL) private var openURL
    @LocalState private var hovering = false

    var body: some View {
        Button {
            openURL(source.url)
        } label: {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(LinearGradient(colors: source.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: source.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(source.name)
                            .font(.system(size: 14, weight: .semibold))
                        Text(source.host)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .opacity(hovering ? 1 : 0.4)
                }
                Text(source.blurb)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(source.tags, id: \.self) { tag in
                        TagChip(text: tag)
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(hovering ? 0.075 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Open \(source.host) in your browser")
    }
}

// MARK: - Tips

private struct TipsPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tips")
                .font(.system(size: 18, weight: .semibold))
            Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 16) {
                GridRow {
                    TipRow(symbol: "checkmark.shield.fill", color: Color.green, title: "Skip the fake buttons",
                        text: "Wallpaper sites run ads that look like download buttons. A real wallpaper ends in .mp4, .mov, .webm or .gif. Never open a .dmg, .pkg or .app from them.")
                    TipRow(symbol: "4k.tv.fill", color: Color.blue, title: "Pick the right size",
                        text: "Choose the resolution closest to your display. 4K looks sharp on Retina screens; 1080p is lighter on battery.")
                }
                GridRow {
                    TipRow(symbol: "cursorarrow.click.2", color: Color.purple, title: "Open With → Mirage",
                        text: "Right-click a downloaded video in Finder and choose Open With → Mirage, or drop it on the Dock icon.")
                    TipRow(symbol: "folder.fill", color: Color.orange, title: "Wallpaper Engine folders",
                        text: "Drop the folder that contains project.json. Video and web wallpapers work; scene wallpapers only run inside Wallpaper Engine.")
                }
            }
        }
    }
}

private struct TipRow: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
