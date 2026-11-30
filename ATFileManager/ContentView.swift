/*
 ATFileManager — iOS file workspace and authorized patch manager.
 Modified on 2026-11-30 for the 3105 integration.
 Includes adapted GPL-3.0 file-transfer logic from YangJiiii/3105.
 See LICENSE and THIRD_PARTY_NOTICES.md for license and attribution.
 Distributed under GNU GPL version 3.0; provided WITHOUT ANY WARRANTY.
*/

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Security
import CryptoKit

private extension Notification.Name {
    static let atIncomingPKCS12 = Notification.Name("ATFileManager.IncomingPKCS12")
}

private extension UTType {
    static let atPKCS12 = UTType(importedAs: "com.rsa.pkcs-12", conformingTo: .data)
}

struct ManagedFile: Identifiable, Hashable {
    let url: URL
    var id: String { url.standardizedFileURL.path }
    var name: String { url.lastPathComponent }
    var isDirectory: Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }
    var size: Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
}

@MainActor
final class FileStore: ObservableObject {
    @Published private(set) var revision = 0
    @Published var message: String?
    let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let fm = FileManager.default

    func items(in folder: URL) -> [ManagedFile] {
        _ = revision
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return urls.map(ManagedFile.init).sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    func refresh() { revision &+= 1 }
    func importFiles(_ urls: [URL], into folder: URL) {
        var errors: [String] = []
        for source in urls {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            do { try fm.copyItem(at: source, to: uniqueURL(source.lastPathComponent, in: folder)) }
            catch { errors.append("\(source.lastPathComponent): \(error.localizedDescription)") }
        }
        refresh()
        if !errors.isEmpty { message = errors.joined(separator: "\n") }
    }
    func createFolder(_ raw: String, in folder: URL) {
        guard let name = validName(raw) else { message = "Tên thư mục không hợp lệ."; return }
        let url = folder.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: url.path) else { message = "Tên này đã tồn tại."; return }
        do { try fm.createDirectory(at: url, withIntermediateDirectories: false); refresh() }
        catch { message = error.localizedDescription }
    }
    func rename(_ file: ManagedFile, to raw: String) {
        guard let name = validName(raw) else { message = "Tên mới không hợp lệ."; return }
        let target = file.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: file.isDirectory)
        guard target.standardizedFileURL != file.url.standardizedFileURL else { return }
        guard !fm.fileExists(atPath: target.path) else { message = "Đã tồn tại mục trùng tên."; return }
        do { try fm.moveItem(at: file.url, to: target); refresh() }
        catch { message = error.localizedDescription }
    }
    func delete(_ file: ManagedFile) {
        do { try fm.removeItem(at: file.url); refresh() }
        catch { message = error.localizedDescription }
    }
    private func validName(_ raw: String) -> String? {
        return try? AT3105FileTransfer.validatedName(raw)
    }
    private func uniqueURL(_ name: String, in folder: URL) -> URL {
        let first = folder.appendingPathComponent(name)
        guard fm.fileExists(atPath: first.path) else { return first }
        let base = first.deletingPathExtension().lastPathComponent
        let ext = first.pathExtension
        var candidate: URL
        repeat {
            let suffix = String(UUID().uuidString.prefix(6))
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base)-\(suffix)" : "\(base)-\(suffix).\(ext)")
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }
}

struct ContentView: View {
    @StateObject private var store = FileStore()
    @State private var about = false
    var body: some View {
        TabView {
            NavigationStack {
                BrowserView(folder: store.root, root: true, store: store)
                    .navigationTitle("Tệp")
                    .toolbar { ToolbarItem(placement: .topBarTrailing) {
                        Button { about = true } label: { Image(systemName: "info.circle") }
                    }}
            }.tabItem { Label("Tệp", systemImage: "folder.fill") }
            NavigationStack { AdvancedWorkspaceView() }
                .tabItem { Label("Không gian", systemImage: "square.grid.2x2") }
            NavigationStack { AT3105PatchProjectsView() }
                .tabItem { Label("Patch", systemImage: "wrench.and.screwdriver") }
            NavigationStack { StorageOverviewView(root: store.root) }
                .tabItem { Label("Lưu trữ", systemImage: "chart.pie.fill") }
            NavigationStack { AppInformationView() }
                .tabItem { Label("Ứng dụng", systemImage: "app.badge") }
            NavigationStack { SigningCertificateView() }
                .tabItem { Label("Chứng chỉ", systemImage: "checkmark.seal") }
            NavigationStack { SystemDiagnosticsView() }
                .tabItem { Label("Hệ thống", systemImage: "stethoscope") }
        }
        .tint(.indigo)
        .sheet(isPresented: $about) { AboutView() }
        // iOS delivers a user-opened .p12/.pfx document here when the app is registered
        // for the PKCS#12 document type. The receiving screen still asks for its password.
        .onOpenURL { url in
            NotificationCenter.default.post(name: .atIncomingPKCS12, object: url)
        }
    }
}

struct BrowserView: View {
    let folder: URL
    let root: Bool
    @ObservedObject var store: FileStore
    @State private var search = ""
    @State private var importing = false
    @State private var creating = false
    @State private var folderName = ""
    @State private var selected: ManagedFile?
    @State private var deleting: ManagedFile?
    @State private var confirmDelete = false

