<div dir="rtl">

# Pani Mesh v1.4.1

رفع مشکل اتصال روی نسخه ویندوز و برندینگ کامل نسخه ویندوز با نام و آیکون **Pani Mesh**.

## تغییرات این نسخه
- **رفع باگ اتصال روی ویندوز (MASQUE Auto-SNI):** فعال‌سازی تست خودکار SNI (`masque.probeSni` و `masque.cancelSniProbe`) روی هسته ویندوز (`WindowsUtility` / `CoreClient` / `VpnChannel`). پیش از این هنگام اتصال روی ویندوز خطای `Android only` باعث خاموش‌شدن فوری اتصال می‌شد.
- **برندینگ کامل نسخه ویندوز:**
  - تغییر نام فایل اجرایی از `bpb.exe` به **`pani-mesh.exe`**
  - تغییر عنوان پنجره، مشخصات فایل و `System Tray` به **`Pani Mesh`**
  - ساخت خودکار آیکون ویندوز (`app_icon.ico`) از روی لوگوی رسمی **Pani Mesh**
- **حفظ همه تغییرات `v1.4.0`** (هسته `BPB-VPN v1.4.0`، `Psiphon v2.0.44`، `Tor v4.9.18` و قابلیت‌های اختصاصی Pani Mesh).

</div>
