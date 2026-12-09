import '../market/models.dart';

/// Deterministic technical features from candle closes (no external libs).
abstract final class AgentTechnicals {
  /// Compact one-line summary for prompts / tools.
  static String summarize({
    required String symbol,
    required String range,
    required String interval,
    required List<Candle> candles,
  }) {
    if (candles.length < 5) {
      return 'Technicals $symbol ($range @ $interval): insufficient bars '
          '(need ≥5).';
    }
    final closes = [for (final c in candles) c.close];
    final last = closes.last;
    final sma10 = sma(closes, 10);
    final sma20 = sma(closes, 20);
    final ema12 = ema(closes, 12);
    final rsi14 = rsi(closes, 14);
    final atr14 = atr(candles, 14);
    final dd = maxDrawdownPct(closes);
    final trend = trendLabel(close: last, smaFast: sma10, smaSlow: sma20);

    final parts = <String>[
      'Technicals $symbol ($range @ $interval): trend=$trend',
      if (sma10 != null) 'SMA10≈${_n(sma10)}',
      if (sma20 != null) 'SMA20≈${_n(sma20)}',
      if (ema12 != null) 'EMA12≈${_n(ema12)}',
      if (rsi14 != null) 'RSI14≈${rsi14.toStringAsFixed(1)}',
      if (atr14 != null) 'ATR14≈${_n(atr14)}',
      'maxDD≈${dd.toStringAsFixed(1)}%',
      'last≈${_n(last)}',
    ];
    return parts.join('; ');
  }

  static double? sma(List<double> closes, int period) {
    if (closes.length < period || period <= 0) return null;
    final slice = closes.sublist(closes.length - period);
    var sum = 0.0;
    for (final v in slice) {
      sum += v;
    }
    return sum / period;
  }

  static double? ema(List<double> closes, int period) {
    if (closes.length < period || period <= 0) return null;
    final k = 2 / (period + 1);
    var value = closes.first;
    for (var i = 1; i < closes.length; i++) {
      value = closes[i] * k + value * (1 - k);
    }
    return value;
  }

  /// Wilder-style RSI; returns null when not enough bars.
  static double? rsi(List<double> closes, int period) {
    if (closes.length <= period || period <= 0) return null;
    var gain = 0.0;
    var loss = 0.0;
    for (var i = closes.length - period; i < closes.length; i++) {
      final diff = closes[i] - closes[i - 1];
      if (diff >= 0) {
        gain += diff;
      } else {
        loss -= diff;
      }
    }
    final avgGain = gain / period;
    final avgLoss = loss / period;
    if (avgLoss == 0) return 100;
    final rs = avgGain / avgLoss;
    return 100 - (100 / (1 + rs));
  }

  /// Average true range over [period] bars (uses high/low when present).
  static double? atr(List<Candle> candles, int period) {
    if (candles.length <= period || period <= 0) return null;
    var sum = 0.0;
    for (var i = candles.length - period; i < candles.length; i++) {
      final c = candles[i];
      final prevClose = candles[i - 1].close;
      final high = c.high ?? c.close;
      final low = c.low ?? c.close;
      final tr = [
        high - low,
        (high - prevClose).abs(),
        (low - prevClose).abs(),
      ].reduce((a, b) => a > b ? a : b);
      sum += tr;
    }
    return sum / period;
  }

  /// Peak-to-trough drawdown percent over the series (negative of worst dip).
  static double maxDrawdownPct(List<double> closes) {
    if (closes.isEmpty) return 0;
    var peak = closes.first;
    var maxDd = 0.0;
    for (final c in closes) {
      if (c > peak) peak = c;
      if (peak <= 0) continue;
      final dd = (peak - c) / peak * 100;
      if (dd > maxDd) maxDd = dd;
    }
    return maxDd;
  }

  static String trendLabel({
    required double close,
    double? smaFast,
    double? smaSlow,
  }) {
    if (smaFast == null || smaSlow == null) return 'unknown';
    if (close > smaFast && smaFast > smaSlow) return 'up';
    if (close < smaFast && smaFast < smaSlow) return 'down';
    return 'mixed';
  }

  static String _n(double v) {
    if (v == v.roundToDouble() && v.abs() >= 1) {
      return v.toStringAsFixed(2);
    }
    if (v.abs() >= 100) return v.toStringAsFixed(2);
    if (v.abs() >= 1) return v.toStringAsFixed(4);
    return v.toStringAsFixed(6);
  }
}
