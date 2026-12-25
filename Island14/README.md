# Island14

Dynamic Island cho iPhone tai thỏ chạy iOS 16 đến 18, jailbreak rootless hoặc
RootHide, thử nghiệm cả iPhone 8/8 Plus. Không cần cài VisibleIsland.

| Máy | iOS | Jailbreak rootless |
| --- | --- | --- |
| iPhone X | 16 | Dopamine, palera1n |
| XS, XS Max, XR, 11, 11 Pro, 11 Pro Max | 16 – 18.7.1 | Dopamine |
| 12, 13, 14 (mọi cỡ) | 16 – 17.3.1 | Dopamine |
| 8, 8 Plus (thử nghiệm) | 16 | Dopamine, palera1n |

Mới thử trên máy thật: XS Max, iOS 16.3, RootHide (tới bản 3.2). Bản rootless,
iOS 17/18, iPhone 8/8 Plus và những sửa mới của 3.3 chưa được thử.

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
- **iPhone 8/8 Plus**: nếu trước đó máy đang bật cử chỉ kiểu iPhone X (một công cụ
  khác đã ghi `2436`), tweak vẫn giữ cử chỉ đó ở cả SpringBoard và app; gỡ ra thì
  trả lại `2436`.

## Cài đặt → Island14

Trên cùng là hình xem trước tai thỏ và island theo cài đặt đang chọn. Đổi gì có tác
dụng ngay; riêng bật/tắt island và độ rộng thì cần **Respring** (có nút trong trang).

| Mục | Làm gì |
| --- | --- |
| Dynamic Island | Bật/tắt island (ghi MobileGestalt như công tắc của VisibleIsland) |
| Độ rộng, Kích thước | Độ rộng island lúc không có gì (mặc định 76%, bằng island iPhone 18 Pro); phóng to/thu nhỏ cả island |
| Độ mờ, Màu island, Bỏ viền | Độ đậm, màu nền và viền của island |
| Xuống dưới tai thỏ | Island hiện trọn bên dưới tai thỏ (như Fix Island Position) |
| Lệch ngang, Lệch dọc | Dời island từng chút |
| Ẩn khi không có gì, Ẩn khi xoay ngang | Giấu island (cả hai mặc định bật) |
| Viền cầu vồng | Viền bảy màu chạy quanh island, ngay ngoài mép (mặc định bật) |
| Màu viền | Cầu vồng, Neon, Lửa, Biển, hoặc một màu tự chọn |
| Giữ viền khi island trống | Island trống vẫn hiện cùng viền, kể cả khi bật "Ẩn khi không có gì" (mặc định tắt) |
| Demo trên hình xem trước, Demo trên island thật | Island phồng ra ba nhịp, viền chạy vài giây |
| Cắm sạc, Gạt im lặng | iOS hiện đúng island của nó như thật, pin và chuông giữ nguyên; không gọi được thì chạy demo viền |
| Face ID | Quét Face ID thật, iOS hiện trên island; không mở khoá hay lưu gì (chỉ có trên máy Face ID) |
| Chạm thì phồng ra, Rung khi chạm, Icon né island, Hiệu ứng mờ | Bật/tắt các hiệu ứng bên dưới |
| TikTok @lvc38_ | Mở trang TikTok của tác giả |
| Banner xuống dưới, lệch | Đưa thông báo xuống dưới tai thỏ (như Fix Notification Banner) |
| Respring, Đặt lại mặc định, Chép báo cáo lỗi | |

## Luôn bật, không có công tắc

- **Hiệu ứng chất lỏng của iOS bị tắt**: trên máy tai thỏ nó ra vệt đen nhoè khi
  island tách/gộp.
- **Màn che thứ hai bị bỏ**: iOS vẽ thêm một màn đen che cảm biến trong một cửa sổ
  riêng; trên màn hình bị thu phóng (như XS Max) nó lệch xuống thành cục đen dưới
  island, mà máy tai thỏ không có cảm biến nào ở đó để che.
- **Chấm mic/camera**: chấm của iOS bị tai thỏ che, nên tweak vẽ thêm một chấm
  ngay dưới tai thỏ; dùng mic thì có vòng trắng.
- **Face ID**: island làm iOS tìm file animation ổ khoá của máy có island, máy này
  có thể không có; khi đó tweak dùng file gần giống nhất.

## Hiệu ứng

- Island hẹp lại như iPhone 18 Pro (khoảng 95 pt thay vì 125 pt, chỉnh được trong
  Cài đặt); nhạc, hẹn giờ trên island cũng gọn theo.
- Island sạc pin của iOS không bố trí chỗ cho máy tai thỏ (số phần trăm chui xuống
  dưới island); tweak chừa đủ chỗ.
- Viền cầu vồng nằm ngay trong các view của island nên chính hiệu ứng của iOS kéo nó
  đi: ôm sát mọi khối, cả khi đang đổi hình, tách đôi hay bị chạm.
