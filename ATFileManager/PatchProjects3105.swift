// GPL-3.0-or-later. 3105-inspired Patch Project model and workspace layer.
// Adapted from YangJiiii/3105; see THIRD_PARTY_NOTICES.md.
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct AT3105PatchRule: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var bundleID: String
    var relativePath: String
    var replacementFilename: String
    var replacementData: Data

    var hasReplacement: Bool { !replacementFilename.isEmpty }
}

struct AT3105PatchDirectory: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var bundleID: String
    var relativePath: String
}

struct AT3105PatchProject: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var author: String = ""
    var isPrivate: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var bundleIdentifiers: [String] = []
    var directories: [AT3105PatchDirectory] = []
    var rules: [AT3105PatchRule] = []

    var allBundleIdentifiers: [String] {
        var seen = Set<String>()
        return (bundleIdentifiers + directories.map(\.bundleID) + rules.map(\.bundleID)).filter { seen.insert($0).inserted }
    }

    init(
        id: UUID = UUID(),
        name: String,
        author: String = "",
        isPrivate: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        bundleIdentifiers: [String] = [],
        directories: [AT3105PatchDirectory] = [],
        rules: [AT3105PatchRule] = []
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.isPrivate = isPrivate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.bundleIdentifiers = bundleIdentifiers
        self.directories = directories
        self.rules = rules
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, author, isPrivate, createdAt, updatedAt, bundleIdentifiers, directories, rules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        bundleIdentifiers = try container.decodeIfPresent([String].self, forKey: .bundleIdentifiers) ?? []
        directories = try container.decodeIfPresent([AT3105PatchDirectory].self, forKey: .directories) ?? []
        rules = try container.decode([AT3105PatchRule].self, forKey: .rules)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(author, forKey: .author)
        try container.encode(isPrivate, forKey: .isPrivate)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(bundleIdentifiers, forKey: .bundleIdentifiers)
        try container.encode(directories, forKey: .directories)
        try container.encode(rules, forKey: .rules)
    }
}

private struct AT3105WorkspaceMarker: Codable {
    let schemaVersion: Int
    let projectID: UUID
    var displayName: String
}

private struct AT3105PatchPackage: Codable {
    let format: String
    let schemaVersion: Int
    let exportedAt: Date
    let project: AT3105PatchProject
}

private struct AT3105LegacyManifest: Decodable {
    struct Operation: Decodable {
        let action: String
        let path: String
        let contentBase64: String?
    }
    let schemaVersion: Int
    let name: String
    let operations: [Operation]
}

enum AT3105PatchProjectError: LocalizedError {
    case invalidName, invalidIdentifier, unsafePath, invalidPackage, emptyWorkspace, missingWorkspace

    var errorDescription: String? {
        switch self {
        case .invalidName: return "Tên Patch Project không hợp lệ."
        case .invalidIdentifier: return "Bundle ID hoặc App Group ID không hợp lệ."
        case .unsafePath: return "Workspace chứa đường dẫn không an toàn hoặc symbolic link."
        case .invalidPackage: return "Gói patch không đúng định dạng hoặc vượt giới hạn."
        case .emptyWorkspace: return "Workspace chưa có payload để đồng bộ."
        case .missingWorkspace: return "Không tìm thấy workspace của Patch Project."
        }
    }
}

enum AT3105PatchWorkspace {
    static let markerName = ".3105-project.plist"
    static let maxPackageBytes = 40 * 1024 * 1024

