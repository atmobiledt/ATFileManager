# AT File Manager

Ứng dụng SwiftUI quản lý tệp iOS theo mô hình Advanced Hybrid / Authorized Storage.

## Tính năng
- Duyệt, nhập, tạo thư mục, tìm kiếm, đổi tên, xóa có xác nhận và chia sẻ.
- Xem trước PLIST, JSON, TXT, Markdown, CSV và LOG.
- Phân tích dung lượng vùng Documents và thư mục người dùng chọn qua Files.
- App Group Explorer chỉ liệt kê identifier được khai báo trong ứng dụng và container mà iOS thực sự cấp.
- System Inspector hiển thị phiên bản iOS, thiết bị, kiến trúc, dấu hiệu môi trường và báo cáo chẩn đoán.
- Certificate Center: nhập `.p12` bên ngoài qua Files, xác thực mật khẩu, lưu file PKCS#12 trong Keychain với thuộc tính chỉ dùng trên thiết bị; không lưu mật khẩu.
- Provisioning Profile Inspector: đọc metadata `.mobileprovision` nhúng (Name, UUID, Team ID, hạn dùng, App Groups) để kiểm tra cấu hình.
- AltStore/SideStore handoff: chọn IPA từ Files và chia sẻ qua iOS Share Sheet; App Group Explorer xác minh các shared container được iOS cấp.
- Hybrid mode: dùng API iOS công khai; các chức năng phụ thuộc quyền được kiểm tra tại thời điểm chạy và tự chuyển sang trạng thái không khả dụng khi iOS từ chối.
- Quyền truy cập theo nguồn: sandbox riêng, thư mục Files do người dùng chọn, và App Group được ký entitlement.

## Định danh và cấu hình
- Bundle ID: `com.atmobiledt.ATFileManager` (giữ nguyên).
- App Group riêng: `group.com.atmobiledt.ATFileManager`.
- App Group AltStore Classic theo Team ID ký: `group.com.rileytestut.AltStore.<TEAM_ID>`.
- App Group SideStore theo Team ID ký: `group.com.SideStore.SideStore.<TEAM_ID>`.
- Entitlements và Info.plist dùng biến build `$(DEVELOPMENT_TEAM)` để tạo đúng hậu tố Team ID khi build có signing team. IPA unsigned không có Team ID nên không thể xác nhận quyền shared group trước khi được ký.
- App Group Explorer chỉ mở container nếu identifier chính xác có trong entitlement thực tế và iOS trả về URL hợp lệ.
- Version: 1.4.0 (build 6).
- Minimum iOS: 16.0.

**Yêu cầu trước khi cài:** App Group riêng `group.com.atmobiledt.ATFileManager` phải được đăng ký và cấp trong provisioning profile. Hai App Group AltStore/SideStore phải có hậu tố Team ID của tài khoản dùng để ký IPA. Build bằng Xcode cần chọn đúng Development Team để biến `$(DEVELOPMENT_TEAM)` được thay thế. Với IPA được AltStore/SideStore ký lại, bộ ký phải giữ/cấp đúng hai identifier có hậu tố Team ID tương ứng trong entitlement của app và provisioning profile. Ứng dụng không tự thêm entitlement, không giả lập quyền và không thể truy cập group thuộc Team ID khác. Nếu không được cấp quyền, giao diện hiển thị trạng thái không khả dụng và các tính năng Documents/Files vẫn hoạt động.

## Chứng chỉ và AltStore
- Màn hình **Chứng chỉ** nhận file `.p12` và mật khẩu, xác thực bằng Security framework, sau đó lưu blob PKCS#12 trong Keychain với `WhenUnlockedThisDeviceOnly`. Mật khẩu nhập không được lưu. Chỉ nhập chứng chỉ từ nguồn tin cậy; nếu muốn thay chứng chỉ đã lưu, nhập file mới.
- File `.mobileprovision` được đọc metadata từ plist nhúng; ứng dụng không cài profile vào hệ thống và không tự thêm entitlement.
- Chọn `.ipa` rồi dùng Share Sheet để chuyển sang AltStore/SideStore nếu ứng dụng đích xuất hiện trong danh sách chia sẻ. Người dùng vẫn xác nhận thao tác trong ứng dụng đích.
- Việc lưu chứng chỉ trong ATFileManager không biến iOS thành môi trường ký ứng dụng: ATFileManager không có API công khai để điều khiển AltStore, cài IPA im lặng hoặc ký thay AltStore. AltStore/SideStore tiếp tục thực hiện signing và installation.

## Build
Mở `ATFileManager.xcodeproj`, chọn scheme `ATFileManager`, build cho iOS. GitHub Actions kiểm tra cú pháp Swift, plist/entitlement, build iOS và đóng gói IPA unsigned. IPA unsigned cần được ký bằng tài khoản Apple Developer/AltStore/Sideloadly trước khi cài.

## Giới hạn bảo mật iOS
Ứng dụng không khai thác sandbox, không truy cập container riêng của ứng dụng khác, không tự liệt kê dữ liệu mọi ứng dụng, không nâng quyền root, không bỏ qua Activation Lock và không giả mạo pairing record. AirLift, worse_query và bad_query chỉ là tài liệu tham chiếu nghiên cứu; mã khai thác không được đưa vào ứng dụng.
