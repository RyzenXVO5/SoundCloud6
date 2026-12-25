# SoundCloud6 — Ứng dụng nghe nhạc SoundCloud cho iPhone 4s (iOS 6.1.3 Jailbreak)

Ứng dụng Objective-C thuần được thiết kế riêng cho **iPhone 4s (màn hình 3.5" 320×480 Retina, CPU armv7)** chạy **iOS 6.1.3 đã Jailbreak**. Không yêu cầu đăng nhập tài khoản SoundCloud.

---

## Tính năng chính

1. **Nghe nhạc từ luồng SoundCloud (Không cần đăng nhập)**
   - Tìm kiếm bài hát, nghệ sĩ trực tiếp trên SoundCloud.
   - Nút **Dán Link** hỗ trợ mở trực tiếp link bài hát, link playlist/set hoặc link rút gọn `on.soundcloud.com`.
   - Gợi ý thể loại nhanh (Lofi Chill, V-Pop, Acoustic, EDM, Piano, Rap Việt, Jazz), danh sách Thịnh hành & Lịch sử nghe gần đây.

2. **Đầy đủ chức năng ứng dụng nghe nhạc cơ bản**
   - Phát / Tạm dừng, Chuyển bài trước / tiếp theo, Thanh tua nhạc (`UISlider`), Thanh âm lượng phần cứng (`MPVolumeView` + AirPlay).
   - Chế độ **Lặp lại** (Tắt / Lặp danh sách / Lặp 1 bài) và **Phát ngẫu nhiên (Shuffle)**.
   - **Hàng đợi phát nhạc (Up Next)** & **Hẹn giờ tắt nhạc (Sleep Timer 15/30/45/60 phút)**.
   - Thanh **Mini-Player** gắn gọn phía trên TabBar để vừa tìm nhạc vừa nghe.
   - **Chạy nền (Background Audio)** + tự động tạm dừng khi rút tai nghe hoặc có cuộc gọi.

3. **Yêu thích bài hát lưu cục bộ (Offline Favorites)**
   - Lưu danh sách yêu thích ngay trên máy (`Documents/favorites.json`), **không cần đăng nhập**.
   - Tự động lưu kèm ảnh thumbnail bài hát yêu thích vào bộ nhớ máy để hiển thị tức thì cho lần mở sau.
   - Tự động làm mới đường dẫn luồng SoundCloud khi bấm phát lại bài yêu thích (không bị lỗi hết hạn link).
   - Hỗ trợ **Phát tất cả**, **Trộn phát**, lọc tìm nhanh, kéo sắp xếp thứ tự và vuốt để xoá.

4. **Hiển thị Thumbnail bài hát đầy đủ (kể cả Màn hình khoá)**
   - Hiển thị thumbnail trong danh sách, thanh Mini-Player, màn hình Đang phát và **Màn hình khoá iOS 6 (`MPNowPlayingInfoCenter` + `MPMediaItemArtwork`)**.
   - Điều khiển Play / Pause / Next / Previous trực tiếp từ màn hình khoá, thanh đa nhiệm iOS 6 và nút bấm tai nghe EarPods.

---

## Tại sao có thêm máy chủ Proxy (`server/sc_relay.py`)?

iOS 6.1.3 phát hành năm 2013 nên bộ giao thức SSL/TLS gốc đã cũ và thường bị Cloudflare / `api-v2.soundcloud.com` / `sndcdn.com` từ chối kết nối HTTPS hiện đại.

Ứng dụng hỗ trợ **2 chế độ** trong tab **Cài đặt**:
- **Chế độ Proxy (Khuyên dùng — ổn định 100%)**: Chạy tệp `server/sc_relay.py` (chỉ cần Python 3, **không cần cài thêm thư viện ngoài**) trên máy tính Windows/Mac/Raspberry Pi cùng mạng Wi-Fi. Máy chủ sẽ lo toàn bộ HTTPS TLS 1.3, tự lấy `client_id`, chuyển ảnh thumbnail và luồng MP3/HLS (có hỗ trợ `Range` để tua mượt) về iPhone 4s qua HTTP.
- **Chế độ Trực tiếp (Direct HTTPS)**: Kết nối thẳng từ iPhone 4s tới SoundCloud API v2 và tự động trích xuất `client_id` (yêu cầu iPhone 4s đã cài thêm chứng chỉ gốc mới như DigiCert / ISRG Root X1).

### Cách chạy Relay Server (Windows / macOS / Linux)
```bash
python3 server/sc_relay.py --port 8086
```
Sau khi chạy, terminal sẽ in ra địa chỉ LAN (ví dụ `http://192.168.1.100:8086`).
Trên iPhone 4s: mở **SoundCloud6 → Cài đặt → Bật "Dùng Máy chủ Proxy" → nhập địa chỉ trên → Kiểm tra kết nối ngay**.

---

## Cách biên dịch thành `.ipa` và `.deb` cho iPhone 4s (iOS 6.1.3)

### Cách 1: Dùng GitHub Actions (Không cần máy Mac!)
1. Tạo một repository mới trên GitHub và đẩy toàn bộ thư mục `SoundCloud6` này lên nhánh `main`.
2. Vào tab **Actions** trên GitHub → workflow **Build SoundCloud6 for iOS 6.1.3 (armv7)** sẽ tự động biên dịch bằng Theos (`armv7`, deployment target `iOS 6.0`).
3. Tải file kết quả trong mục **Artifacts** (`SoundCloud6-iOS6.ipa` và `com.classic.soundcloud6_1.0.0_iphoneos-arm.deb`).

### Cách 2: Biên dịch bằng Theos (Linux / WSL / macOS)
Yêu cầu đã cài [Theos](https://theos.dev) kèm `iPhoneOS6.1.sdk` (hoặc `iPhoneOS8.4.sdk` / `9.3.sdk` hỗ trợ `armv7`):
```bash
chmod +x build_ipa.sh
./build_ipa.sh
```
File `.ipa` và `.deb` sẽ xuất ra trong thư mục `dist/`.

### Cách 3: Biên dịch bằng Xcode (macOS cũ có hỗ trợ armv7)
Mở `SoundCloud6.xcodeproj` bằng Xcode (Xcode 4.6 – 10.x có SDK hỗ trợ `armv7`), chọn target `SoundCloud6` và Build/Archive.

---

## Cách cài đặt lên iPhone 4s (iOS 6.1.3 đã Jailbreak)

- **Cài bằng `.ipa` (Khuyên dùng)**:
  1. Trên iPhone 4s, mở **Cydia** cài **AppSync Unified** (từ nguồn `cydia.akemi.ai` hoặc nguồn lưu trữ iOS 6 tương thích).
  2. Dùng **3uTools**, **iFunBox**, hoặc **AppInst** cài file `SoundCloud6-iOS6.ipa`.
- **Cài bằng `.deb`**:
  1. Chép file `.deb` vào iPhone 4s (qua SSH/WinSCP/iFunBox).
  2. Cài bằng **iFile / Filza** hoặc chạy lệnh SSH:
     ```bash
     dpkg -i com.classic.soundcloud6_1.0.0_iphoneos-arm.deb
     uicache
     ```