    private var files: [ManagedFile] { store.items(in: folder) }
    private var filtered: [ManagedFile] { search.isEmpty ? files : files.filter { $0.name.localizedCaseInsensitiveContains(search) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if root { dashboard }
                HStack(spacing: 10) {
                    Button { importing = true } label: {
                        Label("Nhập tệp", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity).padding(.vertical, 13)
                    }.buttonStyle(.borderedProminent)
                    Button { folderName = ""; creating = true } label: {
                        Label("Tạo thư mục", systemImage: "folder.badge.plus").frame(maxWidth: .infinity).padding(.vertical, 13)
                    }.buttonStyle(.bordered)
                }.font(.subheadline.weight(.semibold))
                HStack {
                    Text(root ? "TỆP CỦA BẠN" : "NỘI DUNG THƯ MỤC")
                        .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(files.count) mục").font(.caption).foregroundStyle(.secondary)
                }
                if filtered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: search.isEmpty ? "tray" : "magnifyingglass")
                            .font(.system(size: 38)).foregroundStyle(.secondary)
                        Text(search.isEmpty ? "Chưa có tệp nào" : "Không tìm thấy kết quả").font(.headline)
                        Text(search.isEmpty ? "Nhập tệp hoặc tạo thư mục để bắt đầu." : "Thử từ khóa khác.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 42)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                } else {
                    LazyVStack(spacing: 9) {
                        ForEach(filtered) { file in FileRow(file: file, store: store, open: { selected = file }, remove: {
                            deleting = file; confirmDelete = true
                        }) }
                    }
                }
                if root {
                    Label("Tệp được lưu trong vùng Documents riêng của ứng dụng.", systemImage: "lock.shield")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .searchable(text: $search, prompt: "Tìm tệp hoặc thư mục")
        .toolbar { ToolbarItemGroup(placement: .topBarTrailing) {
            Button { folderName = ""; creating = true } label: { Image(systemName: "folder.badge.plus") }.accessibilityLabel("Tạo thư mục")
            Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Nhập tệp")
        } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): store.importFiles(urls, into: folder)
            case .failure(let error): store.message = error.localizedDescription
            }
        }
        .alert("Tạo thư mục mới", isPresented: $creating) {
            TextField("Tên thư mục", text: $folderName)
            Button("Hủy", role: .cancel) {}
            Button("Tạo") { store.createFolder(folderName, in: folder) }
        }
        .confirmationDialog("Xóa mục này?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa", role: .destructive) { if let deleting { store.delete(deleting) } }
            Button("Hủy", role: .cancel) { deleting = nil }
        } message: { Text("Thao tác này không thể hoàn tác.") }
        .sheet(item: $selected) { file in FileDetailView(file: file, store: store) }
        .alert("Thông báo", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("Đóng", role: .cancel) { store.message = nil }
        } message: { Text(store.message ?? "") }
        .onAppear { store.refresh() }
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "folder.fill").font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 58, height: 58)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 17))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Không gian tệp của bạn").font(.headline).foregroundStyle(.white)
                    Text("Quản lý, tìm kiếm và chia sẻ dữ liệu").font(.caption).foregroundStyle(.white.opacity(0.82))
                }
                Spacer(minLength: 0)
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(files.count)").font(.title2.bold()).foregroundStyle(.white)
                    Text("Mục ở thư mục gốc").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Label("Lưu trữ riêng tư", systemImage: "lock.fill").font(.caption.weight(.medium)).foregroundStyle(.white)
            }
        }.padding(18)
            .background(LinearGradient(colors: [.indigo, .blue.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
    }
}

struct FileRow: View {
    let file: ManagedFile
    @ObservedObject var store: FileStore
    let open: () -> Void
    let remove: () -> Void
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        Group {
            if file.isDirectory {
                NavigationLink {
                    BrowserView(folder: file.url, root: false, store: store)
                        .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
                } label: { contents }
            } else {
                Button(action: open) { contents }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 17))
        .contextMenu {
            Button { newName = file.name; renaming = true } label: { Label("Đổi tên", systemImage: "pencil") }
            if !file.isDirectory { ShareLink(item: file.url) { Label("Chia sẻ", systemImage: "square.and.arrow.up") } }
            Button(role: .destructive, action: remove) { Label("Xóa", systemImage: "trash") }
        }
        .alert("Đổi tên", isPresented: $renaming) {
            TextField("Tên mới", text: $newName)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") { store.rename(file, to: newName) }
        }
    }
    private var contents: some View {
        HStack(spacing: 12) {
            Image(systemName: file.isDirectory ? "folder.fill" : icon(for: file.url))
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(file.isDirectory ? Color.blue : Color.indigo)
                .frame(width: 44, height: 44)
                .background((file.isDirectory ? Color.blue : Color.indigo).opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(file.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(file.isDirectory ? "Thư mục" : (file.url.pathExtension.isEmpty ? "Tệp" : file.url.pathExtension.uppercased()))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if file.isDirectory { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
            else { Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)).font(.caption2).foregroundStyle(.tertiary) }
        }.contentShape(Rectangle())
    }
}

struct FileDetailView: View {
    let file: ManagedFile
    @ObservedObject var store: FileStore
    @Environment(\.dismiss) private var dismiss
    @State private var preview = ""
    @State private var newName = ""
    @State private var renaming = false
    @State private var error: String?
    private var canPreview: Bool { ["plist", "json", "txt", "md", "csv", "log"].contains(file.url.pathExtension.lowercased()) }

    var body: some View {
        NavigationStack {
            Group {
                if canPreview {
                    ScrollView { Text(preview.isEmpty ? "Tệp rỗng hoặc không có nội dung văn bản." : preview)
                        .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text").font(.system(size: 52)).foregroundStyle(.indigo)
                        Text(file.name).font(.headline)
                        Text("Định dạng này được giữ nguyên. Bạn có thể chia sẻ hoặc xuất tệp.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(28)
                }
            }
            .navigationTitle("Chi tiết tệp").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Đóng") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { newName = file.name; renaming = true } label: { Image(systemName: "pencil") }
                    ShareLink(item: file.url) { Image(systemName: "square.and.arrow.up") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Label(file.url.pathExtension.uppercased().isEmpty ? "Tệp" : file.url.pathExtension.uppercased(), systemImage: "doc")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                }.font(.caption).foregroundStyle(.secondary).padding().background(.ultraThinMaterial)
            }
            .onAppear(perform: loadPreview)
            .alert("Đổi tên", isPresented: $renaming) {
                TextField("Tên mới", text: $newName)
                Button("Hủy", role: .cancel) {}
                Button("Lưu") { store.rename(file, to: newName); dismiss() }
            }
            .alert("Không thể đọc tệp", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Đóng", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }
    private func loadPreview() {
        guard canPreview else { return }
        do {
            let data = try Data(contentsOf: file.url)
            switch file.url.pathExtension.lowercased() {
            case "plist":
                let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                let xml = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
                preview = String(data: xml, encoding: .utf8) ?? "Không đọc được PLIST."
            case "json":
                let object = try JSONSerialization.jsonObject(with: data)
                let pretty = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
                preview = String(data: pretty, encoding: .utf8) ?? "Không đọc được JSON."
            default: preview = String(data: data, encoding: .utf8) ?? "Tệp không phải UTF-8."
            }
        } catch let caughtError { error = caughtError.localizedDescription }
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("AT File Manager") {
                    LabeledContent("Phiên bản", value: "1.4.0")
                    LabeledContent("Yêu cầu", value: "iOS 16 trở lên")
                    Text("Nhập, tìm kiếm, sắp xếp, đổi tên, xem trước và chia sẻ tệp trong vùng lưu trữ riêng.")
                }
                Section("Quyền riêng tư và giới hạn") {
                    Text("Ứng dụng chỉ quản lý dữ liệu do bạn đưa vào vùng Documents riêng, Files do bạn chọn và App Group được iOS cấp. iOS không cho phép ứng dụng tự ý truy cập vùng dữ liệu riêng của ứng dụng khác.")
                    Text("Ứng dụng không bỏ qua Activation Lock, không lấy mật khẩu hoặc chứng thư bí mật và không giả mạo pairing record.")
                }
                Section("Mã nguồn mở & giấy phép") {
                    Text("ATFileManager sử dụng một phần mã nguồn được điều chỉnh từ 3105 và được phân phối theo GNU GPL phiên bản 3.0.")
                    Text("Phần mềm được cung cấp không kèm bất kỳ bảo đảm nào. Bạn có quyền sửa đổi và phân phối lại theo các điều khoản GPL-3.0.")
                    if let licenseURL = URL(string: "https://github.com/atmobiledt/ATFileManager/blob/main/LICENSE") {
                        Link("Xem giấy phép GNU GPL-3.0", destination: licenseURL)
                    }
                    if let noticesURL = URL(string: "https://github.com/atmobiledt/ATFileManager/blob/main/THIRD_PARTY_NOTICES.md") {
                        Link("Xem thông báo mã nguồn bên thứ ba", destination: noticesURL)
                    }
                }
            }.navigationTitle("Giới thiệu").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Xong") { dismiss() } } }
        }
    }
}

private func icon(for url: URL) -> String {
    switch url.pathExtension.lowercased() {
    case "plist": return "doc.text.magnifyingglass"
    case "json": return "curlybraces"
    case "jpg", "jpeg", "png", "heic", "gif": return "photo"
    case "zip", "ipa": return "archivebox"
    case "pdf": return "doc.richtext"
    case "mp3", "m4a", "wav": return "waveform"
    case "mp4", "mov": return "video"
    default: return "doc"
    }
}


struct DiscoveredAppGroup: Identifiable {
    let identifier: String
    let containerURL: URL
    var id: String { identifier }
}

@MainActor
final class AppGroupScanner: ObservableObject {
    @Published private(set) var groups: [DiscoveredAppGroup] = []
    @Published private(set) var diagnostics: [String] = []
    @Published private(set) var lastScan = Date()
    @Published private(set) var isScanning = false

    private let fileManager = FileManager.default

    // Only identifiers explicitly configured for this signed app are candidates.
    // containerURL() is the authority: a listed identifier is not considered accessible
    // unless iOS actually returns its shared container.
    private var configuredIdentifiers: [String] {
        Bundle.main.object(forInfoDictionaryKey: "ATAppGroupIdentifiers") as? [String] ?? []
    }

    var environmentDescription: String {
        let markers = ["/var/jb", "/Applications/Sileo.app", "/Applications/Cydia.app"]
        return markers.contains(where: { fileManager.fileExists(atPath: $0) })
            ? "Có dấu hiệu môi trường jailbreak"
            : "iOS tiêu chuẩn hoặc chưa phát hiện dấu hiệu jailbreak"
    }

    func scan() {
        isScanning = true
        var found: [DiscoveredAppGroup] = []
        var notes: [String] = []
        let identifiers = Array(Set(configuredIdentifiers)).sorted()

        if identifiers.isEmpty {
            notes.append("Chưa cấu hình App Group Identifier cho ứng dụng.")
            notes.append("App Group chỉ hoạt động khi cùng identifier được cấp entitlement cho ứng dụng này và ứng dụng đối tác.")
        } else {
            for identifier in identifiers {
                guard identifier.hasPrefix("group."), !identifier.contains(" ") else {
                    notes.append("\(identifier): định dạng identifier không hợp lệ.")
                    continue
                }
                if let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                    found.append(DiscoveredAppGroup(identifier: identifier, containerURL: url))
                    notes.append("\(identifier): container khả dụng.")
                } else {
                    notes.append("\(identifier): iOS không cấp container. Kiểm tra entitlement và provisioning profile.")
                }
            }
        }

        groups = found
        diagnostics = notes
        lastScan = Date()
        isScanning = false
    }
}

struct AppGroupExplorerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = AppGroupScanner()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.title2).foregroundStyle(.indigo)
                            .frame(width: 44, height: 44)
                            .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("App Group Explorer").font(.headline)
                            Text("Tự kiểm tra các nhóm được cấu hình cho ứng dụng")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 5)
                    Label(scanner.environmentDescription, systemImage: "iphone")
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        scanner.scan()
                    } label: {
                        Label(scanner.isScanning ? "Đang quét…" : "Quét App Groups", systemImage: "arrow.clockwise")
                    }.disabled(scanner.isScanning)
                }

                Section("Container truy cập được") {
                    if scanner.groups.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "folder.badge.questionmark").font(.title2).foregroundStyle(.secondary)
                            Text("Chưa tìm thấy App Group").font(.subheadline.weight(.medium))
                            Text("Không có identifier đã cấu hình hoặc iOS chưa cấp quyền container.")
                                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.vertical, 14)
                    } else {
                        ForEach(scanner.groups) { group in
                            NavigationLink {
                                AppGroupContainerView(group: group)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(group.identifier).font(.subheadline.weight(.semibold))
                                    Text(group.containerURL.path).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                }

                Section("Chẩn đoán") {
                    ForEach(Array(scanner.diagnostics.enumerated()), id: \.offset) { item in
                        Text(item.element).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Lần quét: \(scanner.lastScan.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }

                Section {
                    Text("Quét này chỉ kiểm tra những App Group Identifier đã được khai báo trong ứng dụng và được iOS cấp quyền. iOS không cho phép ứng dụng thông thường liệt kê App Group riêng của các ứng dụng khác.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Dấu hiệu jailbreak chỉ phục vụ chẩn đoán môi trường; không tự cấp quyền root hoặc mở khóa sandbox.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("App Groups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { scanner.scan() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Quét lại")
                }
            }
            .onAppear { scanner.scan() }
        }
        .tint(.indigo)
    }
}

private struct AppGroupContainerView: View {
    let group: DiscoveredAppGroup
    @State private var entries: [URL] = []
    @State private var error: String?

    var body: some View {
        List {
            Section {
                LabeledContent("App Group", value: group.identifier)
                LabeledContent("Số mục", value: "\(entries.count)")
            }
            Section("Nội dung container") {
                if let error {
                    Text(error).foregroundStyle(.secondary)
                } else if entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "folder").font(.title2).foregroundStyle(.secondary)
                        Text("Container trống").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 14)
                } else {
                    ForEach(entries, id: \.standardizedFileURL.path) { url in
                        HStack(spacing: 10) {
                            Image(systemName: ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) ? "folder.fill" : "doc")
                                .foregroundStyle(.indigo)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(url.lastPathComponent).lineLimit(1)
                                Text(url.path).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Container")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { loadEntries() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Làm mới")
            }
        }
        .onAppear(perform: loadEntries)
    }

    private func loadEntries() {
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: group.containerURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
            entries = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            error = nil
        } catch {
            entries = []
            self.error = error.localizedDescription
        }
    }
}


