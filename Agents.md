# Agents.md — Proje Çalışma Kuralları ve Brifing Protokolü

Bu dosya, bu depo (`CVS / cms_camera_viewer`) üzerinde çalışan tüm yapay zekâ kodlama ajanlarının uyması gereken zorunlu iş akışını, mimari kuralları ve doğrulama standartlarını tanımlar.

---

## 1. Zorunlu Çalışma Protokolü: Önce Analiz ve Brifing, Sonra Kodlama

Ajan, kullanıcıdan gelen **her geliştirme/değişiklik promptundan sonra**:

1. **Salt-Okunur Analiz Yap:** İlgili dosyaları oku, bağımlılıkları, veri akışını, yan etkileri ve olası kenar durumları incele.
2. **Doğrudan Kodlamaya Geçme:** Analizi tamamladıktan sonra **kesinlikle** dosya oluşturma, düzenleme, silme veya durum değiştiren komutlar çalıştırma aşamasına geçme.
3. **Brifing Sun ve Onay Bekle:** Aşağıdaki **Zorunlu Brifing Şablonu** formatında net bir brifing ver, varsa **İleri Seviye Öneriler**ini ekle ve kullanıcının açık onayını bekle.
4. **Onay Sonrası Uygula:** Kullanıcı onay verdiğinde (ve seçtiği ileri seviye önerileri belirttiğinde) yalnızca onaylanan kapsamı uygula ve doğrula.

---

## 2. Zorunlu Brifing Şablonu

Her teknik analiz sonrasında kullanıcıya aşağıdaki başlıklarla brifing sunulmalıdır:

```markdown
### 1. İstek Özeti ve Kapsam
- Kullanıcının talebinin net özeti ve beklenen davranış.

### 2. Teknik Analiz ve Etkilenen Dosyalar
- **Frontend (Flutter/Dart):** Değişecek/eklenecek dosyalar ve state etkileri.
- **Backend (FastAPI/Python):** Değişecek/eklenecek uç noktalar, keşif/ONVIF/RTSP mantığı.
- **Veritabanı (SQLite):** `cms_data.db` şema veya CRUD değişiklikleri (varsa geriye dönük uyumluluk).

### 3. Uygulama ve Doğrulama Planı
- Adım adım yapılacak işlemler.
- Çalıştırılacak testler (`TestClient`, `flutter analyze`, `flutter test`, `flutter build windows --debug` vb.).

### 4. Riskler ve Dikkat Edilecek Noktalar
- Performans, ağ gecikmesi, donanım hızlandırma (`libmpv`), geriye dönük uyumluluk veya veri kaybı riskleri.

### 5. İleri Seviye Öneriler (Opsiyonel / Proaktif)
> Kullanıcının doğrudan istemediği ancak projeyi daha sağlam, hızlı, güvenli veya kullanışlı hâle getirecek öneriler.
- **[Öneri 1 Başlığı]:** Kısa açıklama, sağlayacağı fayda ve tahmini karmaşıklık (Düşük / Orta / Yüksek).
- **[Öneri 2 Başlığı]:** ...
*(Eğer gerçekten değer katan ileri seviye bir öneri yoksa "Bu kapsam için ek öneri bulunmamaktadır." şeklinde belirt.)*

### 6. Onay Talebi
- "Yukarıdaki planı onaylıyor musunuz? İleri seviye önerilerden dahil etmek istedikleriniz varsa belirtebilirsiniz; onayınızla birlikte uygulamaya geçeceğim."
```

---

## 3. İstisnalar

- **Salt Soru / Açıklama Talepleri:** Kod veya dosya değişikliği gerektirmeyen bilgi/analiz sorularında (ör. *"Bu fonksiyon nasıl çalışıyor?"*) brifing şablonu zorunlu değildir; doğrudan yanıt verilebilir.
- **Açık Talimat:** Kullanıcı aynı prompt içinde açıkça *"brifing verme, doğrudan uygula"* derse veya bir önceki brifingi *"onayla / uygula / devam et"* şeklinde onaylarsa kodlama aşamasına geçilir.

---

## 4. Proje Mimari ve Kalite Kuralları (`cms_camera_viewer`)

- **Yerel Öncelikli (Local-First) İlke:** Harici bulut sunucusu veya üçüncü parti bulut servisi kesinlikle kullanılmaz. Tüm keşif, veritabanı (`cms_data.db`) ve video çözümleme yerel bilgisayarda (`127.0.0.1:8765` FastAPI + Flutter Windows masaüstü istemcisi) çalışır.
- **Windows Sistem Tepsisi (Tray) ve Uyku Modu:** Backend (`server_control.py` + `tray_icon.py`) konsolsuz `pythonw.exe` ve Win32 Named Mutex tek-örnek kilidiyle sistem tepsisinde çalışır; pencere kapatıldığında kapanmak yerine tepsiye gizlenir (`WM_CLOSE -> SW_HIDE`), gizliyken `libmpv` akışları uyku moduna alınır (`windowHiddenToTrayProvider`) ve tam çıkış tepsi menüsünden yapılır.
- **Donanım Hızlandırma ve Çift Akış (Dual-Stream):**
  - Video oynatıcı motoru olarak yalnızca `media_kit` / `media_kit_video` (`libmpv`) kullanılır; `hwdec=auto-safe` ve düşük gecikme parametreleri (`profile=low-latency`, `untimed=yes`, `cache=no`, `framedrop=vo`) korunur.
  - Çoklu matris görünümlerinde (`2x2`–`8x8`) otomatik **Sub Stream**, `1x1` tam odak modunda otomatik **Main Stream** kullanılır.
- **Veri ve Güvenlik Hijyeni:**
  - `cms_data.db`, `cms_data.db-wal`, `cms_data.db-shm`, `venv/`, `build/`, `.dart_tool/` ve `.vscode/` dosyaları asla Git deposuna eklenmez.
  - Kamera kimlik bilgileri (`username`/`password`) loglara veya hata mesajlarına açık şekilde yazdırılmaz.
- **Doğrulama Standardı (Kodlama Tamamlandıktan Sonra):**
  - **Backend:** `py_compile` ve `fastapi.testclient.TestClient` testleri (geçici DB ile) geçmelidir.
  - **Frontend:** `flutter analyze` (`No issues found!`), `flutter test` (`All tests passed!`) ve `flutter build windows --debug` hatasız tamamlanmalıdır.
