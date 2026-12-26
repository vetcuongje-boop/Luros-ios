# Island14

Dynamic Island cho iPhone tai thỏ chạy iOS 16 đến 18, jailbreak rootless hoặc
RootHide. Không cần cài VisibleIsland.

| Máy | iOS | Jailbreak rootless |
| --- | --- | --- |
| iPhone X | 16 | Dopamine, palera1n |
| XS, XS Max, XR, 11, 11 Pro, 11 Pro Max | 16 – 18.7.1 | Dopamine |
| 12, 13, 14 (mọi cỡ) | 16 – 17.3.1 | Dopamine |

Mới thử trên máy thật một máy: XS Max, iOS 16.3, RootHide (bản 2.1). Bản rootless và
iOS 17/18 chưa được thử.

## Island

- Island được bật **đúng cách VisibleIsland làm**: lúc cài, gói ghi
  `ArtworkDeviceSubType = 2556` (iPhone 14 Pro) vào MobileGestalt, respring là có
  island thật của iOS. Không còn giả màn hình bằng hook lúc chạy như bản 2.0.
- Để mặc định, island trông như VisibleIsland: nằm ở chỗ gốc của iPhone 14 Pro,
  phần trên khuất sau tai thỏ. Vì máy được coi là 14 Pro nên app và các chỗ khác
  cũng theo 14 Pro, giống hệt khi dùng VisibleIsland.
- Gỡ Island14 (Sileo) thì gói ghi lại giá trị gốc của máy, respring là hết island.
  Trước khi xoá jailbreak nhớ gỡ Island14, không thì island vẫn còn.
- Không cần VisibleIsland nữa. Nếu vẫn cài cả hai thì khi gỡ Island14, island được
  giữ lại cho VisibleIsland.

## Cài đặt → Island14

Trên cùng là hình xem trước tai thỏ và island theo cài đặt đang chọn. Đổi gì có tác
dụng ngay; riêng bật/tắt island và độ rộng thì cần **Respring** (có nút trong trang).

| Mục | Làm gì |
| --- | --- |
| Dynamic Island | Bật/tắt island (ghi MobileGestalt như công tắc của VisibleIsland) |
| Độ rộng, Kích thước | Độ rộng island lúc không có gì (mặc định 75%); phóng to/thu nhỏ cả island |
| Độ mờ, Màu island, Bỏ viền | Độ đậm, màu nền và viền của island |
| Xuống dưới tai thỏ | Island hiện trọn bên dưới tai thỏ (như Fix Island Position) |
| Lệch ngang, Lệch dọc | Dời island từng chút |
| Ẩn khi không có gì, Ẩn khi xoay ngang | Giấu island khi trống/xoay ngang (mặc định bật, không còn công tắc) |
| Viền cầu vồng, Màu viền | Viền chạy quanh island, bám theo hoạt ảnh của island; cầu vồng/neon/lửa/biển/màu tự chọn |
| Giữ viền khi island trống, Demo trên island thật | Island trống vẫn hiện cùng viền; demo phồng ra và chạy viền vài giây |
| Chạm thì phồng ra, Rung khi chạm, Icon né island | Luôn bật (không còn công tắc) |
| Liquid Glass | Hiệu ứng chất lỏng gộp/tách của iOS trên island, luôn bật (không còn công tắc) |
| Đèn pin kiểu iOS 18 | Luôn bật: island phồng ra với icon đèn phát sáng + thanh trượt dọc chỉnh sáng (theo trải nghiệm của Flashlight18 — ba31k) |
| Pin yếu, Chấm mic/camera, Viền trắng | Luôn bật: bảng pin yếu trên island, chấm cam/xanh ngay dưới tai thỏ, mic có vòng trắng |
| Banner xuống dưới, lệch | Đưa thông báo xuống dưới tai thỏ (như Fix Notification Banner) |
| Thanh trạng thái iOS 27 | Icon pin/sóng/wifi như iPhone 18: sóng cột chấm, wifi cung bo tròn, pin viên thuốc có số %; luôn bật, không công tắc |
| Respring, Đặt lại mặc định, Chép báo cáo lỗi | |

## Trên island

- **Đèn pin** kiểu iOS 18 (làm theo trải nghiệm của Flashlight18 — ba31k): bật
  đèn pin (Trung tâm điều khiển, màn khoá) thì island dài ra kèm icon đèn phát
  sáng và % sáng (đang có nhạc, hẹn giờ... thì thành một chấm tròn bên cạnh).
  Chạm hoặc giữ vào đó để mở bảng đèn pin: icon sáng dần theo mức đèn, thanh
  trượt dọc bên phải chỉnh sáng liên tục, nút tắt; để yên 6 giây thì tự thu lại.
