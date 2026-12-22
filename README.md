# Bağlantı Tutucu (Hotspot Keeper)

Hatsız iPhone, başka bir iPhone'un Kişisel Erişim Noktası'na bağlıyken bağlantının boşta kalıp kopmasını önleyen küçük bir uygulama.

## Nasıl çalışır

- **Sessiz ses:** Uygulama arka planda tamamen sessiz bir ses çalar (`.mixWithOthers`). Böylece iOS uygulamayı askıya almaz. Hoparlörü kullanmaz, başka uygulamaların (YouTube, Spotify, Netflix) sesini kesmez.
- **Küçük kontrol isteği:** Seçilen aralıkla (varsayılan 10 sn) `captive.apple.com` adresine HEAD isteği gönderir. Bağlantı hiç boşta kalmadığı için erişim noktası kapanmaz. Harcanan veri ekranda görünür.
- **Bildirim:** Art arda 2 kontrol başarısız olursa "Bağlantı koptu", bağlantı dönünce "Bağlantı geri geldi" bildirimi gönderir.
- **Otomatik yeniden bağlanma:** Kaydedilen erişim noktasına iOS kendisi döner; uygulama ekrandayken ayrıca 10 saniyede bir dener.
- **Kısayollar:** "Bağlantı Tutucu'yu Başlat" eylemi Wi-Fi otomasyonuyla kullanılabilir.
- **Paket uyarısı:** Aylık paketin %80 ve %100'ünde bildirim gelir.
- **Pil tasarrufu:** Bağlantı 10 dk sorunsuzsa 20 sn'de, 30 dk sorunsuzsa 30 sn'de bir kontrol eder. Bu sırada kopma olursa 24 saat duraklar.
- **Kilit ekranı / Dynamic Island** durumu ve **haftalık kopma özeti**.
- **Geçmiş:** Kopmaların saati, nedeni ve süresi telefonda kaydedilir.
- **Bekçi bildirimi:** iOS uygulamayı durdurursa yaklaşık 5 dakika içinde "Bağlantı Tutucu durdu" bildirimi gelir.
- Uygulama kapatılmadan önce açıksa, tekrar açıldığında kendiliğinden başlar.

Uygulama değiştiriciden yukarı kaydırıp kapatırsan çalışmayı bırakır. Arka planda açık bırakman yeterli.

Sessiz ses tekniği yüzünden App Store'a uygun değildir. Kişisel kullanım için TestFlight ile yüklenir.

## Dosyalar

```
App/Sources/KeeperEngine.swift      Sessiz ses, kontrol isteği, bildirimler
App/Sources/ContentView.swift       Ekran
App/Sources/HotspotKeeperApp.swift  Uygulama girişi
project.yml                         XcodeGen proje tanımı (Info.plist burada üretilir)
codemagic.yaml                      Bulutta derleme + TestFlight
```

## Bulutta derleme (Kickoff Manager ile aynı düzen)

Codemagic'teki `kickoff_asc` API anahtarı ve Apple Distribution sertifikası bu uygulama için de kullanılır.

1. **Bundle ID:** developer.apple.com → Identifiers → **+** → App IDs → App → Bundle ID: `com.canakboyraz.hotspotkeeper`. **Hotspot** ve **Access Wi-Fi Information** yeteneklerini aç.
2. **Uygulama kaydı:** App Store Connect → Uygulamalar → **+** → Yeni Uygulama → iOS, ad "Bağlantı Tutucu" (alınmışsa başka bir ad), Bundle ID olarak yukarıdakini seç.
3. **Profil:** developer.apple.com → Profiles → **+** → **App Store Connect** → bu Bundle ID → mevcut Distribution sertifikası. Sonra Codemagic → Team settings → Code signing identities → iOS provisioning profiles → **Fetch profiles**.
4. **Codemagic:** Add application → bu repo → codemagic.yaml.
5. `main` dalına her push'ta derleme başlar. App Store Connect işlemeyi 10–30 dakikada bitirir; sonra TestFlight → Dahili Test grubuna kendini ekle ve iPhone'daki TestFlight'tan yükle.

GitHub Actions'taki **App build check**, her push'ta uygulamayı imzasız olarak simülatör için derler; derleme hataları Codemagic'e gitmeden görünür.
