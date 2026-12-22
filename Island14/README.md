# Island14

Tweak cho iPhone tai thỏ chạy iOS 16 đã bật Dynamic Island bằng VisibleIsland (làm
cho XS Max, roothide Dopamine).

- Island hẹp lại như iPhone 18 Pro (khoảng 94 pt thay vì 125 pt); nhạc, hẹn giờ
  trên island cũng gọn theo.
- Chạm vào island thì nó phồng ra kèm rung nhẹ, thả tay thì nảy về.
- Island đang hiện nhạc, hẹn giờ, quay màn hình… thì giờ dạt sang trái, sóng, Wi-Fi,
  pin dạt sang phải cùng một khoảng (khoảng 8 pt); giữ tay trên island thì dạt thêm
  chút. Chỉ khi island sắp đè lên icon thì sóng, Wi-Fi mới ép sát vào nhau hoặc ẩn.
- Island bung ra thì icon trôi nhẹ ra hai bên rồi mờ đi, thu lại thì hiện lại.
- Island đang đổi hình, bị vuốt hay đang chuyển app thì icon không chạy theo, để
  không bị giật hay tung.
- Quay màn hình chỉ hiện trên island: đồng hồ không còn viên đỏ (muốn dừng quay thì
  dùng Trung tâm điều khiển).
- Cỡ giờ và icon giữ nguyên như gốc. Vị trí island vẫn chỉnh trong VisibleIsland.

## Tải và cài

[Tải com.vetcuongje.island14_1.5_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_1.5_iphoneos-arm64e.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài và respring. App đang mở thì tắt đi
mở lại.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo.

## Lưu ý

- Chưa được chạy thử trên máy thật.
- Hiện 3 hoạt động cùng lúc như iPhone 18 Pro thì iOS 16 không làm được.
- App nằm trong danh sách đen của RootHide sẽ không có hiệu ứng.
- Nên tắt "Giảm chuyển động" (Trợ năng) để island bung ra mượt như máy thật.

## Build

GitHub Actions (`.github/workflows/island14.yml`) build trên Linux cho arm64 và
arm64e rồi commit file `.deb` vào `dist/`: clang của Swift (Apple) để biên dịch,
ld64 và SDK iOS 16.5 của theos để liên kết.