- **Pin yếu**: iOS tự hiện trên island nếu có; không thì tweak hiện bảng pin yếu kèm
  nút bật Chế độ nguồn điện thấp (thay cho hộp thoại, chỉ khi máy đang mở khoá, cầm
  dọc).
- **Chấm mic/camera**: chấm của iOS bị tai thỏ che, nên tweak vẽ thêm một chấm ngay
  dưới tai thỏ; dùng mic thì có vòng trắng.
- **Face ID**: island làm iOS tìm file animation ổ khoá của máy có island, máy này
  có thể không có; khi đó tweak dùng file gần giống nhất.

## Thanh trạng thái iOS 27

- **Pin**: viên thuốc bo tròn hoàn toàn như iPhone 18, số % luôn nằm trong
  pin, ruột chạy lò xo tới mức thật với mép thẳng đứng giữa phần đầy và
  phần trống; đang sạc thì tia sét thay số % và nhấp nháy nhẹ, Tiết kiệm pin
  thì ruột vàng, pin yếu (≤20%) thì đỏ.
- **Né island**: island tách vòng tròn cho hoạt động thứ hai (ghi màn hình +
  nhạc...) thì icon sóng né cả vòng tròn, không chỉ pill chính.
- **Sóng, Wifi**: sóng là 4 cột chấm tròn với vạch capsule cao dần, wifi là
  3 cung dày bo tròn đầu; phần chưa đạt mờ đi; đổi mức thì icon nảy lò xo
  nhẹ. Đọc không được mức nào thì giữ nguyên icon của iOS.

## Hiệu ứng

- Island hẹp lại như iPhone 18 Pro (khoảng 94 pt thay vì 125 pt, chỉnh được trong
  Cài đặt); nhạc, hẹn giờ trên island cũng gọn theo.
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

- **RootHide**: [com.vetcuongje.island14_3.0.1_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_3.0.1_iphoneos-arm64e.deb)
- **Rootless** (Dopamine thường): [com.vetcuongje.island14_3.0.1_iphoneos-arm64.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_3.0.1_iphoneos-arm64.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài (cài đè lên 2.1 được, Sileo tự cài thêm
PreferenceLoader nếu thiếu). Trong log cài phải có dòng
`ArtworkDeviceSubType = 2556` (hoặc `island đã bật sẵn`), rồi respring.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo. Muốn quay lại bản cũ thì gỡ rồi cài 2.1:
[RootHide](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64e.deb),
[rootless](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64.deb).

## Nhờ anh em test

Bản 2.1 đã chạy trên một máy thật (cài có island, gỡ hết island). Phần mới của 3.0
**chưa được thử trên máy thật**. Cài xong thử giúp:

1. Respring có lên được không (vào safe mode thì gỡ, respring rồi báo lại).
2. Cài đặt → Island14 có hiện và mở được không.
3. Bật đèn pin ở Trung tâm điều khiển: island có hiện, chạm vào có chỉnh sáng được
   không.
4. Ghi âm (Ghi âm, Camera quay video): chấm dưới tai thỏ có hiện không, mic có vòng
   trắng không; có bị hai chấm không.
5. Mở khoá bằng Face ID: ổ khoá có animation không.
6. Phát YouTube (hoặc video) rồi vuốt về Màn hình chính: còn vệt đen không.
7. Chạm, giữ rồi kéo island: có phồng, rung và icon né theo không.

Lỗi gì thì gửi kèm ảnh/video, và báo cáo: Cài đặt → Island14 → **Chép báo cáo lỗi**
(hoặc file `/var/mobile/Documents/Island14.txt`, mở bằng Filza), tên máy, phiên bản
iOS, jailbreak. Nếu safe mode thì gửi thêm crash log SpringBoard (Cài đặt → Quyền
riêng tư & Bảo mật → Phân tích & Cải tiến → Dữ liệu phân tích).

## Lưu ý

- Nếu SpringBoard khởi động hai lần liền mà chưa được 20 giây đã tắt, phần mới của
  3.0 tự tắt (island và hiệu ứng chạm vẫn chạy) để tránh văng lặp; bật lại trong
  Cài đặt → Island14.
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
SpringBoard và app, trang cài đặt `Island14Prefs`, và công cụ `island14-gestalt` mà
script cài/gỡ chạy bằng quyền root để bật/tắt island.
