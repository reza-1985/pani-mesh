<div dir="rtl">

# پانی مش 1.3.9 (Pani Mesh 1.3.9)

- **آپدیت خودکار و نصب مستقیم درون‌برنامه‌ای:** بررسی خودکار نسخه جدید ۵ ثانیه پس از باز شدن برنامه (و تکرار خودکار پس از اتصال VPN در صورت نبود دسترسی مستقیم به گیت‌هاب)، نمایش بنر و پنجره آپدیت روی صفحه اصلی، دانلود فایل APK با نوار پیشرفت از داخل برنامه و باز شدن مستقیم نصب‌کننده اندروید.
- **انتخابگر SNI روی صفحه اصلی:** اضافه شدن ردیف انتخاب SNI برای حالت MASQUE مستقیم در کارت اتصال صفحه اصلی (شامل `Auto`، لیست شماره‌دار هر ۳۰ دامنه و `Custom…`).
- **تست هوشمند همه ۳۰ دامنه با تایم‌اوت ۶ ثانیه‌ای:** برداشتن محدودیت ۶تایی قبلی و بررسی تک‌به‌تک همه ۳۰ SNI با هسته سبک Go (بدون قطع‌ووصل مکرر آیکون VPN) و تایم‌اوت حداکثر ۶ ثانیه برای هر SNI.
- **نمایش زنده شماره و نام SNI:** نمایش دقیق وضعیت تست زیر دکمه اتصال (مثلاً `SNI 11/30 · tgju.org`) و ثبت خودکار SNI برنده در تنظیمات و صفحه اصلی.
- **چیدمان متنوع دامنه‌ها:** جابه‌جایی `speed.cloudflare.com` و زیر‌دامنه‌های تکراری ChatGPT از ابتدای لیست و چیدمان متنوع دامنه‌ها برای اتصال سریع‌تر روی اپراتورهای مختلف.
- **ریکاوری خودکار با تغییر اینترنت و اصلاح Reconnect:** پیدا کردن خودکار SNI جدید هنگام جابه‌جایی بین Wi-Fi و دیتای موبایل، اعمال Auto-SNI روی دکمه `Apply`، اولویت دادن به SNI دستی انتخاب‌شده توسط کاربر، و استفاده از آخرین SNI سالم در اسکنر آی‌پی MASQUE.

</div>

---

## English Summary

- **Automatic startup update check & in-app APK install:** Automatically checks GitHub `releases/latest` 5 seconds after launch (and retries once after VPN connects if GitHub was unreachable beforehand), displays an update dialog & home screen banner, downloads the matching ABI APK with a live progress bar inside the app, and launches Android's package installer directly.
- **Home screen MASQUE SNI picker:** Added an SNI selector directly to the main screen connection card (`Auto`, numbered list of all 30 presets, and `Custom…`).
- **All 30 SNIs tested with 6-second timeout:** Removed the 6-attempt cap and switched to a headless Go SNI prober (`ProbeMasqueSNIJSON`) with a 6s timeout per SNI and zero TUN flicker.
- **Exact live SNI progress pill:** Displays exact index and hostname while connecting (e.g. `SNI 11/30 · tgju.org`), updating the shown SNI once connected.
- **Diverse preset ordering & auto-recovery:** Moved `speed.cloudflare.com` and duplicate ChatGPT subdomains out of the top slots, added automatic SNI re-discovery on network switches (Wi-Fi ↔ mobile data), wired `Apply` / `Reconnect` through Auto-SNI, honored manual SNI priority, and used `lastWorkingSni` in the MASQUE endpoint scanner.
- **Release artifacts:** Split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`), universal APK, and `SHA256SUMS`.
