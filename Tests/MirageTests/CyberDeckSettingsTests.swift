import Foundation
import Testing
@testable import Mirage

struct CyberDeckSettingsTests {
    private let toronto = CyberDeckCity(name: "Toronto", country: "CA", latitude: 43.706,
                                       longitude: -79.399, zone: "America/Toronto")

    @Test func existingImportsUseProjectDefaultsAndOnlyThisWebProjectExposesSettings() throws {
        let encoder = JSONEncoder()
        var item = Wallpaper(id: UUID(), name: "My deck", kind: .webFolder, dateAdded: Date(),
                             workshopID: "3834380877")
        let old = try JSONDecoder().decode(Wallpaper.self, from: encoder.encode(item))
        #expect(old.cyberDeck == nil)
        let defaults = try #require(old.cyberDeckSettings)
        #expect(!defaults.spotifyEnabled && !defaults.spotifySpectrumEnabled)
        #expect(!defaults.browserMusicEnabled && !defaults.appleMusicEnabled)
        #expect(defaults.overrides["lyrics"] as? String == "off")
        item.updateCyberDeck {
            $0.locations.cities[2] = toronto
            $0.hiddenPanels.insert(.logs)
            $0.currency = "CAD"
            $0.spotifyEnabled = true
        }
        let saved = try JSONDecoder().decode(Wallpaper.self, from: encoder.encode(item))
        #expect(saved.cyberDeck == item.cyberDeck)
        let values = try #require(saved.cyberDeckSettings?.overrides)
        #expect(values["showlogs"] as? Bool == false)
        #expect(values["homecurrency"] as? String == "CAD")
        #expect(values["spotifyEnabled"] == nil)
        #expect(JSONSerialization.isValidJSONObject(values))
        item.kind = .website
        #expect(item.cyberDeckSettings == nil)
        item.kind = .webFolder
        item.workshopID = "3814294864"
        #expect(item.cyberDeckSettings == nil)
    }

    @Test func weatherAndClockPropertiesUseTheSameSelectedPlaceAndCanBeReset() {
        var settings = CyberDeckSettings()
        settings.locations.cities = [0: toronto, 6: toronto]
        settings.locations.clock24 = false
        settings.locations.wind = .kilometres
        settings.locations.fahrenheit = true
        let p = settings.overrides
        #expect(p["locname"] as? String == "Toronto")
        #expect(p["loclat"] as? String == "43.706")
        #expect(p["loclon"] as? String == "-79.399")
        #expect(p["clockcity6"] as? String == "43.706,-79.399")
        #expect(p["clocklabel6"] as? String == "Toronto")
        #expect(p["clocktz6"] as? String == "America/Toronto")
        #expect(p["clockcity1"] as? String == "Los Angeles")
        #expect(p["windunit"] as? String == "kmh")
        #expect(p["clock24"] as? Bool == false)
        #expect(p["fahrenheit"] as? Bool == true)
        settings.locations.cities.removeAll()
        let reset = settings.overrides
        #expect(reset["clockcity6"] as? String == "Sydney")
        #expect(reset["clocklabel6"] as? String == "")
        #expect(reset["clocktz6"] as? String == "")
        #expect(reset["locname"] as? String == "Greenwich")
        #expect(reset["loclat"] as? String == "51.4768")
    }

    @Test func searchesOfflineByCountryAndCityAndRejectsUnsafeLabelsAndInvalidCoordinates() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder.appendingPathComponent("data"), withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("data/cities.js")
        let catalog = """
        // [name, country, latitude, longitude, zone]
        window.DEFCON_CITIES = [
          ["London","CA",42.983,-81.233,"America/Toronto",422324],
          ["London","GB",51.509,-0.126,"Europe/London",8961989],
          ["São Paulo","BR",-23.55,-46.63,"America/Sao_Paulo",11000000,"Sao Paulo"],
          ["<IMG>","CA",42.983,-81.233,"America/Toronto",1],
          ["Out of range","CA",98,-81.233,"America/Toronto",1],
          ["Unknown","CA",43,-81.233,"Bad/Zone",1]
        ];
        """
        try catalog.write(to: url, atomically: true, encoding: .utf8)
        let index = try CyberDeckCityIndex(folder: folder)
        #expect(index.matches("").count == 3)
        #expect(index.matches("London").count == 2)
        #expect(index.matches("london, gb").map(\.city.country) == ["GB"])
        #expect(index.matches("London UK").map(\.city.country) == ["GB"])
        #expect(index.matches("sao paulo").first?.city.name == "São Paulo")
        try "window.DEFCON_CITIES = [getCity()];".write(to: url, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try CyberDeckCityIndex(folder: folder) }
    }
}
