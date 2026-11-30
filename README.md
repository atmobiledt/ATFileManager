# AT File Manager

Ứng dụng SwiftUI quản lý tệp trong vùng Documents riêng trên iOS.

## Chức năng
- Nhập nhiều tệp/thư mục từ ứng dụng Files.
- Tạo thư mục, duyệt thư mục con và tìm kiếm theo tên.
- Đổi tên, xóa có xác nhận và chia sẻ tệp.
- Xem trước PLIST, JSON, TXT, Markdown, CSV và LOG.
- Giữ nguyên tệp gốc khi nhập; tự đổi tên nếu bị trùng.

## Build
Mở `ATFileManager.xcodeproj` bằng Xcode, chọn scheme `ATFileManager`, sau đó build cho iOS.
Bundle ID: `com.atmobiledt.ATFileManager` (được giữ nguyên).

Workflow GitHub Actions tạo IPA unsigned. IPA cần được AltStore/Sideloadly ký bằng Apple ID trước khi cài đặt.

## Giới hạn iOS
Ứng dụng chỉ quản lý dữ liệu được người dùng nhập vào vùng Documents riêng; không truy cập container riêng của ứng dụng khác, không bỏ qua Activation Lock và không giả mạo pairing record.
