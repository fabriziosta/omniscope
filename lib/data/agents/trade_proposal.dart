import '../../core/fenced_json_extractor.dart';
import '../trading/order_models.dart';

/// Lifecycle of an agent-suggested trade (Practice or live).
enum TradeProposalStatus {
  pending,
  confirmed,
  dismissed,
  executed,
  failed,
  skipped,
}

extension TradeProposalStatusX on TradeProposalStatus {
  String get label => switch (this) {
        TradeProposalStatus.pending => 'Pending',
        TradeProposalStatus.confirmed => 'Confirmed',
        TradeProposalStatus.dismissed => 'Dismissed',
        TradeProposalStatus.executed => 'Executed',
        TradeProposalStatus.failed => 'Failed',
        TradeProposalStatus.skipped => 'Skipped',
      };

  /// Plain-language status for the Activity dashboard.
  String get dashboardLabel => switch (this) {
        TradeProposalStatus.pending => 'Needs confirmation',
        TradeProposalStatus.executed => 'Accepted',
        TradeProposalStatus.dismissed => 'Refused',
        TradeProposalStatus.confirmed => 'Confirmed',
        TradeProposalStatus.failed => 'Failed',
        TradeProposalStatus.skipped => 'Skipped',
      };

  static TradeProposalStatus parse(String? raw) {
    return TradeProposalStatus.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => TradeProposalStatus.pending,
    );
  }
}

/// Canonical LLM JSON keys for trade proposals (snake_case).
///
/// Keep keys stable for Genkit trading agents and chat Confirm parsing.
abstract final class TradeProposalLlmSchema {
  static const List<String> canonicalLlmKeys = [
    'ticker',
    'action',
    'quantity',
    'rationale',
    'risk_approved',
    'defer_to_schedule',
  ];
}

/// Suggested order from an agent (Practice or live portfolio).
enum TradeProposalSide {
  buy,
  sell,
  hold,
}

extension TradeProposalSideX on TradeProposalSide {
  String get label => switch (this) {
        TradeProposalSide.buy => 'Buy',
        TradeProposalSide.sell => 'Sell',
        TradeProposalSide.hold => 'Hold',
      };

  OrderSide? get orderSide => switch (this) {
        TradeProposalSide.buy => OrderSide.buy,
        TradeProposalSide.sell => OrderSide.sell,
        TradeProposalSide.hold => null,
      };

  static TradeProposalSide? tryParse(String? raw) {
    final v = raw?.trim().toLowerCase();
    return switch (v) {
      'buy' => TradeProposalSide.buy,
      'sell' => TradeProposalSide.sell,
      'hold' => TradeProposalSide.hold,
      _ => null,
    };
  }
}

class TradeProposal {
  const TradeProposal({
    required this.id,
    required this.roleId,
    required this.exchangeId,
    required this.symbol,
    required this.side,
    required this.quantity,
    required this.rationale,
    required this.riskApproved,
    required this.status,
    required this.createdAt,
    this.chatId,
    this.sourceMessageId,
    this.executionError,
    this.orderId,
    this.autopilot = false,
    this.fillPrice,
    this.fillNotional,
    this.filledAt,
    this.realizedPnl,
    this.needsScheduleRevalidation = false,
  });

  final String id;
  final String roleId;
  final String exchangeId;
  final String symbol;
  final TradeProposalSide side;
  final double quantity;
  final String rationale;
  final bool riskApproved;
  final TradeProposalStatus status;
  final DateTime createdAt;
  final String? chatId;
  final String? sourceMessageId;
  final String? executionError;
  final String? orderId;
  final bool autopilot;

  /// Mark / fill price when the order executed (Practice always when known).
  final double? fillPrice;

  /// Absolute notional `quantity * fillPrice` when fill price is known.
  final double? fillNotional;

  /// UTC time the fill was recorded.
  final DateTime? filledAt;

  /// Realized P&L for sells when cost basis was known at fill time.
  final double? realizedPnl;

  /// When true, skip same-turn Autopilot; Investing Schedule must re-check
  /// before fill (from LLM `defer_to_schedule`).
  final bool needsScheduleRevalidation;

  bool get isActionable =>
      status == TradeProposalStatus.pending &&
      side != TradeProposalSide.hold &&
      quantity > 0 &&
      riskApproved;

  /// Pending buy/sell waiting for the next Investing Schedule revalidation.
  bool get isDeferredPending =>
      needsScheduleRevalidation && isPendingConfirmable;

