# PhotoVault iOS v3.0 (100% Native SwiftUI)

Ứng dụng iPhone viết hoàn toàn bằng **SwiftUI** (không dùng WebView), kết nối trực tiếp REST API của máy chủ **PhotoVault** (`app.py`).

## Tính năng đầy đủ
- **Ảnh**: Lưới ảnh nhóm theo ngày, tìm kiếm, lọc nâng cao (Ảnh/Video/Google Photos/Năm/Sắp xếp), chọn nhiều ảnh, tải lên thủ công bằng `PhotosPicker`.
- **Xem toàn màn hình**: Vuốt chuyển ảnh, phóng to/thu nhỏ, phát Video native (`AVPlayer`), Yêu thích, Chia sẻ link cho khách, Tải về iPhone, Xem & sửa Tên/Ghi chú, Xóa/Khôi phục.
- **Album**: Xem, tạo, đổi tên, xóa album và thêm ảnh vào album.
- **Tiện ích**: Yêu thích, Video, Thùng rác, Lọc tệp trùng (Tên/Dung lượng/SHA1 + xóa bản thừa), Quản lý liên kết chia sẻ, Thống kê ổ đĩa máy chủ.
- **Sao lưu tự động**: Theo dõi thư viện ảnh iPhone và tự động sao lưu chạy nền (`BGTaskScheduler`), chỉ sao lưu qua Wi-Fi, tùy chọn Video, thông báo iOS.
- **Cài đặt**: Tài khoản, đổi mật khẩu, quản lý người dùng (Admin), quyền thông báo.
