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
