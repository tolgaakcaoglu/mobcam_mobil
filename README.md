# Mobcam Mobil İstemci (Kamera Kaynağı)

Bu, [Mobcam PC İstemcisi](https://github.com/tolgaakcaoglu/mobcam_win) projesinin mobil parçasıdır. Telefonunuzun kamerasını bir video akış kaynağı olarak kullanır ve bu akışı Windows Kontrol Paneli tarafından yönetilen Node.js sunucusuna iletir.

## ✨ Özellikler

*   **Tam Ekran Arayüz:** Dikkat dağıtmayan, sürükleyici bir deneyim için tam ekran modunda çalışır.
*   **Yatay ve Dikey Mod:** Hem dikey hem de yatay yönlendirmeyi destekler ve kontrolleri ekrana göre ayarlar.
*   **Pil Optimizasyonu için Ekran Karartma:**
    *   **Manuel Karartma:** Akış sırasında ekranı karartmak için bir düğme bulunur.
    *   **Otomatik Karartma:** 10 saniye boyunca ekrana dokunulmazsa ekran otomatik olarak karartılır.
    *   **"Kaydırarak Aç":** Yanlışlıkla dokunmaları önlemek için karartılmış ekrandan çıkmak için "kaydırarak kilit açma" mekanizması bulunur.
*   **Kamera Değiştirme:** Ön ve arka kameralar arasında kolayca geçiş yapın.
*   **Durum Göstergesi:** Akışın aktif olup olmadığını ve mevcut çözünürlüğü gösteren bir gösterge.

## 🚀 Nasıl Çalışır?

Uygulama, `camera` paketini kullanarak video karelerini yakalar ve `web_socket_channel` aracılığıyla hedef sunucuya gönderir.

*   **Format Seçimi (Hibrit):** Uygulama, en iyi performans (düşük gecikme, yüksek FPS) için öncelikle donanımdan sıkıştırılmış **JPEG** formatında akış talep eder.
*   **Geri Düşme (Fallback):** Eğer telefonun donanımı akış için JPEG'i desteklemiyorsa, uygulama otomatik olarak ham **YUV** formatına geçer.
*   **Veri Paketi:** Akışın türünü (jpeg veya yuv) belirten bir JSON paketi olarak gönderilir.

## 📋 Gereksinimler

*   Flutter SDK (Mobil uygulama derlemesi için).
*   Fiziksel bir Android veya iOS cihaz.
*   [Mobcam PC İstemcisi](https://github.com/tolgaakcaoglu/mobcam_win) (Akışı alacak sunucu).

## ⚡️ Kullanım

Bu uygulama iki modda çalışabilir:

### 1. USB ile (Önerilen)

Bu mod, `adb reverse` komutunu kullanarak en stabil ve düşük gecikmeli bağlantıyı sağlar.

1.  PC'nizde Windows Kontrol Paneli'ni (`mobcam_win.exe`) çalıştırın ve **"Servisi Başlat"** butonuna tıklayın. (Bu, `adb reverse tcp:8080 tcp:8080` komutunu otomatik olarak çalıştıracaktır).
2.  Telefonunuzda USB Hata Ayıklama modunu etkinleştirin ve USB ile PC'ye bağlayın.
3.  `lib/main.dart` dosyasındaki `CAMERA_WS_URL` sabitinin `ws://localhost:8080` olarak ayarlandığından emin olun.
4.  Uygulamayı çalıştırın ve oynat (▶) simgesine dokunarak akışı başlatın.

### 2. Wi-Fi ile (Kablosuz)

Bu mod `adb` gerektirmez ancak ağ yoğunluğuna bağlı olarak gecikme yaşanabilir.

1.  PC'nizde Windows Kontrol Paneli'ni çalıştırın ve **"Servisi Başlat"** butonuna tıklayın. (`adb` kısmı başarısız olacaktır ancak Node.js sunucusu (Port 8080) çalışmaya devam edecektir).
2.  PC'nizin yerel ağdaki IP adresini öğrenin (örn: `192.168.1.10`).
3.  Telefonunuzun aynı Wi-Fi ağına bağlı olduğundan emin olun.
4.  `lib/main.dart` dosyasındaki `CAMERA_WS_URL` sabitini `ws://[PC_YEREL_IP]:8080` olarak güncelleyin (PC'nizin IP adresini yazın).
5.  Uygulamayı çalıştırın ve oynat (▶) simgesine dokunarak akışı başlatın.
