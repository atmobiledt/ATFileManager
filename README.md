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
- App Group riêng: `group.com.atmobiledt.ATFileManager`.
- Bộ nhận diện tương thích AltStore Classic: `group.com.rileytestut.AltStore`.
- Bộ nhận diện tương thích SideStore: `group.com.SideStore.SideStore`.
- App Group Explorer phân loại hai nền tảng riêng biệt, nhưng chỉ mở container nếu identifier xuất hiện trong entitlement đã ký và iOS trả về URL hợp lệ.
- Version: 1.4.0 (build 6).
- Minimum iOS: 16.0.

**Yêu cầu trước khi cài:** App Group riêng `group.com.atmobiledt.ATFileManager` phải được đăng ký và cấp trong provisioning profile. Hai identifier AltStore/SideStore là các ứng viên nhận diện, không phải quyền được cấp mặc định. Chúng chỉ hoạt động nếu bộ ký của AltStore Classic hoặc SideStore đưa đúng identifier vào entitlement đã ký và provisioning profile cho phép. Ứng dụng không tự thêm entitlement, không giả lập quyền và không thể truy cập group thuộc Team ID khác. Nếu không được cấp quyền, giao diện hiển thị trạng thái không khả dụng và các tính năng Documents/Files vẫn hoạt động.

## Build
Mở `ATFileManager.xcodeproj`, chọn scheme `ATFileManager`, build cho iOS. GitHub Actions kiểm tra cú pháp Swift, plist/entitlement, build iOS và đóng gói IPA unsigned. IPA unsigned cần được ký bằng tài khoản Apple Developer/AltStore/Sideloadly trước khi cài.

## Giới hạn bảo mật iOS
Ứng dụng không khai thác sandbox, không truy cập container riêng của ứng dụng khác, không tự liệt kê dữ liệu mọi ứng dụng, không nâng quyền root, không bỏ qua Activation Lock và không giả mạo pairing record. AirLift, worse_query và bad_query chỉ là tài liệu tham chiếu nghiên cứu; mã khai thác không được đưa vào ứng dụng.
