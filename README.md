# CMS Camera Viewer

Windows 11 üzerinde tamamen yerel çalışan (bulut bağımlılığı olmayan), yerel ağ ve Tailscale gibi sanal ağlardaki IP kameraları ile NVR cihazlarını otomatik keşfeden, çoklu kanalları ayrıştıran ve donanım hızlandırmalı (GPU) video matrisi üzerinde oynatan **CMS (Central Management System)** masaüstü uygulaması.

## Mimari ve Teknoloji Yığını

- **Frontend (Windows Desktop):** Flutter + Dart, Riverpod, `media_kit` / `media_kit_video` (`libmpv`, `hwdec=auto-safe`, `profile=low-latency`)
- **Backend (Yerel Mikroservis):** Python 3.11+ FastAPI (`127.0.0.1:8765`), `onvif-zeep`, `WSDiscovery`, `asyncio`
- **Veritabanı:** Yerel SQLite (`cms_data.db`)

## Özellikler

- **Otomatik Ağ Keşfi:** ONVIF WS-Discovery (`239.255.255.250:3702`) + hızlı asenkron port/RTSP taraması (`554`, `80`, `8000`, `37777`)
- **NVR Çoklu Kanal Ayrıştırma & RTSP Fallback:** ONVIF `GetProfiles` / `GetStreamUri` ve Hikvision, Dahua, Uniview, Reolink şablonlarıyla otomatik Main/Sub Stream doğrulama
- **Çift Akışlı Video Matrisi:** `1x1`, `2x2`, `3x3`, `4x4`, `6x6`, `8x8` dinamik matris, çift tıkla `1x1` Main Stream odak modu, sürükle-bırak hücre yönetimi
- **Dayanıklılık & Araçlar:** 5 saniyelik otomatik yeniden bağlanma watchdog'u, dijital zoom & pan, PNG ekran görüntüsü (Snapshot), ONVIF PTZ kontrolü, kayıtlı görünümler ve yeniden başlatmada son açık kameraları otomatik geri yükleme

## Kurulum ve Çalıştırma

1. Bağımlılıkları kurmak için:
   ```bat
   cms_camera_viewer\setup.bat
   ```
2. Uygulamayı başlatmak için:
   ```bat
   cms_camera_viewer\start.bat
   ```