struct StorageOverviewView: View {
    let root: URL
    @State private var documentsBytes: Int64 = 0
    @State private var itemCount = 0
    @State private var showFolderPicker = false
    @State private var selectedFolder: URL?
    @State private var folderSummary = "Chưa chọn thư mục"
    @State private var folderError: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Phân tích vùng lưu trữ ứng dụng", systemImage: "internaldrive.fill")
                        .font(.headline)
                    HStack(alignment: .firstTextBaseline) {
                        Text(ByteCountFormatter.string(fromByteCount: documentsBytes, countStyle: .file))
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Spacer()
                        Text("\(itemCount) mục").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(Double(documentsBytes) / Double(max(documentsBytes, 100_000_000)), 1))
                    Text(root.path).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }.padding(.vertical, 8)
            }
            Section("Phân tích thư mục được bạn cấp quyền") {
                Button { showFolderPicker = true } label: {
                    Label("Chọn thư mục trong Files", systemImage: "folder.badge.plus")
                }
                if let selectedFolder {
                    Text(selectedFolder.lastPathComponent).font(.subheadline.weight(.semibold))
                    Text(folderSummary).font(.caption).foregroundStyle(.secondary)
                    Text(selectedFolder.path).font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled)
                } else {
                    Text("Chỉ đọc nội dung thư mục bạn chủ động chọn bằng bộ chọn tệp của iOS.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let folderError { Text(folderError).font(.caption).foregroundStyle(.red) }
            }
            Section("Phạm vi quét") {
                Label("Documents và dữ liệu trong sandbox của ATFileManager", systemImage: "checkmark.shield")
                Label("Thư mục ngoài: chỉ sau khi người dùng chọn", systemImage: "hand.tap")
                Label("Không tự quét sandbox ứng dụng khác", systemImage: "lock.fill")
            }
        }
        .navigationTitle("Lưu trữ")
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
        }}
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                selectedFolder = url
                do {
                    let report = try Self.measure(url)
                    folderSummary = "\(report.1) mục • \(ByteCountFormatter.string(fromByteCount: report.0, countStyle: .file))"
                    folderError = nil
                } catch { folderError = error.localizedDescription }
            case .failure(let error): folderError = error.localizedDescription
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        let report = (try? Self.measure(root)) ?? (0, 0)
        documentsBytes = report.0
        itemCount = report.1
    }

    private static func measure(_ folder: URL) throws -> (Int64, Int) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            throw NSError(domain: "ATFileManager.Storage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không thể duyệt thư mục này."])
        }
        var bytes: Int64 = 0
        var count = 0
        for case let url as URL in enumerator {
            count += 1
            let values = try? url.resourceValues(forKeys: Set(keys))
            bytes += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return (bytes, count)
    }
}

