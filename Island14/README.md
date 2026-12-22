# Island14

Tweak cho iPhone tai thỏ chạy iOS 16 đến 18 đã bật Dynamic Island bằng
VisibleIsland (làm cho XS Max, Dopamine roothide hoặc rootless).

- Island hẹp lại như iPhone 18 Pro (khoảng 94 pt thay vì 125 pt); nhạc, hẹn giờ
  trên island cũng gọn theo.
- Chạm vào island: rung một cái, island phồng ra, còn giờ, sóng, Wi-Fi, pin bật to
  lên một nhịp rồi về cỡ cũ. Thả tay thì island nảy về.
- Giữ rồi kéo island: island giãn theo ngón tay và mép island đẩy icon, có lực cản
  như dây chun (kéo càng xa càng nặng tay):
  - kéo sang phải: sóng, Wi-Fi, pin bị đẩy ra (tối đa khoảng 10 pt), giờ đi theo
    chừng 1/3, như cả hàng nghiêng theo ngón tay;
  - kéo sang trái: ngược lại, giờ bị đẩy, bên phải đi theo;
  - kéo xuống: hai bên dạt đều ra ngoài và mờ dần, như island sắp bung;
  - thả tay: icon nảy về, mờ nhẹ trong lúc nảy.
- Có 1 hoạt động (nhạc, hẹn giờ...) thì hai bên nhích ra khoảng 3 pt, 2 hoạt động
  thì khoảng 5 pt. Lúc hoạt động vừa hiện hay tách đôi thì icon nảy thêm một nhịp và
  mờ nhẹ. Island sắp đè lên icon thì icon nhích thêm vừa đủ, sóng, Wi-Fi ép sát vào
  nhau hoặc ẩn.
- Island bung ra thì icon hai bên trượt hẳn ra khỏi màn hình và mờ đi, thu lại thì
  trượt vào.
- Đang chuyển app hay island đang đổi hình thì icon không chạy theo từng khung
  hình, để không bị giật.
- Quay màn hình chỉ hiện trên island: đồng hồ không còn viên đỏ (muốn dừng quay thì
  dùng Trung tâm điều khiển).
- Cỡ giờ và icon giữ nguyên như gốc. Vị trí island vẫn chỉnh trong VisibleIsland.

## Tải và cài

Chọn gói đúng với jailbreak đang dùng:

- **RootHide**: [com.vetcuongje.island14_1.7_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.7_iphoneos-arm64e.deb)
- **Rootless** (Dopamine thường): [com.vetcuongje.island14_1.7_iphoneos-arm64.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.7_iphoneos-arm64.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài và respring. App đang mở thì tắt đi
mở lại.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo.

## Lưu ý

- Bản 1.7 chưa được chạy thử trên máy thật.
- Hiện 3 hoạt động cùng lúc như iPhone 18 Pro thì iOS 16–18 không làm được.
- App nằm trong danh sách đen của RootHide sẽ không có hiệu ứng.
- Nên tắt "Giảm chuyển động" (Trợ năng) để island bung ra mượt như máy thật.

## Build

GitHub Actions (`.github/workflows/island14.yml`) build trên Linux cho arm64 và
arm64e rồi commit hai file `.deb` (RootHide và rootless) vào `dist/`: clang của Swift (Apple) để biên dịch,
ld64 và SDK iOS 16.5 của theos để liên kết.
