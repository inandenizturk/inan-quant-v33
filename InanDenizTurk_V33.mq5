//+------------------------------------------------------------------+
//|                  
             
//+------------------------------------------------------------------+
//|                
//|               İnan Deniz Türk_V33.mq5                           |
//|                                                                  |
//|  V33 - "MAE/MFE Trade Quality Edition"                           |
//|                                                                  |
//|  V26'dan degisiklik:                                             |
//|    1) Otomatik haber takvimi (MT5 Calendar)                     |
//|    2) Manuel haber araliklari yedek mod olarak korundu          |
//|                                                                  |
//|  V29'dan degisiklik (V27 koduna gore):                          |
//|    1) InpRegimePeriods ile tarih bazli rejim/donem tanimlama    |
//|    2) Her tick hangi rejimde oldugu tespit edilir (g_curRegimeIdx)|
//|    3) Diagnostic sayaclari + quality bucket'lar artik rejim     |
//|       bazinda da PARALEL tutuluyor (g_diagR[], g_qBucketsR[])   |
//|    4) WriteDiagnostic() sonunda rejim bazli kirilim raporu eklendi|
//|                                                                  |
//|                                                                  |
//|                                                                  |
//|   V30'dan degisiklik (V29 koduna gore):                          |
//|    1) WriteEntryRow: positionId + bodyRatio + hour_tr + weekday  |
//|       + regime kolonlari eklendi (tab-ayirici, join-hazir)       |
//|    2) WriteTradeRow: positionId kolonu eklendi                   |
//|    3)// External: analyze_v33.py merges entries and trades on
//|          positionId, producing a unified feature+outcome CSV.    |
//|      positionId, producing a unified feature+outcome CSV.        |
//|                                                                  |
//|  V33'den degisiklik (V30 koduna gore):                          |
//|    1) PositionTracker struct: acik pozisyon basi MAE/MFE        |
//|       OnTick'te anlık olarak guncellenir                        |
//|    2) WriteTradeRow: mae_pts, mfe_pts, sl_pts, r_multiple,      |
//|       duration_min, bar_count, exit_reason kolonlari eklendi    |
//|    3) WriteEntryRow: sl_pts kolonu eklendi                      |
//|    4) OnTradeTransaction: DEAL_ENTRY_IN -> tracker ac;          |
//|       DEAL_ENTRY_OUT -> MAE/MFE ile yaz, tracker kapat         |
//|  Strategy: Donchian Breakout (M15) + H1 Trend Filter             |
//|             + C3 exit (trailing ON, BE OFF)                      |
//|             + Signal Quality Score (WEIGHTED, threshold INPUT, 0-100)
//|             + GRADUATED REGIME (ATR pct binary gate, ADX gate)    |
//|                                                                  |
//|  V24'TEN DEGISIKLIKLER:                                          |
//|    1) Spread normalizasyonu: ATR oranina gore opsiyonel          |
//|    2) Breakout + range expansion ayrimi (quality max 100 sabit)   |
//|    3) Entry journal: acilis aninda CSV satiri                     |
//|    4) Quality bucket closed-trade analizi (PF / winrate)          |
//|    5) Verbose debug gate                                         |
//|                                                                  |
//|  TestVariant enum -> tek dropdown ile 4 test:                    |
//|     E1_NO_FILTER       = baseline (filtre yok)                   |
//|     E2_ADX_ONLY        = sadece ADX(14) > threshold              |
//|     E3_ATR_QUALITY     = ATR quality icinde (ADX yok)            |
//|     E4_ADX_AND_ATR     = ADX gate + ATR quality                  |
//|                                                                  |
//|  Donchian/H1/risk/session/exit (C3): SABIT                      |
//|  Quality threshold + rejim filtresi optimize ediliyor            |
//|                                                                  |
//|  Symbol  : XAUUSD ONLY (brief)                                   |
//|  Capital : $100 startable (MaxLot=0.05 hard cap)                 |
//|  Sessions: Turkey 10:00-13:00 + 15:30-18:30 (brief)              |
//+------------------------------------------------------------------+
#property copyright "İnan Quant V33 - MAE/MFE Trade Quality Edition"
#property link      ""
#property version   "33.00"
#property strict

#include <Trade\Trade.mqh>

//================================ ENUM =============================
enum ENUM_REGIME_VARIANT
{
   VARIANT_E1_NO_FILTER        = 0,  // no regime filter (baseline)
   VARIANT_E2_ADX_ONLY         = 1,  // ADX(14) > threshold (trend filter)
   VARIANT_E3_ATR_QUALITY      = 2,  // ATR quality icinde (ADX yok)
   VARIANT_E4_ADX_AND_ATR      = 3   // ADX gate + ATR quality (en siki)
};

enum ENUM_NEWS_MODE
{
   NEWS_MANUAL   = 0,  // manuel TR saat araliklari
   NEWS_CALENDAR = 1   // otomatik MT5 Calendar
};

//================================ INPUTS ===========================
//--- TEST VARIANT (V25 - diagnostics & normalization)
input ENUM_REGIME_VARIANT InpRegimeVariant = VARIANT_E1_NO_FILTER;  // hangi test variant

//--- Regime filter parametreleri
input int     InpADXPeriod          = 14;
input double  InpADXThreshold       = 20.0;    // V24: 25->20 (optimize: 18/20/22/25/28)
input int     InpATRPctLookback     = 100;   // ATR percentile icin lookback bar
input double  InpATRPctThreshold    = 0.50;  // 0.50 = medyan

//--- Quality Score (V24: threshold artik input, optimize edilebilir)
input int     InpQualityThreshold   = 85;       // 0-100 arasi, optimize: 60-90

//--- Genel
input string  InpComment            = "İnanV33";
input int     InpMagicNumber        = 19000924;
input bool    InpEnforceSymbolXAU   = true;       // sembol XAUUSD degilse uyari + dur

//--- Risk yonetimi (brief: %1-2 risk, $100 sermaye)
input double  InpRiskPercent        = 1.5;
input double  InpMaxLotSize         = 0.05;
input int     InpMinSLPoints        = 200;
input bool    InpUseAccountAwareLot = true;
input double  InpMaxLotPerBalance   = 0.0001;

//--- Donchian Breakout Strategy (V22 SABIT C3 config)
input int     InpDonchianPeriod     = 12;
input bool    InpRequireMomentumCandle = true;
input double  InpMinBodyRatio       = 0.30;

//--- H1 Trend Filter
input bool    InpUseH1TrendFilter   = true;
input int     InpH1FastMA           = 50;
input int     InpH1SlowMA           = 200;
input int     InpH1MinTrendPoints   = 800;

//--- ATR-based SL/TP
input int     InpATRPeriod          = 14;
input double  InpATR_SLMultiplier   = 2.5;
input double  InpRRRatio            = 2.0;
input int     InpMinATRPoints       = 100;

//--- Trailing & Break-Even (V22 C3: trailing ON, BE OFF SABIT)
input bool    InpUseTrailing        = true;        // C3 sabit
input int     InpTrailingStartPts   = 500;
input double  InpTrailingATRMult    = 2.5;
input bool    InpUseBreakEven       = false;       // C3 sabit OFF
input int     InpBreakEvenPts       = 400;
input int     InpBreakEvenBufferPts = 30;

//--- Time-based exit
input int     InpMaxBarsInTrade     = 25;

//--- Session (Turkey time, brief geregi)
input bool    InpUseSessionFilter   = true;
input int     InpBrokerToTRHourOffset = 0;
input int     InpMorning_Start_TR_Hour  = 10;
input int     InpMorning_End_TR_Hour    = 13;
input int     InpAfternoon_Start_TR_Hour = 15;
input int     InpAfternoon_Start_TR_Min  = 30;
input int     InpAfternoon_End_TR_Hour   = 18;
input int     InpAfternoon_End_TR_Min    = 30;

//--- Risk caps
input int     InpMaxTradesPerDay    = 5;
input int     InpMaxPositions       = 1;
input double  InpDailyLossLimitPct  = 3.0;

//--- DD brake (sustainability)
input bool    InpUseEquityDDBrake   = true;
input double  InpEquityDDLimitPct   = 15.0;

//--- Spread/news filter
input int     InpMaxSpreadPoints    = 35;
input bool    InpUseNewsFilter      = false;
input ENUM_NEWS_MODE InpNewsMode    = NEWS_CALENDAR; // haber filtre modu
input string  InpNewsCurrency       = "USD";         // takvimde hangi para birimi
input int     InpNewsImportance     = 2;             // min onem: 1=low, 2=medium, 3=high
input int     InpNewsHoursAhead     = 24;            // kac saat ileriye haber bakilacak
input int     InpNewsTimeOffsetHours = 3;            // takvim saatine eklenecek saat (TR icin +3)
input int     InpNewsBufferMinutes  = 15;            // haberden once/sonra engelleme suresi (dk)
input string  InpNewsTimes_TR       = "";            // MANUEL mod icin: "HH:MM-HH:MM;..."
//--- Diagnostic & Journal
input bool    InpUseDiagnostic      = true;
input bool    InpUseTradeJournal    = true;

//--- Monte Carlo Simulation (V33)
input bool    InpUseMonteCarlo      = true;   // backtest bitince MC raporu yaz
input int     InpMCSimulations      = 1000;   // permutasyon sayisi
input double  InpMCRuinDDPct        = 20.0;   // ruin esigi: max DD % (orn. 20%)
input double  InpMCStartBalance     = 0.0;    // 0 = account balance kullan

//--- V29: Cok donemli rejim testi (diagnostic kirilimi icin)
input bool    InpUseRegimeBreakdown = true;     // V29: rejim bazli diagnostic kirilimi ac/kapat
input string  InpRegimePeriods      = "2013 Taper Tantrum|2013.04.01|2013.07.15;2019 Yukselis|2019.06.01|2019.09.15;2020 COVID Soku|2020.02.15|2020.08.15;2021 Yatay|2021.01.01|2021.09.01;2022 Faiz Artisi|2022.03.01|2022.10.15"; // ad|baslangic|bitis;ad|baslangic|bitis;...

//--- Misc
input bool    InpAllowOnNewBarOnly  = true;

//--- Visual
input bool    InpShowNWEnvelope     = true;
input bool    InpShowDonchianChannel = true;
input color   InpDonchianUpperColor = clrDodgerBlue;
input color   InpDonchianLowerColor = clrTomato;

//--- Quality Score logging
input bool    InpLogQualityScores   = false;       // V24: gurultuyu azalt

//--- V25 iyilestirmeler
input bool    InpUseSpreadATRNorm    = true;    // #2: spread'i ATR'ye gore normalize et
input bool    InpUseRangeExpansion   = false;   // #3: breakout skoruna range expansion (optimize sonrasi ac)
input bool    InpEnableEntryJournal   = true;    // #9: giriste de journal yaz
input bool    InpVerboseDebug        = false;   // #10: detayli debug print

//================================ DEFINES ==========================
#define DIAG_FILENAME    "İnan_Diag_V33.txt"
#define TRADES_FILENAME  "İnan_Trades_V33.csv"
#define ENTRIES_FILENAME "İnan_Entries_V33.csv"

