// GPL-3.0-or-later. Interoperable 3105 Patch Package codec.
// Adapted from YangJiiii/3105 PatchPackageCodec.swift; see THIRD_PARTY_NOTICES.md.
import CommonCrypto
import CryptoKit
import Foundation
import Security

enum AT3105CompatiblePackageCodec {
    private static let magic = Data("3105PATCH\0".utf8)
    private static let latestSchemaVersion = 3
    private static let minimumSchemaVersion = 1
    private static let maximumPackageBytes = 40 * 1024 * 1024
    private static let maximumPasswordBytes = 1_024
    private static let minimumKDFIterations = 100_000
    private static let defaultKDFIterations = 250_000
    private static let maximumKDFIterations = 1_000_000

    struct Summary {
        let packageID: UUID
        let schemaVersion: Int
        let isPasswordProtected: Bool
        let keyFingerprint: Data
    }

    struct Decoded {
        let project: AT3105PatchProject
        let contentKey: Data
    }

    private struct Envelope: Codable {
        let schemaVersion: Int
        let keyAADVersion: Int?
        let packageID: UUID
        let isPasswordProtected: Bool
        let kdfSalt: Data?
        let kdfIterations: Int?
        let wrappedContentKey: Data?
        let publicContentKey: Data?
        let keyFingerprint: Data
        let encryptedPayload: Data
    }

    private struct Payload: Codable {
        let project: AT3105PatchProject
        let replacementDigests: [String: Data]
    }

    static func inspect(_ data: Data) throws -> Summary {
        let envelope = try parseEnvelope(data)
        return Summary(
            packageID: envelope.packageID,
            schemaVersion: envelope.schemaVersion,
            isPasswordProtected: envelope.isPasswordProtected,
            keyFingerprint: envelope.keyFingerprint
        )
    }

    static func encode(project: AT3105PatchProject, password: String?) throws -> Data {
        try validate(project)
        let schemaVersion = latestSchemaVersion
        let protected = !(password ?? "").isEmpty
        guard !project.isPrivate || protected else {
            throw AT3105PatchProjectError.invalidPackage
        }
        let contentKey = try randomData(count: 32)
        let salt: Data?
        let iterations: Int?
        let wrappedKey: Data?
        let publicKey: Data?
        if protected {
            guard let password, password.utf8.count <= maximumPasswordBytes else {
                throw AT3105PatchProjectError.invalidPackage
            }
            salt = try randomData(count: 16)
            iterations = defaultKDFIterations
            let wrappingKey = try deriveKey(password: password, salt: salt!, iterations: defaultKDFIterations)
            wrappedKey = try seal(contentKey, key: wrappingKey, aad: keyAAD(for: project.id, version: schemaVersion))
            publicKey = nil
        } else {
            salt = nil
            iterations = nil
            wrappedKey = nil
            publicKey = contentKey
        }
        let envelope = try makeEnvelope(
            project: project,
            schemaVersion: schemaVersion,
            keyAADVersion: protected ? schemaVersion : nil,
            contentKey: contentKey,
            isPasswordProtected: protected,
            kdfSalt: salt,
            kdfIterations: iterations,
            wrappedContentKey: wrappedKey,
            publicContentKey: publicKey
        )
        let data = try serialize(envelope)
        guard data.count <= maximumPackageBytes else { throw AT3105PatchProjectError.invalidPackage }
        return data
    }

    static func decode(_ data: Data, password: String?) throws -> Decoded {
        let envelope = try parseEnvelope(data)
        let contentKey: Data
        if envelope.isPasswordProtected {
            guard let password, !password.isEmpty, password.utf8.count <= maximumPasswordBytes,
                  let salt = envelope.kdfSalt, let iterations = envelope.kdfIterations,
                  let wrappedKey = envelope.wrappedContentKey else {
                throw AT3105PatchProjectError.invalidPackage
            }
            let wrappingKey = try deriveKey(password: password, salt: salt, iterations: iterations)
            contentKey = try open(wrappedKey, key: wrappingKey, aad: keyAAD(for: envelope.packageID, version: envelope.keyAADVersion ?? envelope.schemaVersion))
        } else {
            guard let key = envelope.publicContentKey else { throw AT3105PatchProjectError.invalidPackage }
            contentKey = key
        }
        return try decode(data, contentKey: contentKey)
    }

