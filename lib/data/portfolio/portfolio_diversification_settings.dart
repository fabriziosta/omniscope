/// Per-portfolio diversification caps agents and Autopilot must respect.
class PortfolioDiversificationSettings {
  const PortfolioDiversificationSettings({
    this.maxSinglePositionWeightPct = defaultMaxSinglePositionWeightPct,
    this.minCashWeightPct = defaultMinCashWeightPct,
    this.maxHoldingsCount = defaultMaxHoldingsCount,
  });

  static const defaults = PortfolioDiversificationSettings();

  static const defaultMaxSinglePositionWeightPct = 25.0;
  static const defaultMinCashWeightPct = 5.0;
  static const defaultMaxHoldingsCount = 15;

  static const minWeightPct = 0.0;
  static const maxWeightPct = 100.0;
  static const minHoldingsCount = 1;
  static const maxHoldingsCountCap = 100;

  /// Max weight of any single non-cash position (0–100).
  final double maxSinglePositionWeightPct;

  /// Minimum cash weight after a buy (0–100).
  final double minCashWeightPct;

  /// Max number of non-cash holdings.
  final int maxHoldingsCount;

  PortfolioDiversificationSettings copyWith({
    double? maxSinglePositionWeightPct,
    double? minCashWeightPct,
    int? maxHoldingsCount,
  }) {
    return PortfolioDiversificationSettings(
      maxSinglePositionWeightPct:
          maxSinglePositionWeightPct ?? this.maxSinglePositionWeightPct,
      minCashWeightPct: minCashWeightPct ?? this.minCashWeightPct,
      maxHoldingsCount: maxHoldingsCount ?? this.maxHoldingsCount,
    );
  }

  /// Clamp numeric fields into allowed ranges.
  PortfolioDiversificationSettings clamped() {
    return PortfolioDiversificationSettings(
      maxSinglePositionWeightPct: maxSinglePositionWeightPct
          .clamp(minWeightPct, maxWeightPct)
          .toDouble(),
      minCashWeightPct:
          minCashWeightPct.clamp(minWeightPct, maxWeightPct).toDouble(),
      maxHoldingsCount:
          maxHoldingsCount.clamp(minHoldingsCount, maxHoldingsCountCap),
    );
  }

  /// Plain-language summary for agent tools and prompts.
  String toAgentSummary({String? portfolioId}) {
    final id = portfolioId?.trim();
    final prefix = (id == null || id.isEmpty)
        ? 'Diversification'
        : 'Diversification ($id)';
    return '$prefix: maxSinglePosition='
        '${_pctLabel(maxSinglePositionWeightPct)}, '
        'minCash=${_pctLabel(minCashWeightPct)}, '
        'maxHoldings=$maxHoldingsCount. '
        'Autopilot hard-blocks buys that break these; manual Confirm warns.';
  }

  Map<String, dynamic> toJson() => {
        'maxSinglePositionWeightPct': maxSinglePositionWeightPct,
        'minCashWeightPct': minCashWeightPct,
        'maxHoldingsCount': maxHoldingsCount,
      };

  factory PortfolioDiversificationSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaults;
    final maxPos = _readDouble(
      json['maxSinglePositionWeightPct'],
      defaultMaxSinglePositionWeightPct,
    );
    final minCash = _readDouble(
      json['minCashWeightPct'],
      defaultMinCashWeightPct,
    );
    final maxHoldings = _readInt(
      json['maxHoldingsCount'],
      defaultMaxHoldingsCount,
    );
    return PortfolioDiversificationSettings(
      maxSinglePositionWeightPct: maxPos,
      minCashWeightPct: minCash,
      maxHoldingsCount: maxHoldings,
    ).clamped();
  }

  static String _pctLabel(double pct) {
    if (pct == pct.roundToDouble()) return '${pct.toInt()}%';
    return '${pct.toStringAsFixed(1)}%';
  }

  static double _readDouble(Object? raw, double fallback) {
    if (raw is num && raw.isFinite) return raw.toDouble();
    return fallback;
  }

  static int _readInt(Object? raw, int fallback) {
    if (raw is num && raw.isFinite) return raw.round();
    return fallback;
  }

  @override
  bool operator ==(Object other) {
    return other is PortfolioDiversificationSettings &&
        other.maxSinglePositionWeightPct == maxSinglePositionWeightPct &&
        other.minCashWeightPct == minCashWeightPct &&
        other.maxHoldingsCount == maxHoldingsCount;
  }

  @override
  int get hashCode => Object.hash(
        maxSinglePositionWeightPct,
        minCashWeightPct,
        maxHoldingsCount,
      );
}