//================================ GLOBALS ==========================
CTrade       g_trade;
int          g_h_atr_M15      = INVALID_HANDLE;
int          g_h_adx_M15      = INVALID_HANDLE;
int          g_h_ma_H1_fast   = INVALID_HANDLE;
int          g_h_ma_H1_slow   = INVALID_HANDLE;
int          g_h_ma_D1_fast   = INVALID_HANDLE;
int          g_h_ma_D1_slow   = INVALID_HANDLE;
int          g_h_atr_D1       = INVALID_HANDLE;
int          g_h_atr_H4       = INVALID_HANDLE;
int          g_h_nw_envelope  = INVALID_HANDLE;
string       g_donchUpName    = "V33_DonchUpper";
string       g_donchLoName    = "V33_DonchLower";

// V25: variant'a gore aktive edilen filter flag'leri
bool         g_useADXFilter   = false;
bool         g_useATRPctFilter = false;
int          g_qualityThreshold = 85;   // V24: OnInit'te InpQualityThreshold'dan alinir
string       g_variantName    = "E1_NO_FILTER";
double       g_pointSize      = 0.0;
int          g_digits         = 0;
datetime     g_lastBarTime    = 0;
datetime     g_lastEntryBarTime = 0;
double       g_dayStartBalance = 0.0;
int          g_dayDate        = 0;
int          g_tradesToday    = 0;
double       g_peakEquity     = 0.0;
bool         g_ddBrakeActive  = false;


string       g_lastTradeResult = "NONE";
double       g_lastTradeProfit = 0.0;
int          g_lossStreak      = 0;
long         g_timeExitPosIds[];

long         g_posIds[];
int          g_posQ[];

struct QualityBucketStats
{
   long trades;
   long wins;
   double grossProfit;
   double grossLoss;
};
QualityBucketStats g_qBuckets[5];

// V33: news filter windows (manual + MT5 Calendar)
struct NewsWindow
{
   int startMin;
   int endMin;
};
NewsWindow g_newsWindows[];
bool       g_newsParsed = false;
int        g_calendarNewsCount = 0;
datetime   g_lastNewsRefresh = 0;

// Diagnostic counters
struct DiagCounters
{
   long ticks;
   long sigCalls;
   long entriesBuy;
   long entriesSell;
   long rej_session;
   long rej_dailyLoss;
   long rej_maxTrades;
   long rej_maxPositions;
   long rej_spread;
   long rej_ddBrake;
   long rej_sameBar;
   long rej_atrTooLow;
   long rej_h1NotTrending;
   long rej_h1WrongSide;
   long rej_noBreakout;
   long rej_noMomentum;
   long rej_lotTooSmall;
   long rej_lowQuality;     // V22: signal quality
   long rej_adxLow;         // V23: ADX < threshold
   long rej_atrLow;         // V23: ATR < percentile
   long rej_news;         // V33: news filter
   long entryAttempts;
   long h1UpDetected;
   long h1DownDetected;
   long h1NoTrend;
   // V22: quality score histogram (0-24, 25-49, 50-74, 75-99, 100)
   long quality_0_24;
   long quality_25_49;
   long quality_50_74;
   long quality_75_99;
   long quality_100_120;
};
DiagCounters g_diag;

// V29: Rejim bazli kirilim (cok donemli test)
string       g_regimeNames[];
datetime     g_regimeStart[];
datetime     g_regimeEnd[];
int          g_curRegimeIdx   = -1;     // -1 = rejim atanmamis (kapsam disi / tanimsiz)
int          g_diagSlot       = 0;      // her tick basinda hesaplanir, g_diagR/g_qBucketsR index'i
DiagCounters g_diagR[];                 // index 0..N-1 = tanimli rejimler, index N = UNASSIGNED
QualityBucketStats g_qBucketsR[];       // flatten: index = regimeIdx*5 + bucket
int          g_posRegime[];             // g_posIds ile paralel: pozisyon hangi rejim slotunda acildi

// V33: MAE/MFE per-pozisyon takip
struct PositionTracker
{
   long     posId;
   int      direction;   // 1=BUY, -1=SELL
   double   openPrice;   // giris fiyati
   double   slPts;       // SL mesafesi (points)
   double   lot;         // lot buyuklugu
   datetime openTime;    // giris zamani
   double   mae;         // max aleyhte excursion (points, negatif veya 0)
   double   mfe;         // max lehte excursion (points, pozitif veya 0)
};
PositionTracker g_posTrackers[];

//================================ HELPERS ==========================
double Pts(int points) { return points * g_pointSize; }

int QualityBucketIndex(int score)
{
   if(score < 25)  return 0;
   if(score < 50)  return 1;
   if(score < 75)  return 2;
   if(score < 100) return 3;
   return 4;
}

int FindPositionQualityIndex(long posId)
{
   int total = ArraySize(g_posIds);
   for(int i=total-1; i>=0; i--)
   {
      if(g_posIds[i] == posId) return i;
   }
   return -1;
}

void StorePositionQuality(long posId, int qualityScore, int regimeSlot)
{
   int n = ArraySize(g_posIds);
   ArrayResize(g_posIds, n + 1);
   ArrayResize(g_posQ, n + 1);
   ArrayResize(g_posRegime, n + 1);
   g_posIds[n] = posId;
   g_posQ[n] = qualityScore;
   g_posRegime[n] = regimeSlot;
}

void UpdateQualityBucketStats(long posId, double profit)
{
   int idx = FindPositionQualityIndex(posId);
   if(idx < 0) return;
   int bucket = QualityBucketIndex(g_posQ[idx]);
   g_qBuckets[bucket].trades++;
   if(profit > 0.0)
   {
      g_qBuckets[bucket].wins++;
      g_qBuckets[bucket].grossProfit += profit;
   }
   else if(profit < 0.0)
   {
      g_qBuckets[bucket].grossLoss += -profit;
   }

   // V29: rejim bazli quality bucket guncelle
   int rSlot = g_posRegime[idx];
   int rIdx  = rSlot*5 + bucket;
   if(rIdx >= 0 && rIdx < ArraySize(g_qBucketsR))
   {
      g_qBucketsR[rIdx].trades++;
      if(profit > 0.0)
      {
         g_qBucketsR[rIdx].wins++;
         g_qBucketsR[rIdx].grossProfit += profit;
      }
      else if(profit < 0.0)
      {
         g_qBucketsR[rIdx].grossLoss += -profit;
      }
   }
}

void GetTurkeyTime(datetime t, int &hour, int &minute, int &dayOfWeek)
{
   MqlDateTime dt;
   TimeToStruct(t, dt);
   int trHour = dt.hour + InpBrokerToTRHourOffset;
   if(trHour >= 24) { trHour -= 24; }
   if(trHour < 0)   { trHour += 24; }
   hour      = trHour;
   minute    = dt.min;
   dayOfWeek = dt.day_of_week;
}

bool IsInTradingSession()
{
   if(!InpUseSessionFilter) return true;
   int hour, minute, dow;
   GetTurkeyTime(TimeCurrent(), hour, minute, dow);
   if(dow == 0 || dow == 6) return false;
   if(hour >= InpMorning_Start_TR_Hour && hour < InpMorning_End_TR_Hour) return true;
   int curMinutes = hour * 60 + minute;
   int aftStart   = InpAfternoon_Start_TR_Hour * 60 + InpAfternoon_Start_TR_Min;
   int aftEnd     = InpAfternoon_End_TR_Hour   * 60 + InpAfternoon_End_TR_Min;
   if(curMinutes >= aftStart && curMinutes < aftEnd) return true;
   return false;
}

//+------------------------------------------------------------------+
//| V33: News filter helpers (manual + MT5 Calendar)                  |
//| Format: "HH:MM-HH:MM;HH:MM-HH:MM" (TR saat dilimi)                |
//+------------------------------------------------------------------+
int TimeStrToMinutes(string s)
{
   int colonPos = StringFind(s, ":");
   if(colonPos < 0) return -1;
   string hourStr = StringSubstr(s, 0, colonPos);
   string minStr  = StringSubstr(s, colonPos + 1);
   int h = (int)StringToInteger(hourStr);
   int m = (int)StringToInteger(minStr);
   if(h < 0 || h > 23 || m < 0 || m > 59) return -1;
   return h * 60 + m;
}

void ParseNewsTimes()
{
   ArrayResize(g_newsWindows, 0);
   g_newsParsed = false;
   if(StringLen(InpNewsTimes_TR) == 0) return;

   string intervals[];
   int n = StringSplit(InpNewsTimes_TR, ';', intervals);
   if(n <= 0) return;

   for(int i=0; i<n; i++)
   {
      string interval = intervals[i];
      int dashPos = StringFind(interval, "-");
      if(dashPos < 0) continue;

      string startStr = StringSubstr(interval, 0, dashPos);
      string endStr   = StringSubstr(interval, dashPos + 1);
      int startMin = TimeStrToMinutes(startStr);
      int endMin   = TimeStrToMinutes(endStr);
      if(startMin < 0 || endMin < 0) continue;

      int idx = ArraySize(g_newsWindows);
      ArrayResize(g_newsWindows, idx + 1);
      g_newsWindows[idx].startMin = startMin;
      g_newsWindows[idx].endMin   = endMin;
   }
   g_newsParsed = true;
}