struct AppInformationView: View {
    private var bundle = Bundle.main
    private var appName: String { bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "ATFileManager" }
    private var version: String { bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var build: String { bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    private var bundleID: String { bundle.bundleIdentifier ?? "—" }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "app.fill").font(.system(size: 34)).foregroundStyle(.indigo)
                        .frame(width: 62, height: 62).background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(appName).font(.headline)
                        Text("Thông tin ứng dụng đang chạy").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 6)
            }
            Section("Định danh và phiên bản") {
                LabeledContent("Bundle ID", value: bundleID)
                LabeledContent("Phiên bản", value: version)
                LabeledContent("Build", value: build)
                LabeledContent("Nền tảng", value: UIDevice.current.systemName)
                LabeledContent("Phiên bản hệ điều hành", value: UIDevice.current.systemVersion)
                LabeledContent("Thiết bị", value: UIDevice.current.model)
            }
            Section("Quyền và dữ liệu") {
                LabeledContent("Documents", value: "Có quyền")
                LabeledContent("App Groups", value: "Theo entitlement")
                LabeledContent("Dữ liệu ứng dụng khác", value: "Không được iOS cấp")
                NavigationLink {
                    AppGroupExplorerView()
                } label: { Label("Khám phá App Groups", systemImage: "square.stack.3d.up") }
            }
            Section {
                Text("iOS không cung cấp API công khai để liệt kê toàn bộ ứng dụng đã cài hoặc đọc dữ liệu riêng của chúng. Màn hình này hiển thị metadata của chính ATFileManager và các vùng chia sẻ được cấp quyền.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Ứng dụng")
    }
}

struct SystemDiagnosticsView: View {
    private let fileManager = FileManager.default
    private var jailbreakSignals: [String] {
        ["/var/jb", "/Applications/Sileo.app", "/Applications/Cydia.app", "/usr/bin/ssh"]
            .filter { fileManager.fileExists(atPath: $0) }
    }
    private var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    var body: some View {
        List {
            Section("Môi trường chạy") {
                LabeledContent("Thiết bị", value: isSimulator ? "Simulator" : "Thiết bị iOS")
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
                LabeledContent("Kiến trúc", value: "(MemoryLayout<Int>.size * 8)-bit")
                LabeledContent("Jailbreak", value: jailbreakSignals.isEmpty ? "Chưa phát hiện dấu hiệu" : "Có dấu hiệu (không xác minh)")
                if !jailbreakSignals.isEmpty {
                    ForEach(jailbreakSignals, id: \.self) { path in
                        Text(path).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Quyền truy cập") {
                Label("Sandbox ứng dụng: khả dụng", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("Thư mục Files: cần người dùng chọn", systemImage: "hand.tap")
                Label("App Groups: cần entitlement hợp lệ", systemImage: "square.stack.3d.up")
                Label("Root / dữ liệu app khác: không mặc định", systemImage: "lock.fill")
            }
            Section("Công cụ") {
                NavigationLink { AppGroupExplorerView() } label: { Label("App Group Explorer", systemImage: "square.stack.3d.up") }
                Button { UIPasteboard.general.string = diagnosticText } label: {
                    Label("Sao chép báo cáo chẩn đoán", systemImage: "doc.on.doc")
                }
            }
            Section("Lưu ý an toàn") {
                Text("Chế độ dual nhận diện dấu hiệu jailbreak để hiển thị chẩn đoán, nhưng không tự nâng quyền, không khai thác lỗ hổng và không đọc trái phép dữ liệu ứng dụng khác. Tính năng mở rộng chỉ hoạt động với dữ liệu bạn sở hữu hoặc được cấp quyền.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Hệ thống")
    }

    private var diagnosticText: String {
        ["ATFileManager Diagnostics", "iOS: \(UIDevice.current.systemVersion)", "Device: \(UIDevice.current.model)",
         "Jailbreak signals: \(jailbreakSignals.joined(separator: ", "))"].joined(separator: "\n")
    }
}


private enum CertificateVaultError: LocalizedError {
    case invalidContainer
    case missingIdentity
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidContainer:
            return "Tệp không phải PKCS#12 hợp lệ hoặc mật khẩu không đúng."
        case .missingIdentity:
            return "Không tìm thấy danh tính ký (chứng chỉ kèm khóa riêng) trong tệp."
        case .keychain(let status):
            return "Không thể lưu chứng chỉ vào Keychain (mã lỗi \(status))."
        }
    }
}

private enum CertificateVault {
    private static let service = "com.atmobiledt.ATFileManager.signing-certificate"
    private static let account = "active-identity"

    static func validateAndSave(_ p12: Data, password: String) throws -> String {
        let options = [kSecImportExportPassphrase as String: password]
        var importedItems: CFArray?
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &importedItems)
        guard status == errSecSuccess,
              let items = importedItems as? [[String: Any]],
              let first = items.first else {
            throw CertificateVaultError.invalidContainer
        }
        guard let identityValue = first[kSecImportItemIdentity as String] else {
            throw CertificateVaultError.missingIdentity
        }
        // SecIdentity is a Core Foundation type returned by SecPKCS12Import.
        let identity = identityValue as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate else {
            throw CertificateVaultError.missingIdentity
        }
        let summary = SecCertificateCopySubjectSummary(certificate) as String? ?? "Chứng chỉ không có tên hiển thị"

        // Store the encrypted PKCS#12 payload and its passphrase together in Keychain.
        // No certificate bytes or passphrase are written to Documents, logs, or UserDefaults.
        let payload: [String: Any] = ["p12": p12, "password": password]
        let protectedData = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [
            kSecValueData as String: protectedData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var add = query
            update.forEach { add[$0.key] = $0.value }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw CertificateVaultError.keychain(addStatus) }
        } else if updateStatus != errSecSuccess {
            throw CertificateVaultError.keychain(updateStatus)
        }
        return summary
    }

    static var containsCertificate: Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
}

private struct CertificateImportSheet: View {
    let fileURL: URL
    let onImported: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password: String
    @State private var isProcessing = false
    @State private var errorMessage: String?

    init(fileURL: URL, initialPassword: String = "", onImported: @escaping (String) -> Void) {
        self.fileURL = fileURL
        self.initialPassword = initialPassword
        self.onImported = onImported
        _password = State(initialValue: initialPassword)
    }

    private let initialPassword: String

