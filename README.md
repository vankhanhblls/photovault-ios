# PhotoVault iOS v2.0

Ứng dụng iPhone chuyên nghiệp cho máy chủ **PhotoVault** (`app.py` + `index.html`).

## Tính năng v2.0
- **3 Tab chuẩn iOS**: Thư viện, Sao lưu tự động, Cài đặt.
- **Tự động sao lưu ảnh & video từ iPhone**: Theo dõi thư viện ảnh thời gian thực (`PHPhotoLibraryChangeObserver`) và chạy nền (`BGTaskScheduler`).
- **Tùy chọn thông minh**: Chỉ sao lưu qua Wi-Fi, bật/tắt sao lưu Video, tự động bỏ qua ảnh trùng (SHA1).
- **Thông báo iOS**: Báo ngay khi sao lưu xong, khi tải tệp xong hoặc khi cần đăng nhập lại.
- **Bảo mật Keychain**: Lưu tài khoản sao lưu nền an toàn trong Apple Keychain, đồng bộ User-Agent với máy chủ Flask.
