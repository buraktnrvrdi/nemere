# Nemere

<img src="Assets/nemere-mark.png" width="106" alt="Nemere buz kristali amblemi">

Nemere, kod incelemelerini paralel yapay zekâ oturumlarına bölen bir macOS uygulaması. Kod, test kapsamı ve dokümantasyon ajanları aynı proje üzerinde ayrı oturumlarda çalışır. Koordinatör, uzmanlar bitince raporları ve hata durumlarını alır, çelişkileri işaretler ve bir karar özeti yazar.

![Nemere demo. Uzmanlardan koordinatöre rapor devri.](docs/live.gif)

## İlk deneme

1. **Demo** modunda **Ajanları başlat** düğmesine bas.
2. Bir ajanı seçerek raporunu aç. Canlı akış üzerinden araç çağrılarını ve koordinatöre rapor devrini izle.
3. **Test ajanı hatası** seçeneğini açıp tekrar çalıştır. Koordinatör kalan iki uzman raporuyla devam eder ve test kapsamının elle doğrulanması gerektiğini belirtir.
4. **Çalıştırmayı dışa aktar** düğmesiyle oturum durumlarını, raporları ve olayları JSON olarak kaydet. [Örnek hata senaryosu kaydı](demo-run.json) otomatik testten alındı.

## Gerçek ajanlarla çalıştırma

macOS 14 veya üstü ve hesabına bağlı bir [Claude Code CLI](https://code.claude.com/docs/en/cli-reference) kurulumu gerekir. Terminalde `claude --version` ile kurulumu ve gerekirse `claude auth login` ile oturumu kontrol et.

Nemere’da **Claude Code** modunu seç, incelemeye yetkili olduğun bir proje klasörü aç ve ajanları başlat. [Örnek proje](Examples/Quantity) içinde README, uygulama davranışı ve test kapsamı arasında bilinçli bir tutarsızlık var. CLI farklı konumdaysa uygulamayı `NEMERE_CLAUDE_PATH` ortam değişkeniyle başlatabilirsin.

Canlı modda üç uzman ve koordinatör ayrı Claude Code süreçleridir. Uzmanlara `Read`, `Glob` ve `Grep` araçları verilir. Koordinatör uzman raporlarını alır ve araç kullanmaz. Uygulama seçilen klasördeki testleri çalıştırmaz. CLI, isteği işlemek için proje içeriğini model sağlayıcısına gönderebilir. Demo modu yerel örnek verileri kullanır.

## Mimari

| Bileşen | İşlev |
| --- | --- |
| [Workflow](Sources/Workflow.swift) | Üç uzmanı paralel başlatır. Koordinatörü kullanılabilir raporlar geldikten sonra başlatır. İptali açık oturumlara iletir. |
| [ClaudeRunner](Sources/ClaudeRunner.swift) | Süreçleri başlatır, JSONL olaylarından oturum ve araç bilgilerini çıkarır, sonuçları panelde gösterir. |
| [Nemere](Sources/Nemere.swift) | Canlı olay akışını, ajan durumlarını, süreleri, raporları ve JSON dışa aktarmayı sunar. |

## Kaynaktan derleme

Xcode veya Command Line Tools ve Swift 5.9 veya üstü gerekir. Derleme, kullanılan Mac’in mimarisine göre çıktı üretir.

```bash
./build.sh --open
./test.sh
```

Testler paralel başlangıcı, koordinatöre devri, kısmi hatayı, dışa aktarmayı ve iptali doğrular. CLI süreci ve JSONL ayrıştırması yerel test çıktısıyla doğrulanır. Çevrimiçi model çağrısı [CLI kurulumuna ve oturuma](https://code.claude.com/docs/en/cli-reference) bağlıdır.

## Canlı harita

Koyu zırh tonları haritanın zeminini oluşturur. Buz mavisi aktif oturumu, bronz rapor devrini, pembe hata durumunu gösterir.

- Ajan düğümlerinin rengi oturum durumunu yansıtır. Harita sürüklenebilir, yakınlaştırılabilir ve sıfırlanabilir. Ajanı seçtiğinde sağda raporu açılır.
- Araç çağrıları ilgili istasyona sinyal yollar. Uzman raporlarının koordinatöre devri mor bağlantılarla gösterilir. Altta olaylar filtrelenebilir.
- Sağda dosya araçlarının etkinliği gösterilir. Jeton toplamı canlı sağlayıcı onu bildirdiğinde güncellenir.
- Claude Code veya [Codex CLI](https://developers.openai.com/codex/noninteractive) kullanılabilir. İki sağlayıcı da bu uygulamanın başlattığı oturumları gösterir. Codex salt okunur sandbox kullanır. CLI farklı konumdaysa `NEMERE_CODEX_PATH` ile belirtilebilir.
- Demo, yerel örnek iş akışını çalıştırır. Ekran önizlemesi test ajanı hatası ve iki raporun koordinatöre ulaşmasını gösterir.
