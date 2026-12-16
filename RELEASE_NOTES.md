<div dir="rtl">

# پانی مش 1.3.11 (Pani Mesh 1.3.11)

- **اتصال خودکار دوحالته MASQUE (هم روش جدید `H3 + STUN` و هم روش `H2`):** در حالت Auto، برنامه هنگام اتصال هر SNI به‌صورت هم‌زمان هر دو مسیر **`H3 · QUIC` با `STUN Binding request` (پورت‌های `1701` و `4500`)** و **`H2 · TCP` (عادی و Fragment)** را تست می‌کند و هرکدام زودتر وصل شود را خودکار انتخاب و ذخیره می‌کند — تا بدون نیاز به تغییر دستی تنظیمات، هم روی همراه اول و هم روی ایرانسل و وای‌فای وصل شود.
- **پیش‌فرض شدن `STUN Binding request`:** جایگزینی پکت قدیمی در نویزهای پیش‌فرض UDP با `STUN Binding request` و اضافه شدن خودکار پورت‌های `1701` و `4500` به لیست Endpointهای MASQUE.
- **اولویت‌بندی بهتر SNIها:** اضافه شدن `www.chess.com` به ابتدای لیست پریست‌ها در کنار `chatgpt.com`، `qaraati.ir`، `github.com` و `elsevier.com`.

</div>

---

## English Summary

- **Dual-mode automatic MASQUE connect (`H3 + STUN` & `H2`):** Auto-SNI now races `H3 · QUIC` with `STUN Binding request` (`:1701` / `:4500`) alongside `H2 · TCP` (normal & fragment) for each candidate SNI, automatically applying and persisting whichever transport, variant, and SNI connects first.
- **`STUN Binding request` as default UDP noise:** Updated `Profile.defaultUdpNoises` to send a STUN Binding request by default and automatically include `:1701` and `:4500` in MASQUE endpoints.
- **Preset priority:** Added `www.chess.com` to the top of `sniPresets` alongside `chatgpt.com`, `qaraati.ir`, `github.com`, and `elsevier.com`.
- **Release artifacts:** Split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`), universal APK, and `SHA256SUMS`.
