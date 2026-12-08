# Pani Mesh 1.3.8

- MASQUE SNI presets: pick an SNI from a list of 30 (Cloudflare default `speed.cloudflare.com` first, then the collected domains) or type a custom one, in the MASQUE settings.
- Auto-SNI: when connecting with MASQUE, the app tries SNIs in order (last working first, then the selected one, then the presets) until one connects; the winner is remembered and tried first next time. Your selected SNI is never changed.
- Out-of-the-box WARP and MASQUE support.
- Synced with upstream `bia-pain-bache/BPB-VPN` v1.3.4, keeping the Pani Mesh theme, app icon, and Quick Settings tile label.
- Updated APK release artifacts (`pani-mesh-1.3.8-*.apk`).
