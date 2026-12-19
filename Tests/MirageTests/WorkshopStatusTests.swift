import Testing
@testable import Mirage

struct WorkshopStatusTests {
    @Test func startsWithAWholePastedValueAndWaitsForSubmitWhenTyping() {
        let link = "https://steamcommunity.com/sharedfiles/filedetails/?id=1256789012"
        #expect(WorkshopStatus.isBulkEntry(from: "", to: link))
        #expect(WorkshopStatus.isBulkEntry(from: "123", to: "456789"))
        #expect(WorkshopStatus.isBulkEntry(from: "", to: " 1256789012 "))
        #expect(!WorkshopStatus.isBulkEntry(from: "", to: "1"))
        #expect(!WorkshopStatus.isBulkEntry(from: "123", to: "1234"))
        #expect(!WorkshopStatus.isBulkEntry(from: "12", to: "132"))
        #expect(!WorkshopStatus.isBulkEntry(from: "1234", to: "14"))
        #expect(!WorkshopStatus.isBulkEntry(from: link, to: link))
        #expect(!WorkshopStatus.isBulkEntry(from: "", to: link + "&id=2"))
        #expect(!WorkshopStatus.isBulkEntry(from: "", to: "https://example.org/?id=1"))
    }
}
