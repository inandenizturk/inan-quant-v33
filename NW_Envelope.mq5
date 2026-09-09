// ============================================================
//   Nadaraya-Watson Kernel Regression Envelope v3
//   inandenizturk - Ücretsiz versiyon
//   Upper bant HIGH, Lwer bant LOW base
// ============================================================
#property copyright   "inandenizturk"
#property version     "3.00"
#property indicator_chart_window
#property indicator_buffers 3
#property indicator_plots   3

// --- Üst Bant ---
#property indicator_label1  "NW Üst"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrRed
#property indicator_style1  STYLE_SOLID
#property indicator_width1  2

// --- Alt Bant ---
#property indicator_label2  "NW Alt"
#property indicator_type2   DRAW_LINE
#property indicator_color2  clrRed
#property indicator_style2  STYLE_SOLID
#property indicator_width2  2

// --- Orta Çizgi ---
#property indicator_label3  "NW Orta"
#property indicator_type3   DRAW_LINE
#property indicator_color3  clrGold
#property indicator_style3  STYLE_DOT
#property indicator_width3  1

// ================= PARAMETRELER =================
input int    Bandwidth   = 8;    // Yumuşaklık (yüksek = daha düz)
input int    LookBack    = 100;  // Kaç bar geriye bak

// ================= BUFFER =================
double UpperBuffer[];
double LowerBuffer[];
double MiddleBuffer[];

// ================= INIT =================
int OnInit()
{
   SetIndexBuffer(0, UpperBuffer,  INDICATOR_DATA);
   SetIndexBuffer(1, LowerBuffer,  INDICATOR_DATA);
   SetIndexBuffer(2, MiddleBuffer, INDICATOR_DATA);

   PlotIndexSetInteger(0, PLOT_DRAW_BEGIN, LookBack);
   PlotIndexSetInteger(1, PLOT_DRAW_BEGIN, LookBack);
   PlotIndexSetInteger(2, PLOT_DRAW_BEGIN, LookBack);

   IndicatorSetString(INDICATOR_SHORTNAME,
      "NW Envelope v3 (BW=" + IntegerToString(Bandwidth) + ")");

   return INIT_SUCCEEDED;
}

// ================= HESAPLAMA =================
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double   &open[],
                const double   &high[],
                const double   &low[],
                const double   &close[],
                const long     &tick_volume[],
                const long     &volume[],
                const int      &spread[])
{
   if(rates_total < LookBack) return 0;

   int start = (prev_calculated <= LookBack) ? LookBack : prev_calculated - 1;

   for(int i = start; i < rates_total; i++)
   {
      double sumW     = 0.0;
      double sumWHigh = 0.0;
      double sumWLow  = 0.0;
      double sumWMid  = 0.0;

      for(int j = 0; j < LookBack; j++)
      {
         int idx = i - j;
         if(idx < 0) break;
         double w     = MathExp(-MathPow((double)j / Bandwidth, 2));
         sumW        += w;
         sumWHigh    += w * high[idx];
         sumWLow     += w * low[idx];
         sumWMid     += w * close[idx];
      }

      UpperBuffer[i]  = (sumW > 0) ? sumWHigh / sumW : high[i];
      LowerBuffer[i]  = (sumW > 0) ? sumWLow  / sumW : low[i];
      MiddleBuffer[i] = (sumW > 0) ? sumWMid  / sumW : close[i];
   }

   return rates_total;
}
