import AppKit
import SwiftUI

// MARK: - Welcome

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @LocalState private var launchAtLogin = true

    var body: some View {
        VStack(spacing: 24) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .shadow(color: Color.black.opacity(0.2), radius: 10, x: 0, y: 6)
            VStack(spacing: 6) {
                Text("Welcome to Mirage")
                    .font(.system(size: 28, weight: .bold))
                Text("Make your desktop yours with videos, web wallpapers and live clocks.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 18) {
                FeatureRow(symbol: "square.and.arrow.down.on.square.fill",
                           color: Color.purple,
                           title: "Bring your own wallpapers",
                           text: "Drop a video or folder here. Paste a Steam Workshop link in Discover to find Wallpaper Engine projects.")
                FeatureRow(symbol: "leaf.fill",
                           color: Color.green,
                           title: "Easy on your battery",
                           text: "Playback pauses when windows cover the desktop, while your Mac sleeps, and in Low Power Mode.")
                FeatureRow(symbol: "menubar.rectangle",
                           color: Color.blue,
                           title: "Keeps playing after you quit",
                           text: "A small background player runs the wallpaper. Pause, skip or turn it off from the menu bar.")
            }
            .frame(maxWidth: 430)
            Toggle("Start live wallpaper at login", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
            Button {
                finish()
            } label: {
                Text("Get Started").frame(width: 210)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .frame(width: 540)
    }

    private func finish() {
        LoginItem.set(launchAtLogin)
        Pref.set(true, Pref.hasOnboarded)
        dismiss()
    }
}

private struct FeatureRow: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Add website

struct AddWebsiteSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @LocalState private var address = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.blue.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a Website")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Add a web page or look up a Steam Workshop item.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondary)
                }
            }
            TextField("https://", text: $address)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { add() }
            Text("Web wallpapers are view-only. Steam links open in Discover.")
                .font(.caption)
                .foregroundStyle(Color.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(WorkshopItem(address) == nil ? "Add Website" : "Find in Discover") { add() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 470)
        .onAppear {
            address = model.websiteDraft
            model.websiteDraft = ""
            focused = true
        }
    }

    private func add() {
        if model.addWebsite(address) { dismiss() }
    }
}
