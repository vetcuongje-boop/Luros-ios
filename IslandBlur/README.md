# IslandBlur

Tweak nhỏ chạy **kèm VisibleIsland** trên iPhone tai thỏ (viết cho XS Max, iOS 16.3, RootHide). Khi đảo bung to, đồng hồ, sóng, Wi-Fi và pin sẽ mờ nhoè rồi ẩn đi như iPhone 14 Pro. Đảo thu lại thì hiện rõ lại.

Thư mục này không phải một phần của Luros. Nó chỉ tạm để ở đây, xoá hay chuyển đi đều được.

> Code đã compile thử với SDK iOS 16.5, nhưng **chưa chạy trên máy thật**.

## Cài bằng Luros

1. Tạo project mới từ template **Objective-C Tweak**:
   - Product Name: `IslandBlur`
   - Inject Into: `com.apple.springboard` và `com.apple.UIKit`
2. Thay toàn bộ `Sources/Tweak.m` bằng file [`Sources/Tweak.m`](Sources/Tweak.m) ở đây.
3. Trong `luros-project.json`, sửa `frameworks` thành `["Foundation", "UIKit", "QuartzCore"]`. Thiếu `QuartzCore` là link lỗi.
4. Build, cài, rồi respring.

## Thử

Bật nhạc hoặc hẹn giờ, rồi nhấn giữ đảo cho nó bung ra. Đồng hồ và pin phải mờ đi, thả ra thì hiện lại.

App nằm trong blacklist của RootHide sẽ không có hiệu ứng.

## Chỉnh

Ở đầu `Tweak.m`:

- `IBBlurRadius`: độ nhoè (mặc định 10)
- `IBDuration`: thời gian hiệu ứng, tính bằng giây (mặc định 0.3)

## Gỡ

Gỡ package trong Sileo rồi respring. Tweak này không sửa file hệ thống nào.

Nếu thanh trạng thái **biến mất không hiện lại**, gỡ nó ra và gửi log có chữ `IslandBlur` (xem bằng mục log của Luros).
