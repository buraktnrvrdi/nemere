# Nemere

<img src="Assets/nemere-mark.png" width="106" alt="Nemere buz kristali amblemi">

Nemere, bir kod deposunu birden fazla yapay zekâ ajanına inceleten yerel bir macOS uygulaması. Kod, test kapsamı ve dokümantasyon uzmanları paralel çalışır. Ardından koordinatör, uzmanların raporlarını birleştirir, çelişkileri işaretler ve kanıtlarıyla birlikte bir inceleme özeti çıkarır.

Uygulama her oturumun durumunu, araç çağrılarını, dosya etkinliğini ve rapor devrini canlı haritada gösterir. **Demo** modu hesabı olmayan kullanıcılar için yerel örnek verilerle çalışır. **Codex** ve **Claude Code** modları ilgili CLI’ı kullanır.

![Nemere demo. Uzmanlardan koordinatöre rapor devri.](docs/live.gif)

## Neler yapabiliyor?

- Seçtiğin uzmanları paralel başlatır ve koordinatörü uzmanlar bittikten sonra çalıştırır.
- Bir uzman hata verirse diğer raporlarla devam eder ve eksik incelemeyi sonuçta işaretler.
- Canlı haritada ajanlara tıklayarak raporlarına geçmeyi, haritayı döndürmeyi ve yakınlaştırmayı sağlar.
- Olay akışını araç çağrısı, görev devri ve hata olarak filtreler. Sağlayıcı kullanım bilgisi döndürdüğünde token sayısını gösterir.
- Çalıştırmanın raporlarını, zaman damgalarını ve olaylarını JSON olarak dışa aktarır. [Örnek kayıt](demo-run.json)

## Gereksinimler

- macOS 14 Sonoma veya üzeri. Uygulama Apple Silicon ve Intel Mac’lerde çalıştırıldığı makinenin mimarisine göre derlenir.
- Swift 5.9 veya üzerini içeren Xcode ya da Xcode Command Line Tools.
- Gerçek ajanlarla çalışmak için oturum açılmış Codex CLI veya Claude Code CLI ve sağlayıcıya erişim.

## Kurulum

Geliştirici araçları eksikse önce Terminal’de `xcode-select --install` komutunu çalıştır. Aşağıdaki komutlar projeyi indirir, derler ve açar.

```bash
git clone https://github.com/buraktnrvrdi/nemere.git
cd nemere
./build.sh --open
```

Derleme `build/Nemere.app` paketini oluşturur. Daha sonra Finder’dan ya da `open build/Nemere.app` komutuyla açabilirsin. Uygulamanın derlenmesi için haricî Swift paketi veya Node.js gerekmez.

## Codex ile örnek projeyi incele

1. Terminal’de `codex --version` ve `codex login status` komutlarıyla CLI’ı ve oturumu kontrol et. Gerekiyorsa `codex login` ile giriş yap.
2. Nemere’nin üst çubuğunda **Codex** modunu seç.
3. **Klasör seç** düğmesinden depo içindeki [`Examples/Quantity`](Examples/Quantity) klasörünü seç.
4. **Ajanları başlat** düğmesine bas. Üç uzman tamamlandığında koordinatörün raporu sağ panelde açılır.

Örnek klasörde adet doğrulamasının davranışı ile README’deki açıklama bilinçli olarak çelişir. Test ajanı mevcut testleri ve eksik senaryoları statik olarak inceler.

