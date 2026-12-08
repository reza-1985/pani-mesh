# Pani Mesh 1.3.7

- Synced with upstream `bia-pain-bache/BPB-VPN` v1.3.4 (23 commits), keeping the Pani Mesh theme, app icon, and Quick Settings tile label.
- MASQUE settings are back to upstream defaults: SNI `speed.cloudflare.com`, no custom `allowInsecure` rule — this release tests the connection against clean upstream code.
- Out-of-the-box WARP and MASQUE support.
- Chain Proxy MUX is now optional: Xray-core removed global MUX and now only VLESS and VMess support it on TCP, WS and HTTPUpgrade transport.
- Updated domain fronting config and Psiphon combination, fixed leaks and routing.
- Fixed domain fronting ping bug.
- Updated worker script to reduce races and errors. This worker update is optional but recommended.
- Added Markdown renderer for better release notes readability.
- Updated APK release artifacts (`pani-mesh-1.3.7-*.apk`).