bool IsInNewsWindow()
{
   if(!InpUseNewsFilter) return false;
   // Refresh OnInit/DailyReset'te yapilir; burada tekrar cagirmayiz ( Calendar API maliyetli)
   if(!g_newsParsed) return false;
   if(ArraySize(g_newsWindows) == 0) return false;

   int hour, minute, dow;
   GetTurkeyTime(TimeCurrent(), hour, minute, dow);
   int curMin = hour * 60 + minute;

   for(int i=0; i<ArraySize(g_newsWindows); i++)
   {
      int startMin = g_newsWindows[i].startMin - InpNewsBufferMinutes;
      int endMin   = g_newsWindows[i].endMin   + InpNewsBufferMinutes;
      if(startMin < 0)   startMin = 0;
      if(endMin > 1440) endMin = 1440;
      if(curMin >= startMin && curMin <= endMin) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| V33: MT5 Economic Calendar'dan otomatik haber cekme             |
//+------------------------------------------------------------------+
void LoadCalendarNews()
{
   ArrayResize(g_newsWindows, 0);
   g_newsParsed = false;
   g_calendarNewsCount = 0;
   g_lastNewsRefresh = TimeCurrent();

   if(StringLen(InpNewsCurrency) == 0) return;

   datetime fromTime = TimeCurrent();
   datetime toTime   = fromTime + InpNewsHoursAhead * 3600;

   MqlCalendarValue values[];
   int n = CalendarValueHistory(values, fromTime, toTime, NULL, InpNewsCurrency);
   if(n <= 0)
   {
      if(InpVerboseDebug)
         Print("V33 Calendar: no events for ", InpNewsCurrency, " ahead ", InpNewsHoursAhead, "h");
      return;
   }

   for(int i=0; i<n; i++)
   {
      if(values[i].event_id == 0) continue;

      MqlCalendarEvent event;
      if(!CalendarEventById(values[i].event_id, event))
         continue;

      if(event.importance < InpNewsImportance)
         continue;

      // Takvim saatini TR'ye cevir (varsayim: UTC + offset)
      MqlDateTime dt;
      TimeToStruct(values[i].time + InpNewsTimeOffsetHours * 3600, dt);
      int newsMin = dt.hour * 60 + dt.min;

      int idx = ArraySize(g_newsWindows);
      ArrayResize(g_newsWindows, idx + 1);
      g_newsWindows[idx].startMin = newsMin;
      g_newsWindows[idx].endMin   = newsMin;
      g_calendarNewsCount++;

      if(InpVerboseDebug)
      {
         Print("V33 Calendar news: ", TimeToString(values[i].time, TIME_DATE|TIME_MINUTES),
               " TR=", StringFormat("%02d:%02d", dt.hour, dt.min),
               " imp=", event.importance,
               " evt=", event.name);
      }
   }

   g_newsParsed = true;
   if(InpUseDiagnostic)
      Print("V33 Calendar loaded ", g_calendarNewsCount, " windows for ", InpNewsCurrency,
            " (imp>=", InpNewsImportance, ", ahead=", InpNewsHoursAhead, "h, offset=", InpNewsTimeOffsetHours, "h)");
}

//+------------------------------------------------------------------+
//| V33: News filter pencerelerini moda gore refresh et                |
//+------------------------------------------------------------------+
void RefreshNewsWindows()
{
   if(!InpUseNewsFilter)
   {
      ArrayResize(g_newsWindows, 0);
      g_newsParsed = false;
      g_calendarNewsCount = 0;
      return;
   }

   if(InpNewsMode == NEWS_MANUAL)
      ParseNewsTimes();
   else
      LoadCalendarNews();
}

double CalculateLot(double slPoints)
{
   double balance     = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney   = balance * InpRiskPercent / 100.0;
   double tickValue   = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize    = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickValue <= 0 || tickSize <= 0 || g_pointSize <= 0 || slPoints <= 0)
      return 0.0;
   double pointVal    = tickValue * (g_pointSize / tickSize);
   double lot         = riskMoney / (slPoints * pointVal);

   double minLot      = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot      = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot     = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(stepLot <= 0) stepLot = 0.01;
   lot = MathFloor(lot / stepLot) * stepLot;

   if(lot > InpMaxLotSize) lot = InpMaxLotSize;
   if(InpUseAccountAwareLot)
   {
      double accountCap = balance * InpMaxLotPerBalance;
      if(accountCap < lot) lot = MathFloor(accountCap / stepLot) * stepLot;
   }
   if(lot < minLot)  return 0.0;
   if(lot > maxLot)  lot = maxLot;
   return lot;
}

bool IsNewBar()
{
   datetime cur = iTime(_Symbol, _Period, 0);
   if(cur != g_lastBarTime)
   {
      g_lastBarTime = cur;
      return true;
   }
   return false;
}

int GetH1Trend()
{
   if(!InpUseH1TrendFilter) return 1;
   double fast[2], slow[2];
   if(CopyBuffer(g_h_ma_H1_fast, 0, 0, 2, fast) <= 0) return 0;
   if(CopyBuffer(g_h_ma_H1_slow, 0, 0, 2, slow) <= 0) return 0;
   double diff = fast[0] - slow[0];
   double diffPts = MathAbs(diff) / g_pointSize;
   if(diffPts < InpH1MinTrendPoints) return 0;
   if(diff > 0) return  1;
   if(diff < 0) return -1;
   return 0;
}

//+------------------------------------------------------------------+
//| V22: Get H1 trend strength in POINTS (raw mesafe)                |
//+------------------------------------------------------------------+
double GetH1TrendStrength()
{
   double fast[1], slow[1];
   if(CopyBuffer(g_h_ma_H1_fast, 0, 0, 1, fast) <= 0) return 0;
   if(CopyBuffer(g_h_ma_H1_slow, 0, 0, 1, slow) <= 0) return 0;
   return MathAbs(fast[0] - slow[0]) / g_pointSize;
}

//+------------------------------------------------------------------+
//| V33: Get H1 trend strength as PERCENT of slow EMA (normalized)   |
//+------------------------------------------------------------------+
double GetH1TrendStrengthPct()
{
   double fast[1], slow[1];
   if(CopyBuffer(g_h_ma_H1_fast, 0, 0, 1, fast) <= 0) return 0.0;
   if(CopyBuffer(g_h_ma_H1_slow, 0, 0, 1, slow) <= 0) return 0.0;
   double slowPrice = slow[0];
   if(slowPrice <= 0.0) return 0.0;
   double diff = MathAbs(fast[0] - slow[0]);
   return diff / slowPrice * 100.0;
}

//+------------------------------------------------------------------+
//| V33: D1 trend strength (EMA50-200 / slow EMA)                   |
//+------------------------------------------------------------------+
double GetD1TrendStrengthPct()
{
   double fast[1], slow[1];
   if(CopyBuffer(g_h_ma_D1_fast, 0, 0, 1, fast) <= 0) return 0.0;
   if(CopyBuffer(g_h_ma_D1_slow, 0, 0, 1, slow) <= 0) return 0.0;
   double slowPrice = slow[0];
   if(slowPrice <= 0.0) return 0.0;
   return MathAbs(fast[0] - slow[0]) / slowPrice * 100.0;
}

//+------------------------------------------------------------------+
//| V33: D1 ATR percentile (VIX-like market-wide volatility proxy)   |
//+------------------------------------------------------------------+
double GetD1ATRPercentile()
{
   int lookback = InpATRPctLookback;
   if(lookback < 10) lookback = 10;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(g_h_atr_D1, 0, 0, lookback, buf) <= 0) return 0.5;
   double current = buf[0];
   int below = 0;
   for(int i=0; i<lookback; i++)
      if(buf[i] < current) below++;
   return (double)below / (double)lookback;
}

//+------------------------------------------------------------------+
//| V33: Market regime (TREND / RANGE / MIXED)                       |
//| H1 ve D1 trend strength threshold'larina gore.                   |
//+------------------------------------------------------------------+
string DetermineMarketRegime()
{
   double h1 = GetH1TrendStrengthPct();
   double d1 = GetD1TrendStrengthPct();
   if(h1 >= 0.20 && d1 >= 0.10) return "TREND";
   if(h1 < 0.10 && d1 < 0.05)  return "RANGE";
   return "MIXED";
}

//+------------------------------------------------------------------+
//| V33: Higher timeframe ATR (H4)                                     |
//+------------------------------------------------------------------+
double GetH4ATRPoints()
{
   double atr[1];
   if(CopyBuffer(g_h_atr_H4, 0, 0, 1, atr) <= 0) return 0.0;
   return atr[0] / g_pointSize;
}

//+------------------------------------------------------------------+
//| V33: ATR slope (M15 ATR trend)                                     |
//+------------------------------------------------------------------+
double GetATRSlope()
{
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(g_h_atr_M15, 0, 0, 11, buf) <= 0) return 0.0;
   double a0  = buf[0];
   double a5  = (ArraySize(buf) > 5) ? buf[5] : a0;
   double a10 = (ArraySize(buf) > 10) ? buf[10] : a5;
   if(a5 <= 0.0 || a10 <= 0.0) return 0.0;
   return (a0 - a10) / a10;
}

//+------------------------------------------------------------------+
//| V33: ADX slope (M15 ADX trend)                                     |
//+------------------------------------------------------------------+
double GetADXSlope()
{
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(g_h_adx_M15, 0, 0, 6, buf) <= 0) return 0.0;
   double a0 = buf[0];
   double a5 = (ArraySize(buf) > 5) ? buf[5] : a0;
   return a0 - a5;
}

//+------------------------------------------------------------------+
//| V33: Previous completed bar tick volume                            |
//+------------------------------------------------------------------+
long GetTickVolume()
{
   return iVolume(_Symbol, _Period, 1);
}

//+------------------------------------------------------------------+
//| V33: Market session (London/NY/Overlap/Asia/Other) in TR time      |
//+------------------------------------------------------------------+
string GetSession()
{
   int hour, minute, dow;
   GetTurkeyTime(TimeCurrent(), hour, minute, dow);
   int min = hour * 60 + minute;
   bool london = (min >= 11*60 && min < 20*60);
   bool ny     = (min >= 16*60 || min < 1*60);
   if(london && ny) return "OVERLAP";
   if(london)       return "LONDON";
   if(ny)           return "NEWYORK";
   if(min >= 3*60 && min < 12*60) return "ASIA";
   return "OTHER";
}

//+------------------------------------------------------------------+
//| V33: Trade context update (previous result, loss streak)           |
//+------------------------------------------------------------------+
void UpdateTradeContext(double profit)
{
   g_lastTradeProfit = profit;
   if(profit > 0.0)
   {
      g_lastTradeResult = "WIN";
      g_lossStreak = 0;
   }
   else
   {
      g_lastTradeResult = "LOSS";
      g_lossStreak++;
   }
}

//+------------------------------------------------------------------+
//| V33: Time exit flag helpers                                        |
//+------------------------------------------------------------------+
void MarkTimeExit(long posId)
{
   int n = ArraySize(g_timeExitPosIds);
   ArrayResize(g_timeExitPosIds, n + 1);
   g_timeExitPosIds[n] = posId;
}

bool IsTimeExit(long posId)
{
   int total = ArraySize(g_timeExitPosIds);
   for(int i=total-1; i>=0; i--)
   {
      if(g_timeExitPosIds[i] == posId)
      {
         for(int j=i; j<total-1; j++)
            g_timeExitPosIds[j] = g_timeExitPosIds[j+1];
         ArrayResize(g_timeExitPosIds, total-1);
         return true;
      }
   }
   return false;
}

void UpdateDonchianVisual()
{
   if(!InpShowDonchianChannel) return;
   int n = InpDonchianPeriod;
   double highs[], lows[];
   ArraySetAsSeries(highs, true);
   ArraySetAsSeries(lows, true);
   if(CopyHigh(_Symbol, _Period, 2, n, highs) <= 0) return;
   if(CopyLow(_Symbol, _Period, 2, n, lows)  <= 0) return;
   double up = highs[ArrayMaximum(highs, 0, n)];
   double lo = lows [ArrayMinimum(lows,  0, n)];

   if(ObjectFind(0, g_donchUpName) < 0)
   {
      ObjectCreate(0, g_donchUpName, OBJ_HLINE, 0, 0, up);
      ObjectSetInteger(0, g_donchUpName, OBJPROP_COLOR, InpDonchianUpperColor);
      ObjectSetInteger(0, g_donchUpName, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, g_donchUpName, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, g_donchUpName, OBJPROP_BACK, false);
      ObjectSetString (0, g_donchUpName, OBJPROP_TEXT, "V33 Donch Upper");
   }
   else ObjectSetDouble(0, g_donchUpName, OBJPROP_PRICE, up);

   if(ObjectFind(0, g_donchLoName) < 0)
   {
      ObjectCreate(0, g_donchLoName, OBJ_HLINE, 0, 0, lo);
      ObjectSetInteger(0, g_donchLoName, OBJPROP_COLOR, InpDonchianLowerColor);
      ObjectSetInteger(0, g_donchLoName, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, g_donchLoName, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, g_donchLoName, OBJPROP_BACK, false);
      ObjectSetString (0, g_donchLoName, OBJPROP_TEXT, "V33 Donch Lower");
   }
   else ObjectSetDouble(0, g_donchLoName, OBJPROP_PRICE, lo);
}

//+------------------------------------------------------------------+
//| Donchian breakout: 1=long, -1=short, 0=none                       |
//| Also returns donchLevel via reference (for quality scoring)       |
//+------------------------------------------------------------------+
int CheckDonchianBreakout(double &donchLevel)
{
   int n = InpDonchianPeriod;
   double highs[], lows[];
   ArraySetAsSeries(highs, true);
   ArraySetAsSeries(lows, true);
   if(CopyHigh(_Symbol, _Period, 2, n, highs) <= 0) return 0;
   if(CopyLow(_Symbol, _Period, 2, n, lows)  <= 0) return 0;

   double maxHigh = highs[ArrayMaximum(highs, 0, n)];
   double minLow  = lows [ArrayMinimum(lows,  0, n)];

   double close1 = iClose(_Symbol, _Period, 1);
   if(close1 <= 0) return 0;

   if(close1 > maxHigh) { donchLevel = maxHigh; return  1; }
   if(close1 < minLow ) { donchLevel = minLow;  return -1; }
   return 0;
}