    static func decode(_ data: Data, contentKey: Data) throws -> Decoded {
        let envelope = try parseEnvelope(data)
                        throw AT3105PatchProjectError.invalidPackage
                    }
                    let plaintext = try open(
                        envelope.encryptedPayload,
                        key: contentKey,
                        aad: payloadAAD(for: envelope.packageID, version: envelope.schemaVersion)
                    )
                    let payload = try PropertyListDecoder().decode(Payload.self, from: plaintext)
                    guard payload.project.id == envelope.packageID,
                          !payload.project.isPrivate || (envelope.schemaVersion >= 3 && envelope.isPasswordProtected),
                          payload.replacementDigests.count == payload.project.rules.count else {
                        throw AT3105PatchProjectError.invalidPackage
                    }
                    try validate(payload.project)
                    for rule in payload.project.rules {
                        let actual = Data(SHA256.hash(data: rule.replacementData))
                        guard payload.replacementDigests[rule.id.uuidString] == actual else {
                            throw AT3105PatchProjectError.invalidPackage
                        }
                    }
                    return Decoded(project: payload.project, contentKey: contentKey)
        
    }

    static func update(_ originalData: Data, project: AT3105PatchProject, contentKey: Data) throws -> Data {
        let old = try parseEnvelope(originalData)
        guard project.id == old.packageID, fingerprint(contentKey) == old.keyFingerprint else {
            throw AT3105PatchProjectError.invalidPackage
        }
        try validate(project)
        guard !project.isPrivate || old.isPasswordProtected else { throw AT3105PatchProjectError.invalidPackage }
        let envelope = try makeEnvelope(
            project: project,
            schemaVersion: old.schemaVersion,
            keyAADVersion: old.isPasswordProtected ? (old.keyAADVersion ?? old.schemaVersion) : nil,
            contentKey: contentKey,
            isPasswordProtected: old.isPasswordProtected,
            kdfSalt: old.kdfSalt,
            kdfIterations: old.kdfIterations,
            wrappedContentKey: old.wrappedContentKey,
            publicContentKey: old.publicContentKey
        )
        return try serialize(envelope)
    }

    private static func makeEnvelope(
        project: AT3105PatchProject,
        schemaVersion: Int,
        keyAADVersion: Int?,
        contentKey: Data,
        isPasswordProtected: Bool,
        kdfSalt: Data?,
        kdfIterations: Int?,
        wrappedContentKey: Data?,
        publicContentKey: Data?
    ) throws -> Envelope {
        let digests = Dictionary(uniqueKeysWithValues: project.rules.map {
            ($0.id.uuidString, Data(SHA256.hash(data: $0.replacementData)))
        })
        let payload = Payload(project: project, replacementDigests: digests)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payloadData = try encoder.encode(payload)
        let encryptedPayload = try seal(
            payloadData,
            key: contentKey,
            aad: payloadAAD(for: project.id, version: schemaVersion)
        )
        return Envelope(
            schemaVersion: schemaVersion,
            keyAADVersion: keyAADVersion,
            packageID: project.id,
            isPasswordProtected: isPasswordProtected,
            kdfSalt: kdfSalt,
            kdfIterations: kdfIterations,
            wrappedContentKey: wrappedContentKey,
            publicContentKey: publicContentKey,
            keyFingerprint: fingerprint(contentKey),
            encryptedPayload: encryptedPayload
        )
    }

    private static func parseEnvelope(_ data: Data) throws -> Envelope {
        guard data.count > magic.count, data.count <= maximumPackageBytes, data.prefix(magic.count) == magic else {
            throw AT3105PatchProjectError.invalidPackage
        }
        let envelope = try PropertyListDecoder().decode(Envelope.self, from: Data(data.dropFirst(magic.count)))
        guard (minimumSchemaVersion...latestSchemaVersion).contains(envelope.schemaVersion),
              envelope.keyFingerprint.count == 32,
              envelope.encryptedPayload.count >= 28 else {
            throw AT3105PatchProjectError.invalidPackage
        }
        if envelope.isPasswordProtected {
            guard envelope.publicContentKey == nil,
                  (minimumSchemaVersion...latestSchemaVersion).contains(envelope.keyAADVersion ?? envelope.schemaVersion),
                  envelope.kdfSalt?.count == 16,
                  let iterations = envelope.kdfIterations,
                  (minimumKDFIterations...maximumKDFIterations).contains(iterations),
                  envelope.wrappedContentKey?.count == 60 else {
                throw AT3105PatchProjectError.invalidPackage
            }
        } else {
            guard envelope.kdfSalt == nil,
                  envelope.kdfIterations == nil,
                  envelope.wrappedContentKey == nil,
                  envelope.publicContentKey?.count == 32 else {
                throw AT3105PatchProjectError.invalidPackage
            }
        }
        return envelope
    }

    private static func validate(_ project: AT3105PatchProject) throws {
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = project.author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 120,
              author == project.author, author.utf8.count <= 160,
              !author.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !project.allBundleIdentifiers.isEmpty,
              project.rules.count <= 5_000, project.directories.count <= 5_000 else {
            throw AT3105PatchProjectError.invalidPackage
        }
        var bundles = Set<String>()
        for identifier in project.bundleIdentifiers {
            guard isValidBundleIdentifier(identifier), bundles.insert(identifier).inserted else {
                throw AT3105PatchProjectError.invalidIdentifier
            }
        }
        var targets = Set<String>()
        var directoryTargets = Set<String>()
        var ruleIDs = Set<UUID>()
        var directoryIDs = Set<UUID>()
        for directory in project.directories {
            guard isValidBundleIdentifier(directory.bundleID),
                  isValidRelativePath(directory.relativePath),
                  directoryIDs.insert(directory.id).inserted else {
                throw AT3105PatchProjectError.invalidPackage
            }
            if !bundles.isEmpty && !bundles.contains(directory.bundleID) {
                throw AT3105PatchProjectError.invalidPackage
            }
            let key = directory.bundleID + "\0" + directory.relativePath
            guard directoryTargets.insert(key).inserted else { throw AT3105PatchProjectError.invalidPackage }
        }
        for rule in project.rules {
            guard isValidBundleIdentifier(rule.bundleID),
                  isValidRelativePath(rule.relativePath),
                  ruleIDs.insert(rule.id).inserted,
                  !rule.replacementFilename.isEmpty,
                  rule.replacementFilename.utf8.count <= 255,
                  !rule.replacementFilename.contains("/"),
                  !rule.replacementFilename.contains("\\"),
                  !rule.replacementFilename.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw AT3105PatchProjectError.invalidPackage
            }
            if !bundles.isEmpty && !bundles.contains(rule.bundleID) {
                throw AT3105PatchProjectError.invalidPackage
            }
            let key = rule.bundleID + "\0" + rule.relativePath
            guard targets.insert(key).inserted, !directoryTargets.contains(key) else {
                throw AT3105PatchProjectError.invalidPackage
            }
        }
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 255, UUID(uuidString: value) == nil,
              !value.contains("/"), !value.contains("\\"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        return components.count >= 2 && components.allSatisfy { component in
            !component.isEmpty && component.first != "-" && component.last != "-" &&
            component.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                return (48...57).contains(v) || (65...90).contains(v) || (97...122).contains(v) || v == 45
            }
        }
    }

    private static func isValidRelativePath(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 4_096, !value.hasPrefix("/"),
              !value.contains("\\"), !value.contains("//"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        return value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    private static func serialize(_ envelope: Envelope) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var result = magic
        result.append(try encoder.encode(envelope))
        return result
    }

    private static func seal(_ plaintext: Data, key: Data, aad: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key), authenticating: aad)
        guard let combined = box.combined else { throw AT3105PatchProjectError.invalidPackage }
        return combined
    }

    private static func open(_ ciphertext: Data, key: Data, aad: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) throws -> Data {
        guard (minimumKDFIterations...maximumKDFIterations).contains(iterations) else {
            throw AT3105PatchProjectError.invalidPackage
        }
        let passwordData = Data(password.utf8)
        var output = Data(count: 32)
        let status = output.withUnsafeMutableBytes { outputBuffer in
            passwordData.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        outputBuffer.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw AT3105PatchProjectError.invalidPackage }
        return output
    }

    private static func randomData(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw AT3105PatchProjectError.invalidPackage }
        return data
    }

    private static func fingerprint(_ key: Data) -> Data {
        Data(SHA256.hash(data: key))
    }

    private static func keyAAD(for packageID: UUID, version: Int) -> Data {
        Data("3105PATCH/v\(version)/key/\(packageID.uuidString)".utf8)
    }

    private static func payloadAAD(for packageID: UUID, version: Int) -> Data {
        Data("3105PATCH/v\(version)/payload/\(packageID.uuidString)".utf8)
    }
}
