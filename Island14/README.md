# Island14

Tweak cho iPhone tai thỏ chạy iOS 16 đã bật Dynamic Island bằng VisibleIsland (làm
cho XS Max, roothide Dopamine).

- Chạm vào Dynamic Island (lúc trống hay đang hiện nhạc, hẹn giờ…) thì nó phồng
  ra kèm rung nhẹ, thả tay thì nảy về, như iPhone 14 Pro.
- Chạm vào island thì giờ, sóng, Wi-Fi, pin dạt ra hai bên, thả tay thì về.
- Có nhạc (YouTube…) hay hẹn giờ trên island thì chúng tự né theo độ rộng thật
  của island để không bị đè. Khi không đủ chỗ (ví dụ có hai thứ cùng lúc) thì
  sóng, Wi-Fi tạm ẩn như iPhone 14 Pro.
- Island bung ra thì chúng bay ra khỏi màn hình rồi mờ đi, thu lại thì bay về.
- Thanh trạng thái nháy mờ khi island đổi hình (ví dụ thoát YouTube đang phát),
  cả ở màn hình chính lẫn trong app.
- Cỡ giờ và icon, viên đỏ khi quay màn hình giữ nguyên như gốc.
- Vị trí và cỡ island vẫn chỉnh trong VisibleIsland. Muốn island ngắn hơn thì bật
  Scale → Use Custom Scale (ví dụ 0.9), cả island sẽ nhỏ lại theo.

## Tải và cài

[Tải com.vetcuongje.island14_1.3_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.3_iphoneos-arm64e.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài và respring. App đang mở thì tắt đi
mở lại.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo.

## Lưu ý

- Chưa được chạy thử trên máy thật.
- App nằm trong danh sách đen của RootHide sẽ không có hiệu ứng.
- Nên tắt "Giảm chuyển động" (Trợ năng) để island bung ra mượt như máy thật.

## Build

GitHub Actions (`.github/workflows/island14.yml`) build trên Linux cho arm64 và
arm64e rồi commit file `.deb` vào `dist/`: clang của Swift (Apple) để biên dịch,
ld64 và SDK iOS 16.5 của theos để liên kết.