- **Hiệu ứng mờ** (mặc định bật): island đổi hình hay đổi nội dung thì nội dung hiện từ
  mờ sang rõ như 14 Pro; icon, giờ, pin nào bị island che thì mờ rồi biến mất (island
  thu lại thì hiện lại).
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
  rộng (gạt Đổ chuông/Im lặng, cắm sạc...): icon tự dạt ra theo đúng bề rộng của island
  (đang giữ thì đo liên tục, tính cả phần iOS tự kéo giãn), vào sát mép hơn bình thường;
  vẫn thiếu chỗ thì sóng, Wi-Fi ép sát nhau rồi ẩn, cuối cùng mới đến pin, giờ. Tắt
  "Icon né island" thì icon đứng yên, cái nào bị che thì mờ đi (tắt cả "Hiệu ứng mờ"
  thì để nguyên như cũ).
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
- Trình quay màn hình của iOS chỉ hỏi "máy có island không" lúc khởi động; nếu lúc
  đó island chưa bật thì island quay mãi ở 00:00 và không gỡ. Tweak cho nó khởi
  động lại mỗi lần respring và lúc cài.
- Video đã lưu xong mà vòng quay còn kẹt trên island thì khoảng 10 giây sau tự gỡ
  (không nhận được báo đã lưu thì 30 giây sau khi dừng quay).
- Cỡ giờ và icon giữ nguyên như gốc.

## Bản 4.2: trong island sạch khi chỉnh độ mờ + chấm mic/camera đúng iPhone 14

Bỏ hẳn phần dựng lại hoạt ảnh theo video: Island14 để **iOS vẽ chính island của
nó** cho mọi tác vụ, và thêm hiệu ứng chuyển trạng thái giống iPhone 14 Pro lên
trên mọi thời điểm đổi trạng thái (công tắc **“Hiệu ứng iPhone 14”**, mặc định bật):

- **Né chuẩn như iPhone 14**: Island14 đo đúng *thân đen đang vẽ* của island
  (kể cả phần iOS chuyển ra sau container, độ rộng/cỡ/độ lệch mình chỉnh, và
  trạng thái mở rộng như sạc/im lặng/nhạc), rồi cho giờ, sóng, Wi-Fi, pin bám
  theo **từng khung hình** lúc island phồng/thu/tách đôi. Icon trượt né bằng lò
  xo, hơi co mờ lúc đi và nảy về, không bị đè lên. **Bỏ hoàn toàn rung khi
  thanh trạng thái bung/né**; rung chỉ còn khi bạn chạm vào island (nếu bật
  “Rung khi chạm”).
- **Giờ, sóng, Wi-Fi, pin né có lực như iPhone 14**: khi island phồng ra, đồng
  hồ trượt sát mép trái; sóng, Wi-Fi, pin ép khoảng cách rồi trượt sát mép phải,
  hơi co nhẹ và mờ đi trong lúc di chuyển, nảy lại khi về vị trí; chỉ co nhẹ mờ
  đi hẳn khi thực sự không còn chỗ. Icon luôn nằm trên khối island nên **không
  bao giờ bị đè lên**.
- **Chỉnh độ mờ sạch, không còn vạch kẻ**: khi đổi độ mờ/màu island, lớp gain
  map và các đường viền key line của iOS (nguyên nhân tạo những vạch kẻ bên
  trong khối island) được ẩn đi, chỉ còn một lớp tô màu đồng nhất; trả về 100%
  thì khôi phục nguyên bản.
- **Chấm tròn mic / camera đúng iPhone 14**: chấm xanh camera ở bên trái island
  (lệch −0,403 × chiều rộng island), chấm cam mic ở bên phải (+0,144 × chiều
  rộng), cùng nằm trên đường giữa theo chiều dọc, đường kính 8pt co theo cỡ
  island; bỏ viền trắng cũ và vị trí dưới tai thỏ, hiện đúng hai chấm riêng
  khi bật mic hoặc camera, nảy lên bằng lò xo như máy thật.
- **Viền cầu vồng** vẫn bám sát từng khung hình chuyển động của island thật,
  kể cả khi đổi màu hay giữ viền lúc island trống.
- Các demo gốc (Cắm sạc, Gạt im lặng, Face ID) và mọi tuỳ chỉnh cũ (độ rộng, cỡ,
  độ mờ, lệch vị trí, ẩn khi trống/xoay ngang, banner, rung…) đều giữ nguyên.

## Thêm repo Sileo (tự cập nhật)

Repo APT tổng hợp tên **lvc38** (nhiều tweak iOS) nằm trong thư mục `repo/` của chính repo này,
đã ký bằng khoá GPG (`InRelease`, `Release.gpg`, `public.asc`), có icon nguồn `CydiaIcon.png`
và `Icon:` cho từng gói. Muốn thêm tweak khác: đặt file `.deb` vào `repo/debs/` rồi chạy `python3 repo/generate.py repo/.private.key`.

