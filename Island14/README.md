# Island14

Dynamic Island cho iPhone tai thỏ (X đến 14 / 14 Plus, 16e) chạy iOS 16 đến 18,
Dopamine roothide hoặc rootless. Không cần cài VisibleIsland.

## Island

- Island được bật **đúng cách VisibleIsland làm**: lúc cài, gói ghi
  `ArtworkDeviceSubType = 2556` (iPhone 14 Pro) vào MobileGestalt, respring là có
  island thật của iOS. Không còn giả màn hình bằng hook lúc chạy như bản 2.0.
- Island trông như VisibleIsland để mặc định: nằm ở chỗ gốc của iPhone 14 Pro, phần
  trên khuất sau tai thỏ. Vì máy được coi là 14 Pro nên app và các chỗ khác cũng
  theo 14 Pro, giống hệt khi dùng VisibleIsland.
- Gỡ Island14 (Sileo) thì gói ghi lại giá trị gốc của máy, respring là hết island.
  Trước khi xoá jailbreak nhớ gỡ Island14, không thì island vẫn còn.
- Cài thêm VisibleIsland để chỉnh vị trí, màu... cũng được; khi đó gỡ Island14
  vẫn giữ island.

## Hiệu ứng

- Island hẹp lại như iPhone 18 Pro (khoảng 94 pt thay vì 125 pt); nhạc, hẹn giờ trên
  island cũng gọn theo.
- Chạm vào island: rung một cái, island phồng ra (lần nào chạm cũng phồng), còn
  giờ, sóng, Wi-Fi, pin bật to lên một nhịp rồi về cỡ cũ. Thả tay thì island nảy về.
  Đang tách đôi mà chạm vào chấm tròn thì cả cụm chỉ phồng vừa như chạm phần lớn.
- Giữ rồi kéo island: island giãn theo ngón tay (kéo ngang tối đa khoảng 18 pt), icon
  nghiêng theo, có lực cản như dây chun (kéo càng xa càng nặng tay):
  - kéo sang phải: sóng, Wi-Fi, pin dạt ra theo trọn (tới sát mép màn hình thì dừng)
    và mờ dần, giờ đi theo chừng 1/3 và vẫn rõ;
  - kéo sang trái: ngược lại, giờ dạt ra và mờ dần, bên phải đi theo và vẫn rõ;
  - kéo xuống: hai bên dạt đều ra ngoài và mờ dần, như island sắp bung;
  - thả tay: icon nảy về, bên nào đang mờ thì mờ nhẹ trong lúc nảy.
- Có 1 hoạt động (nhạc, hẹn giờ...) thì hai bên nhích ra khoảng 3 pt, 2 hoạt động
  thì khoảng 5 pt. Lúc hoạt động vừa hiện hay tách đôi thì icon nảy thêm một nhịp và
  mờ nhẹ (lúc tách đôi nảy mạnh hơn, tránh chấm tròn bật ra).
- Icon không bao giờ bị island đè, kể cả khi island phồng, bị kéo hay hiện thông báo
  rộng (gạt Đổ chuông/Im lặng...): icon tự dạt ra theo đúng bề rộng của island (đang
  giữ thì đo liên tục, tính cả phần iOS tự kéo giãn), vào sát mép hơn bình thường;
  vẫn thiếu chỗ thì sóng, Wi-Fi ép sát nhau rồi ẩn, cuối cùng mới đến pin, giờ.
- Trung tâm điều khiển: thanh trạng thái biến hình như gốc, bản trong đó đặt icon đúng
  chỗ như bên ngoài nên đóng lại không bị giật; đóng xong icon mới cập nhật theo
  island.
- Island bung ra thì icon hai bên trượt hẳn ra khỏi màn hình và mờ đi, thu lại thì
  trượt vào.
- Đang chuyển app hay island đang đổi hình thì icon không chạy theo từng khung
  hình, để không bị giật.
- Quay màn hình chỉ hiện trên island: đồng hồ không còn viên đỏ.
- Mở island đang quay thì video vẫn quay tiếp, không còn tạm dừng. Đổi lại, island
  đang mở to sẽ lọt vào video (trông nó có thể vẫn như đang tạm dừng).
- Video đã lưu xong mà vòng quay còn kẹt trên island thì khoảng 10 giây sau tự gỡ
  (không nhận được báo đã lưu thì 30 giây sau khi dừng quay).
- Cỡ giờ và icon giữ nguyên như gốc.

## Tải và cài

Chọn gói đúng với jailbreak đang dùng:

- **RootHide**: [com.vetcuongje.island14_2.1_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64e.deb)
- **Rootless** (Dopamine thường): [com.vetcuongje.island14_2.1_iphoneos-arm64.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài. Trong log cài phải có dòng
`ArtworkDeviceSubType = 2556` (hoặc `island đã bật sẵn`), rồi respring.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo.

## Nhờ anh em test

Bản 2.1 đã chạy trên một máy thật: cài thì có island như VisibleIsland, gỡ thì
island tự tắt. Cài xong thử giúp:

1. Respring có lên được không (vào safe mode thì gỡ, respring rồi báo lại).
2. Bật hẹn giờ, mở nhạc rồi ra Màn hình chính: island có hiện không. Chưa có thì
   thử Userspace Reboot.
3. Chạm, giữ rồi kéo island: có phồng, rung và icon né theo không.
4. Quay màn hình (chưa hiện trên island thì Userspace Reboot rồi thử lại).

Lỗi gì thì gửi kèm ảnh/video, file `/var/mobile/Documents/Island14.txt` (mở bằng
Filza), các dòng `Island14:` trong log cài, tên máy, phiên bản iOS, jailbreak. Nếu
safe mode thì gửi thêm crash log SpringBoard (Cài đặt → Quyền riêng tư & Bảo mật →
Phân tích & Cải tiến → Dữ liệu phân tích).

## Lưu ý

- Hai sửa cho quay màn hình viết theo mã iOS 17.6 và 18.2; với iOS 16 thì chưa xem
  được mã nên có thể chưa ăn. Vòng vẫn kẹt thì khoá rồi mở máy.
- Hiện 3 hoạt động cùng lúc như iPhone 18 Pro thì iOS 16–18 không làm được.
- App nằm trong danh sách đen của RootHide sẽ không có hiệu ứng.
- Nên tắt "Giảm chuyển động" (Trợ năng) để island bung ra mượt như máy thật.
- Pill màu (cuộc gọi, hotspot...) ở đồng hồ vẫn như máy tai thỏ, chỉ viên đỏ quay
  màn hình được bỏ.

## Build

GitHub Actions (`.github/workflows/island14.yml`) build trên Linux rồi commit hai
file `.deb` (RootHide và rootless) vào `dist/`: clang của Swift (Apple) để biên dịch,
ld64 và SDK iOS 16.5 của theos để liên kết. Mỗi gói có dylib `Island14` cho
SpringBoard và app, và công cụ `island14-gestalt` mà script cài/gỡ chạy bằng quyền
root để bật/tắt island.
