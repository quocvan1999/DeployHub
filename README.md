# DeployHub

Ứng dụng macOS quản lý các App Service trên Azure: duyệt, tải lên, sửa và đồng bộ tệp trên thư mục `wwwroot` qua Kudu VFS. Giao diện kiểu FileZilla, có khung máy cục bộ để kéo thả hai chiều.

## Yêu cầu

- macOS 26 trở lên.
- Thông tin xác thực publish profile của App Service (lưu trong Keychain của máy bạn).

## Cài đặt

1. Tải `DeployHub-<phiên bản>.zip` ở trang [Releases](https://github.com/quocvan1999/DeployHub/releases/latest).
2. Giải nén và kéo **DeployHub** vào thư mục **Applications**.
3. Lần mở đầu tiên, macOS có thể chặn vì app chưa được Apple công chứng:
   - Mở **Cài đặt hệ thống → Quyền riêng tư và bảo mật**, kéo xuống mục bảo mật và bấm **Vẫn mở** (Open Anyway) cho DeployHub.
   - Hoặc bấm chuột phải vào app, chọn **Mở**, rồi xác nhận.
4. Khi mở app, macOS sẽ hỏi quyền truy cập **Desktop, Documents, Downloads** và **Keychain**. Đây là các quyền cần để chọn tệp tải lên và lưu thông tin kết nối. Bạn có thể đổi lại trong **Cài đặt hệ thống → Quyền riêng tư và bảo mật**.

## Cập nhật

DeployHub tự kiểm tra bản mới mỗi ngày. Để kiểm tra thủ công, vào menu **DeployHub → Kiểm tra cập nhật…**. Khi có bản mới, bấm **Install Update** để tải và cài; app sẽ tự khởi động lại.

## Cách dùng nhanh

- **Chọn kết nối** ở thanh bên để mở cây wwwroot. Chỉ một kết nối mở tại một thời điểm.
- **Thay đổi là nháp.** Tải lên, tạo thư mục, xoá và sửa tệp văn bản đều chỉ lưu tạm, chưa ghi lên server. Màu cho biết trạng thái: xanh là Mới, cam là Đã sửa, đỏ gạch ngang là Sẽ xoá.
- **Đồng bộ** (nút trên thanh công cụ) để ghi toàn bộ nháp lên App Service. **Huỷ thay đổi** để bỏ hết nháp.
- **Khung máy cục bộ** (nút Máy cục bộ): kéo tệp qua lại giữa máy và server. Kéo trong máy là di chuyển, kéo từ server ra máy là tải về. Trùng tên sẽ hỏi bạn: Thay thế, Giữ cả hai hoặc Bỏ qua.
- **Nén thành .zip** và **Chuyển vào Thùng rác** có trong menu chuột phải ở khung máy.
- **Tìm theo đường dẫn**: gõ đường dẫn (hỗ trợ `~`) vào ô tìm kiếm ở đầu khung máy rồi nhấn Enter.

## Xây dựng từ mã nguồn

```bash
./scripts/build-app.sh       # tạo build/DeployHub.app
```

Phát hành bản mới (dành cho người duy trì dự án):

```bash
./scripts/release.sh 0.1.2 3  # số phiên bản, số build
```

## Bảo mật

Thông tin kết nối và khoá ký cập nhật được lưu trong Keychain trên máy. Repo không chứa khoá riêng hay thông tin đăng nhập nào.