`codex` Terminal’de bulunmuyorsa Nemere, macOS uygulama klasörlerindeki ChatGPT veya Codex paketinde bildiği CLI konumunu da arar. Bu paketlerin iç dosya yapısı sürümden sürüme değişebilir. Paket içindeki CLI bulunamazsa [resmî Codex CLI kurulumunu](https://developers.openai.com/codex/cli) kullan. Nemere’nin belirli bir CLI ikilisini kullanması için Terminal’den başlatırken çalıştırılabilir dosyanın tam yolunu ver.

```bash
NEMERE_CODEX_PATH="/tam/yol/codex" ./build/Nemere.app/Contents/MacOS/Nemere
```

## Claude Code ve Demo

| Mod | Nasıl kullanılır? |
| --- | --- |
| **Claude Code** | [Claude Code CLI](https://code.claude.com/docs/en/cli-reference) kurulumunu `claude --version` ile doğrula. Gerekirse `claude auth login` ile giriş yap. Nemere’de **Claude Code** modunu ve proje klasörünü seçip başlat. Özel CLI yolu için `NEMERE_CLAUDE_PATH` kullanılabilir. |
| **Demo** | **Demo → Ajanları başlat** yoluyla yerel akışı çalıştır. **Test ajanı hatası** seçeneği, koordinatörün kalan iki raporla nasıl ilerlediğini gösterir. |

Codex oturumları `codex app-server` üzerinden salt okunur sandbox’ta açılır ve sağlayıcının onay istekleri uygulamada gösterilir. Claude Code uzmanları varsayılan olarak `Read`, `Glob` ve `Grep` araçlarını kullanır. Ajan ekibinde dosya düzenleme onaylarını açarsan Claude Code, düzenleme isteğini panelde onayına sunabilir. Claude Code koordinatörü araçsız çalışır. Canlı modlarda seçtiğin proje içeriği, inceleme için sağlayıcıya gönderilebilir. Ajan raporları ve olay kayıtları arayüzde görünür, JSON çıktısı sen dışa aktardığında kaydedilir.

## Ajan ekibi ve oturum paneli

- **Ajan ekibi** düğmesinden hazır rolleri açıp kapat. **Yeni ajan** alanında ad ve görev talimatı yazarak özel bir uzman ekleyebilirsin. Ajanlar yerel olarak saklanır. Koordinatör çalıştırmanın parçasıdır.
- **Dosyadan içe aktar** ile Codex `.toml` veya Claude Code `.md` ajan dosyası seç. **Codex ajanlarını bul** ve **Claude ajanlarını bul** düğmeleri seçilen projedeki ve kullanıcı dizinindeki sağlayıcı ajan klasörlerine bakar. İçe aktarma ad ve görev talimatını alır. Sağlayıcının model, araç ve izin ayarları Nemere’ye taşınmaz.
- **Oturum sohbeti** seçilen ajanın mevcut oturumunu kullanır. Codex’te mesaj aktif tura iletilir; tur tamamlandıysa aynı oturumda sıradaki tur açılır. Claude Code’da aktif tura yazılan mesaj, o tur tamamlanınca aynı oturumda işlenir. Bu panel Nemere’nin açtığı oturumları gösterir.
- **Kullanım** paneli sağlayıcının bildirdiği kullanım hakkını ve yenilenme saatini gösterir. Claude Code maliyeti sağlayıcının raporladığı tutardır. Codex maliyeti, girilen girdi, önbellek ve çıktı tarifesinden hesaplanan API tahminidir ve abonelik faturası olarak yorumlanmamalıdır.
- **Onaylar** panelinde ilgili ajan ve işlemin ayrıntıları görünür. **Bir kez onayla** veya **Reddet** ile sağlayıcıya yanıt verilir. Gösterilen istek türleri kullanılan CLI sürümüne ve çalışma izinlerine bağlıdır.

## Teknolojiler ve mimari

| Teknoloji | Kullanım |
| --- | --- |
| **Swift ve SwiftUI** | Yerel macOS arayüzü, ajan kartları, rapor paneli ve erişilebilir kontroller. |
| **SwiftUI Canvas** | Yörüngeler, ajan düğümleri, araç sinyalleri, buz dokusu ve etkileşimli harita. |
| **Swift Concurrency** | Uzmanların paralel çalışması, koordinatörün sıraya alınması ve iptal yönetimi. |
| **Foundation ve AppKit** | CLI alt süreçleri, pipe üzerinden JSONL, klasör seçimi ve JSON dışa aktarma. |
| **Codex CLI ve Claude Code CLI** | Sağlayıcıların Codex App Server JSON-RPC ve Claude Code stream-JSON üzerinden sohbet, olaylar ve onaylar. |
| **Bash ve macOS araçları** | `swiftc`, `sips` ve `codesign` ile uygulamanın derlenmesi, simgesi ve yerel imzası. |

Akış şu şekilde ilerler.

```mermaid
flowchart LR
    P["Seçilen proje"] --> K["Kod ajanı"]
    P --> T["Test ajanı"]
    P --> D["Dokümantasyon ajanı"]
    K --> C["Koordinatör"]
    T --> C
    D --> C
    C --> R["Birleşik rapor"]
```

- [`Sources/Workflow.swift`](Sources/Workflow.swift) ajan durumlarını, paralel çalıştırmayı ve rapor devrini yönetir.
- [`Sources/CodexRunner.swift`](Sources/CodexRunner.swift) ve [`Sources/ClaudeRunner.swift`](Sources/ClaudeRunner.swift) sağlayıcı olaylarını ortak bir biçime çevirir.
- [`Sources/Nemere.swift`](Sources/Nemere.swift) ana pencereyi, [`Sources/OrbitMap.swift`](Sources/OrbitMap.swift) ise canlı haritayı oluşturur.

## Sorun giderme

| Belirti | Kontrol |
| --- | --- |
| **Ajanları başlat** düğmesi pasif | Codex veya Claude Code modunda bir proje klasörü seç. Üst çubuğun altında CLI eksikliği ya da klasör gereksinimi gösterilir. |
| **Codex CLI bulunamadı** | CLI’ı kur, Nemere’yi yeniden aç veya `NEMERE_CODEX_PATH` ile çalıştırılabilir dosyanın tam yolunu belirt. `codex --version` Terminal’de çalışsa bile Finder’dan açılan uygulamalar farklı PATH değerleri alabilir. |
| Codex oturumu başlıyor ve hata veriyor | `codex login status` ile oturumu, ilgili ajan kartı ve **Hatalar** filtresiyle sağlayıcının hata mesajını kontrol et. |
| Token sayısı `—` gösteriyor | Demo bu veriyi üretmez. Canlı modda sayaç, sağlayıcı kullanım bilgisi bildirdiğinde güncellenir. |

## Testler

```bash
./test.sh
```

Testler paralel başlangıcı, kısmi hatadan sonra rapor devrini, JSON dışa aktarmayı, süreç iptalini, iki CLI’ın JSONL ayrıştırmasını ve paket içindeki Codex CLI keşfini doğrular. Gerçek sağlayıcıyla denemek için yukarıdaki örnek proje adımlarını kullan.