    static func patchesRoot(fileManager: FileManager = .default) throws -> URL {
        let documents = try fileManager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = documents.appendingPathComponent("Patches", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func workspaceURL(for project: AT3105PatchProject, fileManager: FileManager = .default) throws -> URL {
        let root = try patchesRoot(fileManager: fileManager)
        let candidates = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        for candidate in candidates {
            let values = try? candidate.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            let markerURL = candidate.appendingPathComponent(markerName)
            guard let data = try? Data(contentsOf: markerURL),
                  let marker = try? PropertyListDecoder().decode(AT3105WorkspaceMarker.self, from: data),
                  marker.projectID == project.id else { continue }
            return candidate
        }
        return root.appendingPathComponent(safeWorkspaceName(project.name), isDirectory: true)
    }

    static func createWorkspace(for project: AT3105PatchProject, fileManager: FileManager = .default) throws -> URL {
        try validate(project)
        var root = try workspaceURL(for: project, fileManager: fileManager)
        if fileManager.fileExists(atPath: root.path) {
            let markerURL = root.appendingPathComponent(markerName)
            let marker = (try? Data(contentsOf: markerURL)).flatMap { try? PropertyListDecoder().decode(AT3105WorkspaceMarker.self, from: $0) }
            if marker?.projectID != project.id {
                let base = root.lastPathComponent
                var suffix = 2
                repeat {
                    root = root.deletingLastPathComponent().appendingPathComponent("\(base) (\(suffix))", isDirectory: true)
                    suffix += 1
                } while fileManager.fileExists(atPath: root.path)
            }
        }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for identifier in project.allBundleIdentifiers {
            let container = root.appendingPathComponent(identifier, isDirectory: true)
            try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        }
        for directory in project.directories {
            let base = root.appendingPathComponent(directory.bundleID, isDirectory: true)
            let target = directory.relativePath.split(separator: "/").reduce(base) { $0.appendingPathComponent(String($1), isDirectory: true) }
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        }
        for rule in project.rules {
            let base = root.appendingPathComponent(rule.bundleID, isDirectory: true)
            let target = rule.relativePath.split(separator: "/").reduce(base) { $0.appendingPathComponent(String($1)) }
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try rule.replacementData.write(to: target, options: .atomic)
        }
        let settings = root.appendingPathComponent("settings.json")
        if !fileManager.fileExists(atPath: settings.path) {
            let starter: [String: Any] = ["schemaVersion": 1, "fields": [[String: Any]]()]
            let data = try JSONSerialization.data(withJSONObject: starter, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: settings, options: .atomic)
        }
        try writeMarker(project, at: root)
        return root
    }

    private static func safeWorkspaceName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let value = String(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return value.isEmpty ? "Patch" : value
    }

    static func writeMarker(_ project: AT3105PatchProject, at root: URL) throws {
        let marker = AT3105WorkspaceMarker(schemaVersion: 1, projectID: project.id, displayName: project.name)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        try encoder.encode(marker).write(to: root.appendingPathComponent(markerName), options: .atomic)
    }

    static func validate(_ project: AT3105PatchProject) throws {
        try AT3105CompatiblePackageCodec.validate(project)
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), name.utf8.count <= 120 else {
            throw AT3105PatchProjectError.invalidName
        }
        for identifier in project.allBundleIdentifiers {
            let isApp = identifier.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
            let isGroup = identifier.hasPrefix("group.") && identifier.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
            guard isApp || isGroup else { throw AT3105PatchProjectError.invalidIdentifier }
        }
        var targets = Set<String>()
        for item in project.directories {
            try validateRelativePath(item.relativePath)
            guard targets.insert("D|\(item.bundleID)|\(item.relativePath)").inserted else { throw AT3105PatchProjectError.invalidPackage }
        }
        for item in project.rules {
            try validateRelativePath(item.relativePath)
            guard targets.insert("F|\(item.bundleID)|\(item.relativePath)").inserted else { throw AT3105PatchProjectError.invalidPackage }
        }
        guard project.rules.count <= 5000, project.directories.count <= 5000 else { throw AT3105PatchProjectError.invalidPackage }
    }

    static func validateRelativePath(_ path: String) throws {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw AT3105PatchProjectError.unsafePath
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw AT3105PatchProjectError.unsafePath
        }
    }

