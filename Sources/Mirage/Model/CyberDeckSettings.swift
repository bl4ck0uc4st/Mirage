import Foundation

extension Wallpaper {
    /// Existing imports get the same controls as new ones without a second import.
    var cyberDeckSettings: CyberDeckSettings? {
        guard kind == .webFolder, workshopID == "3834380877" else { return nil }
        return cyberDeck ?? CyberDeckSettings()
    }

    mutating func updateCyberDeck(_ edit: (inout CyberDeckSettings) -> Void) {
        guard var settings = cyberDeckSettings else { return }
        edit(&settings)
        cyberDeck = settings
    }
}

struct CyberDeckSettings: Codable, Hashable, Sendable {
    enum Performance: String, Codable, Sendable {
        case balanced, eco, smooth
    }

    enum Panel: String, Codable, CaseIterable, Sendable {
        case weather = "showweather", clocks = "showclocks", map = "showmap", sky = "showsky"
        case news = "shownews", markets = "showfinance", media = "showmedia", logs = "showlogs"
    }

    static let currencies = [
        "GBP", "USD", "EUR", "JPY", "CHF", "CAD", "AUD", "NZD", "CNY", "HKD", "SGD", "KRW",
        "INR", "IDR", "MYR", "PHP", "THB", "SEK", "NOK", "DKK", "ISK", "PLN", "CZK", "HUF",
        "RON", "BGN", "TRY", "ILS", "ZAR", "MXN", "BRL"
    ]

    var locations = CyberDeckLocations()
    var hiddenPanels: Set<Panel> = []
    var performance = Performance.balanced
    var autoPages = true
    var currency = "GBP"
    var convertPrices = true
    var crypto = true
    var spotifyEnabled = false
    var spotifySpectrumEnabled = false
    var appleMusicEnabled = false
    var browserMusicEnabled = false

    /// Only project properties go to the page. Music permissions remain in Mirage.
    var overrides: [String: Any] {
        var fields = locations.overrides
        for panel in Panel.allCases { fields[panel.rawValue] = !hiddenPanels.contains(panel) }
        fields["perfmode"] = performance.rawValue
        fields["autopages"] = autoPages
        fields["homecurrency"] = Self.currencies.contains(currency) ? currency : "GBP"
        fields["convertprices"] = convertPrices
        fields["fincrypto"] = crypto
        fields["lyrics"] = "off" // Prevent automatic track lookups on lyrics services.
        return fields
    }
}

struct CyberDeckLocations: Codable, Hashable, Sendable {
    enum WindUnit: String, Codable, Sendable {
        case knots = "kn", kilometres = "kmh", miles = "mph"
    }

    // Slot zero is the main forecast. The other six match the clock numbers in project.json.
    private static let defaults: [(name: String, country: String)] = [
        ("Greenwich", "GB"), ("Los Angeles", "US"), ("New York", "US"), ("Paris", "FR"),
        ("Dubai", "AE"), ("Tokyo", "JP"), ("Sydney", "AU")
    ]
    var cities: [Int: CyberDeckCity] = [:]
    var fahrenheit = false
    var wind = WindUnit.knots
    var hideLocation = true
    var clock24 = true
    var analog = false

    func name(at index: Int) -> String {
        cities[index]?.name ?? Self.defaults[index].name
    }

    func country(at index: Int) -> String {
        cities[index]?.country ?? Self.defaults[index].country
    }

    /// Always send the default values when an override is cleared so a running page can reset.
    var overrides: [String: Any] {
        let home = cities[0].flatMap { $0.isValid ? $0 : nil }
        var fields: [String: Any] = [
            "locname": home?.name ?? Self.defaults[0].name,
            "loclat": home.map { String($0.latitude) } ?? "51.4768",
            "loclon": home.map { String($0.longitude) } ?? "-0.0005",
            "fahrenheit": fahrenheit, "windunit": wind.rawValue, "hideloc": hideLocation,
            "clock24": clock24, "clockstyle": analog ? "analog" : "digital"
        ]
        for index in 1...6 {
            let city = cities[index].flatMap { $0.isValid ? $0 : nil }
            // Exact coordinates avoid choosing a different city with the same name.
            fields["clockcity\(index)"] = city.map { "\($0.latitude),\($0.longitude)" } ?? Self.defaults[index].name
            fields["clocklabel\(index)"] = city.map { String($0.name.prefix(16)) } ?? ""
            fields["clocktz\(index)"] = city?.zone ?? ""
        }
        return fields
    }
}

struct CyberDeckCity: Codable, Hashable, Sendable {
    let name: String
    let country: String
    let latitude: Double
    let longitude: Double
    let zone: String

    var isValid: Bool {
        // Cyber Deck puts clock labels into HTML. Treat the downloaded data as untrusted.
        (1...64).contains(name.count) && !name.contains(where: { "<>&".contains($0) }) &&
        name.rangeOfCharacter(from: .controlCharacters) == nil &&
        country.utf8.count == 2 && country.utf8.allSatisfy { (65...90).contains($0) } &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
        zone.utf8.count <= 64 && TimeZone(identifier: zone) != nil
    }
}

/// The GeoNames index already ships in Cyber Deck. Read its bounded JSON array as data,
/// without evaluating any JavaScript or sending search terms to a geocoder.
struct CyberDeckCityIndex: Sendable {
    struct Entry: Sendable {
        let city: CyberDeckCity
        let countryName: String
        let searchText: String
    }

    private let entries: [Entry]
    var isEmpty: Bool { entries.isEmpty }

    init(folder: URL) throws {
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CocoaError(.fileReadNoPermission)
        }
        let url = try WallpaperProject.file(in: folder, named: "data/cities.js")
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...1_048_576).contains(size),
              let script = String(data: try Data(contentsOf: url), encoding: .utf8),
              let marker = script.range(of: "window.DEFCON_CITIES ="),
              let end = script.lastIndex(of: "]"), marker.upperBound < end,
              let rows = try JSONSerialization.jsonObject(with: Data(script[marker.upperBound...end].utf8)) as? [[Any]],
              rows.count <= 10_000 else { throw CocoaError(.fileReadCorruptFile) }

        var seen: Set<CyberDeckCity> = []
        var countries: [String: String] = [:]
        entries = rows.compactMap { row in
            guard row.count >= 5, let name = row[0] as? String, let code = row[1] as? String,
                  let lat = row[2] as? Double, let lon = row[3] as? Double, let zone = row[4] as? String else { return nil }
            let city = CyberDeckCity(name: name, country: code, latitude: lat, longitude: lon, zone: zone)
            guard city.isValid, seen.insert(city).inserted else { return nil }
            let country = countries[code] ?? Locale.current.localizedString(forRegionCode: code) ?? code
            countries[code] = country
            let alias = row.count > 6 ? row[6] as? String ?? "" : ""
            let otherName = code == "GB" ? "UK Britain" : (code == "US" ? "USA" : "")
            let text = Self.fold("\(name) \(alias) \(country) \(code) \(otherName)")
            return Entry(city: city, countryName: country, searchText: text)
        }
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    func matches(_ query: String) -> [Entry] {
        let words = Self.fold(query).split { $0.isWhitespace || $0 == "," }
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in words.allSatisfy { entry.searchText.contains($0) } }
    }
}
