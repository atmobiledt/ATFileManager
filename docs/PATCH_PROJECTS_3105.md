# Patch Project theo kiến trúc 3105

## Mô hình dữ liệu

Mỗi Patch Project chứa:
- UUID định danh project cục bộ, tên, tác giả, trạng thái riêng tư và thời điểm tạo/cập nhật.
- Danh sách Bundle ID và App Group ID ổn định.
- Danh sách thư mục đích và quy tắc payload thay thế (tên file, đường dẫn tương đối, dữ liệu).

Không lưu UUID container vì giá trị đó có thể thay đổi theo lần cài đặt hoặc thiết bị.

## Cấu trúc workspace

Workspace nằm trong Documents riêng của ATFileManager:

```text
Documents/
└── Patches/
    ├── .Library/
    │   └── <project-id>.atpatch
    └── <project-name>/
        ├── settings.json
        ├── .3105-project.plist
        ├── Application/
        │   └── com.example.app/
        │       └── Library/Preferences/config.plist
        └── AppGroup/
            └── group.com.example.shared/
                └── Library/config.json
```

Mỗi thư mục con trực tiếp dưới `Application` là Bundle ID; dưới `AppGroup` là App Group ID. Các file phía dưới được ánh xạ bằng đường dẫn tương đối. `settings.json` là nơi khai báo cấu hình dành cho người dùng và không phải payload đích.

## Vòng đời project

1. Tạo project trong tab Patch; ứng dụng tạo workspace và hai vùng Application/AppGroup.
2. Đặt file payload vào đúng cây thư mục và tạo thư mục identifier hợp lệ.
3. Chọn **Đồng bộ workspace** để quét file thường, tạo danh sách payload và cập nhật package trong thư viện.
4. Xuất package bằng Share Sheet hoặc nhập package đã có. Khi nhập, project được cấp UUID cục bộ mới và payload được bung vào workspace.
5. Xóa project sẽ xóa package và workspace tương ứng trong Documents của ATFileManager.

## Package và tương thích

ATFileManager hiện dùng envelope JSON `.atpatch` schema 1 để lưu Patch Project. Dữ liệu `Data` được mã hóa Base64 theo Codable. Đây là định dạng package của ATFileManager, **chưa tương thích nhị phân** với container `.3105` mã hóa/mật khẩu của dự án 3105.

Manifest JSON v1 cũ có thể nhập nếu tất cả thao tác là `write` hoặc `replace`; chúng được chuyển thành payload trong project gắn với Bundle ID của ATFileManager. Manifest có thao tác `delete` hoặc merge vẫn được giữ nguyên luồng dùng trong Patch Engine cũ, không tự chuyển đổi để tránh mất ngữ nghĩa.

## Giới hạn iOS

Workspace Patch Project là vùng soạn thảo trong Documents riêng của ATFileManager. Việc ánh xạ Bundle ID/App Group trong project không tự cấp quyền truy cập container riêng của ứng dụng khác. Thao tác áp dụng chỉ được thực hiện trên Documents riêng hoặc App Group mà iOS thực sự cấp cho ATFileManager. Không có sandbox escape, root hoặc truy cập trái phép.