    static func synchronize(_ project: AT3105PatchProject, fileManager: FileManager = .default) throws -> AT3105PatchProject {
        let root = try workspaceURL(for: project, fileManager: fileManager)
        guard fileManager.fileExists(atPath: root.path) else { throw AT3105PatchProjectError.missingWorkspace }
        var updated = project
        var discoveredRules: [AT3105PatchRule] = []
        var discoveredDirectories: [AT3105PatchDirectory] = []
        var bundleIDs = Set<String>()

        let rootEntries = try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        for identifierURL in rootEntries {
            let values = try identifierURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            let identifier = identifierURL.lastPathComponent
            let valid = identifier.range(of: #"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
            guard valid else { throw AT3105PatchProjectError.invalidIdentifier }
            bundleIDs.insert(identifier)

            guard let enumerator = fileManager.enumerator(at: identifierURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
            for case let itemURL as URL in enumerator {
                let itemValues = try itemURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard itemValues.isSymbolicLink != true else { throw AT3105PatchProjectError.unsafePath }
                let relative = String(itemURL.path.dropFirst(identifierURL.path.count + 1))
                try validateRelativePath(relative)
                if itemValues.isDirectory == true {
                    discoveredDirectories.append(AT3105PatchDirectory(bundleID: identifier, relativePath: relative))
                } else {
                    let attributes = try fileManager.attributesOfItem(atPath: itemURL.path)
                    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    guard size <= 20 * 1024 * 1024 else { throw AT3105PatchProjectError.invalidPackage }
                    let data = try Data(contentsOf: itemURL, options: [.mappedIfSafe])
                    discoveredRules.append(AT3105PatchRule(bundleID: identifier, relativePath: relative, replacementFilename: itemURL.lastPathComponent, replacementData: data))
                }
            }
        }
        guard !discoveredRules.isEmpty || !discoveredDirectories.isEmpty else { throw AT3105PatchProjectError.emptyWorkspace }
        updated.bundleIdentifiers = bundleIDs.sorted()
        updated.directories = discoveredDirectories
        updated.rules = discoveredRules
        updated.updatedAt = Date()
        try validate(updated)
        try writeMarker(updated, at: root)
        return updated
    }

    static func packageData(for project: AT3105PatchProject, password: String? = nil) throws -> Data {
        try validate(project)
        return try AT3105CompatiblePackageCodec.encode(project: project, password: password)
    }

    static func decodePackage(_ data: Data, password: String? = nil) throws -> AT3105PatchProject {
        guard data.count <= maxPackageBytes else { throw AT3105PatchProjectError.invalidPackage }
        if data.starts(with: Data("3105PATCH\0".utf8)) {
            return try AT3105CompatiblePackageCodec.decode(data, password: password).project
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let package = try? decoder.decode(AT3105PatchPackage.self, from: data),
           package.format == "org.3105.patch-project", package.schemaVersion == 1 {
            try validate(package.project)
            return package.project
        }

        // Backward-compatible import of the repository's original manifest v1.
        if let legacy = try? JSONDecoder().decode(AT3105LegacyManifest.self, from: data),
           legacy.schemaVersion == 1, !legacy.operations.isEmpty, legacy.operations.count <= 500,
           legacy.operations.allSatisfy({ ["write", "replace"].contains($0.action) }) {
            let ownBundle = Bundle.main.bundleIdentifier ?? "com.atmobiledt.ATFileManager"
            var rules: [AT3105PatchRule] = []
            for operation in legacy.operations where ["write", "replace"].contains(operation.action) {
                guard let encoded = operation.contentBase64, let payload = Data(base64Encoded: encoded) else { throw AT3105PatchProjectError.invalidPackage }
                try validateRelativePath(operation.path)
                rules.append(AT3105PatchRule(bundleID: ownBundle, relativePath: operation.path, replacementFilename: URL(fileURLWithPath: operation.path).lastPathComponent, replacementData: payload))
            }
            guard !rules.isEmpty else { throw AT3105PatchProjectError.invalidPackage }
            let migrated = AT3105PatchProject(name: legacy.name, bundleIdentifiers: [ownBundle], rules: rules)
            try validate(migrated)
            return migrated
        }
        throw AT3105PatchProjectError.invalidPackage
    }
}

@MainActor
final class AT3105PatchProjectStore: ObservableObject {
    @Published private(set) var projects: [AT3105PatchProject] = []
    @Published var needsImportPassword = false
    private var pendingImportData: Data?
    @Published var message: String?
    @Published private(set) var busy = false

    private var libraryURL: URL? {
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        let root = support.appendingPathComponent("PatchProjects", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    init() { reload() }

    func reload() {
        guard let libraryURL else { projects = []; return }
        try? FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: libraryURL, includingPropertiesForKeys: nil)) ?? []
        projects = urls.filter { ["3105", "atpatch"].contains($0.pathExtension.lowercased()) }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            if data.starts(with: Data("3105PATCH\\0".utf8)) {
                guard let summary = try? AT3105CompatiblePackageCodec.inspect(data) else { return nil }
                if summary.isPasswordProtected {
                    guard let key = AT3105ContentKeyStore.load(packageID: summary.packageID),
                          let decoded = try? AT3105CompatiblePackageCodec.decode(data, contentKey: key) else { return nil }
                    return decoded.project
                }
                return (try? AT3105CompatiblePackageCodec.decode(data, password: nil))?.project
            }
            if let legacy = try? AT3105PatchWorkspace.decodePackage(data) {
                if url.pathExtension.lowercased() == "atpatch" {
                    let migratedURL = libraryURL.appendingPathComponent(legacy.id.uuidString + ".3105")
                    if !FileManager.default.fileExists(atPath: migratedURL.path),
                       let migratedData = try? AT3105CompatiblePackageCodec.encode(project: legacy, password: nil) {
                        try? migratedData.write(to: migratedURL, options: .atomic)
                    }
                    try? FileManager.default.removeItem(at: url)
                }
                return legacy
            }
            return nil
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func create(name: String, bundleID: String, password: String? = nil) {
        do {
            var project = AT3105PatchProject(name: name, bundleIdentifiers: [bundleID])
            try AT3105PatchWorkspace.validate(project)
            _ = try AT3105PatchWorkspace.createWorkspace(for: project)
            project.updatedAt = Date()
            try save(project, password: password)
            message = "Đã tạo Patch Project và workspace theo Bundle ID/App Group."
        } catch { message = error.localizedDescription }
    }

    func synchronize(_ project: AT3105PatchProject) {
        do {
            let updated = try AT3105PatchWorkspace.synchronize(project)
            try save(updated)
            message = "Đã đồng bộ \(updated.rules.count) payload và \(updated.directories.count) thư mục."
        } catch { message = error.localizedDescription }
    }

    func importPackage(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if data.starts(with: Data("3105PATCH\\0".utf8)) {
                let summary = try AT3105CompatiblePackageCodec.inspect(data)
                if summary.isPasswordProtected {
                    pendingImportData = data
                    needsImportPassword = true
                    return
                }
                let imported = try AT3105CompatiblePackageCodec.decode(data, password: nil)
                installImportedProject(imported, packageData: data)
            } else {
                var legacy = try AT3105PatchWorkspace.decodePackage(data)
                if projects.contains(where: { $0.id == legacy.id }) { legacy.id = UUID() }
                let migratedData = try AT3105CompatiblePackageCodec.encode(project: legacy, password: nil)
                let migrated = try AT3105CompatiblePackageCodec.decode(migratedData, password: nil)
                installImportedProject(migrated, packageData: migratedData)
            }
        } catch { message = error.localizedDescription }
    }

    func importPackage(password: String) {
        guard let data = pendingImportData else { return }
        do {
            let imported = try AT3105CompatiblePackageCodec.decode(data, password: password)
            pendingImportData = nil
            needsImportPassword = false
            installImportedProject(imported, packageData: data)
        } catch {
            message = "Mật khẩu không đúng hoặc package bị lỗi."
        }
    }

    private func installImportedProject(_ decoded: AT3105CompatiblePackageCodec.Decoded, packageData: Data) {
        do {
            let project = decoded.project
            guard !projects.contains(where: { $0.id == project.id }) else {
                throw AT3105PatchProjectError.invalidPackage
            }
            try AT3105PatchWorkspace.validate(project)
            _ = try AT3105PatchWorkspace.createWorkspace(for: project)
            guard let libraryURL else { throw AT3105PatchProjectError.invalidPackage }
            try FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)
            let summary = try AT3105CompatiblePackageCodec.inspect(packageData)
            if summary.isPasswordProtected {
                try AT3105ContentKeyStore.store(decoded.contentKey, packageID: project.id)
            }
            try packageData.write(to: libraryURL.appendingPathComponent(project.id.uuidString + ".3105"), options: .atomic)
            reload()
            message = "Đã nhập package .3105. Workspace được tạo theo cấu trúc Bundle ID của 3105."
        } catch { message = error.localizedDescription }
    }

    func exportURL(for project: AT3105PatchProject) throws -> URL {
        let packageURL = libraryURL?.appendingPathComponent(project.id.uuidString + ".3105")
        let data: Data
        if let packageURL, FileManager.default.fileExists(atPath: packageURL.path) {
            data = try Data(contentsOf: packageURL)
        } else {
            data = try AT3105PatchWorkspace.packageData(for: project)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeFilename(project.name)).3105")
        try data.write(to: url, options: .atomic)
        return url
    }

    func delete(_ project: AT3105PatchProject) {
        do {
            let root = try AT3105PatchWorkspace.workspaceURL(for: project)
            try? FileManager.default.removeItem(at: root)
            if let libraryURL {
                let packageURL = libraryURL.appendingPathComponent(project.id.uuidString + ".3105")
                try? FileManager.default.removeItem(at: packageURL)
                try? FileManager.default.removeItem(at: libraryURL.appendingPathComponent(project.id.uuidString + ".atpatch"))
            }
            AT3105ContentKeyStore.delete(packageID: project.id)
            reload()
        } catch { message = error.localizedDescription }
    }

    private func save(_ project: AT3105PatchProject, password: String? = nil) throws {
        guard let libraryURL else { throw AT3105PatchProjectError.invalidPackage }
        try FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)
        let packageURL = libraryURL.appendingPathComponent(project.id.uuidString + ".3105")
        let data: Data
        if FileManager.default.fileExists(atPath: packageURL.path) {
            let original = try Data(contentsOf: packageURL)
            let summary = try AT3105CompatiblePackageCodec.inspect(original)
            if summary.isPasswordProtected {
                guard let key = AT3105ContentKeyStore.load(packageID: project.id) else {
                    throw AT3105PatchProjectError.invalidPackage
                }
                data = try AT3105CompatiblePackageCodec.update(original, project: project, contentKey: key)
            } else {
                data = try AT3105PatchWorkspace.packageData(for: project, password: password)
            }
        } else {
            data = try AT3105PatchWorkspace.packageData(for: project, password: password)
        }
        let summary = try AT3105CompatiblePackageCodec.inspect(data)
        if summary.isPasswordProtected, AT3105ContentKeyStore.load(packageID: project.id) == nil {
            let decoded = try AT3105CompatiblePackageCodec.decode(data, password: password)
            try AT3105ContentKeyStore.store(decoded.contentKey, packageID: project.id)
        }
        try data.write(to: packageURL, options: .atomic)
        reload()
    }

    private func safeFilename(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let result = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return result.isEmpty ? "PatchProject" : result
    }
}

struct AT3105PatchProjectsView: View {
    @StateObject private var store = AT3105PatchProjectStore()
    @State private var creating = false
    @State private var projectName = ""
    @State private var projectBundleID = Bundle.main.bundleIdentifier ?? "com.atmobiledt.ATFileManager"
    @State private var importPassword = ""
    @State private var projectPassword = ""
    @State private var importing = false
    @State private var deleting: AT3105PatchProject?
    @State private var exportURL: URL?
    @State private var exportProject: AT3105PatchProject?

