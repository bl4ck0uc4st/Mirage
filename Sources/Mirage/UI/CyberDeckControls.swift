import SwiftUI

struct CyberDeckControls: View {
    let wallpaper: Wallpaper
    let settings: CyberDeckSettings

    @EnvironmentObject private var library: LibraryStore
    @LocalState private var editingCities = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Cyber Deck")
            Button { editingCities = true } label: {
                Label("Edit cities & weather…", systemImage: "globe")
                    .frame(maxWidth: .infinity)
            }
            Text([1...3, 4...6].map { slots in
                slots.map { settings.locations.name(at: $0) }.joined(separator: " · ")
            }.joined(separator: "\n"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            DisclosureGroup("Panels & performance") { panels }
            DisclosureGroup("Markets") { markets }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .miragePanel()
        .sheet(isPresented: $editingCities) {
            CyberDeckCityEditor(locations: settings.locations, folder: library.mediaURL(for: wallpaper)) { locations in
                library.update(wallpaper.id) { $0.updateCyberDeck { $0.locations = locations } }
            }
        }
    }

    private func option<T>(_ path: WritableKeyPath<CyberDeckSettings, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: path] }, set: { value in
            library.update(wallpaper.id) { $0.updateCyberDeck { $0[keyPath: path] = value } }
        })
    }

    private var panels: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Rendering", selection: option(\.performance)) {
                Text("Eco").tag(CyberDeckSettings.Performance.eco)
                Text("Balanced").tag(CyberDeckSettings.Performance.balanced)
                Text("Smooth").tag(CyberDeckSettings.Performance.smooth)
            }
            Toggle("Rotate pages", isOn: option(\.autoPages))
            Divider()
            // Keep the existing clock toggle for previously imported copies.
            ForEach(wallpaper.projectToggles) { field in
                Toggle(field.id == "showclock" ? "Clock and calendar" : field.label,
                       isOn: Binding(get: { field.enabled }, set: { enabled in
                    library.update(wallpaper.id) { item in
                        guard let index = item.projectToggles.firstIndex(where: { $0.id == field.id }) else { return }
                        item.projectToggles[index].enabled = enabled
                    }
                }))
            }
            ForEach(CyberDeckSettings.Panel.allCases, id: \.self) { panel in
                Toggle(panel.title, isOn: Binding(get: { !settings.hiddenPanels.contains(panel) }, set: { show in
                    library.update(wallpaper.id) { item in
                        item.updateCyberDeck { config in
                            if show { config.hiddenPanels.remove(panel) }
                            else { config.hiddenPanels.insert(panel) }
                        }
                    }
                }))
            }
            Text("Hidden panels leave their space empty.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var markets: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Currency", selection: option(\.currency)) {
                ForEach(CyberDeckSettings.currencies, id: \.self) { Text($0).tag($0) }
            }
            Toggle("Convert prices", isOn: option(\.convertPrices))
            Toggle("Include cryptocurrency", isOn: option(\.crypto))
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

private extension CyberDeckSettings.Panel {
    var title: String {
        switch self {
        case .weather: return "Weather"
        case .clocks: return "World clocks"
        case .map: return "World map"
        case .sky: return "Sky view"
        case .news: return "News"
        case .markets: return "Markets"
        case .media: return "Media"
        case .logs: return "Logs and web status"
        }
    }
}

/// All seven selections are applied together, so the project can fetch one forecast for the group.
struct CyberDeckCityEditor: View {
    let folder: URL?
    let save: (CyberDeckLocations) -> Void

    @Environment(\.dismiss) private var dismiss
    @LocalState private var draft = CyberDeckLocations()
    @LocalState private var selected = 1
    @LocalState private var query = ""
    @LocalState private var index: CyberDeckCityIndex? = nil
    @LocalState private var loading = true

    init(locations: CyberDeckLocations, folder: URL?, save: @escaping (CyberDeckLocations) -> Void) {
        _draft = LocalState(wrappedValue: locations)
        self.folder = folder
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cities & weather").font(.title2.weight(.semibold))
                    Text("Choose a forecast or clock on the left, then select a city.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reset cities") { draft.cities.removeAll() }
                    .disabled(draft.cities.isEmpty)
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    SectionHeader("Main forecast")
                    slot(0)
                    Divider().padding(.vertical, 5)
                    SectionHeader("World clocks & weather")
                    ForEach(1...6, id: \.self) { slot($0) }
                }
                .frame(width: 196)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Search by city or country", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Search by city or country")
                    results
                    Text("City data from GeoNames · Weather from Open-Meteo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 316)
            Divider()
            units
            HStack {
                Toggle("Hide the main location on the wallpaper", isOn: $draft.hideLocation)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 676)
        .task {
            if let folder {
                index = await Task.detached(priority: .userInitiated) {
                    try? CyberDeckCityIndex(folder: folder)
                }.value
            }
            loading = false
        }
    }

    private func slot(_ number: Int) -> some View {
        let title = draft.name(at: number)
        return Button {
            selected = number
            query = ""
        } label: {
            HStack(spacing: 8) {
                if number == 0 {
                    Image(systemName: "cloud.sun").frame(width: 18)
                } else {
                    Text("\(number)").font(.callout.monospacedDigit()).frame(width: 18)
                }
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Text(draft.country(at: number)).font(.caption)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .foregroundStyle(selected == number ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
            .background(selected == number ? Color(nsColor: .selectedContentBackgroundColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(number == 0 ? "Main forecast, \(title)" : "World clock \(number), \(title)")
        .accessibilityAddTraits(selected == number ? .isSelected : [])
    }

    @ViewBuilder private var results: some View {
        if loading {
            ProgressView("Loading cities…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let index, !index.isEmpty {
            let cities = index.matches(query)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(cities, id: \.city) { entry in
                        result(entry)
                        Divider()
                    }
                }
                .padding(.horizontal, 12)
            }
            .id(query)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if cities.isEmpty { Text("No matching cities").foregroundStyle(.secondary) }
            }
        } else {
            Text("The project’s city list is unavailable. Check the imported Cyber Deck folder.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func result(_ entry: CyberDeckCityIndex.Entry) -> some View {
        let city = entry.city
        return Button {
            draft.cities[selected] = city
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(city.name).lineLimit(1)
                    Text(entry.countryName + " · " + city.zone.replacingOccurrences(of: "_", with: " "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if draft.cities[selected] == city {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Selected")
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(city.name), \(entry.countryName) · \(city.latitude), \(city.longitude)")
    }

    private var units: some View {
        HStack(spacing: 18) {
            Toggle("24-hour time", isOn: $draft.clock24)
            Picker("Clocks", selection: $draft.analog) {
                Text("Digital").tag(false)
                Text("Analog").tag(true)
            }
            Picker("Temperature", selection: $draft.fahrenheit) {
                Text("°C").tag(false)
                Text("°F").tag(true)
            }
            Picker("Wind", selection: $draft.wind) {
                Text("kn").tag(CyberDeckLocations.WindUnit.knots)
                Text("km/h").tag(CyberDeckLocations.WindUnit.kilometres)
                Text("mph").tag(CyberDeckLocations.WindUnit.miles)
            }
        }
    }
}