  /// Pending buy/sell with qty — Confirm/Dismiss (may still lack risk approval).
  bool get isPendingConfirmable =>
      status == TradeProposalStatus.pending &&
      side != TradeProposalSide.hold &&
      quantity > 0;

  /// Pending hold (or zero qty) — show as on-hold, not Confirm work.
  bool get isPendingHold =>
      status == TradeProposalStatus.pending &&
      (side == TradeProposalSide.hold || quantity <= 0);

  /// Activity list / detail status line (holds are not "Needs confirmation").
  String get activityStatusLabel {
    if (isPendingHold) return 'On hold';
    return status.dashboardLabel;
  }

  /// Card / detail risk line — holds are not framed as a Risk veto.
  String get riskOrHoldLabel {
    if (side == TradeProposalSide.hold) return 'On hold';
    if (riskApproved) return 'Risk approved';
    return 'Needs Confirm — not risk-approved';
  }

  /// Whether [riskOrHoldLabel] should use the gain (approved) color.
  bool get riskOrHoldApprovedStyle =>
      side != TradeProposalSide.hold && riskApproved;

  /// Short chat timeline copy for this proposal's side/qty/symbol.
  String get operationSummaryLabel =>
      '${side.label} $quantity $symbol'.trim();

  TradeProposal copyWith({
    String? id,
    String? roleId,
    String? exchangeId,
    String? symbol,
    TradeProposalSide? side,
    double? quantity,
    String? rationale,
    bool? riskApproved,
    TradeProposalStatus? status,
    DateTime? createdAt,
    String? chatId,
    String? sourceMessageId,
    String? executionError,
    String? orderId,
    bool? autopilot,
    double? fillPrice,
    double? fillNotional,
    DateTime? filledAt,
    double? realizedPnl,
    bool? needsScheduleRevalidation,
    bool clearExecutionError = false,
    bool clearOrderId = false,
    bool clearFillEconomics = false,
  }) {
    return TradeProposal(
      id: id ?? this.id,
      roleId: roleId ?? this.roleId,
      exchangeId: exchangeId ?? this.exchangeId,
      symbol: symbol ?? this.symbol,
      side: side ?? this.side,
      quantity: quantity ?? this.quantity,
      rationale: rationale ?? this.rationale,
      riskApproved: riskApproved ?? this.riskApproved,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      chatId: chatId ?? this.chatId,
      sourceMessageId: sourceMessageId ?? this.sourceMessageId,
      executionError: clearExecutionError
          ? null
          : (executionError ?? this.executionError),
      orderId: clearOrderId ? null : (orderId ?? this.orderId),
      autopilot: autopilot ?? this.autopilot,
      fillPrice: clearFillEconomics ? null : (fillPrice ?? this.fillPrice),
      fillNotional:
          clearFillEconomics ? null : (fillNotional ?? this.fillNotional),
      filledAt: clearFillEconomics ? null : (filledAt ?? this.filledAt),
      realizedPnl:
          clearFillEconomics ? null : (realizedPnl ?? this.realizedPnl),
      needsScheduleRevalidation:
          needsScheduleRevalidation ?? this.needsScheduleRevalidation,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'roleId': roleId,
        'exchangeId': exchangeId,
        'symbol': symbol,
        'side': side.name,
        'quantity': quantity,
        'rationale': rationale,
        'riskApproved': riskApproved,
        'status': status.name,
        'createdAt': createdAt.toIso8601String(),
        if (chatId != null) 'chatId': chatId,
        if (sourceMessageId != null) 'sourceMessageId': sourceMessageId,
        if (executionError != null) 'executionError': executionError,
        if (orderId != null) 'orderId': orderId,
        'autopilot': autopilot,
        if (fillPrice != null) 'fillPrice': fillPrice,
        if (fillNotional != null) 'fillNotional': fillNotional,
        if (filledAt != null) 'filledAt': filledAt!.toIso8601String(),
        if (realizedPnl != null) 'realizedPnl': realizedPnl,
        'needsScheduleRevalidation': needsScheduleRevalidation,
      };

  factory TradeProposal.fromJson(Map<String, dynamic> json) {
    return TradeProposal(
      id: json['id'] as String? ?? '',
      roleId: json['roleId'] as String? ?? '',
      exchangeId: json['exchangeId'] as String? ?? '',
      symbol: (json['symbol'] as String? ?? json['ticker'] as String? ?? '')
          .toUpperCase(),
      side: TradeProposalSideX.tryParse(
            json['side'] as String? ?? json['action'] as String?,
          ) ??
          TradeProposalSide.hold,
      quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
      rationale: json['rationale'] as String? ?? '',
      riskApproved: json['riskApproved'] as bool? ??
          json['risk_approved'] as bool? ??
          false,
      status: TradeProposalStatusX.parse(json['status'] as String?),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      chatId: json['chatId'] as String?,
      sourceMessageId: json['sourceMessageId'] as String?,
      executionError: json['executionError'] as String?,
      orderId: json['orderId'] as String?,
      autopilot: json['autopilot'] as bool? ?? false,
      fillPrice: (json['fillPrice'] as num?)?.toDouble(),
      fillNotional: (json['fillNotional'] as num?)?.toDouble(),
      filledAt: DateTime.tryParse(json['filledAt'] as String? ?? ''),
      realizedPnl: (json['realizedPnl'] as num?)?.toDouble(),
      needsScheduleRevalidation: json['needsScheduleRevalidation'] as bool? ??
          json['defer_to_schedule'] as bool? ??
          false,
    );
  }

  static String newId() => 'tp_${DateTime.now().microsecondsSinceEpoch}';

  /// Parses LLM / JSON quantity (num or numeric string). Invalid → 0.
  static double parseQuantity(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) {
      return double.tryParse(raw.trim()) ?? 0;
    }
    return 0;
  }

