# PhotoVault iOS (Build IPA bằng VS Code + GitHub Actions)

Dự án ứng dụng iPhone cho máy chủ **PhotoVault** (`app.py` + `index.html`).

## Tính năng
- Kết nối trực tiếp máy chủ PhotoVault qua mạng LAN (`http://IP:5006`) hoặc tên miền HTTPS.
- Tự động kiểm tra kết nối `/api/me` trước khi lưu máy chủ.
- Lắc nhẹ iPhone bất cứ lúc nào để đổi địa chỉ máy chủ.
- Kéo xuống để làm mới (Pull-to-Refresh), giữ đăng nhập, xem video/ảnh toàn màn hình, chọn ảnh/video từ thư viện iPhone để tải lên.
- Hỗ trợ tải ảnh/video/ZIP về iPhone qua Share Sheet (Lưu vào Ảnh hoặc Tệp).

## Cách đóng gói ra file `.ipa` bằng VS Code (không cần máy Mac)
1. Giải nén thư mục `PhotoVault-iOS` và mở bằng **VS Code**.
2. Tạo một Repository mới trên GitHub (ví dụ `photovault-ios`).
3. Mở Terminal trong VS Code (`Ctrl + ~`) và chạy:
   ```bash
   git init
   git add .
   git commit -m "Init PhotoVault iOS"
   git branch -M main
   git remote add origin https://github.com/<TEN_GITHUB_CUA_BAN>/photovault-ios.git
   git push -u origin main
   ```
4. Vào trang GitHub Repository → tab **Actions** → đợi khoảng 2–3 phút để mục **Build PhotoVault IPA** chạy xong (dấu tích xanh).
5. Bấm vào lượt chạy vừa xong → kéo xuống mục **Artifacts** → tải **PhotoVault-IPA** về và giải nén lấy file `PhotoVault.ipa`.

## Cách cài file `.ipa` lên iPhone
- Dùng **Sideloadly** (Windows/Mac), **AltStore**, **SideStore**, hoặc **TrollStore** (nếu máy hỗ trợ) để cài `PhotoVault.ipa` vào iPhone.