    var body: some View {
        NavigationStack {
            Form {
                Section("Tệp chứng chỉ") {
                    Label(fileURL.lastPathComponent, systemImage: "doc.badge.gearshape")
                        .lineLimit(2)
                    Text("Chỉ chấp nhận danh tính PKCS#12 (.p12 hoặc .pfx) có khóa riêng.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Mật khẩu tệp P12") {
                    SecureField("Nhập mật khẩu do AltStore cung cấp", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Label("Sau khi xác thực, dữ liệu P12 và mật khẩu được lưu trong Keychain của ATFileManager, chỉ truy cập khi thiết bị đã mở khóa.", systemImage: "lock.shield")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Không gửi chứng chỉ lên máy chủ và không lưu bản sao trong Documents.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Nhập chứng chỉ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isProcessing ? "Đang xác thực…" : "Xác thực & lưu") { importCertificate() }
                        .disabled(isProcessing)
                }
            }
            .alert("Không thể nhập chứng chỉ", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("Đóng", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func importCertificate() {
        isProcessing = true
        defer { isProcessing = false }
        let access = fileURL.startAccessingSecurityScopedResource()
        defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: fileURL)
            let summary = try CertificateVault.validateAndSave(data, password: password)
            onImported(summary)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SigningCertificateView: View {
    @State private var showingImporter = false
    @State private var selectedFile: URL?
    @State private var certificateSummary: String?
    @State private var message: String?
    @State private var showingProfileImporter = false
    @State private var showingIPAImporter = false
    @State private var profileStatus = "Chưa nhập provisioning profile"
    @State private var profileDetails = ""
    @State private var importedIPA: URL?
    @State private var selectedPassword = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 34)).foregroundStyle(.indigo)
                    Text("Chứng chỉ ký ứng dụng").font(.headline)
                    Text("Tự nhận tệp P12 khi bạn mở/chia sẻ từ AltStore hoặc Files; xác thực danh tính ký và lưu an toàn trên thiết bị.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.vertical, 8)
            }
            Section("Nhập từ AltStore") {
                Button {
                    showingImporter = true
                } label: {
                    Label("Nhập chứng chỉ từ AltStore", systemImage: "square.and.arrow.down.on.square")
                }
                if let certificateSummary {
                    LabeledContent("Chủ thể", value: certificateSummary)
                    Label("Đã lưu trong Keychain", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                } else if CertificateVault.containsCertificate {
                    Label("Đã có chứng chỉ được lưu trong Keychain", systemImage: "checkmark.shield")
                        .foregroundStyle(.green)
                } else {
                    Text("Chưa nhập chứng chỉ nào.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Provisioning profile (.mobileprovision)") {
                Button { showingProfileImporter = true } label: { Label("Kiểm tra provisioning profile", systemImage: "doc.badge.gearshape") }
                LabeledContent("Trạng thái", value: profileStatus)
                if !profileDetails.isEmpty { Text(profileDetails).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                Text("Chỉ đọc metadata nhúng; không cài profile và không tự cấp entitlement.").font(.caption2).foregroundStyle(.secondary)
            }
            Section("Chuyển IPA sang AltStore / SideStore") {
                Button { showingIPAImporter = true } label: { Label("Chọn IPA từ Files", systemImage: "square.and.arrow.up") }
                if let importedIPA {
                    ShareLink(item: importedIPA) { Label("Chia sẻ \\(importedIPA.lastPathComponent)", systemImage: "arrowshape.turn.up.right") }
                    Text("Chọn AltStore/SideStore trong bảng chia sẻ iOS nếu ứng dụng đích xuất hiện.").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Section("Cách sử dụng") {
                Text("1. Trong AltStore tùy chỉnh, chọn xuất chứng chỉ và xác nhận thao tác.")
                Text("2. Chọn Mở bằng ATFileManager hoặc chia sẻ tệp .p12. Ứng dụng sẽ tự nhận tệp khi được iOS chuyển giao.")
                Text("3. Chọn tệp tại đây và nhập mật khẩu P12.")
                Text("4. ATFileManager xác thực chứng chỉ cùng khóa riêng trước khi lưu.")
            }
            Section("Giới hạn bảo mật iOS") {
                Text("ATFileManager không thể đọc trực tiếp Keychain riêng của AltStore. Việc chuyển chứng chỉ cần thao tác chia sẻ tệp có chủ đích của người dùng.")
                Text("Chứng chỉ được lưu trong Keychain riêng của ATFileManager; thao tác này không cấp quyền đọc sandbox của ứng dụng khác và chưa tự động ký ứng dụng.")
            }
        }
        .navigationTitle("Chứng chỉ")
        .onAppear(perform: checkSharedHandoff)
        .onChange(of: scenePhase) { phase in if phase == .active { checkSharedHandoff() } }
        .onReceive(NotificationCenter.default.publisher(for: .atIncomingPKCS12)) { notification in
            guard let url = notification.object as? URL else { return }
            let ext = url.pathExtension.lowercased()
            guard ext == "p12" || ext == "pfx" else {
                message = "Tệp được mở không phải chứng chỉ .p12 hoặc .pfx."
                return
            }
            // Opening the document is the user's explicit handoff. Do not import
            // until they enter the P12 passphrase and tap “Xác thực & lưu”.
            selectedFile = url
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.atPKCS12], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let ext = url.pathExtension.lowercased()
                guard ext == "p12" || ext == "pfx" else {
                    message = "Hãy chọn tệp .p12 hoặc .pfx do AltStore xuất."
                    return
                }
                selectedFile = url
            case .failure(let error):
                message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showingProfileImporter, allowedContentTypes: [UTType(filenameExtension: "mobileprovision") ?? .data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { inspectProfile(from: url) }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showingIPAImporter, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let source = urls.first else { return }
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                do {
                    let destination = FileManager.default.temporaryDirectory.appendingPathComponent("ATFileManager-" + UUID().uuidString + ".ipa")
                    try FileManager.default.copyItem(at: source, to: destination)
                    importedIPA = destination
                } catch { message = "Không thể chuẩn bị IPA: \\(error.localizedDescription)" }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .sheet(item: Binding(
            get: { selectedFile.map(ImportFileReference.init(url:)) },
            set: { selectedFile = $0?.url }
        )) { reference in
            CertificateImportSheet(fileURL: reference.url, initialPassword: selectedPassword) { summary in
                certificateSummary = summary
                if reference.url.deletingLastPathComponent().lastPathComponent == "ATFileManagerHandoff" {
                    let folder = reference.url.deletingLastPathComponent()
                    try? FileManager.default.removeItem(at: reference.url)
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent("handoff.plist"))
                }
                selectedPassword = ""
                message = "Đã xác thực và lưu chứng chỉ: \(summary)"
            }
        }
        .alert("Thông báo", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("Đóng", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func checkSharedHandoff() {
        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.atmobiledt.ATFileManager") else { return }
        let folder = groupURL.appendingPathComponent("ATFileManagerHandoff", isDirectory: true)
        let manifestURL = folder.appendingPathComponent("handoff.plist")
        guard let manifestData = try? Data(contentsOf: manifestURL),
              let manifest = try? PropertyListSerialization.propertyList(from: manifestData, options: [], format: nil) as? [String: Any],
              let fileName = manifest["fileName"] as? String,
              let password = manifest["password"] as? String,
              let version = manifest["version"] as? Int, version == 1,
              let createdAt = manifest["createdAt"] as? Date,
              Date().timeIntervalSince(createdAt) < 7 * 24 * 60 * 60,
              fileName == "AltStore-Signing-Certificate.p12" else { return }
        let fileURL = folder.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        selectedPassword = password
        selectedFile = fileURL
    }

    private func inspectProfile(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 10 * 1024 * 1024,
                  let plistData = embeddedPropertyList(in: data),
                  let object = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
                throw NSError(domain: "ATFileManager.Profile", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy metadata provisioning profile hợp lệ."])
            }
            let name = object["Name"] as? String ?? url.lastPathComponent
            let uuid = object["UUID"] as? String ?? "—"
            let teams = object["TeamIdentifier"] as? [String] ?? []
            let expiration = object["ExpirationDate"] as? Date
            let groups = ((object["Entitlements"] as? [String: Any])?["com.apple.security.application-groups"] as? [String]) ?? []
            profileDetails = [
                "Tên: \(name)", "UUID: \(uuid)",
                "Team ID: \(teams.isEmpty ? "—" : teams.joined(separator: ", "))",
                "Hết hạn: \(expiration?.formatted(date: .abbreviated, time: .shortened) ?? "—")",
                "App Groups: \(groups.isEmpty ? "Không khai báo" : groups.joined(separator: ", "))"
            ].joined(separator: "\n")
            profileStatus = "Đã đọc metadata"
        } catch { profileStatus = "Không hợp lệ"; message = error.localizedDescription }
    }

    private func embeddedPropertyList(in data: Data) -> Data? {
        for marker in [Data("<?xml".utf8), Data("bplist00".utf8)] {
            if let range = data.range(of: marker) { return data.subdata(in: range.lowerBound..<data.endIndex) }
        }
        return nil
    }

}

private struct ImportFileReference: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private enum WorkspaceRoot: String, CaseIterable, Identifiable {
    case documents = "Documents"
    case appGroup = "App Group"
    var id: String { rawValue }
}

private struct WorkspaceEntry: Identifiable {
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let modified: Date?
    var id: String { url.standardizedFileURL.path }
    var name: String { url.lastPathComponent }
}

struct AdvancedWorkspaceView: View {
    @State private var rootChoice: WorkspaceRoot = .documents
    @State private var showHidden = false
    @State private var favoritesOnly = false
    @State private var query = ""
    @State private var entries: [WorkspaceEntry] = []
    @State private var favorites = Set(UserDefaults.standard.stringArray(forKey: "ATFileManager.Favorites") ?? [])
    @State private var selectedEntry: WorkspaceEntry?
    @State private var message: String?
    @State private var importing = false
    @State private var pendingMove: WorkspaceEntry?
    @State private var confirmingMove = false
    private let groupID = "group.com.atmobiledt.ATFileManager"

    private var rootURL: URL? {
        rootChoice == .documents
            ? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }
    private var filtered: [WorkspaceEntry] {
        entries.filter { (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) &&
            (!favoritesOnly || favorites.contains($0.id)) }
    }

    var body: some View {
        List {
            Section("Workspace") {
                Picker("Vùng lưu trữ", selection: $rootChoice) {
                    ForEach(WorkspaceRoot.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Hiển thị tệp ẩn", isOn: $showHidden)
                Toggle("Chỉ mục yêu thích", isOn: $favoritesOnly)
                if rootChoice == .appGroup && rootURL == nil {
                    Label("iOS chưa cấp App Group container. Kiểm tra entitlement và provisioning profile.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Chỉ hiển thị Documents hoặc App Group được iOS cấp; không quét sandbox ứng dụng khác.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Section("Nội dung") {
                HStack {
                    Text("\(filtered.count) mục")
                    Spacer()
                    Button { importing = true } label: { Label("Nhập", systemImage: "square.and.arrow.down") }
                }
                ForEach(filtered) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                            .foregroundStyle(entry.isDirectory ? .blue : .indigo).frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.name).lineLimit(1)
                            Text(entry.isDirectory ? "Thư mục" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { toggleFavorite(entry) } label: {
                            Image(systemName: favorites.contains(entry.id) ? "star.fill" : "star")
                                .foregroundStyle(favorites.contains(entry.id) ? .yellow : .secondary)
                        }.buttonStyle(.plain)
                        Button { selectedEntry = entry } label: { Image(systemName: "info.circle") }.buttonStyle(.plain)
                    }
                    .contextMenu {
                        if !entry.isDirectory { ShareLink(item: entry.url) { Label("Chia sẻ", systemImage: "square.and.arrow.up") } }
                        Button { toggleFavorite(entry) } label: { Label("Yêu thích", systemImage: "star") }
                        Button { transfer(entry, move: false) } label: { Label("Sao chép sang vùng còn lại", systemImage: "doc.on.doc") }
                        Button(role: .destructive) { pendingMove = entry; confirmingMove = true } label: {
                            Label("Di chuyển sang vùng còn lại", systemImage: "folder")
                        }
                    }
                }
            }
        }
        .navigationTitle("File Workspace")
        .searchable(text: $query, prompt: "Tìm trong vùng đã cấp quyền")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }.disabled(rootURL == nil)
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: rootChoice) { _ in refresh() }
        .onChange(of: showHidden) { _ in refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let destination = rootURL else { return }
            switch result {
            case .success(let urls):
                var failures: [String] = []
                for source in urls {
                    let access = source.startAccessingSecurityScopedResource()
                    defer { if access { source.stopAccessingSecurityScopedResource() } }
                    do { try FileManager.default.copyItem(at: source, to: uniqueDestination(for: source.lastPathComponent, in: destination)) }
                    catch { failures.append("\(source.lastPathComponent): \(error.localizedDescription)") }
                }
                refresh()
                if !failures.isEmpty { message = failures.joined(separator: "\n") }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .sheet(item: $selectedEntry) { entry in
            NavigationStack {
                List {
                    LabeledContent("Tên", value: entry.name)
                    LabeledContent("Loại", value: entry.isDirectory ? "Thư mục" : entry.url.pathExtension.uppercased())
                    LabeledContent("Dung lượng", value: ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                    LabeledContent("Sửa đổi", value: entry.modified?.formatted(date: .abbreviated, time: .shortened) ?? "Không rõ")
                    LabeledContent("Đường dẫn", value: entry.url.path).textSelection(.enabled)
                    if !entry.isDirectory { ShareLink(item: entry.url) { Label("Chia sẻ tệp", systemImage: "square.and.arrow.up") } }
                }
                .navigationTitle("Thông tin mục")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Đóng") { selectedEntry = nil } } }
            }
        }
        .confirmationDialog("Di chuyển mục sang vùng lưu trữ còn lại?", isPresented: $confirmingMove, titleVisibility: .visible) {
            Button("Di chuyển", role: .destructive) {
                if let pendingMove { transfer(pendingMove, move: true) }
                pendingMove = nil
            }
            Button("Hủy", role: .cancel) { pendingMove = nil }
        } message: { Text("Nguồn sẽ bị xóa sau khi bản sao ở vùng đích được tạo thành công.") }
        .alert("Thông báo", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Đóng", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func refresh() {
        guard let root = rootURL else { entries = []; return }
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: options)) ?? []
        entries = urls.map { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            return WorkspaceEntry(url: url, isDirectory: values?.isDirectory ?? false, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate)
        }.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func transfer(_ entry: WorkspaceEntry, move: Bool) {
        let destination: URL?
        if rootChoice == .documents {
            destination = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
        } else {
            destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        }
        guard let destination else { message = "iOS chưa cấp vùng đích App Group."; return }
        do {
            let result = try AT3105FileTransfer.transferItem(at: entry.url, into: destination, move: move)
            message = "\(move ? "Đã di chuyển" : "Đã sao chép") đến \(result.lastPathComponent)"
            refresh()
        } catch { message = error.localizedDescription }
    }

    private func toggleFavorite(_ entry: WorkspaceEntry) {
        if favorites.contains(entry.id) { favorites.remove(entry.id) } else { favorites.insert(entry.id) }
        UserDefaults.standard.set(Array(favorites), forKey: "ATFileManager.Favorites")
    }

    private func uniqueDestination(for name: String, in folder: URL) -> URL {
        let initial = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: initial.path) else { return initial }
        let base = initial.deletingPathExtension().lastPathComponent
        let ext = initial.pathExtension
        var candidate: URL
        repeat {
            let suffix = String(UUID().uuidString.prefix(8))
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base)-\(suffix)" : "\(base)-\(suffix).\(ext)")
        } while FileManager.default.fileExists(atPath: candidate.path)
        return candidate
    }
}


private struct ATPatchManifest: Decodable {
    let schemaVersion: Int
    let name: String
    let operations: [ATPatchOperation]
}
private struct ATPatchOperation: Decodable {
    let action: String
    let path: String
    let contentBase64: String?
}
private struct ATPatchSnapshot: Codable {
    let path: String
    let existed: Bool
    let contentBase64: String?
    let appliedDigest: String?
}
private struct ATPatchBackup: Codable {
    let schemaVersion: Int
    let patchName: String
    let createdAt: Date
    let targetKind: String
    let targetRootPath: String
    let snapshots: [ATPatchSnapshot]
}

private enum ATPatchError: LocalizedError {
    case invalidManifest(String), unsafePath(String), unsupportedObject(String), invalidPayload(String), targetUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidManifest(let reason): return "Patch manifest không hợp lệ: \(reason)"
        case .unsafePath(let path): return "Đường dẫn không an toàn: \(path)"
        case .unsupportedObject(let path): return "Không hỗ trợ thư mục hoặc symbolic link: \(path)"
        case .invalidPayload(let path): return "Payload không hợp lệ hoặc vượt giới hạn: \(path)"
        case .targetUnavailable: return "Vùng đích không còn khả dụng hoặc đã thay đổi."
        }
    }
}

private enum ATPatchEngine {
    static func apply(manifestURL: URL, targetRoot: URL, targetKind: String, backupDirectory: URL) throws -> URL {
        let access = manifestURL.startAccessingSecurityScopedResource()
        defer { if access { manifestURL.stopAccessingSecurityScopedResource() } }
        let manifestData = try Data(contentsOf: manifestURL)
        guard manifestData.count <= 20 * 1024 * 1024,
              let manifest = try? JSONDecoder().decode(ATPatchManifest.self, from: manifestData),
              manifest.schemaVersion == 1,
              !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !manifest.operations.isEmpty, manifest.operations.count <= 500 else {
            throw ATPatchError.invalidManifest("Cần schemaVersion=1, name và 1–500 operations; tối đa 20 MB.")
        }
        guard FileManager.default.fileExists(atPath: targetRoot.path) else { throw ATPatchError.targetUnavailable }

        var snapshots: [ATPatchSnapshot] = []
        var seen = Set<String>()
        do {
            for operation in manifest.operations {
                let target = try safeTarget(operation.path, under: targetRoot)
                guard seen.insert(operation.path).inserted else {
                    throw ATPatchError.invalidManifest("Đường dẫn trùng lặp: \(operation.path)")
                }
                try rejectSymlinkAncestors(of: target, under: targetRoot)
                let exists = FileManager.default.fileExists(atPath: target.path)
                var originalData: Data?
                if exists {
                    let values = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values.isDirectory != true, values.isSymbolicLink != true else {
                        throw ATPatchError.unsupportedObject(operation.path)
                    }
                    originalData = try Data(contentsOf: target)
                    guard originalData!.count <= 20 * 1024 * 1024 else { throw ATPatchError.invalidPayload(operation.path) }
                }
                snapshots.append(ATPatchSnapshot(path: operation.path, existed: exists,
                    contentBase64: originalData?.base64EncodedString(), appliedDigest: nil))
                try execute(operation, at: target)
                let appliedDigest: String?
                if FileManager.default.fileExists(atPath: target.path) {
                    appliedDigest = digest(try Data(contentsOf: target))
                } else {
                    appliedDigest = nil
                }
                snapshots[snapshots.count - 1] = ATPatchSnapshot(path: operation.path, existed: exists,
                    contentBase64: originalData?.base64EncodedString(), appliedDigest: appliedDigest)
            }

            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            let backup = ATPatchBackup(schemaVersion: 1, patchName: manifest.name, createdAt: Date(),
                                       targetKind: targetKind, targetRootPath: targetRoot.standardizedFileURL.path,
                                       snapshots: snapshots)
            let backupURL = backupDirectory.appendingPathComponent("patch-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(backup).write(to: backupURL, options: .atomic)
            return backupURL
        } catch {
            restore(snapshots, under: targetRoot)
            throw error
        }
    }

    static func rollbackLatest(in backupDirectory: URL, targetRoot: URL, targetKind: String) throws -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        guard let latest = files.filter({ $0.pathExtension.lowercased() == "json" }).sorted(by: {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
            ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }).first else { throw ATPatchError.invalidManifest("Chưa có snapshot để khôi phục.") }
        let backup = try JSONDecoder().decode(ATPatchBackup.self, from: Data(contentsOf: latest))
        guard backup.schemaVersion == 1, backup.targetKind == targetKind,
              backup.targetRootPath == targetRoot.standardizedFileURL.path else { throw ATPatchError.targetUnavailable }
        // Refuse to overwrite edits made after patch application.
        for snapshot in backup.snapshots {
            let target = try safeTarget(snapshot.path, under: targetRoot)
            let existsNow = FileManager.default.fileExists(atPath: target.path)
            if let expected = snapshot.appliedDigest {
                guard existsNow, digest(try Data(contentsOf: target)) == expected else {
                    throw ATPatchError.invalidManifest("Tệp đã thay đổi sau khi áp dụng: \(snapshot.path). Không rollback để tránh mất dữ liệu.")
                }
            } else if existsNow {
                throw ATPatchError.invalidManifest("Đích đã được tạo hoặc thay đổi sau khi áp dụng: \(snapshot.path). Không rollback.")
            }
        }
        restore(backup.snapshots, under: targetRoot)
        try FileManager.default.removeItem(at: latest)
        return backup.patchName
    }

    private static func safeTarget(_ relativePath: String, under root: URL) throws -> URL {
        guard !relativePath.isEmpty, relativePath.utf8.count <= 1024,
              !relativePath.hasPrefix("/"), !relativePath.contains("\\"),
              !relativePath.contains("\0") else { throw ATPatchError.unsafePath(relativePath) }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ATPatchError.unsafePath(relativePath)
        }
        let target = components.reduce(root) { $0.appendingPathComponent(String($1)) }.standardizedFileURL
        let prefix = root.standardizedFileURL.path + "/"
        guard target.path.hasPrefix(prefix) else { throw ATPatchError.unsafePath(relativePath) }
        return target
    }

    private static func rejectSymlinkAncestors(of target: URL, under root: URL) throws {
        var current = root.standardizedFileURL
        let relative = target.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
        for component in relative.split(separator: "/") {
            current.appendPathComponent(String(component))
            if FileManager.default.fileExists(atPath: current.path) {
                let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
                if values.isSymbolicLink == true { throw ATPatchError.unsupportedObject(current.path) }
            }
        }
    }

    private static func execute(_ operation: ATPatchOperation, at target: URL) throws {
        let manager = FileManager.default
        switch operation.action {
        case "write", "replace":
            guard let encoded = operation.contentBase64, let data = Data(base64Encoded: encoded),
                  data.count <= 20 * 1024 * 1024 else { throw ATPatchError.invalidPayload(operation.path) }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .atomic)
        case "delete":
            if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
        case "mergeJSON", "mergePlist":
            guard let encoded = operation.contentBase64, let patchData = Data(base64Encoded: encoded),
                  patchData.count <= 5 * 1024 * 1024 else { throw ATPatchError.invalidPayload(operation.path) }
            let targetExists = manager.fileExists(atPath: target.path)
            let baseObject: Any
            let patchObject: Any
            if operation.action == "mergeJSON" {
                baseObject = targetExists ? try JSONSerialization.jsonObject(with: Data(contentsOf: target)) : [String: Any]()
                patchObject = try JSONSerialization.jsonObject(with: patchData)
            } else {
                baseObject = targetExists ? try PropertyListSerialization.propertyList(from: Data(contentsOf: target), options: [], format: nil) : [String: Any]()
                patchObject = try PropertyListSerialization.propertyList(from: patchData, options: [], format: nil)
            }
            guard let base = baseObject as? [String: Any], let patch = patchObject as? [String: Any] else {
                throw ATPatchError.invalidPayload(operation.path)
            }
            let merged = merge(base, with: patch)
            let output: Data
            if operation.action == "mergeJSON" {
                output = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])
            } else {
                output = try PropertyListSerialization.data(fromPropertyList: merged, format: .xml, options: 0)
            }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.write(to: target, options: .atomic)
        default:
            throw ATPatchError.invalidManifest("Action không hỗ trợ: \(operation.action)")
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func merge(_ base: [String: Any], with patch: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in patch {
            if let incoming = value as? [String: Any], let current = result[key] as? [String: Any] {
                result[key] = merge(current, with: incoming)
            } else { result[key] = value }
        }
        return result
    }

    private static func restore(_ snapshots: [ATPatchSnapshot], under root: URL) {
        for snapshot in snapshots.reversed() {
            guard let target = try? safeTarget(snapshot.path, under: root) else { continue }
            if snapshot.existed, let encoded = snapshot.contentBase64, let data = Data(base64Encoded: encoded) {
                try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: target, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: target)
            }
        }
    }
}

struct PatchEngineView: View {
    @State private var manifestURL: URL?
    @State private var importing = false
    @State private var confirmingApply = false
    @State private var confirmingRollback = false
    @State private var targetKind = "Documents"
    @State private var message: String?
    @State private var lastBackup: String?
    private let groupID = "group.com.atmobiledt.ATFileManager"
    private var targetRoot: URL? {
        targetKind == "Documents"
            ? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }
    private var backupDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("PatchBackups", isDirectory: true)
    }

    var body: some View {
        Form {
            Section {
                Label("Patch Engine", systemImage: "wrench.and.screwdriver.fill").font(.headline)
                Text("Áp dụng gói JSON có kiểm soát lên Documents hoặc App Group được cấp entitlement. Mỗi lần chạy tạo snapshot để rollback.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Gói patch") {
                Button { importing = true } label: { Label("Chọn manifest JSON", systemImage: "doc.badge.plus") }
                if let manifestURL { LabeledContent("Đã chọn", value: manifestURL.lastPathComponent) }
                Text("Schema v1; hỗ trợ write, replace, delete, mergeJSON và mergePlist. Nội dung được nhúng dưới dạng Base64.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Section("Vùng đích") {
                Picker("Áp dụng vào", selection: $targetKind) {
                    Text("Documents").tag("Documents")
                    Text("App Group").tag("App Group")
                }
                if targetKind == "App Group" && targetRoot == nil {
                    Label("App Group chưa được iOS cấp cho ứng dụng.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.caption)
                }
                Text(targetRoot?.path ?? "Không khả dụng").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Section("Thực thi") {
                Button { confirmingApply = true } label: { Label("Kiểm tra và áp dụng patch", systemImage: "play.fill") }
                    .disabled(manifestURL == nil || targetRoot == nil)
                Button(role: .destructive) { confirmingRollback = true } label: {
                    Label("Rollback bản gần nhất", systemImage: "arrow.uturn.backward")
                }
                .disabled(!FileManager.default.fileExists(atPath: backupDirectory.path))
                if let lastBackup { Text("Backup gần nhất: \(lastBackup)").font(.caption).foregroundStyle(.secondary) }
            }
            Section("Giới hạn") {
                Text("Không có quyền truy cập workspace của ứng dụng khác. Không hỗ trợ kernel exploit, sandbox escape, symlink traversal hoặc ghi ngoài vùng đích.")
                Text("App Group cần được cấp cho cả ứng dụng và đối tác trong provisioning profile cùng Team ID.")
            }
        }
        .navigationTitle("Patch Engine")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): manifestURL = urls.first
            case .failure(let error): message = error.localizedDescription
            }
        }
        .confirmationDialog("Áp dụng patch vào \(targetKind)?", isPresented: $confirmingApply, titleVisibility: .visible) {
            Button("Áp dụng và tạo backup") { applyPatch() }
            Button("Hủy", role: .cancel) {}
        } message: { Text("Các tệp đích có thể được tạo, thay thế, hợp nhất hoặc xóa. Có thể rollback bằng snapshot vừa tạo.") }
        .confirmationDialog("Khôi phục snapshot gần nhất?", isPresented: $confirmingRollback, titleVisibility: .visible) {
            Button("Rollback", role: .destructive) { rollback() }
            Button("Hủy", role: .cancel) {}
        } message: { Text("Chỉ khôi phục nếu chọn đúng vùng đích đã dùng khi áp dụng patch.") }
        .alert("Patch Engine", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Đóng", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func applyPatch() {
        guard let manifestURL, let targetRoot else { message = "Không có vùng đích khả dụng."; return }
        do {
            let backup = try ATPatchEngine.apply(manifestURL: manifestURL, targetRoot: targetRoot,
                                                 targetKind: targetKind, backupDirectory: backupDirectory)
            lastBackup = backup.lastPathComponent
            message = "Đã áp dụng patch thành công. Snapshot: \(backup.lastPathComponent)"
        } catch {
            message = "Patch thất bại; engine đã rollback các thay đổi có snapshot.\n\(error.localizedDescription)"
        }
    }

    private func rollback() {
        guard let targetRoot else { message = "Không có vùng đích khả dụng."; return }
        do {
            let name = try ATPatchEngine.rollbackLatest(in: backupDirectory, targetRoot: targetRoot, targetKind: targetKind)
            message = "Đã rollback patch: \(name)"
        } catch { message = error.localizedDescription }
    }
}


// Adapted from YangJiiii/3105 ThreeOneOSFive/helpers/FileManagerService.swift.
// Copyright and GPL-3.0 attribution are recorded in THIRD_PARTY_NOTICES.md.
// The transfer implementation is limited to user-authorized Documents/App Group roots.
private enum AT3105FileTransfer {
    enum TransferError: LocalizedError {
        case invalidName, missingSource, invalidDestination, symbolicLink, recursiveDestination, transferFailed
        var errorDescription: String? {
            switch self {
            case .invalidName: return "Tên tệp không hợp lệ."
            case .missingSource: return "Không tìm thấy tệp nguồn."
            case .invalidDestination: return "Vùng đích không khả dụng."
            case .symbolicLink: return "Không hỗ trợ symbolic link."
            case .recursiveDestination: return "Không thể sao chép thư mục vào chính nó."
            case .transferFailed: return "Không thể hoàn tất thao tác tệp."
            }
        }
    }

    static func validatedName(_ rawName: String) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw TransferError.invalidName
        }
        guard name.lengthOfBytes(using: .utf8) <= 255 else { throw TransferError.invalidName }
        return name
    }

    static func transferItem(at sourceURL: URL, into destinationDirectory: URL, move: Bool) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { throw TransferError.missingSource }
        var sourceValues = try sourceURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard sourceValues.isSymbolicLink != true else { throw TransferError.symbolicLink }
        let destinationValues = try destinationDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard destinationValues.isDirectory == true, destinationValues.isSymbolicLink != true else {
            throw TransferError.invalidDestination
        }
        try validateNoSymbolicLinks(in: sourceURL)
        if sourceValues.isDirectory == true {
            let sourcePath = sourceURL.standardizedFileURL.path + "/"
            let destinationPath = destinationDirectory.standardizedFileURL.path + "/"
            guard destinationDirectory.standardizedFileURL != sourceURL.standardizedFileURL,
                  !destinationPath.hasPrefix(sourcePath) else { throw TransferError.recursiveDestination }
        }

        let requested = destinationDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: sourceValues.isDirectory == true)
        let destination = fm.fileExists(atPath: requested.path) ? uniqueDestination(for: requested, isDirectory: sourceValues.isDirectory == true) : requested
        do {
            if move {
                do {
                    try fm.moveItem(at: sourceURL, to: destination)
                } catch {
                    try copySafely(sourceURL, to: destination)
                    try fm.removeItem(at: sourceURL)
                }
            } else {
                try copySafely(sourceURL, to: destination)
            }
            return destination
        } catch { throw TransferError.transferFailed }
    }

    private static func validateNoSymbolicLinks(in source: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
            throw TransferError.missingSource
        }
        let values = try source.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink != true else { throw TransferError.symbolicLink }
        guard isDirectory.boolValue else { return }
        guard let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else {
            throw TransferError.missingSource
        }
        while let item = enumerator.nextObject() as? URL {
            let itemValues = try item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if itemValues.isSymbolicLink == true { throw TransferError.symbolicLink }
        }
    }

    private static func uniqueDestination(for requested: URL, isDirectory: Bool) -> URL {
        let fm = FileManager.default
        let ext = isDirectory ? "" : requested.pathExtension
        let base = ext.isEmpty ? requested.lastPathComponent : requested.deletingPathExtension().lastPathComponent
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let candidate = requested.deletingLastPathComponent().appendingPathComponent(name, isDirectory: isDirectory)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    private static func copySafely(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".atfm-copy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: source, to: staging)
        try fm.moveItem(at: staging, to: destination)
    }
}
