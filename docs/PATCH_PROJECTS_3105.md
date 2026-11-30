# Patch Project theo kiến trúc 3105

## Mô hình dữ liệu

Mỗi Patch Project chứa:
- UUID định danh project cục bộ, tên, tác giả, trạng thái riêng tư và thời điểm tạo/cập nhật.
- Danh sách Bundle ID và App Group ID ổn định.
- Danh sách thư mục đích và quy tắc payload thay thế (tên file, đường dẫn tương đối, dữ liệu).

Không lưu UUID container vì giá trị đó có thể thay đổi theo lần cài đặt hoặc thiết bị.

## Cấu trúc workspace

Workspace nằm trong Documents riêng của ATFileManager; package library được lưu tách biệt trong Application Support:

```text
Documents/
└── Patches/
    └── <project-name>/
        ├── .3105-project.plist
        ├── com.example.app/
        │   └── Library/Preferences/config.plist
        └── group.com.example.shared/
            └── Library/config.json

Application Support/
└── PatchProjects/
    └── <project-id>.3105
```

Mỗi thư mục con trực tiếp dưới workspace là Bundle ID hoặc App Group ID (nhận biết bằng tiền tố `group.`). Các file phía dưới được ánh xạ bằng đường dẫn tương đối.

## Vòng đời project

1. Tạo project trong tab Patch; ứng dụng tạo workspace và thư mục Bundle ID/App Group.
2. Đặt file payload vào đúng cây thư mục và tạo thư mục identifier hợp lệ.
3. Chọn **Đồng bộ workspace** để quét file thường, tạo danh sách payload và cập nhật package trong thư viện.
4. Xuất package bằng Share Sheet hoặc nhập package đã có. Khi nhập, giữ nguyên project UUID để đảm bảo xác thực AES-GCM và ánh xạ package; nếu ID đã tồn tại, ứng dụng từ chối ghi đè.
5. Xóa project sẽ xóa package và workspace tương ứng trong Documents của ATFileManager.

## Package và tương thích

ATFileManager sử dụng codec package tương thích `.3105`: magic `3105PATCH\0`, binary Property List envelope, schema v1-v3, AES-GCM, SHA-256 digest và PBKDF2-HMAC-SHA256 (100.000–1.000.000 vòng; mặc định 250.000) để bọc content key bằng mật khẩu. Package `.atpatch` JSON cũ vẫn được nhận để di trú. Khóa giải mã của package được mở bằng mật khẩu được lưu trong Keychain, không lưu mật khẩu thô.

Manifest JSON v1 cũ có thể nhập nếu tất cả thao tác là `write` hoặc `replace`; chúng được chuyển thành payload trong project gắn với Bundle ID của ATFileManager. Manifest có thao tác `delete` hoặc merge vẫn được giữ nguyên luồng dùng trong Patch Engine cũ, không tự chuyển đổi để tránh mất ngữ nghĩa.

## Giới hạn iOS

Workspace Patch Project là vùng soạn thảo trong Documents riêng của ATFileManager. Việc ánh xạ Bundle ID/App Group trong project không tự cấp quyền truy cập container riêng của ứng dụng khác. Thao tác áp dụng chỉ được thực hiện trên Documents riêng hoặc App Group mà iOS thực sự cấp cho ATFileManager. Không có sandbox escape, root hoặc truy cập trái phép.