bool IsMomentumCandle(int direction)
{
   if(!InpRequireMomentumCandle) return true;
   double o = iOpen (_Symbol, _Period, 1);
   double c = iClose(_Symbol, _Period, 1);
   double h = iHigh (_Symbol, _Period, 1);
   double l = iLow  (_Symbol, _Period, 1);
   double range = h - l;
   if(range <= 0) return false;
   double body = MathAbs(c - o);
   double bodyRatio = body / range;
   if(bodyRatio < InpMinBodyRatio) return false;
   if(direction > 0 && c <= o) return false;
   if(direction < 0 && c >= o) return false;
   return true;
}

double GetATRPoints()
{
   double atr[1];
   if(CopyBuffer(g_h_atr_M15, 0, 0, 1, atr) <= 0) return 0.0;
   return atr[0] / g_pointSize;
}

//+------------------------------------------------------------------+
//| ADX okuyucu (main line, son kapanmis bar)                        |
//+------------------------------------------------------------------+
double GetADX()
{
   double adx[1];
   if(g_h_adx_M15 == INVALID_HANDLE) return 0.0;
   if(CopyBuffer(g_h_adx_M15, 0, 0, 1, adx) <= 0) return 0.0;
   return adx[0];
}

//+------------------------------------------------------------------+
//| Mevcut ATR son N-bar percentile rank (0.0-1.0)                   |
//| 0.0 = en dusuk volatil, 1.0 = en yuksek volatil                  |
//+------------------------------------------------------------------+
double GetATRPercentile()
{
   int lookback = InpATRPctLookback;
   if(lookback < 10) lookback = 10;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(g_h_atr_M15, 0, 0, lookback, buf) <= 0) return 0.5;
   double current = buf[0];   // ArraySetAsSeries -> [0] = en yeni
   int below = 0;
   for(int i=0; i<lookback; i++)
      if(buf[i] < current) below++;
   return (double)below / (double)lookback;
}

//+------------------------------------------------------------------+
//| V33: Rejim filtresi gate                                         |
//| ADX: binary gate (variant'a gore aktif)                          |
//| ATR percentile: binary gate (V27'de quality score'dan cikarildi) |
//| return: true -> trade'e izin, false -> red                       |
//+------------------------------------------------------------------+
bool PassRegimeFilter()
{
   if(g_useADXFilter)
   {
      double adx = GetADX();
      if(adx < InpADXThreshold)
      {
         g_diag.rej_adxLow++; g_diagR[g_diagSlot].rej_adxLow++;
         return false;
      }
   }
   // V33: E3/E4 variant'larinda ATR percentile binary gate olarak calisir (quality bonus kalkti)
   if(g_useATRPctFilter)
   {
      double atrPct = GetATRPercentile();
      if(atrPct < InpATRPctThreshold)
      {
         g_diag.rej_atrLow++; g_diagR[g_diagSlot].rej_atrLow++;
         return false;
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| V33: SIGNAL QUALITY SCORE (0-100, WEIGHTED)                      |
//|                                                                  |
//| 4 AGIRLIKLI bilesen (ATR percentile tekrari kaldirildi):         |
//|   1) Breakout strength: %40 agirlik (max 40pt)                   |
//|      (close - donchLevel) / ATR                                   |
//|      >= 0.50 -> 40, >=0.30 -> 30, >=0.15 -> 20, else 10          |
//|   2) H1 trend strength: %30 agirlik (max 30pt)                   |
//|      |fast-slow| / slowEMA (normalize)                            |
//|      >= 0.50% -> 30, >=0.30% -> 22, >=0.20% -> 15, else 8         |
//|   3) Body ratio: %20 agirlik (max 20pt)                          |
//|      >= 0.70 -> 20, >=0.50 -> 15, >=0.40 -> 10, else 5            |
//|   4) Spread: %10 agirlik (max 10pt)                              |
//|      <= 15 -> 10, <=20 -> 8, <=25 -> 5, else 3                    |
//|                                                                  |
//| Wick cezasi (V27): breakout yonundeki fitil buyukse skor duser     |
//| Toplam: 0-100                                                    |
//+------------------------------------------------------------------+
int CalculateQualityScore(int direction, double donchLevel, double atrPts)
{
   int score = 0;

   // Bar [1] (son kapanmis bar)
   double o = iOpen (_Symbol, _Period, 1);
   double c = iClose(_Symbol, _Period, 1);
   double h = iHigh (_Symbol, _Period, 1);
   double l = iLow  (_Symbol, _Period, 1);
   double range = h - l;
   if(range <= 0 || atrPts <= 0) return 0;

   //--- 1) Breakout strength / range expansion
   double brkPts;
   if(direction > 0)
      brkPts = (c - donchLevel) / g_pointSize;
   else
      brkPts = (donchLevel - c) / g_pointSize;
   double brkATRRatio = brkPts / atrPts;
   if(InpUseRangeExpansion)
   {
      if(brkATRRatio >= 0.50)      score += 30;
      else if(brkATRRatio >= 0.30) score += 22;
      else if(brkATRRatio >= 0.15) score += 15;
      else                          score += 8;

      double rangeRatio = range / (atrPts * g_pointSize);
      if(rangeRatio >= 1.5)        score += 10;
      else if(rangeRatio >= 1.2)   score += 7;
      else if(rangeRatio >= 1.0)   score += 4;
      else                         score += 2;
   }
   else
   {
      if(brkATRRatio >= 0.50)      score += 40;
      else if(brkATRRatio >= 0.30) score += 30;
      else if(brkATRRatio >= 0.15) score += 20;
      else                          score += 10;
   }

   //--- 2) H1 trend strength: %30 agirlik (max 30pt) - normalized
   double trendPct = GetH1TrendStrengthPct();
   if(trendPct >= 0.50)      score += 30;
   else if(trendPct >= 0.30) score += 22;
   else if(trendPct >= 0.20) score += 15;
   else                       score += 8;

   //--- 3) Body ratio: %20 agirlik (max 20pt)
   double body = MathAbs(c - o);
   double bodyRatio = body / range;
   if(bodyRatio >= 0.70)      score += 20;
   else if(bodyRatio >= 0.50) score += 15;
   else if(bodyRatio >= 0.40) score += 10;
   else                        score += 5;

   //--- 4) Spread: %10 agirlik (max 10pt)
   long spreadPts = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(InpUseSpreadATRNorm)
   {
      double ratio = (atrPts > 0.0) ? (double)spreadPts / atrPts : 1.0;
      if(ratio <= 0.05)        score += 10;
      else if(ratio <= 0.10)   score += 8;
      else if(ratio <= 0.15)   score += 5;
      else                     score += 3;
   }
   else
   {
      if(spreadPts <= 15)      score += 10;
      else if(spreadPts <= 20) score += 8;
      else if(spreadPts <= 25) score += 5;
      else                      score += 3;
   }

   //--- 5) Wick penalty (V27): breakout yonundeki fitil buyukse ceza
   double wickRatio = 0.0;
   if(direction > 0)
      wickRatio = (h - c) / range;      // long breakout -> ust fitil
   else if(direction < 0)
      wickRatio = (c - l) / range;      // short breakout -> alt fitil

   if(wickRatio >= 0.40)      score -= 15;
   else if(wickRatio >= 0.25) score -= 8;
   else if(wickRatio >= 0.15) score -= 3;

   if(score < 0) score = 0;

   // Histogram (0-24, 25-49, 50-74, 75-99, 100)
   if(score < 25)       { g_diag.quality_0_24++; g_diagR[g_diagSlot].quality_0_24++; }
   else if(score < 50)  { g_diag.quality_25_49++; g_diagR[g_diagSlot].quality_25_49++; }
   else if(score < 75)  { g_diag.quality_50_74++; g_diagR[g_diagSlot].quality_50_74++; }
   else if(score < 100) { g_diag.quality_75_99++; g_diagR[g_diagSlot].quality_75_99++; }
   else                 { g_diag.quality_100_120++; g_diagR[g_diagSlot].quality_100_120++; }

   if(InpLogQualityScores)
   {
      if(InpUseRangeExpansion)
      {
         Print(StringFormat("V33 QUALITY %s score=%d/100 (brk30=%.2f range10=%.2f trendPct=%.2f body20=%.2f spread10=%d wick=%.2f)",
               (direction>0?"LONG":"SHORT"), score,
               brkATRRatio, range / (atrPts * g_pointSize), trendPct, bodyRatio, (int)spreadPts, wickRatio));
      }
      else
      {
         Print(StringFormat("V33 QUALITY %s score=%d/100 (brk40=%.2f trendPct=%.2f body20=%.2f spread10=%d wick=%.2f)",
               (direction>0?"LONG":"SHORT"), score,
               brkATRRatio, trendPct, bodyRatio, (int)spreadPts, wickRatio));
      }
   }

   return score;
}

int CountMyPositions()
{
   int total = PositionsTotal();
   int count = 0;
   for(int i=0; i<total; i++)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      count++;
   }
   return count;
}

bool OpenTrade(int direction, double atrPoints, int qualityScore, double donchLevel)
{
   double slPoints = atrPoints * InpATR_SLMultiplier;
   if(slPoints < InpMinSLPoints) slPoints = InpMinSLPoints;
   double tpPoints = slPoints * InpRRRatio;

   double lot = CalculateLot(slPoints);
   if(lot <= 0)
   {
      g_diag.rej_lotTooSmall++; g_diagR[g_diagSlot].rej_lotTooSmall++;
      return false;
   }

   double price, sl, tp;
   string comment = StringFormat("%s_%s_Q%d", InpComment, (direction>0?"B":"S"),
 qualityScore);
   bool ok = false;
   if(direction > 0)
   {
      price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      sl    = NormalizeDouble(price - Pts((int)slPoints), g_digits);
      tp    = NormalizeDouble(price + Pts((int)tpPoints), g_digits);
      ok = g_trade.Buy(lot, _Symbol, price, sl, tp, comment);
      if(ok) { g_diag.entriesBuy++; g_diagR[g_diagSlot].entriesBuy++; }
   }
   else
   {
      price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      sl    = NormalizeDouble(price + Pts((int)slPoints), g_digits);
      tp    = NormalizeDouble(price - Pts((int)tpPoints), g_digits);
      ok = g_trade.Sell(lot, _Symbol, price, sl, tp, comment);
      if(ok) { g_diag.entriesSell++; g_diagR[g_diagSlot].entriesSell++; }
   }
   if(ok)
   {
      ulong dt = g_trade.ResultDeal();
      if(dt != 0 && HistoryDealSelect(dt))
      {
         long posId = HistoryDealGetInteger(dt, DEAL_POSITION_ID);
         StorePositionQuality(posId, qualityScore, g_diagSlot);
      }

      WriteEntryRow(direction, atrPoints, qualityScore, donchLevel, lot, price, dt);
      g_lastEntryBarTime = g_lastBarTime;
      g_tradesToday++;
      Print("V33 ENTRY ", (direction>0?"BUY":"SELL"),
            " quality=", qualityScore, "/100",
            " lot=", DoubleToString(lot,2),
            " price=", DoubleToString(price, g_digits),
            " sl=", DoubleToString(sl, g_digits),
            " tp=", DoubleToString(tp, g_digits),
            " atrPts=", DoubleToString(atrPoints,1));
      if(InpVerboseDebug)
      {
         double adx = GetADX();
         double atrPct = GetATRPercentile();
         double spreadATR = (atrPoints > 0.0) ? (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) / atrPoints : 0.0;
         double trendPts = GetH1TrendStrength();
         double trendPct = GetH1TrendStrengthPct();
         double c = iClose(_Symbol, _Period, 1);
         double brkPts = (direction > 0) ? (c - donchLevel) / g_pointSize : (donchLevel - c) / g_pointSize;
         double brkATRRatio = (atrPoints > 0.0) ? brkPts / atrPoints : 0.0;
         Print(StringFormat("V33 DEBUG ENTRY %s adx=%.2f atrPct=%.2f spreadATR=%.3f trendPts=%.0f trendPct=%.2f%% brkATRRatio=%.2f",
               (direction>0?"BUY":"SELL"), adx, atrPct, spreadATR, trendPts, trendPct, brkATRRatio));
      }
   }
   else
   {
      Print("V33 ENTRY FAIL retcode=", g_trade.ResultRetcode(),
            " comment=", g_trade.ResultComment());
   }
   return ok;
}

void ManagePositions()
{
   int total = PositionsTotal();
   for(int i=total-1; i>=0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long type      = PositionGetInteger(POSITION_TYPE);
      double openPx  = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL   = PositionGetDouble(POSITION_SL);
      double curTP   = PositionGetDouble(POSITION_TP);
      datetime tOpen = (datetime)PositionGetInteger(POSITION_TIME);
      double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double curPx   = (type == POSITION_TYPE_BUY) ? bid : ask;

      // Time-based exit
      int barsHeld = iBarShift(_Symbol, _Period, tOpen, false);
      if(barsHeld >= InpMaxBarsInTrade)
      {
         MarkTimeExit(PositionGetInteger(POSITION_IDENTIFIER));
         g_trade.PositionClose(tk);
         Print("V33 TIME EXIT ticket=", tk, " barsHeld=", barsHeld);
         continue;
      }

      double profitPts = (type == POSITION_TYPE_BUY)
                       ? (curPx - openPx) / g_pointSize
                       : (openPx - curPx) / g_pointSize;

      // Break-even (V22: C3 SABIT OFF, ama input override edebilir)
      if(InpUseBreakEven && profitPts >= InpBreakEvenPts)
      {
         double bePx = (type == POSITION_TYPE_BUY)
                     ? openPx + Pts(InpBreakEvenBufferPts)
                     : openPx - Pts(InpBreakEvenBufferPts);
         bePx = NormalizeDouble(bePx, g_digits);
         bool needMove = false;
         if(type == POSITION_TYPE_BUY  && (curSL < bePx)) needMove = true;
         if(type == POSITION_TYPE_SELL && (curSL > bePx || curSL == 0.0)) needMove = true;
         if(needMove)
         {
            g_trade.PositionModify(tk, bePx, curTP);
         }
      }

      // Trailing stop (V22: C3 SABIT ON)
      if(InpUseTrailing && profitPts >= InpTrailingStartPts)
      {
         double atrPts = GetATRPoints();
         if(atrPts <= 0) continue;
         double trailPts = atrPts * InpTrailingATRMult;
         double newSL = (type == POSITION_TYPE_BUY)
                      ? curPx - Pts((int)trailPts)
                      : curPx + Pts((int)trailPts);
         newSL = NormalizeDouble(newSL, g_digits);
         bool advance = false;
         if(type == POSITION_TYPE_BUY  && newSL > curSL) advance = true;
         if(type == POSITION_TYPE_SELL && (newSL < curSL || curSL == 0.0)) advance = true;
         if(advance)
         {
            g_trade.PositionModify(tk, newSL, curTP);
         }
      }
   }
}

bool CheckDDBrake()
{
   if(!InpUseEquityDDBrake) return false;
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity > g_peakEquity) g_peakEquity = equity;
   if(g_peakEquity <= 0) return false;
   double ddPct = (g_peakEquity - equity) / g_peakEquity * 100.0;
   if(ddPct >= InpEquityDDLimitPct)
   {
      if(!g_ddBrakeActive)
      {
         g_ddBrakeActive = true;
         Print("V33 *** DD BRAKE TRIGGERED *** equity=", equity,
               " peak=", g_peakEquity, " ddPct=", DoubleToString(ddPct,2));
      }
      return true;
   }
   g_ddBrakeActive = false; return false;
}

void DailyReset()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int today = dt.year * 10000 + dt.mon * 100 + dt.day;
   if(today != g_dayDate)
   {
      g_dayDate = today;
      g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_tradesToday = 0;
      g_lossStreak = 0;
      g_lastTradeResult = "NONE";
      g_lastTradeProfit = 0.0;
      RefreshNewsWindows();
   }
}

