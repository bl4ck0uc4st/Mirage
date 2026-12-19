import Foundation
import Testing
@testable import Mirage

struct MiragePrivacyTests {
    // Never run tccutil in tests. Inspect the exact executable and arguments.
    @Test func scopesPrivacyResetToBothMirageBundles() throws {
        var requests = [[String]]()
        try MiragePrivacy.reset { process in
            #expect(process.executableURL?.path == "/usr/bin/tccutil")
            requests.append(process.arguments ?? [])
            return 0
        }
        #expect(requests == [
            ["reset", "All", "io.github.bl4ck0uc4st.Mirage.Engine"],
            ["reset", "All", "io.github.bl4ck0uc4st.Mirage"]
        ])
    }

    @Test func propagatesFailureWithoutRetryingWithBroaderScope() {
        var attempts = 0
        #expect(throws: MiragePrivacy.Failure.self) {
            try MiragePrivacy.reset { _ in
                attempts += 1
                return 1
            }
        }
        #expect(attempts == 1)
        #expect(throws: MiragePrivacy.Failure.self) {
            try MiragePrivacy.reset { process in
                if process.arguments?.last == EngineLink.appBundleID { throw CocoaError(.fileNoSuchFile) }
                return 0
            }
        }
    }

    @MainActor @Test func onlyChangesDesktopsUsingSelectedFiles() {
        let folder = URL(fileURLWithPath: "/Users/test/Library/Application Support/Mirage")
        let file = URL(fileURLWithPath: "/Users/test/Downloads/sky.jpeg")
        let paths = [folder, file]
        #expect(MirageUninstaller.dependsOnSelection(folder.appendingPathComponent("Stills/sky.jpg"), paths: paths))
        #expect(MirageUninstaller.dependsOnSelection(file, paths: paths))
        #expect(!MirageUninstaller.dependsOnSelection(URL(fileURLWithPath: folder.path + " Copy/a.jpg"), paths: paths))
        #expect(!MirageUninstaller.dependsOnSelection(file.appendingPathExtension("bak"), paths: paths))
    }
}
