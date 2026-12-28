<p align="center"><img src="docs/icon.png" width="100" alt=""></p>
<h1 align="center">Makilin</h1>
<p align="center">Mac’inizde neyin yer kapladığını görün, silinecekleri kendiniz seçin.</p>
<p align="center"><strong><a href="https://github.com/alptekincanatar/makilin/releases/latest/download/Makilin.dmg">Makilin’i indir (.dmg)</a></strong> · macOS 13 ve üzeri · Apple Silicon ve Intel · Türkçe</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/2-hazir-koyu.png">
  <img src="docs/2-hazir.png" alt="Temizlik ekranında kategorilere göre disk kullanımı ve seçilen dosyaların toplam boyutu">
</picture>

_Ekran görüntüleri örnek verilerle oluşturuldu. Açılabilecek alan Mac’inizdeki dosyalara bağlıdır._

## İlk temizlik

1. DMG dosyasını açın ve Makilin simgesine çift tıklayarak kurulumu başlatın.
2. **Temizlik** ekranında taramayı başlatın. Kategorileri açıp hangi uygulamanın ne kadar yer kapladığını inceleyin.
3. Saklamak istediğiniz öğelerin seçimini kaldırın. **Temizle** düğmesine basmadan önce toplam boyutu ve Çöp Sepeti seçimini kontrol edin.

> [!WARNING]
> Geçici dosyalar kalıcı olarak silinir. Çöp Sepeti’ni boşaltırsanız içindekileri geri alamazsınız. İndirilenler ve Büyük dosyalar ekranlarında seçtikleriniz ise önce Çöp Sepeti’ne taşınır.

## Dosyaları ve uygulamaları gözden geçirin

| İndirilenler | Büyük dosyalar |
| --- | --- |
| ![Kurulum paketleri ve indirilen dosyalar](docs/5-indirilenler.png) | ![Koyu temada büyük dosyalar listesi](docs/5c-buyuk-koyu.png) |
| Eski kurulum paketlerini ve diğer indirmeleri inceleyin. | 200 MB üzerindeki dosyaları bulun. Listeden kaldırmak istediklerinizi tek tek seçin. |

**Programlar** bölümünde kullanmadığınız uygulamaları ve ilişkili geçici dosyaları inceleyip kaldırabilirsiniz.

## Neler korunur?

Makilin, önbellek temizliğinde [katalogdaki](Sources/MakilinCore/Catalog.swift) konumları tarar. [Koruma kuralları](Sources/MakilinCore/Protection.swift) kurtarma dosyalarını, yedekleri ve çalışma belgelerini temizliğin dışında tutar. Örneğin InDesign’ın kurtarma dosyaları önbellek klasöründe bulunsa da korunur.

İşlem geçmişi için **Yardım → Makilin ne sildi?** menüsünü açın. Yerel kayıt dosyası `~/Library/Logs/Makilin/makilin.log` konumundadır.

## Sürümü doğrulama

1.0 paketi ad hoc imzalıdır ve Apple noter onayı yoktur. macOS ilk açılışı engelleyebilir. Kaynağından emin olmadığınız bir kopyayı çalıştırmayın. İndirdiğiniz dosyayı Terminal’de kontrol edebilirsiniz.

```sh
shasum -a 256 ~/Downloads/Makilin.dmg
```

1.0 (derleme 202612281514) için beklenen SHA-256 değeri `84fa4f95efc4fda30db659ecefccd1130e5b2f90da56beba83e1de313e24ff0c`.

## Kaynaktan derleme

macOS üzerinde Swift 6 ve Xcode Command Line Tools gerekir.

```sh
git clone https://github.com/alptekincanatar/makilin.git
cd makilin
scripts/test.sh
swift run Makilin
```

Universal uygulama ve disk imajı üretmek için `scripts/build.sh` çalıştırın. Dağıtım paketi `dist/Makilin.dmg` konumuna yazılır. Uygulama `.build/Makilin.app` içinde kalır. [MakilinCore](Sources/MakilinCore) tarama ve silme işlemlerini, [Makilin](Sources/Makilin) SwiftUI arayüzünü içerir.

[Hata bildirirken](https://github.com/alptekincanatar/makilin/issues) macOS sürümünü ve sorunu tekrarlama adımlarını paylaşın. Ekran görüntülerinden ve günlüklerden kişisel dosya yollarını çıkarın.