bool DailyLossExceeded()
{
   if(g_dayStartBalance <= 0) return false;
   double curBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   double dropPct = (g_dayStartBalance - curBalance) / g_dayStartBalance * 100.0;
   return (dropPct >= InpDailyLossLimitPct);
}

void DiagLine(int fh, string s)
{
   if(fh != INVALID_HANDLE) FileWrite(fh, s);
   if(InpUseDiagnostic) Print(s);
}

void WriteDiagnostic()
{
   if(!InpUseDiagnostic) return;
   int fh = FileOpen(DIAG_FILENAME, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(fh == INVALID_HANDLE)
   {
      Print("V33 DIAG: file open failed err=", GetLastError());
   }
   DiagLine(fh, "============================================================");
   DiagLine(fh, StringFormat("  V33 DIAGNOSTIC REPORT (run @ %s)",
            TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES)));
   DiagLine(fh, StringFormat("  Variant: %s  qualityThreshold=%d", g_variantName, g_qualityThreshold));
   DiagLine(fh, "============================================================");
   DiagLine(fh, StringFormat("  Symbol: %s  Digits: %d  Point: %.5f", _Symbol, g_digits, g_pointSize));
   DiagLine(fh, StringFormat("  Total ticks:           %d", g_diag.ticks));
   DiagLine(fh, StringFormat("  GetSignal calls:       %d", g_diag.sigCalls));
   DiagLine(fh, StringFormat("  Entry attempts:        %d", g_diag.entryAttempts));
   DiagLine(fh, StringFormat("  Entries BUY:           %d", g_diag.entriesBuy));
   DiagLine(fh, StringFormat("  Entries SELL:          %d", g_diag.entriesSell));
   DiagLine(fh, "  --- Pre-signal rejections ---");
   DiagLine(fh, StringFormat("    Outside session:     %d", g_diag.rej_session));
   DiagLine(fh, StringFormat("    Daily loss limit:    %d", g_diag.rej_dailyLoss));
   DiagLine(fh, StringFormat("    Max trades/day:      %d", g_diag.rej_maxTrades));
   DiagLine(fh, StringFormat("    Max positions:       %d", g_diag.rej_maxPositions));
   DiagLine(fh, StringFormat("    Spread too wide:     %d", g_diag.rej_spread));
   DiagLine(fh, StringFormat("    DD brake active:     %d", g_diag.rej_ddBrake));
   DiagLine(fh, StringFormat("    Same bar:            %d", g_diag.rej_sameBar));
   DiagLine(fh, StringFormat("    News filter:         %d", g_diag.rej_news));
   DiagLine(fh, StringFormat("    News mode:           %s", (InpNewsMode==NEWS_CALENDAR?"CALENDAR":"MANUAL")));
   DiagLine(fh, StringFormat("    Calendar windows:    %d", g_calendarNewsCount));
   DiagLine(fh, "  --- Signal rejections ---");
   DiagLine(fh, StringFormat("    ATR too low:         %d", g_diag.rej_atrTooLow));
   DiagLine(fh, StringFormat("    H1 not trending:     %d", g_diag.rej_h1NotTrending));
   DiagLine(fh, StringFormat("    H1 wrong side:       %d", g_diag.rej_h1WrongSide));
   DiagLine(fh, StringFormat("    No breakout:         %d", g_diag.rej_noBreakout));
   DiagLine(fh, StringFormat("    No momentum candle:  %d", g_diag.rej_noMomentum));
   DiagLine(fh, StringFormat("    Lot too small:       %d", g_diag.rej_lotTooSmall));
   DiagLine(fh, StringFormat("    Low quality:         %d", g_diag.rej_lowQuality));
   DiagLine(fh, StringFormat("    ADX too low:         %d", g_diag.rej_adxLow));
   DiagLine(fh, StringFormat("    ATR pct too low:     %d", g_diag.rej_atrLow));
   DiagLine(fh, "  --- H1 trend detections ---");
   DiagLine(fh, StringFormat("    H1 up:               %d", g_diag.h1UpDetected));
   DiagLine(fh, StringFormat("    H1 down:             %d", g_diag.h1DownDetected));
   DiagLine(fh, StringFormat("    H1 no trend:         %d", g_diag.h1NoTrend));
   DiagLine(fh, "  --- Quality histogram (0-100, weighted) ---");
   DiagLine(fh, StringFormat("    0-24:   %d", g_diag.quality_0_24));
   DiagLine(fh, StringFormat("    25-49:  %d", g_diag.quality_25_49));
   DiagLine(fh, StringFormat("    50-74:  %d", g_diag.quality_50_74));
   DiagLine(fh, StringFormat("    75-99:  %d", g_diag.quality_75_99));
   DiagLine(fh, StringFormat("    100+:   %d", g_diag.quality_100_120));
   DiagLine(fh, "  --- Quality bucket RESULTS (closed trades) ---");
   for(int i=0; i<5; i++)
   {
      string bucketLabel;
      if(i == 0) bucketLabel = "0-24";
      else if(i == 1) bucketLabel = "25-49";
      else if(i == 2) bucketLabel = "50-74";
      else if(i == 3) bucketLabel = "75-99";
      else bucketLabel = "100+";
      double winRate = (g_qBuckets[i].trades > 0) ? ((double)g_qBuckets[i].wins / (double)g_qBuckets[i].trades) * 100.0 : 0.0;
      string pf;
      if(g_qBuckets[i].grossLoss > 0.0)
         pf = DoubleToString(g_qBuckets[i].grossProfit / g_qBuckets[i].grossLoss, 2);
      else if(g_qBuckets[i].grossProfit > 0.0)
         pf = "inf";
      else
         pf = "n/a";
      double netProfit = g_qBuckets[i].grossProfit - g_qBuckets[i].grossLoss;
      DiagLine(fh, StringFormat("    Bucket %s: trades=%d wins=%d winRate=%.2f%% profitFactor=%s netProfit=%.2f",
               bucketLabel, g_qBuckets[i].trades, g_qBuckets[i].wins, winRate, pf, netProfit));
   }
   DiagLine(fh, "============================================================");
   DiagLine(fh, StringFormat("SUMMARY [%s thr=%d/100]: ticks=%d sigCalls=%d entries=%d (BUY=%d SELL=%d)  rejQual=%d",
            g_variantName, g_qualityThreshold,
            g_diag.ticks, g_diag.sigCalls,
            g_diag.entriesBuy + g_diag.entriesSell,
            g_diag.entriesBuy, g_diag.entriesSell,
            g_diag.rej_lowQuality));
   // V29: rejim bazli kirilim raporu
   if(InpUseRegimeBreakdown)
   {
      DiagLine(fh, "============================================================");
      DiagLine(fh, "  V33 REJIM BAZLI KIRILIM");
      DiagLine(fh, "============================================================");
      int v29RegimeCountW = ArraySize(g_regimeNames);
      for(int ri=0; ri<v29RegimeCountW+1; ri++)
      {
         string rName = (ri < v29RegimeCountW) ? g_regimeNames[ri] : "UNASSIGNED (tanimli rejim disi)";
         long   rTotalEntries = g_diagR[ri].entriesBuy + g_diagR[ri].entriesSell;
         DiagLine(fh, StringFormat("  --- %s ---", rName));
         DiagLine(fh, StringFormat("    ticks=%d sigCalls=%d entries=%d (BUY=%d SELL=%d) rejLowQuality=%d",
                  g_diagR[ri].ticks, g_diagR[ri].sigCalls, rTotalEntries,
                  g_diagR[ri].entriesBuy, g_diagR[ri].entriesSell, g_diagR[ri].rej_lowQuality));
         DiagLine(fh, StringFormat("    rejADX=%d rejATRpct=%d rejNoBreakout=%d rejH1NotTrend=%d rejH1WrongSide=%d rejNoMomentum=%d",
                  g_diagR[ri].rej_adxLow, g_diagR[ri].rej_atrLow, g_diagR[ri].rej_noBreakout,
                  g_diagR[ri].rej_h1NotTrending, g_diagR[ri].rej_h1WrongSide, g_diagR[ri].rej_noMomentum));
         for(int bi=0; bi<5; bi++)
         {
            string bucketLabel;
            if(bi == 0) bucketLabel = "0-24";
            else if(bi == 1) bucketLabel = "25-49";
            else if(bi == 2) bucketLabel = "50-74";
            else if(bi == 3) bucketLabel = "75-99";
            else bucketLabel = "100";
            int qi = ri*5+bi;
            double winRateR = (g_qBucketsR[qi].trades > 0) ? ((double)g_qBucketsR[qi].wins / (double)g_qBucketsR[qi].trades) * 100.0 : 0.0;
            string pfR;
            if(g_qBucketsR[qi].grossLoss > 0.0)
               pfR = DoubleToString(g_qBucketsR[qi].grossProfit / g_qBucketsR[qi].grossLoss, 2);
            else if(g_qBucketsR[qi].grossProfit > 0.0)
               pfR = "inf";
            else
               pfR = "n/a";
            double netProfitR = g_qBucketsR[qi].grossProfit - g_qBucketsR[qi].grossLoss;
            DiagLine(fh, StringFormat("      Bucket %s: trades=%d wins=%d winRate=%.2f%% PF=%s netProfit=%.2f",
                     bucketLabel, g_qBucketsR[qi].trades, g_qBucketsR[qi].wins, winRateR, pfR, netProfitR));
         }
      }
      DiagLine(fh, "============================================================");
   }
   if(fh != INVALID_HANDLE)
   {
      FileClose(fh);
      Print("V33 ==> Diagnostic raporu yazildi: ", DIAG_FILENAME);
   }
}

