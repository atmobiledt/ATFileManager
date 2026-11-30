# AT File Manager

ATFileManager là ứng dụng SwiftUI quản lý tệp iOS theo mô hình Advanced Hybrid / Authorized Storage.

## Tính năng

- Duyệt, nhập nhiều tệp, tạo thư mục, tìm kiếm, đổi tên, xóa có xác nhận và chia sẻ.
- Xem trước PLIST, JSON, TXT, Markdown, CSV và LOG.
- Phân tích dung lượng Documents và các thư mục Files do người dùng chọn.
- App Group Explorer chỉ kiểm tra identifier được khai báo trong ứng dụng và container mà iOS thực sự cấp.
- System Inspector hiển thị thông tin thiết bị/iOS và chẩn đoán môi trường.
- Certificate Center: nhập .p12 / .pfx, xác thực danh tính cùng private key bằng Security framework, lưu payload mã hóa và mật khẩu trong Keychain với WhenUnlockedThisDeviceOnly.
- Tự phát hiện handoff chứng chỉ được xuất từ AltStore Classic qua App Group dùng chung; mật khẩu một lần được điền sẵn nhưng người dùng vẫn xác nhận trước khi nhập.
- Manual fallback: chọn P12 từ Files hoặc mở tệp P12 qua iOS document handoff.
- Provisioning Profile Inspector: đọc Name, UUID, Team ID, hạn dùng và App Groups từ .mobileprovision.
- IPA handoff: chọn IPA và chia sẻ qua iOS Share Sheet sang AltStore/SideStore.

## Định danh và cấu hình

- Bundle ID: com.atmobiledt.ATFileManager (giữ nguyên).
- Version: 1.4.0 (build 6).
- Minimum iOS: 16.0.
- App Group dùng chung với fork AltStore Classic: group.com.atmobiledt.ATFileManager.

Yêu cầu cho handoff tự động: đăng ký App Group group.com.atmobiledt.ATFileManager trong Apple Developer account và cấp cùng identifier đó cho App ID của ATFileManager và App ID của AltStore fork. Hai ứng dụng phải được ký bằng cùng Team ID, và provisioning profile của cả hai phải chứa App Group này. Nếu thiếu quyền hoặc khác Team ID, iOS không cấp shared container; hãy dùng luồng chia sẻ P12 thủ công.

## Build và kiểm tra

Mở ATFileManager.xcodeproj, chọn scheme ATFileManager, build cho iOS. GitHub Actions đã xác nhận:
- Build iOS Simulator thành công.
- Archive iOS unsigned thành công.
- Đóng gói IPA và kiểm tra ZIP thành công.
- Bundle ID trong IPA khớp com.atmobiledt.ATFileManager.

Artifact hiện tại là unsigned IPA. Cần ký bằng provisioning profile hợp lệ trước khi cài trên iPhone.

## Giới hạn bảo mật iOS

- iOS không cung cấp API công khai để liệt kê toàn bộ sandbox riêng của mọi ứng dụng hoặc đọc Keychain riêng của AltStore.
- ATFileManager chỉ truy cập Documents riêng, vị trí Files do người dùng chọn và App Group được cấp trong entitlement/provisioning profile.
- Nhập chứng chỉ không tự cấp entitlement, không tự ký/cài ứng dụng và không điều khiển AltStore. AltStore vẫn chịu trách nhiệm ký và cài IPA.
- Không khai thác sandbox, không nâng quyền root, không bỏ qua Activation Lock và không giả mạo pairing record.

## 3105-style Patch Project architecture

The Patch tab now follows the 3105 project/workspace organization:
- Patch Project records with stable project identity, author metadata, Bundle ID mappings, directory declarations and replacement payload rules.
- Workspace layout: `Patches/<project name>/<Bundle ID>/...`; App Group folders use their `group.*` identifier directly, matching upstream 3105.
- Workspace synchronization scans only the project workspace, rejects symbolic links and validates identifiers and relative paths.
- Local Patch Project Library with native encrypted `.3105` package import/export (AES-GCM, SHA-256, optional PBKDF2 password protection) and automatic workspace materialization on import.
- Legacy manifest v1 import for write/replace operations; unsupported legacy actions remain available through the original Patch Engine rather than being silently discarded.
- The package codec uses the 3105 `3105PATCH\0` binary Property List envelope, schema v1-v3, AES-GCM authenticated encryption, SHA-256 payload digests and PBKDF2-HMAC-SHA256 password wrapping. Existing `.atpatch` JSON packages remain importable for migration.

## Advanced File Workspace and Patch Engine

The first phase adds:
- Documents and entitled App Group workspace switching.
- Hidden-file visibility, search, persistent favorites, metadata inspection and multi-file import.
- Copy/move between the app's own Documents and its authorized App Group, with symbolic-link rejection and collision-safe staging.
- Legacy JSON patch manifest schema v1 with write, replace, delete, recursive JSON merge and recursive plist merge.
- Per-file snapshots, SHA-256 post-apply verification and guarded rollback that refuses to overwrite files changed after patching.

See [Patch Manifest documentation](docs/PATCH_MANIFEST.md) and [third-party notices](THIRD_PARTY_NOTICES.md).

## Licensing

ATFileManager incorporates selected adapted file-transfer logic from [YangJiiii/3105](https://github.com/YangJiiii/3105), licensed under GPL-3.0. The repository is therefore distributed under GPL-3.0; see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The 3105 exploit, sandbox-escape, anti-detection and privileged container-access components are not included.
