/// Shared ticker / allocation key helpers.
abstract final class OmniscopeSymbols {
  /// Uppercase trimmed ticker. Does **not** change favorites casing rules —
  /// favorites stay trim-only elsewhere.
  static String normalizeTicker(String symbol) => symbol.trim().toUpperCase();

  /// Allocation / diversification key: `BTC_USD` → `BTC`, otherwise uppercase.
  static String allocationAssetKey(String symbol) {
    final raw = normalizeTicker(symbol);
    if (raw.isEmpty) return '';
    if (raw.contains('_')) return raw.split('_').first;
    return raw;
  }
}