void WriteEntryRow(int direction, double atrPoints, int qualityScore, double donchLevel, double lot, double price, ulong dealTicket)
{
   if(!InpEnableEntryJournal) return;
   datetime openTime = TimeCurrent();
   long posId = 0;
   if(dealTicket != 0 && HistoryDealSelect(dealTicket))
   {
      openTime = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
      posId    = HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   }

   double adx      = GetADX();
   double atrPct   = GetATRPercentile();
   double spreadATR = (atrPoints > 0.0) ? (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) / atrPoints : 0.0;
   double trendPct = GetH1TrendStrengthPct();
   double c  = iClose(_Symbol, _Period, 1);
   double o1 = iOpen (_Symbol, _Period, 1);
   double h1 = iHigh (_Symbol, _Period, 1);
   double l1 = iLow  (_Symbol, _Period, 1);
   double brkPts    = (direction > 0) ? (c - donchLevel) / g_pointSize : (donchLevel - c) / g_pointSize;
   double brkATRRatio = (atrPoints > 0.0) ? brkPts / atrPoints : 0.0;

   // V33: ek feature kolonlari
   double range1    = h1 - l1;
   double bodyRatio = (range1 > 0.0) ? MathAbs(c - o1) / range1 : 0.0;
   int    entryHour, entryMin, entryDow;
   GetTurkeyTime(openTime, entryHour, entryMin, entryDow);
   string regimeName = (g_curRegimeIdx >= 0 && g_curRegimeIdx < ArraySize(g_regimeNames))
                       ? g_regimeNames[g_curRegimeIdx] : "UNASSIGNED";

   // V33: Market context (H1 slope zaten trendPct, D1 slope + market regime)
   string market      = DetermineMarketRegime();
   double d1SlopePct  = GetD1TrendStrengthPct();
   double d1VolPct    = GetD1ATRPercentile();

   // V33: Extended market/trade context
   double h4ATR      = GetH4ATRPoints();
   double atrSlope   = GetATRSlope();
   double adxSlope   = GetADXSlope();
   long   tickVol    = GetTickVolume();
   string session    = GetSession();

   double slPts = InpATR_SLMultiplier * atrPoints;   // V33: initial SL pts
   bool exists = FileIsExist(ENTRIES_FILENAME);
   int fh = FileOpen(ENTRIES_FILENAME, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(fh == INVALID_HANDLE) return;
   if(!exists)
   {
      FileWrite(fh, "open_time", "symbol", "positionId", "side", "score",
                    "adx", "atrPct", "spreadATR", "trendPct", "brkATRRatio",
                    "bodyRatio", "hour_tr", "weekday", "regime", "lot", "sl_pts", "price",
                    "market", "d1_slope", "d1_volatility", "h4_atr",
                    "atr_slope", "adx_slope", "tick_volume", "session",
                    "prev_result", "loss_streak", "last_profit");
   }
   else FileSeek(fh, 0, SEEK_END);

   FileWrite(fh,
      TimeToString(openTime, TIME_DATE|TIME_MINUTES),
      _Symbol,
      IntegerToString(posId),
      (direction > 0 ? "BUY" : "SELL"),
      IntegerToString(qualityScore),
      DoubleToString(adx, 2),
      DoubleToString(atrPct, 2),
      DoubleToString(spreadATR, 3),
      DoubleToString(trendPct, 2),
      DoubleToString(brkATRRatio, 2),
      DoubleToString(bodyRatio, 3),
      IntegerToString(entryHour),
      IntegerToString(entryDow),
      regimeName,
      DoubleToString(lot, 2),
      DoubleToString(slPts, 1),
      DoubleToString(price, g_digits),
      market,
      DoubleToString(d1SlopePct, 2),
      DoubleToString(d1VolPct, 2),
      DoubleToString(h4ATR, 1),
      DoubleToString(atrSlope, 3),
      DoubleToString(adxSlope, 2),
      IntegerToString(tickVol),
      session,
      g_lastTradeResult,
      IntegerToString(g_lossStreak),
      DoubleToString(g_lastTradeProfit, 2));
   FileClose(fh);
}

void WriteTradeRow(ulong dealTicket, double mae, double mfe,
                   double slPts, double lot, datetime openTime,
                   bool isTimeExit)
{
   if(!HistoryDealSelect(dealTicket)) return;
   long magic = HistoryDealGetInteger(dealTicket, DEAL_MAGIC);
   if(magic != InpMagicNumber) return;
   long entryType = HistoryDealGetInteger(dealTicket, DEAL_ENTRY);
   if(entryType != DEAL_ENTRY_OUT) return;

   long posId = HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT);
   UpdateQualityBucketStats(posId, profit);

   if(!InpUseTradeJournal) return;

   datetime closeTime = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
   int durationMin    = (openTime > 0) ? (int)((closeTime - openTime) / 60) : 0;
   int barCount       = (durationMin + 7) / 15;   // tahmini M15 bar sayisi

   double tickVal   = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSz    = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double riskMoney = (tickSz > 0.0 && g_pointSize > 0.0)
                      ? slPts * lot * tickVal * (g_pointSize / tickSz)
                      : 0.0;
   double rMult = (riskMoney > 0.0) ? profit / riskMoney : 0.0;

   long   dealReason = HistoryDealGetInteger(dealTicket, DEAL_REASON);
   string exitReason = "OTHER";
   if(isTimeExit)                            exitReason = "TIME";
   else if(dealReason == DEAL_REASON_SL)     exitReason = "SL";
   else if(dealReason == DEAL_REASON_TP)     exitReason = "TP";
   else if(dealReason == DEAL_REASON_EXPERT) exitReason = "EXPERT";
   else if(dealReason == DEAL_REASON_CLIENT) exitReason = "MANUAL";

   bool exists = FileIsExist(TRADES_FILENAME);
   int fh = FileOpen(TRADES_FILENAME, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(fh == INVALID_HANDLE) return;
   if(!exists)
   {
      FileWrite(fh, "close_time", "symbol", "positionId", "side", "price", "volume",
                    "profit_money", "mae_pts", "mfe_pts", "sl_pts", "r_multiple",
                    "duration_min", "bar_count", "exit_reason", "comment",
                    "prev_result", "loss_streak", "last_profit");
   }
   else FileSeek(fh, 0, SEEK_END);

   string side = (HistoryDealGetInteger(dealTicket, DEAL_TYPE) == DEAL_TYPE_BUY) ? "BUY" : "SELL";
   FileWrite(fh,
      TimeToString(closeTime, TIME_DATE|TIME_MINUTES),
      HistoryDealGetString(dealTicket, DEAL_SYMBOL),
      IntegerToString(posId),
      side,
      DoubleToString(HistoryDealGetDouble(dealTicket, DEAL_PRICE), g_digits),
      DoubleToString(HistoryDealGetDouble(dealTicket, DEAL_VOLUME), 2),
      DoubleToString(profit, 2),
      DoubleToString(mae, 1),
      DoubleToString(mfe, 1),
      DoubleToString(slPts, 1),
      DoubleToString(rMult, 3),
      IntegerToString(durationMin),
      IntegerToString(barCount),
      exitReason,
      HistoryDealGetString(dealTicket, DEAL_COMMENT),
      g_lastTradeResult,
      IntegerToString(g_lossStreak),
      DoubleToString(g_lastTradeProfit, 2));
   FileClose(fh);
}

//+------------------------------------------------------------------+
//| V29: Cok donemli rejim testi - parse + lookup                    |
//| InpRegimePeriods format: "ad|YYYY.MM.DD|YYYY.MM.DD;ad|...|..."   |
//+------------------------------------------------------------------+
void ParseRegimePeriods()
{
   ArrayResize(g_regimeNames, 0);
   ArrayResize(g_regimeStart, 0);
   ArrayResize(g_regimeEnd,   0);
   if(!InpUseRegimeBreakdown) return;
   if(StringLen(InpRegimePeriods) == 0) return;

   string entries[];
   int n = StringSplit(InpRegimePeriods, ';', entries);
   for(int i=0; i<n; i++)
   {
      string fields[];
      int m = StringSplit(entries[i], '|', fields);
      if(m != 3) continue;
      datetime st = StringToTime(fields[1]);
      datetime en = StringToTime(fields[2]);
      if(st == 0 || en == 0 || en <= st) continue;

      int idx = ArraySize(g_regimeNames);
      ArrayResize(g_regimeNames, idx + 1);
      ArrayResize(g_regimeStart, idx + 1);
      ArrayResize(g_regimeEnd,   idx + 1);
      g_regimeNames[idx] = fields[0];
      g_regimeStart[idx] = st;
      g_regimeEnd[idx]   = en;
   }
}

//+------------------------------------------------------------------+
//| V29: Verilen zaman hangi tanimli rejime denk geliyor             |
//| -1 = hicbir rejime girmiyor (UNASSIGNED slotuna sayilir)         |
//+------------------------------------------------------------------+
int GetRegimeIndex(datetime t)
{
   int total = ArraySize(g_regimeNames);
   for(int i=0; i<total; i++)
   {
      if(t >= g_regimeStart[i] && t <= g_regimeEnd[i]) return i;
   }
   return -1;
}

//+------------------------------------------------------------------+
//| V33: MAE/MFE per-pozisyon takip fonksiyonlari                    |
//+------------------------------------------------------------------+
void AddPositionTracker(long posId, int direction, double openPrice,
                        double slPts, double lot, datetime openTime)
{
   int n = ArraySize(g_posTrackers);
   ArrayResize(g_posTrackers, n + 1);
   g_posTrackers[n].posId     = posId;
   g_posTrackers[n].direction = direction;
   g_posTrackers[n].openPrice = openPrice;
   g_posTrackers[n].slPts     = slPts;
   g_posTrackers[n].lot       = lot;
   g_posTrackers[n].openTime  = openTime;
   g_posTrackers[n].mae       = 0.0;
   g_posTrackers[n].mfe       = 0.0;
}

int FindTrackerIdx(long posId)
{
   int total = ArraySize(g_posTrackers);
   for(int i = total - 1; i >= 0; i--)
      if(g_posTrackers[i].posId == posId) return i;
   return -1;
}

void UpdateMAEMFE()
{
   int total = ArraySize(g_posTrackers);
   if(total == 0) return;
   for(int i = 0; i < total; i++)
   {
      if(!PositionSelectByTicket(g_posTrackers[i].posId)) continue;
      double curPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
      double excPts   = g_posTrackers[i].direction
                        * (curPrice - g_posTrackers[i].openPrice) / g_pointSize;
      if(excPts > g_posTrackers[i].mfe) g_posTrackers[i].mfe = excPts;
      if(excPts < g_posTrackers[i].mae) g_posTrackers[i].mae = excPts;
   }
}

void RemoveTracker(int idx)
{
   int total = ArraySize(g_posTrackers);
   if(idx < 0 || idx >= total) return;
   for(int i = idx; i < total - 1; i++)
      g_posTrackers[i] = g_posTrackers[i + 1];
   ArrayResize(g_posTrackers, total - 1);
}

//================================ MAIN ============================
int OnInit()
{
   g_pointSize  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_digits     = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   //--- V25: Regime variant -> filter flag override
   //--- Quality threshold artik input'tan geliyor (V23: hardcoded 85)
   g_qualityThreshold = InpQualityThreshold;
   if(InpRegimeVariant == VARIANT_E2_ADX_ONLY)
   {
      g_useADXFilter    = true;
      g_useATRPctFilter = false;
      g_variantName     = "E2_ADX_ONLY";
   }
   else if(InpRegimeVariant == VARIANT_E3_ATR_QUALITY)
   {
      g_useADXFilter    = false;
      g_useATRPctFilter = true;
      g_variantName     = "E3_ATR_QUALITY";
   }
   else if(InpRegimeVariant == VARIANT_E4_ADX_AND_ATR)
   {
      g_useADXFilter    = true;
      g_useATRPctFilter = true;
      g_variantName     = "E4_ADX_AND_ATR";
   }
   else
   {
      g_useADXFilter    = false;
      g_useATRPctFilter = false;
      g_variantName     = "E1_NO_FILTER";
   }

   if(InpEnforceSymbolXAU)
   {
      string sym = _Symbol;
      if(StringFind(sym, "XAU") < 0 && StringFind(sym, "xau") < 0
         && StringFind(sym, "Xau") < 0 && StringFind(sym, "GOLD") < 0
         && StringFind(sym, "gold") < 0)
      {
         Print("V33 UYARI: Brief sadece XAUUSD icin tasarlandi. Mevcut: ", _Symbol);
         Print("V33 Devam etmek icin InpEnforceSymbolXAU = false yapin.");
         return INIT_PARAMETERS_INCORRECT;
      }
   }

   g_h_atr_M15    = iATR(_Symbol, _Period, InpATRPeriod);
   g_h_adx_M15    = iADX(_Symbol, _Period, InpADXPeriod);
   g_h_ma_H1_fast = iMA(_Symbol, PERIOD_H1, InpH1FastMA, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ma_H1_slow = iMA(_Symbol, PERIOD_H1, InpH1SlowMA, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ma_D1_fast = iMA(_Symbol, PERIOD_D1, InpH1FastMA, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ma_D1_slow = iMA(_Symbol, PERIOD_D1, InpH1SlowMA, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr_D1     = iATR(_Symbol, PERIOD_D1, InpATRPeriod);
   g_h_atr_H4     = iATR(_Symbol, PERIOD_H4, InpATRPeriod);

   if(g_h_atr_M15 == INVALID_HANDLE || g_h_adx_M15 == INVALID_HANDLE
      || g_h_ma_H1_fast == INVALID_HANDLE || g_h_ma_H1_slow == INVALID_HANDLE
      || g_h_ma_D1_fast == INVALID_HANDLE || g_h_ma_D1_slow == INVALID_HANDLE
      || g_h_atr_D1 == INVALID_HANDLE || g_h_atr_H4 == INVALID_HANDLE)
   {
      Print("V33 ERR: indicator init failed");
      return INIT_FAILED;
   }

   if(InpShowNWEnvelope)
   {
      g_h_nw_envelope = iCustom(_Symbol, _Period, "NW_Envelope");
      if(g_h_nw_envelope == INVALID_HANDLE)
      {
         Print("V33 NW_Envelope yuklenemedi (custom indicator yoksa normal). err=", GetLastError());
      }
      else
      {
         ChartIndicatorAdd(0, 0, g_h_nw_envelope);
         Print("V33 NW_Envelope chart'a eklendi (gorsel)");
      }
   }

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_peakEquity      = AccountInfoDouble(ACCOUNT_EQUITY);

   RefreshNewsWindows();

   ZeroMemory(g_diag);
   ArrayResize(g_posIds, 0);
   ArrayResize(g_posQ, 0);
   for(int i=0; i<5; i++)
   {
      g_qBuckets[i].trades = 0;
      g_qBuckets[i].wins = 0;
      g_qBuckets[i].grossProfit = 0.0;
      g_qBuckets[i].grossLoss = 0.0;
   }

   // V29: rejim bazli kirilim kurulumu (cok donemli test)
   ParseRegimePeriods();
   int v29RegimeCount = ArraySize(g_regimeNames);
   ArrayResize(g_diagR, v29RegimeCount + 1);
   ArrayResize(g_qBucketsR, (v29RegimeCount + 1) * 5);
   for(int ri=0; ri<v29RegimeCount+1; ri++)
   {
      ZeroMemory(g_diagR[ri]);
      for(int bi=0; bi<5; bi++)
      {
         g_qBucketsR[ri*5+bi].trades = 0;
         g_qBucketsR[ri*5+bi].wins = 0;
         g_qBucketsR[ri*5+bi].grossProfit = 0.0;
         g_qBucketsR[ri*5+bi].grossLoss = 0.0;
      }
   }
   ArrayResize(g_posRegime, 0);
   ArrayResize(g_posTrackers, 0);
   g_lastTradeResult = "NONE";
   g_lossStreak      = 0;
   g_lastTradeProfit = 0.0;
   ArrayResize(g_timeExitPosIds, 0);

   Print("============================================================");
   Print("  V33 'MAE/MFE Trade Quality Edition' INIT");
   Print("  Symbol: ", _Symbol, "  Digits: ", g_digits, "  Point: ", DoubleToString(g_pointSize, 5));
   Print("  Variant: ", g_variantName, "  qualityThreshold=", g_qualityThreshold, "/100");
   Print("  Regime: ADX_filter=", (g_useADXFilter?"ON":"OFF"), " (>", DoubleToString(InpADXThreshold,1), ")",
         "  ATR_pct_gate=", (g_useATRPctFilter?"ON":"OFF"), " (thr=", DoubleToString(InpATRPctThreshold,2), " lookback=", InpATRPctLookback, ")");
   Print("  Exit: trailing=", (InpUseTrailing?"ON":"OFF"), " BE=", (InpUseBreakEven?"ON":"OFF"), " (C3 config)");
   Print("  Donch=", InpDonchianPeriod, " Body=", DoubleToString(InpMinBodyRatio,2), " RR=", DoubleToString(InpRRRatio,2));
   Print("  Strategy: Donchian(", InpDonchianPeriod, ") + H1 EMA(", InpH1FastMA, "/", InpH1SlowMA, ")");
   Print("  Risk: ", DoubleToString(InpRiskPercent, 1), "%  MaxLot: ", DoubleToString(InpMaxLotSize, 2),
         "  RR: ", DoubleToString(InpRRRatio, 2));
   Print("  Session TR: ", InpMorning_Start_TR_Hour, "-", InpMorning_End_TR_Hour,
         " + ", InpAfternoon_Start_TR_Hour, ":", InpAfternoon_Start_TR_Min,
         "-", InpAfternoon_End_TR_Hour, ":", InpAfternoon_End_TR_Min);
   Print("  News filter: ", (InpUseNewsFilter?"ON":"OFF"),
         "  Mode=", (InpNewsMode==NEWS_CALENDAR?"CALENDAR":"MANUAL"),
         "  Curr=", InpNewsCurrency, "  Imp>=", InpNewsImportance,
         "  Buffer=", InpNewsBufferMinutes, "min");
   Print("  Balance: ", AccountInfoDouble(ACCOUNT_BALANCE),
         "  Equity:  ", AccountInfoDouble(ACCOUNT_EQUITY));
   Print("  V33 Rejim kirilimi: ", (InpUseRegimeBreakdown?"ON":"OFF"), "  Tanimli rejim sayisi=", ArraySize(g_regimeNames));
   Print("  V33 iyilestirmeler: auto MT5 Calendar news filter, ATR tekrari cozuldu, wick cezasi, trend normalize, MAE/MFE takip, rejim kirilimlari");
   Print("============================================================");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| V33: Monte Carlo Simulation                                       |
//| Magic-number filtreli trade P&L'leri toplar, N permutasyon uretir |
//| Sonuclari İnanQuant_MC_V33.txt dosyasina yazar                   |
//+------------------------------------------------------------------+
void RunMonteCarlo()
{
   if(!InpUseMonteCarlo) return;

   double startBal = (InpMCStartBalance > 0.0)
                     ? InpMCStartBalance
                     : AccountInfoDouble(ACCOUNT_BALANCE);
   if(startBal <= 0.0) return;

   if(!HistorySelect(0, TimeCurrent())) return;

   double pnl[];
   ArrayResize(pnl, 0);
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagicNumber) continue;
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      double p = HistoryDealGetDouble(ticket, DEAL_PROFIT);
      int n = ArraySize(pnl);
      ArrayResize(pnl, n + 1);
      pnl[n] = p;
   }

   int tradeCount = ArraySize(pnl);
   if(tradeCount < 2)
   {
      Print("V33 MC: yeterli trade yok (", tradeCount, "), atlanıyor.");
      return;
   }

   int    N         = InpMCSimulations;
   double ruinCount = 0;
   double sumFinal  = 0.0;
   double sumMaxDD  = 0.0;
   double sumReturn = 0.0;
   double minFinal  = DBL_MAX;
   double maxFinal  = -DBL_MAX;

   double arr[];
   ArrayResize(arr, tradeCount);

   MathSrand((int)TimeCurrent());

   for(int sim = 0; sim < N; sim++)
   {
      for(int k = 0; k < tradeCount; k++) arr[k] = pnl[k];

      for(int k = tradeCount - 1; k > 0; k--)
      {
         int j = MathRand() % (k + 1);
         double tmp = arr[k]; arr[k] = arr[j]; arr[j] = tmp;
      }

      double equity  = startBal;
      double peak    = startBal;
      double maxDD   = 0.0;
      for(int k = 0; k < tradeCount; k++)
      {
         equity += arr[k];
         if(equity > peak) peak = equity;
         double dd = (peak > 0.0) ? (peak - equity) / peak * 100.0 : 0.0;
         if(dd > maxDD) maxDD = dd;
      }

      double finalEq = equity;
      sumFinal  += finalEq;
      sumMaxDD  += maxDD;
      sumReturn += (finalEq - startBal) / startBal * 100.0;
      if(finalEq < minFinal) minFinal = finalEq;
      if(finalEq > maxFinal) maxFinal = finalEq;
      if(maxDD >= InpMCRuinDDPct) ruinCount++;
   }

   double meanFinal  = sumFinal  / N;
   double meanMaxDD  = sumMaxDD  / N;
   double meanReturn = sumReturn / N;
   double ruinProb   = ruinCount / N * 100.0;

   double var5 = 0.0;
   {
      double finals[];
      ArrayResize(finals, N);
      MathSrand((int)TimeCurrent());
      for(int sim = 0; sim < N; sim++)
      {
         for(int k = 0; k < tradeCount; k++) arr[k] = pnl[k];
         for(int k = tradeCount - 1; k > 0; k--)
         {
            int j = MathRand() % (k + 1);
            double tmp = arr[k]; arr[k] = arr[j]; arr[j] = tmp;
         }
         double eq = startBal;
         for(int k = 0; k < tradeCount; k++) eq += arr[k];
         finals[sim] = eq;
      }
      ArraySort(finals);
      int p5idx = (int)(N * 0.05);
      var5 = finals[p5idx];
   }

   string mcFile = "İnanQuant_MC_V33.txt";
   int fh = FileOpen(mcFile, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(fh == INVALID_HANDLE)
   {
      Print("V33 MC: dosya acilamadi err=", GetLastError());
      return;
   }
   FileWrite(fh, "============================================================");
   FileWrite(fh, StringFormat("  V33 MONTE CARLO RAPORU (%s)", TimeToString(TimeCurrent(), TIME_DATE|TIME_MINUTES)));
   FileWrite(fh, StringFormat("  Simülasyon sayisi  : %d", N));
   FileWrite(fh, StringFormat("  Toplam trade       : %d", tradeCount));
   FileWrite(fh, StringFormat("  Baslangic bakiye   : %.2f", startBal));
   FileWrite(fh, StringFormat("  Ruin esigi (MaxDD) : %.1f%%", InpMCRuinDDPct));
   FileWrite(fh, "------------------------------------------------------------");
   FileWrite(fh, StringFormat("  Ort. final equity  : %.2f", meanFinal));
   FileWrite(fh, StringFormat("  Min  final equity  : %.2f", minFinal));
   FileWrite(fh, StringFormat("  Max  final equity  : %.2f", maxFinal));
   FileWrite(fh, StringFormat("  VaR %5 final eq   : %.2f", var5));
   FileWrite(fh, StringFormat("  Ort. getiri %%      : %.2f%%", meanReturn));
   FileWrite(fh, StringFormat("  Ort. max drawdown  : %.2f%%", meanMaxDD));
   FileWrite(fh, StringFormat("  Ruin olasiligi     : %.2f%%", ruinProb));
   FileWrite(fh, "============================================================");
   FileClose(fh);

   Print("V33 MC ==> ", mcFile, " yazildi");
   Print(StringFormat("V33 MC: trades=%d sims=%d meanEq=%.2f meanDD=%.2f%% ruin=%.2f%%",
         tradeCount, N, meanFinal, meanMaxDD, ruinProb));
}

void OnDeinit(const int reason)
{
   WriteDiagnostic();
   RunMonteCarlo();
   if(g_h_atr_M15    != INVALID_HANDLE) IndicatorRelease(g_h_atr_M15);
   if(g_h_adx_M15    != INVALID_HANDLE) IndicatorRelease(g_h_adx_M15);
   if(g_h_ma_H1_fast != INVALID_HANDLE) IndicatorRelease(g_h_ma_H1_fast);
   if(g_h_ma_H1_slow != INVALID_HANDLE) IndicatorRelease(g_h_ma_H1_slow);
   if(g_h_ma_D1_fast != INVALID_HANDLE) IndicatorRelease(g_h_ma_D1_fast);
   if(g_h_ma_D1_slow != INVALID_HANDLE) IndicatorRelease(g_h_ma_D1_slow);
   if(g_h_atr_D1     != INVALID_HANDLE) IndicatorRelease(g_h_atr_D1);
   if(g_h_atr_H4     != INVALID_HANDLE) IndicatorRelease(g_h_atr_H4);
   if(g_h_nw_envelope != INVALID_HANDLE) IndicatorRelease(g_h_nw_envelope);
   ObjectDelete(0, g_donchUpName);
   ObjectDelete(0, g_donchLoName);
}

void OnTick()
{
   g_curRegimeIdx = InpUseRegimeBreakdown ? GetRegimeIndex(TimeCurrent()) : -1;
   g_diagSlot     = (g_curRegimeIdx >= 0) ? g_curRegimeIdx : ArraySize(g_regimeNames);
   g_diag.ticks++; g_diagR[g_diagSlot].ticks++;
   DailyReset();

   UpdateMAEMFE();
   if(CountMyPositions() > 0) ManagePositions();

   if(CheckDDBrake())
   {
      g_diag.rej_ddBrake++; g_diagR[g_diagSlot].rej_ddBrake++;
      return;
   }

   bool newBar = IsNewBar();
   if(newBar) UpdateDonchianVisual();
   if(InpAllowOnNewBarOnly && !newBar) return;

   if(!IsInTradingSession())
   {
      g_diag.rej_session++; g_diagR[g_diagSlot].rej_session++;
      return;
   }

   if(IsInNewsWindow())
   {
      g_diag.rej_news++; g_diagR[g_diagSlot].rej_news++;
      return;
   }

   if(DailyLossExceeded())
   {
      g_diag.rej_dailyLoss++; g_diagR[g_diagSlot].rej_dailyLoss++;
      return;
   }

   if(g_tradesToday >= InpMaxTradesPerDay)
   {
      g_diag.rej_maxTrades++; g_diagR[g_diagSlot].rej_maxTrades++;
      return;
   }

   if(CountMyPositions() >= InpMaxPositions)
   {
      g_diag.rej_maxPositions++; g_diagR[g_diagSlot].rej_maxPositions++;
      return;
   }

   long spreadPts = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spreadPts > InpMaxSpreadPoints)
   {
      g_diag.rej_spread++; g_diagR[g_diagSlot].rej_spread++;
      return;
   }

   if(g_lastEntryBarTime == g_lastBarTime)
   {
      g_diag.rej_sameBar++; g_diagR[g_diagSlot].rej_sameBar++;
      return;
   }

   //--- Sinyal hesaplama
   g_diag.sigCalls++; g_diagR[g_diagSlot].sigCalls++;

   double atrPts = GetATRPoints();
   if(atrPts < InpMinATRPoints)
   {
      g_diag.rej_atrTooLow++; g_diagR[g_diagSlot].rej_atrTooLow++;
      return;
   }

   int h1 = GetH1Trend();
   if(h1 ==  1) { g_diag.h1UpDetected++; g_diagR[g_diagSlot].h1UpDetected++; }
   if(h1 == -1) { g_diag.h1DownDetected++; g_diagR[g_diagSlot].h1DownDetected++; }
   if(h1 ==  0) { g_diag.h1NoTrend++; g_diagR[g_diagSlot].h1NoTrend++; }
   if(h1 == 0)
   {
      g_diag.rej_h1NotTrending++; g_diagR[g_diagSlot].rej_h1NotTrending++;
      return;
   }

   double donchLevel = 0.0;
   int br = CheckDonchianBreakout(donchLevel);
   if(br == 0)
   {
      g_diag.rej_noBreakout++; g_diagR[g_diagSlot].rej_noBreakout++;
      return;
   }

   if(br * h1 < 0)
   {
      g_diag.rej_h1WrongSide++; g_diagR[g_diagSlot].rej_h1WrongSide++;
      return;
   }

   if(!IsMomentumCandle(br))
   {
      g_diag.rej_noMomentum++; g_diagR[g_diagSlot].rej_noMomentum++;
      return;
   }

   //--- V33: SIGNAL QUALITY GATE (weighted, 0-100, threshold=input)
   int qScore = CalculateQualityScore(br, donchLevel, atrPts);
   if(qScore < g_qualityThreshold)
   {
      g_diag.rej_lowQuality++; g_diagR[g_diagSlot].rej_lowQuality++;
      return;
   }

   //--- V33: REGIME GATE (ADX + ATR percentile binary gate)
   if(!PassRegimeFilter())
      return;

   g_diag.entryAttempts++; g_diagR[g_diagSlot].entryAttempts++;
   OpenTrade(br, atrPts, qScore, donchLevel);
}

void OnTradeTransaction(const MqlTradeTransaction& trans,
                        const MqlTradeRequest&     req,
                        const MqlTradeResult&      res)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(trans.deal == 0) return;
   if(!HistoryDealSelect(trans.deal)) return;
   long magic = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   if(magic != InpMagicNumber) return;

   long entryType = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entryType == DEAL_ENTRY_IN)
   {
      long     posId     = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
      int      direction = (HistoryDealGetInteger(trans.deal, DEAL_TYPE) == DEAL_TYPE_BUY) ? 1 : -1;
      double   fillPrice = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
      datetime openTime  = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
      double   lot       = HistoryDealGetDouble(trans.deal, DEAL_VOLUME);
      double   slPts     = 0.0;
      if(PositionSelectByTicket(posId))
      {
         double slPrice = PositionGetDouble(POSITION_SL);
         if(slPrice > 0.0) slPts = MathAbs(fillPrice - slPrice) / g_pointSize;
      }
      AddPositionTracker(posId, direction, fillPrice, slPts, lot, openTime);
   }
   else if(entryType == DEAL_ENTRY_OUT)
   {
      long posId = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
      int  tIdx  = FindTrackerIdx(posId);
      double mae = 0.0, mfe = 0.0, slPts = 0.0, lot = 0.0;
      datetime openTime = 0;
      if(tIdx >= 0)
      {
         mae      = g_posTrackers[tIdx].mae;
         mfe      = g_posTrackers[tIdx].mfe;
         slPts    = g_posTrackers[tIdx].slPts;
         lot      = g_posTrackers[tIdx].lot;
         openTime = g_posTrackers[tIdx].openTime;
         RemoveTracker(tIdx);
      }
      bool isTimeExit = IsTimeExit(posId);
      double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
      UpdateTradeContext(profit);
      WriteTradeRow(trans.deal, mae, mfe, slPts, lot, openTime, isTimeExit);
   }
}
//+------------------------------------------------------------------+