    var body: some View {
        List {
            Section {
                Label("Patch Project Library", systemImage: "square.stack.3d.up.fill").font(.headline)
                Text("Mỗi patch có project riêng, workspace theo Bundle ID/App Group và package .3105 tương thích.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Thư viện") {
                if store.projects.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "shippingbox").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Chưa có Patch Project").font(.headline)
                        Text("Tạo project mới hoặc nhập package để bắt đầu.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                ForEach(store.projects) { project in
                    NavigationLink {
                        AT3105PatchProjectDetailView(project: project, store: store)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(project.name).font(.headline)
                            Text("\(project.allBundleIdentifiers.count) identifiers · \(project.rules.count) payload · cập nhật \(project.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button { prepareExport(project) } label: { Label("Xuất package", systemImage: "square.and.arrow.up") }
                        Button(role: .destructive) { deleting = project } label: { Label("Xóa project", systemImage: "trash") }
                    }
                }
            }
            Section("Tương thích") {
                NavigationLink("Patch Engine manifest v1 (legacy)") { PatchEngineView() }
                Text("Manifest v1 cũ vẫn có thể nhập và chuyển thành Patch Project. Việc áp dụng vào dữ liệu ứng dụng khác vẫn phụ thuộc quyền container mà iOS cấp.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Patch Projects")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                Button { projectName = ""; projectBundleID = Bundle.main.bundleIdentifier ?? "com.atmobiledt.ATFileManager"; projectPassword = ""; creating = true } label: { Image(systemName: "plus") }
            }
        }
        .alert(
            creating ? "Tạo Patch Project" : (store.needsImportPassword ? "Mật khẩu package .3105" : "Patch Projects"),
            isPresented: Binding(
                get: { creating || store.needsImportPassword || store.message != nil },
                set: { shown in
                    if !shown {
                        creating = false
                        store.needsImportPassword = false
                        store.message = nil
                    }
                }
            )
        ) {
            if creating {
                TextField("Tên project", text: $projectName)
                TextField("Bundle ID hoặc App Group", text: $projectBundleID)
                SecureField("Mật khẩu package (tùy chọn)", text: $projectPassword)
                Button("Hủy", role: .cancel) { projectPassword = "" }
                Button("Tạo") {
                    store.create(name: projectName, bundleID: projectBundleID, password: projectPassword.isEmpty ? nil : projectPassword)
                    projectPassword = ""
                }
            } else if store.needsImportPassword {
                SecureField("Mật khẩu", text: $importPassword)
                Button("Hủy", role: .cancel) { importPassword = "" }
                Button("Mở package") {
                    store.importPackage(password: importPassword)
                    importPassword = ""
                }
            } else {
                Button("Đóng", role: .cancel) { store.message = nil }
            }
        } message: {
            if creating {
                Text("Tạo workspace theo thư mục Bundle ID/App Group như 3105.")
            } else if store.needsImportPassword {
                Text("Package này được bảo vệ bằng mật khẩu. Mật khẩu chỉ dùng để giải mã package.")
            } else {
                Text(store.message ?? "")
            }
        }
        .confirmationDialog("Xóa Patch Project này?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Xóa project và workspace", role: .destructive) { if let deleting { store.delete(deleting) }; deleting = nil }
            Button("Hủy", role: .cancel) { deleting = nil }
        }
        .sheet(item: Binding(get: { exportProject.map { ExportSelection(project: $0, url: exportURL) } }, set: { selection in exportProject = selection?.project; exportURL = selection?.url })) { selection in
            NavigationStack {
                VStack(spacing: 16) {
                    Image(systemName: "shippingbox").font(.system(size: 42)).foregroundStyle(.indigo)
                    Text(selection.project.name).font(.headline)
                    if let url = selection.url { ShareLink(item: url) { Label("Chia sẻ .3105", systemImage: "square.and.arrow.up").font(.headline) } }
                }.padding()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Đóng") { exportProject = nil; exportURL = nil } } }
            }
        }
    }

