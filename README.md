# İnan Quant V33 — MAE/MFE Trade Quality Edition

MetaTrader 5 Expert Advisor (MQL5) for XAUUSD (Gold).
Strategy: **Donchian Breakout (M15) + H1 Trend Filter + C3 exit (trailing ON, BE OFF)**, with a weighted Signal Quality Score (0-100) and a graduated regime filter (ATR percentile + ADX gate).

## Features

- **Donchian Breakout (M15)**: 12-bar channel breakout with momentum candle confirmation
- **H1 Trend Filter**: directional filter based on EMA50/EMA200 distance
- **Signal Quality Score**: weighted 0-100 score with an optimizable threshold (`InpQualityThreshold`)
- **Regime Filter Variants** (`InpRegimeVariant`):
  - `E1_NO_FILTER` — baseline (no filter)
  - `E2_ADX_ONLY` — ADX(14) > threshold only
  - `E3_ATR_QUALITY` — ATR percentile quality filter
  - `E4_ADX_AND_ATR` — ADX + ATR (strictest)
- **News Filter (V33)**: automatic MT5 Economic Calendar or manual Turkey-time windows (`InpNewsMode`)
- **MAE/MFE Tracking (V33)**: real-time Max Adverse/Favorable Excursion per open position, written to CSV on close
- **Monte Carlo Simulation**: permutation-based ruin/drawdown report at the end of a backtest
- **Regime-Based Diagnostics (V29)**: date-based period definitions via `InpRegimePeriods`; counters and quality buckets are also reported per regime
- **Trade Journal**: entry (`İnan_Entries_V33.csv`) and close (`İnan_Trades_V33.csv`) records, joinable via `positionId`; diagnostic report in `İnan_Diag_V33.txt`

## Risk Management

- 1.5% risk per trade (configurable), startable with $100 capital
- Hard `MaxLot = 0.05` cap plus balance-aware lot constraint
- Daily trade limit, daily loss limit (3%), and equity drawdown brake (15%)
- Session filter: 10:00–13:00 and 15:30–18:30 Turkey time

## Installation

1. Copy `InanDenizTurk_V33.mq5` into `MQL5/Experts/` inside your MT5 data folder.
2. Open it in MetaEditor and compile (F7).
3. Attach it to an **XAUUSD M15** chart (with `InpEnforceSymbolXAU=true` it refuses to run on other symbols).
4. Main inputs to optimize in the Strategy Tester: `InpRegimeVariant`, `InpQualityThreshold`, `InpADXThreshold`, `InpATRPctThreshold`.

## Output Files

| File | Contents |
|---|---|
| `İnan_Diag_V33.txt` | Diagnostic counters, quality buckets, per-regime breakdown report, Monte Carlo summary |
| `İnan_Entries_V33.csv` | Entry-time feature record (quality, bodyRatio, hour, regime, sl_pts, ...) |
| `İnan_Trades_V33.csv` | Close record (profit, MAE/MFE, R-multiple, duration, exit reason, ...) |

Files are written under `Tester/Files` in the Strategy Tester and under `MQL5/Files` in live trading.

## Disclaimer

This software is for educational and research purposes only. Trading leveraged products involves significant risk; past backtest performance is no guarantee of future results. Use at your own risk.