1. Vào **Sileo → Sources (Nguồn) → +**, nhập:
   `https://vetcuongje-boop.github.io/Luros-ios/`
   (hoặc nếu chưa bật GitHub Pages: `https://raw.githubusercontent.com/vetcuongje-boop/Luros-ios/arena/9cf02755-luros-ios/repo`)
2. Bật GitHub Pages cho repo: **Settings → Pages → Build and deployment → Source: GitHub Actions**.
   Workflow `.github/workflows/sileo-repo.yml` sẽ tự đăng `repo/` lên địa chỉ trên.
3. Nếu Sileo hỏi khoá ký, nhập/import `repo/public.asc` (vân tay khoá
   `2975 09D6 9381 999A E3E4 9CCD C419 1ADC 3A38 DA75`), hoặc chọn tin cậy nguồn.
4. Trong Sileo → Nguồn sẽ hiện tên **lvc38**; vào **Kho** tìm **Island14** → Cài / Cập nhật; mỗi bản mới mình đẩy lên
   `Island14/dist/` sẽ được `repo/generate.py` đưa vào `Packages` tự động.

Để tự ký khi cập nhật repo trên GitHub: lưu nội dung `repo/.private.key` vào
Actions secret `ISLAND14_REPO_KEY` (không commit khoá riêng lên GitHub).

## Tải và cài

Chọn gói đúng với jailbreak đang dùng:

- **RootHide**: [com.vetcuongje.island14_4.2_iphoneos-arm64e.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/9cf02755-luros-ios/Island14/dist/com.vetcuongje.island14_4.2_iphoneos-arm64e.deb)
- **Rootless** (Dopamine thường, palera1n): [com.vetcuongje.island14_4.2_iphoneos-arm64.deb](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/9cf02755-luros-ios/Island14/dist/com.vetcuongje.island14_4.2_iphoneos-arm64.deb)

Mở link bằng Safari trên iPhone, tải xong thì mở file trong app Tệp, chọn chia sẻ
sang **Sileo** (hoặc mở bằng Filza) rồi cài (cài đè lên 2.1 được, Sileo tự cài thêm
PreferenceLoader nếu thiếu). Trong log cài phải có dòng
`ArtworkDeviceSubType = 2556` (hoặc `island đã bật sẵn`), rồi respring.

Gỡ: Sileo → Island14 → Gỡ → respring. Nếu SpringBoard crash vào safe mode thì gỡ
ngay trong Sileo. Muốn quay lại bản cũ thì gỡ rồi cài 2.1:
[RootHide](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64e.deb),
[rootless](https://github.com/vetcuongje-boop/Luros-ios/raw/refs/heads/arena/2ff97284-luros-ios/Island14/dist/com.vetcuongje.island14_2.1_iphoneos-arm64.deb).

## Nhờ anh em test

Bản 3.2 đã chạy trên một máy thật. Phần mới của 3.3 **chưa được thử trên máy
thật**. Cài xong (nên chọn userspace reboot) thử giúp:

1. Respring có lên được không (vào safe mode thì gỡ, respring rồi báo lại).
2. Viền có bám mượt khi island hiện ra, đổi hình, tách đôi, bị chạm hay kéo không; thử
   đổi **Màu viền**.
3. Bấm Cắm sạc, Gạt im lặng (hoặc cắm sạc, gạt thật): giờ, sóng, pin có dạt ra, cái
   bị che có mờ đi rồi hiện lại không.
4. Nội dung island có hiện từ mờ sang rõ không.
5. Bấm **Face ID**: island có hiện quét mặt không; không được thì gửi dòng báo lỗi.
6. iPhone 8/8 Plus: respring xong có island không, vuốt cử chỉ còn chạy không.

Lỗi gì thì gửi kèm ảnh/video, và báo cáo: Cài đặt → Island14 → **Chép báo cáo lỗi**
(hoặc file `/var/mobile/Documents/Island14.txt`, mở bằng Filza), tên máy, phiên bản
iOS, jailbreak. Nếu safe mode thì gửi thêm crash log SpringBoard (Cài đặt → Quyền
riêng tư & Bảo mật → Phân tích & Cải tiến → Dữ liệu phân tích).

## Lưu ý

- Nếu SpringBoard khởi động hai lần liền mà chưa được 20 giây đã tắt, phần mới từ
  3.0 tự tắt (island và hiệu ứng chạm vẫn chạy) để tránh văng lặp; bật lại trong
  Cài đặt → Island14.
- Các sửa cho quay màn hình viết theo mã iOS 17.6 và 18.2; với iOS 16 thì chưa xem
  được mã nên có thể chưa ăn. Vòng vẫn kẹt thì userspace reboot.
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
