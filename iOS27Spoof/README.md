# iOS27Spoof (lvc38)

Giả số phiên bản iOS lên **27.0** trên thiết bị **iOS 16.3 (RootHide)** để App Store
cho tải và các app đòi iOS 17+ (Claude, Gemini, app AI…) không còn báo “yêu cầu iOS mới hơn”.

## Cài
Thêm nguồn `https://vetcuongje-boop.github.io/` vào Sileo → cài **iOS27Spoof** → Respring.

## Cấu hình
**Cài đặt → iOS27Spoof**: bật/tắt, chọn “Ngoại trừ app hệ thống” (mặc định bật),
đổi số phiên bản / kernel / build (mặc định `27.0` / `27.0.0` / `27A1`), nút **Áp dụng ngay**.
Sau khi đổi, đóng hẳn app rồi mở lại.

## Những gì được giả
- `sysctlbyname` / `sysctl`: `kern.osproductversion`, `kern.osrelease`, `kern.osversion`
- `UIDevice.systemVersion`, `NSProcessInfo` (version, versionString, isOperatingSystemAtLeastVersion:)
- MobileGestalt `ProductVersion`
- User-Agent `iOS/...` trong App Store / appstored
- Kiểm tra `MinimumOSVersion` trong installd lúc cài/tải

App Store và `installd` **luôn** được giả (nếu không thì không tải được app);
các app hệ thống khác (gồm Cài đặt → Giới thiệu) giữ số phiên bản thật.

## Giới hạn
Tweak chỉ đổi **số phiên bản được báo cáo**, không mang framework hay API của iOS 27
với iOS 16.3. App gọi trực tiếp API chỉ có từ iOS 17+ vẫn có thể crash; vì vậy
`#available` / `@available` được giữ nguyên trên phiên bản thật để app không đi vào
nhánh API không tồn tại. Gỡ tweak là trở lại số thật.

## Bản 1.1: chẩn đoán & UA App Store
- User-Agent trong App Store/appstored được đổi thành `iOS/99.0.0` (cách của AppStoreTroller) và chặn thêm `NSURLSessionConfiguration.HTTPAdditionalHeaders`.
- Filter nạp cả `Executables: *` lẫn `Bundles: com.apple.AppStore / com.apple.UIKit`.
- **Cài đặt → iOS27Spoof → Xem nhật ký chẩn đoán** → Sao chép để gửi cho người làm tweak khi App Store vẫn báo yêu cầu iOS mới.

## Bản 1.3: sửa filter libhooker + an toàn tiến trình hệ thống
- Filter dùng `Mode = Any` + `Executables: *` để libhooker nạp vào App Store, appstored, installd và app bên thứ ba (bản 1.2 thiếu `Mode = Any` nên chỉ nạp vào 4 tiến trình hệ thống).
- Constructor trả về ngay, **không cài hook nào** nếu tiến trình không nằm trong danh sách được phép → SpringBoard/daemon hệ thống không bị đụng tới.
- Thêm công tắc **Giả cho app bên thứ ba** để tắt riêng nếu có app bị văng.

## Bản 1.4: tải full trên App Store + chọn từng app được giả
- App Store / appstored / installd **luôn** được giả để tải bản đầy đủ mọi app, bất kể cài đặt từng app.
- **Cài đặt → iOS27Spoof** liệt kê toàn bộ app đã cài, **mặc định tất cả TẮT**; chỉ bật công tắc app nào cần giả iOS 27 sau khi cài.
- Có nút **Làm mới danh sách app** và **Xem nhật ký chẩn đoán**.

## Bản 1.5: sửa App Store (itunesstored + MIBundle) & Settings chọn app gọn hơn
- Thêm giả UA trong `itunesstored` (nơi App Store thật sự gửi yêu cầu tải) và hook `-[MIBundle minimumOSVersion]` trong installd theo cách của LowerInstall.
- Trang **Chọn app được giả** riêng: có icon app, ô tìm kiếm theo tên/bundle ID, nhóm theo A–Z, nút Bật/Tắt tất cả, mặc định tắt hết.

## Bản 1.6: nhật ký có mã phiên bản & tự xoay
- Mỗi dòng nhật ký bắt đầu bằng `v1.6`, file tự xoay khi quá 12 KB, có nút **Xoá nhật ký cũ**.
- Trang Settings hiện **phiên bản dylib đang nạp** để xác nhận máy đang chạy đúng bản vừa cài.