  /// Build from LLM JSON fields (ticker/action or symbol/side).
  factory TradeProposal.fromLlmJson(
    Map<String, dynamic> json, {
    required String roleId,
    required String exchangeId,
    String? chatId,
    String? sourceMessageId,
    String? fallbackSymbol,
  }) {
    final symbol = (json['symbol'] as String? ??
            json['ticker'] as String? ??
            fallbackSymbol ??
            '')
        .trim()
        .toUpperCase();
    final side = TradeProposalSideX.tryParse(
          json['side'] as String? ?? json['action'] as String?,
        ) ??
        TradeProposalSide.hold;
    final qty = parseQuantity(json['quantity']);
    final rationale = (json['rationale'] as String? ?? '').trim();
    final risk = json['riskApproved'] as bool? ??
        json['risk_approved'] as bool? ??
        false;
    final defer = json['needsScheduleRevalidation'] as bool? ??
        json['defer_to_schedule'] as bool? ??
        false;
    // Holds never defer — only buy/sell intents wait for Schedule recheck.
    final needsRevalidation =
        defer && side != TradeProposalSide.hold && qty > 0;

    return TradeProposal(
      id: newId(),
      roleId: roleId,
      exchangeId: exchangeId,
      symbol: symbol,
      side: side,
      quantity: qty,
      rationale: rationale,
      riskApproved: risk,
      status: TradeProposalStatus.pending,
      createdAt: DateTime.now().toUtc(),
      chatId: chatId,
      sourceMessageId: sourceMessageId,
      needsScheduleRevalidation: needsRevalidation,
    );
  }
}

/// Extracts a fenced or bare JSON trade object from assistant text.
class TradeProposalParser {
  TradeProposalParser._();

  static Map<String, dynamic>? extractJsonMap(String content) {
    final all = extractAllJsonMaps(content);
    return all.isEmpty ? null : all.first;
  }

  /// All trade-shaped fenced (or bare) JSON maps, de-duped by symbol+side.
  static List<Map<String, dynamic>> extractAllJsonMaps(String content) {
    final raw = FencedJsonExtractor.extractAllJsonMaps(content, _looksLikeTrade);
    return dedupeTradeMaps(raw);
  }

  /// Keeps first occurrence per symbol+side (case-insensitive).
  static List<Map<String, dynamic>> dedupeTradeMaps(
    List<Map<String, dynamic>> maps,
  ) {
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final json in maps) {
      final symbol = '${json['symbol'] ?? json['ticker'] ?? ''}'
          .trim()
          .toUpperCase();
      final side = '${json['side'] ?? json['action'] ?? ''}'
          .trim()
          .toLowerCase();
      final key = '$symbol|$side';
      if (symbol.isEmpty || side.isEmpty || !seen.add(key)) continue;
      out.add(json);
    }
    return out;
  }

  static bool _looksLikeTrade(Map<String, dynamic> json) {
    final hasSymbol = (json['symbol'] ?? json['ticker']) != null;
    final hasAction = (json['side'] ?? json['action']) != null;
    return hasSymbol && hasAction;
  }
}
