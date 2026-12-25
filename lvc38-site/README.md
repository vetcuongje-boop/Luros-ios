# https://vetcuongje-boop.github.io/

Nguồn APT/Sileo tổng hợp **lvc38** (nhiều tweak iOS; hiện có Island14 4.2). Copy toàn bộ file trong thư mục này lên gốc
của repo `vetcuongje-boop.github.io` (bỏ qua file README.md này nếu muốn).

Cấu trúc cần có ở gốc repo:
- `CydiaIcon.png` (icon nguồn)
- `Packages`, `Packages.gz`
- `Release`, `Release.gpg`, `InRelease`
- `public.key`, `public.asc`, `pubkey.gpg`
- `debs/com.vetcuongje.island14_4.2_iphoneos-arm64.deb`
- `debs/com.vetcuongje.island14_4.2_iphoneos-arm64e.deb`

Sau khi đẩy lên nhánh `main`, vào Settings → Pages → Source: Deploy from a branch →
`main` / `/ (root)` → Save. Địa chỉ nguồn trong Sileo: `https://vetcuongje-boop.github.io/`
