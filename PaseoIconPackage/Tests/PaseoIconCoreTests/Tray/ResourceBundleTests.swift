import Foundation
import Testing
@testable import PaseoIconCore

struct ResourceBundleTests {
    @Test
    func resolvesFromMainResourceURLWithoutInvokingFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("resource-bundle-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bundleDir = tempDir.appendingPathComponent("TestTarget_Test.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)

        var fallbackCalled = false
        let resolved = AppResourceBundle.resolve(
            bundleName: "TestTarget_Test",
            mainResourceURL: tempDir,
            fallback: {
                fallbackCalled = true
                return Bundle.main
            }
        )

        #expect(!fallbackCalled)
        #expect(resolved.bundleURL.standardizedFileURL == bundleDir.standardizedFileURL)
    }

    @Test
    func fallsBackWhenResourceBundleIsAbsent() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("resource-bundle-missing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var fallbackCalled = false
        let resolved = AppResourceBundle.resolve(
            bundleName: "MissingBundle",
            mainResourceURL: tempDir,
            fallback: {
                fallbackCalled = true
                return Bundle.main
            }
        )

        #expect(fallbackCalled)
        #expect(resolved == Bundle.main)
    }
}