    private func prepareExport(_ project: AT3105PatchProject) {
        do { exportURL = try store.exportURL(for: project); exportProject = project }
        catch { store.message = error.localizedDescription }
    }
}

private struct ExportSelection: Identifiable {
    let project: AT3105PatchProject
    let url: URL?
    var id: UUID { project.id }
}

struct AT3105PatchProjectDetailView: View {
    let project: AT3105PatchProject
    @ObservedObject var store: AT3105PatchProjectStore
    @State private var exportURL: URL?
    @State private var showingExport = false
    @State private var showingWorkspace = false

    private var workspace: URL? { try? AT3105PatchWorkspace.workspaceURL(for: project) }

    var body: some View {
        List {
            Section("Project") {
                LabeledContent("Tên", value: project.name)
                LabeledContent("Project ID", value: project.id.uuidString).font(.caption2)
                LabeledContent("Tác giả", value: project.author.isEmpty ? "Chưa đặt" : project.author)
                LabeledContent("Identifiers", value: "\(project.allBundleIdentifiers.count)")
                LabeledContent("Payload", value: "\(project.rules.count)")
            }
            Section("Workspace 3105") {
                LabeledContent("Bundle IDs", value: "\(project.bundleIdentifiers.filter { !$0.hasPrefix("group.") }.count)")
                LabeledContent("App Groups", value: "\(project.bundleIdentifiers.filter { $0.hasPrefix("group.") }.count)")
                Text(workspace?.path ?? "Không tìm thấy workspace").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                Button { store.synchronize(project) } label: { Label("Đồng bộ workspace", systemImage: "arrow.triangle.2.circlepath") }
                Button { showingWorkspace = true } label: { Label("Xem cấu trúc workspace", systemImage: "folder") }
            }
            Section("Package") {
                Button {
                    do { exportURL = try store.exportURL(for: project); showingExport = true }
                    catch { store.message = error.localizedDescription }
                } label: { Label("Xuất Patch Package", systemImage: "square.and.arrow.up") }
            }
            Section("Thông tin") {
                Text("Cây thư mục: <Bundle ID>/... hoặc group.<identifier>/... ngay dưới workspace. UUID container không được lưu trong project.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingWorkspace) {
            NavigationStack {
                AT3105WorkspaceContentsView(project: project)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Đóng") { showingWorkspace = false } } }
            }
        }
        .sheet(isPresented: $showingExport) {
            NavigationStack {
                VStack(spacing: 16) {
                    Image(systemName: "shippingbox.fill").font(.system(size: 42)).foregroundStyle(.indigo)
                    if let exportURL { ShareLink(item: exportURL) { Label("Chia sẻ package", systemImage: "square.and.arrow.up") } }
                }.padding()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Đóng") { showingExport = false } } }
            }
        }
        .alert("Patch Projects", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("Đóng", role: .cancel) { store.message = nil }
        } message: { Text(store.message ?? "") }
    }
}

private struct AT3105WorkspaceContentsView: View {
    let project: AT3105PatchProject
    @State private var entries: [URL] = []
    @State private var selected: URL?
    @State private var error: String?

    var body: some View {
        List {
            if let root = try? AT3105PatchWorkspace.workspaceURL(for: project) {
                ForEach(entries, id: \.path) { url in
                    let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    if isDirectory {
                        NavigationLink {
                            AT3105WorkspaceDirectoryBrowser(url: url)
                        } label: {
                            Label(url.lastPathComponent, systemImage: "folder")
                        }
                    } else {
                        Button { selected = url } label: {
                            Label(url.lastPathComponent, systemImage: "doc.text")
                        }.foregroundStyle(.primary)
                    }
                }
                Text(root.path).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .navigationTitle("Workspace")
        .onAppear(perform: refresh)
        .sheet(item: Binding(get: { selected.map(WorkspaceURLSelection.init) }, set: { selected = $0?.url })) { selection in
            AT3105WorkspaceFileEditor(url: selection.url, refresh: refresh)
        }
        .alert("Workspace", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Đóng", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func refresh() {
        guard let root = try? AT3105PatchWorkspace.workspaceURL(for: project) else { return }
        entries = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

private struct AT3105WorkspaceDirectoryBrowser: View {
    let url: URL
    @State private var entries: [URL] = []
    @State private var selected: URL?

    var body: some View {
        List {
            ForEach(entries, id: \.path) { item in
                let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDirectory {
                    NavigationLink {
                        AT3105WorkspaceDirectoryBrowser(url: item)
                    } label: {
                        Label(item.lastPathComponent, systemImage: "folder")
                    }
                } else {
                    Button { selected = item } label: {
                        Label(item.lastPathComponent, systemImage: "doc.text")
                    }.foregroundStyle(.primary)
                }
            }
        }
        .navigationTitle(url.lastPathComponent)
        .onAppear(perform: refresh)
        .sheet(item: Binding(get: { selected.map(WorkspaceURLSelection.init) }, set: { selected = $0?.url })) { selection in
            AT3105WorkspaceFileEditor(url: selection.url, refresh: refresh)
        }
    }

    private func refresh() {
        entries = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

private struct WorkspaceURLSelection: Identifiable {
    let url: URL
    var id: String { url.path }
    init(_ url: URL) { self.url = url }
}

private struct AT3105WorkspaceFileEditor: View {
    let url: URL
    let refresh: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contents = ""
    @State private var isEditable = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if url.hasDirectoryPath {
                    VStack(spacing: 8) {
                        Image(systemName: "folder").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Thư mục workspace").font(.headline)
                        Text(url.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding()
                } else {
                    if isEditable { TextEditor(text: $contents).font(.system(.body, design: .monospaced)) } else { VStack(spacing: 8) { Image(systemName: "doc").font(.largeTitle).foregroundStyle(.secondary); Text("Tệp nhị phân").font(.headline); Text("Trình soạn thảo văn bản không ghi đè tệp nhị phân.").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding() }
                }
            }
            .navigationTitle(url.lastPathComponent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        do {
                            try contents.data(using: .utf8)?.write(to: url, options: .atomic)
                            refresh()
                            dismiss()
                        } catch let caughtError { error = caughtError.localizedDescription }
                    }.disabled(url.hasDirectoryPath || !isEditable)
                }
            }
            .onAppear {
                if !url.hasDirectoryPath, let text = try? String(contentsOf: url, encoding: .utf8) {
                    contents = text
                    isEditable = true
                }
            }
            .alert("Không thể lưu", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Đóng", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }
}
