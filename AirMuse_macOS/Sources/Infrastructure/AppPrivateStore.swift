// Sources/Infrastructure/AppPrivateStore.swift
// M.log macOS – Private sandboxed key-value store with AES-GCM encryption,
// hardware Data Protection, and 0600 POSIX permissions.
// Stores session tokens and storefront IDs isolated to the user's private application support directory,
// eliminating macOS Keychain ACL / code signature prompts for ad-hoc and locally compiled builds
// while keeping credentials encrypted at rest.

import Foundation
import CryptoKit
import OSLog

public final class AppPrivateStore: SecureKeyValueStore, @unchecked Sendable {
    public static let shared = AppPrivateStore()

    private static let logger = Logger(subsystem: "com.mlog.macos", category: "AppPrivateStore")

    private struct EncryptedEnvelope: Codable {
        let v: Int
        let alg: String
        let ct: String
    }

    private let directoryURL: URL
    private let fileURL: URL
    private let keyFileURL: URL
    private let lock = NSLock()
    private var cache: [String: String]?

    public init(directoryURL: URL? = nil, fileName: String = "session_vault.json") {
        let dir: URL
        if let directoryURL {
            dir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            dir = appSupport.appendingPathComponent("M.log/Security", isDirectory: true)
            let legacyFile = appSupport.appendingPathComponent("AirMuse/Security", isDirectory: true).appendingPathComponent(fileName)
            let targetFile = dir.appendingPathComponent(fileName)
            if !FileManager.default.fileExists(atPath: targetFile.path),
               FileManager.default.fileExists(atPath: legacyFile.path) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try? FileManager.default.copyItem(at: legacyFile, to: targetFile)
            }
        }

        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [
                .posixPermissions: 0o700 // rwx------ only current user
            ]
        )
        self.directoryURL = dir
        self.fileURL = dir.appendingPathComponent(fileName)
        self.keyFileURL = dir.appendingPathComponent(".\(fileName).key")
    }

    // MARK: - SecureKeyValueStore Protocol

    public func save(_ value: String, forKey key: String) throws {
        lock.lock()
        defer { lock.unlock() }

        var dict = loadDictUnsafe()
        dict[key] = value
        try writeDictUnsafe(dict)
        cache = dict
    }

    public func load(key: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }

        let dict = loadDictUnsafe()
        guard let value = dict[key], !value.isEmpty else {
            throw KeychainError.itemNotFound
        }
        return value
    }

    public func delete(key: String) throws {
        lock.lock()
        defer { lock.unlock() }

        var dict = loadDictUnsafe()
        guard dict.removeValue(forKey: key) != nil else { return }
        try writeDictUnsafe(dict)
        cache = dict
    }

    public func exists(key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let dict = loadDictUnsafe()
        return dict[key] != nil
    }

    // MARK: - Internal Helpers

    private func loadOrCreateSymmetricKeyUnsafe() throws -> SymmetricKey {
        if FileManager.default.fileExists(atPath: keyFileURL.path),
           let keyData = try? Data(contentsOf: keyFileURL),
           keyData.count == 32 {
            return SymmetricKey(data: keyData)
        }
        let key = SymmetricKey(size: .bits256)
        let keyBytes = key.withUnsafeBytes { Data($0) }
        try keyBytes.write(to: keyFileURL, options: [.atomic, .completeFileProtection])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFileURL.path)
        return key
    }

    private func loadDictUnsafe() -> [String: String] {
        if let cache {
            return cache
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            cache = [:]
            return [:]
        }
        do {
            let data = try Data(contentsOf: fileURL)

            // 1. Try v2 AES-GCM encrypted envelope first
            if let envelope = try? JSONDecoder().decode(EncryptedEnvelope.self, from: data),
               envelope.v == 2,
               envelope.alg == "AES-GCM",
               let combined = Data(base64Encoded: envelope.ct) {
                let key = try loadOrCreateSymmetricKeyUnsafe()
                let sealedBox = try AES.GCM.SealedBox(combined: combined)
                let plaintext = try AES.GCM.open(sealedBox, using: key)
                let dict = try JSONDecoder().decode([String: String].self, from: plaintext)
                cache = dict
                return dict
            }

            // 2. Fallback: transparent migration from legacy v1 plaintext JSON
            if let legacyDict = try? JSONDecoder().decode([String: String].self, from: data) {
                cache = legacyDict
                // Upgrade on-disk format to encrypted v2 envelope non-destructively
                try? writeDictUnsafe(legacyDict)
                return legacyDict
            }

            // 3. Corrupted vault: preserve forensic backup instead of silent wipe
            backupCorruptedVaultUnsafe()
            cache = [:]
            return [:]
        } catch {
            Self.logger.error("Failed to read or decrypt AppPrivateStore vault: \(error.localizedDescription, privacy: .public)")
            backupCorruptedVaultUnsafe()
            cache = [:]
            return [:]
        }
    }

    private func backupCorruptedVaultUnsafe() {
        let timestamp = Int(Date().timeIntervalSince1970)
        let backupURL = directoryURL.appendingPathComponent("\(fileURL.lastPathComponent).corrupted.\(timestamp)")
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                if FileManager.default.fileExists(atPath: backupURL.path) {
                    try? FileManager.default.removeItem(at: backupURL)
                }
                try FileManager.default.moveItem(at: fileURL, to: backupURL)
                Self.logger.warning("Backed up corrupted vault to \(backupURL.lastPathComponent, privacy: .public)")
            }
        } catch {
            Self.logger.error("Failed to back up corrupted vault: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func writeDictUnsafe(_ dict: [String: String]) throws {
        let plaintext = try JSONEncoder().encode(dict)
        let key = try loadOrCreateSymmetricKeyUnsafe()
        let sealedBox = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealedBox.combined else {
            throw KeychainError.invalidData
        }
        let envelope = EncryptedEnvelope(
            v: 2,
            alg: "AES-GCM",
            ct: combined.base64EncodedString()
        )
        let data = try JSONEncoder().encode(envelope)
        // Atomic write with system data protection (encrypted on disk when device is locked)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        // Explicitly enforce POSIX 0600 (rw-------: owner-only read & write)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
