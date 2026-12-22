# Island14

Tweak cho iPhone tai thỏ chạy iOS 16 đến 18 đã bật Dynamic Island bằng
VisibleIsland (làm cho XS Max, Dopamine roothide hoặc rootless).

- Island hẹp lại như iPhone 18 Pro (khoảng 94 pt thay vì 125 pt); nhạc, hẹn giờ
  trên island cũng gọn theo.
- Chạm vào island thì nó phồng ra kèm rung nhẹ, thả tay thì nảy về.
- Chỉ khi island tách làm hai (từ 2 hoạt động, ví dụ nhạc và hẹn giờ) thì giờ mới
  nhích sang trái, sóng, Wi-Fi, pin nhích sang phải một chút (khoảng 4 pt), mờ nhẹ
  lúc đang trượt rồi rõ lại. Một hoạt động thì icon đứng yên, trừ khi island sắp đè
  lên icon; lúc đó icon nhích vừa đủ, sóng, Wi-Fi ép sát vào nhau hoặc ẩn.
- Island bung ra thì icon trôi nhẹ ra hai bên rồi mờ đi, thu lại thì hiện lại.
- Island đang đổi hình, bị vuốt hay đang chuyển app thì icon không chạy theo, để
  không bị giật hay tung.
- Quay màn hình chỉ hiện trên island: đồng hồ không còn viên đỏ (muốn dừng quay thì
  dùng Trung tâm điều khiển).
- Cỡ giờ và icon giữ nguyên như gốc. Vị trí island vẫn chỉnh trong VisibleIsland.

## Tải và cài

Chọn gói đúng với jailbreak đang dùng:

- **RootHide**: [com.vetcuongje.island14_1.6_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.6_iphoneos-arm64e.deb)
- **Rootless** (Dopamine thường): [com.vetcuongje.island14_1.6_iphoneos-arm64.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.6_iphoneos-arm64.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài và respring. App đang mở thì tắt đi
mở lại.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo.

## Lưu ý

- Chưa được chạy thử trên máy thật.
- Hiện 3 hoạt động cùng lúc như iPhone 18 Pro thì iOS 16–18 không làm được.
- App nằm trong danh sách đen của RootHide sẽ không có hiệu ứng.
- Nên tắt "Giảm chuyển động" (Trợ năng) để island bung ra mượt như máy thật.

## Build

GitHub Actions (`.github/workflows/island14.yml`) build trên Linux cho arm64 và
arm64e rồi commit hai file `.deb` (RootHide và rootless) vào `dist/`: clang của Swift (Apple) để biên dịch,
ld64 và SDK iOS 16.5 của theos để liên kết.
