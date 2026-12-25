import Foundation
import Testing
@testable import Infrastructure

@Suite("AppPrivateStore Security & Migration Tests")
struct AppPrivateStoreSecurityTests {

    @Test func testVaultEncryptsDataAtRestWithAESGCM() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mlog_vault_enc_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AppPrivateStore(directoryURL: tempDir, fileName: "session_vault.json")
        let secret = "super_secret_music_user_token_987654321"
        try store.save(secret, forKey: "apple_music_token")

        let vaultURL = tempDir.appendingPathComponent("session_vault.json")
        let rawOnDisk = try String(contentsOf: vaultURL, encoding: .utf8)
        #expect(!rawOnDisk.contains(secret))
        #expect(!rawOnDisk.contains("apple_music_token"))
        #expect(rawOnDisk.contains("AES-GCM"))

        // Fresh instance must decrypt cleanly
        let reloaded = AppPrivateStore(directoryURL: tempDir, fileName: "session_vault.json")
        #expect(try reloaded.load(key: "apple_music_token") == secret)
    }

    @Test func testVaultTransparentlyMigratesLegacyPlaintextJSON() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mlog_vault_mig_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        // Seed a legacy v1 plaintext JSON file
        let vaultURL = tempDir.appendingPathComponent("session_vault.json")
        let legacyPayload = #"{"legacy_token":"legacy_secret_value_abc"}"#
        try Data(legacyPayload.utf8).write(to: vaultURL)

        let store = AppPrivateStore(directoryURL: tempDir, fileName: "session_vault.json")
        let loaded = try store.load(key: "legacy_token")
        #expect(loaded == "legacy_secret_value_abc")

        // Verify on-disk file was transparently upgraded to encrypted format
        let upgradedRaw = try String(contentsOf: vaultURL, encoding: .utf8)
        #expect(!upgradedRaw.contains("legacy_secret_value_abc"))
        #expect(upgradedRaw.contains("AES-GCM"))
    }

    @Test func testVaultBacksUpCorruptedFileInsteadOfSilentWipe() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mlog_vault_corrupt_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let vaultURL = tempDir.appendingPathComponent("session_vault.json")
        try Data("not-valid-json-or-cipher{{{".utf8).write(to: vaultURL)

        let store = AppPrivateStore(directoryURL: tempDir, fileName: "session_vault.json")
        #expect(!store.exists(key: "anything"))

        let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let hasBackup = files.contains { $0.hasPrefix("session_vault.json.corrupted.") }
        #expect(hasBackup)

        // Subsequent writes still succeed cleanly
        try store.save("fresh_val", forKey: "fresh_key")
        #expect(try store.load(key: "fresh_key") == "fresh_val")
    }
}
