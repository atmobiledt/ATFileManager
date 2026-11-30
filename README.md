# AT File Manager

Ứng dụng SwiftUI quản lý tệp iOS theo mô hình Advanced Hybrid / Authorized Storage.

## Tính năng
- Duyệt, nhập, tạo thư mục, tìm kiếm, đổi tên, xóa có xác nhận và chia sẻ.
- Xem trước PLIST, JSON, TXT, Markdown, CSV và LOG.
- Phân tích dung lượng vùng Documents và thư mục người dùng chọn qua Files.
- App Group Explorer chỉ liệt kê identifier được khai báo trong ứng dụng và container mà iOS thực sự cấp.
- System Inspector hiển thị phiên bản iOS, thiết bị, kiến trúc, dấu hiệu môi trường và báo cáo chẩn đoán.
- Hybrid mode: dùng API iOS công khai; các chức năng phụ thuộc quyền được kiểm tra tại thời điểm chạy và tự chuyển sang trạng thái không khả dụng khi iOS từ chối.
- Quyền truy cập theo nguồn: sandbox riêng, thư mục Files do người dùng chọn, và App Group được ký entitlement.

## Định danh và cấu hình
- Bundle ID: `com.atmobiledt.ATFileManager` (giữ nguyên).
- App Group: `group.com.atmobiledt.ATFileManager`.
- Version: 1.4.0 (build 6).
- Minimum iOS: 16.0.

**Yêu cầu trước khi cài:** đăng ký App Group `group.com.atmobiledt.ATFileManager` trong Apple Developer account và bật capability cho App ID tương ứng. Provisioning profile phải chứa entitlement này. Nếu chưa đăng ký/cấp quyền, App Group Explorer sẽ báo container không khả dụng; ứng dụng vẫn chạy các tính năng Documents/Files.

## Build
Mở `ATFileManager.xcodeproj`, chọn scheme `ATFileManager`, build cho iOS. GitHub Actions kiểm tra cú pháp Swift, plist/entitlement, build iOS và đóng gói IPA unsigned. IPA unsigned cần được ký bằng tài khoản Apple Developer/AltStore/Sideloadly trước khi cài.

## Giới hạn bảo mật iOS
Ứng dụng không khai thác sandbox, không truy cập container riêng của ứng dụng khác, không tự liệt kê dữ liệu mọi ứng dụng, không nâng quyền root, không bỏ qua Activation Lock và không giả mạo pairing record. AirLift, worse_query và bad_query chỉ là tài liệu tham chiếu nghiên cứu; mã khai thác không được đưa vào ứng dụng.
