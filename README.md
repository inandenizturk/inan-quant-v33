# İnan Quant V33 — MAE/MFE Trade Quality Edition

XAUUSD (Altın) için MetaTrader 5 Expert Advisor (MQL5).
Strateji: **Donchian Breakout (M15) + H1 Trend Filtresi + C3 çıkış (trailing ON, BE OFF)**, ağırlıklı Signal Quality Score (0-100) ve kademeli rejim filtresi (ATR yüzdelik + ADX kapısı).

## Özellikler

- **Donchian Breakout (M15)**: 12 barlık kanal kırılımı + momentum mumu doğrulaması
- **H1 Trend Filtresi**: EMA50/EMA200 mesafesine göre yön filtresi
- **Signal Quality Score**: 0-100 arası ağırlıklı skor, eşik optimize edilebilir (`InpQualityThreshold`)
- **Rejim Filtresi Varyantları** (`InpRegimeVariant`):
  - `E1_NO_FILTER` — baseline (filtre yok)
  - `E2_ADX_ONLY` — sadece ADX(14) > eşik
  - `E3_ATR_QUALITY` — ATR yüzdelik kalite filtresi
  - `E4_ADX_AND_ATR` — ADX + ATR (en sıkı)
- **Haber Filtresi (V33)**: Otomatik MT5 Ekonomik Takvim veya manuel TR saat aralıkları (`InpNewsMode`)
- **MAE/MFE Takibi (V33)**: Açık pozisyon başına anlık Max Adverse/Favorable Excursion; kapanışta CSV'ye yazılır
- **Monte Carlo Simülasyonu**: Backtest sonunda permütasyon bazlı ruin/DD raporu
- **Rejim Bazlı Diagnostik (V29)**: `InpRegimePeriods` ile tarih bazlı dönem tanımları; sayaçlar ve quality bucket'lar dönem kırılımıyla raporlanır
- **Trade Journal**: Giriş (`İnan_Entries_V33.csv`) ve kapanış (`İnan_Trades_V33.csv`) kayıtları, `positionId` ile join'lenebilir; diagnostik rapor `İnan_Diag_V33.txt`

## Risk Yönetimi

- %1.5 risk / işlem (ayarlanabilir), $100 sermaye ile başlatılabilir
- `MaxLot = 0.05` sabit üst sınır + bakiyeye duyarlı lot kısıtı
- Günlük işlem limiti, günlük zarar limiti (%3) ve equity drawdown freni (%15)
- Seans filtresi: TR saatiyle 10:00–13:00 ve 15:30–18:30

## Kurulum

1. `InanDenizTurk_V33.mq5` dosyasını MT5 veri klasöründeki `MQL5/Experts/` altına kopyalayın.
2. MetaEditor'da açıp derleyin (F7).
3. Grafiğe **XAUUSD M15** üzerinde ekleyin (`InpEnforceSymbolXAU=true` iken başka sembolde çalışmaz).
4. Strateji Testeri'nde optimize edilecek başlıca girdiler: `InpRegimeVariant`, `InpQualityThreshold`, `InpADXThreshold`, `InpATRPctThreshold`.

## Çıktı Dosyaları

| Dosya | İçerik |
|---|---|
| `İnan_Diag_V33.txt` | Diagnostik sayaçlar, quality bucket ve rejim kırılım raporu, Monte Carlo özeti |
| `İnan_Entries_V33.csv` | Giriş anı feature kaydı (quality, bodyRatio, saat, rejim, sl_pts, ...) |
| `İnan_Trades_V33.csv` | Kapanış kaydı (kâr, MAE/MFE, R-multiple, süre, çıkış nedeni, ...) |

Dosyalar Strateji Testeri'nde `Tester/Files`, canlıda `MQL5/Files` altına yazılır.

## Uyarı

Bu yazılım eğitim/araştırma amaçlıdır. Kaldıraçlı ürünlerde işlem yapmak yüksek risk içerir; geçmiş backtest performansı gelecekteki sonuçların garantisi değildir. Sorumluluk kullanıcıya aittir.
