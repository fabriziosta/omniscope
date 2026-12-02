/// Real in-app events for operation timelines (no simulated swarm).
///
/// Activity lists pending/completed proposals only; [messageSent] is legacy
/// (no longer written) and is filtered out of UI timelines.
enum AgentActivityKind {
  messageSent,
  proposalParsed,
  proposalConfirmed,
  proposalDismissed,
  autopilotSubmitted,
  orderAck,
  orderFailed,
  runBlockedNoExchange,
  scheduledRun,
  investInterestProposed,
  investInterestConfirmed,
  investInterestDismissed,
  investInterestFailed,
  autopilotInvestInterestApplied,
}

extension AgentActivityKindX on AgentActivityKind {
  String get label => switch (this) {
        AgentActivityKind.messageSent => 'Message sent',
        AgentActivityKind.proposalParsed => 'Proposal',
        AgentActivityKind.proposalConfirmed => 'Confirmed',
        AgentActivityKind.proposalDismissed => 'Dismissed',
        AgentActivityKind.autopilotSubmitted => 'Autopilot',
        AgentActivityKind.orderAck => 'Order placed',
        AgentActivityKind.orderFailed => 'Order failed',
        AgentActivityKind.runBlockedNoExchange => 'Blocked',
        AgentActivityKind.scheduledRun => 'Scheduled',
        AgentActivityKind.investInterestProposed => 'Invest interest',
        AgentActivityKind.investInterestConfirmed => 'Invest interest applied',
        AgentActivityKind.investInterestDismissed => 'Invest interest refused',
        AgentActivityKind.investInterestFailed => 'Invest interest failed',
        AgentActivityKind.autopilotInvestInterestApplied =>
          'Autopilot invest interest',
      };

  static AgentActivityKind parse(String? raw) {
    return AgentActivityKind.values.firstWhere(
      (k) => k.name == raw,
      orElse: () => AgentActivityKind.messageSent,
    );
  }
}

class AgentActivityEvent {
  const AgentActivityEvent({
    required this.id,
    required this.kind,
    required this.roleId,
    required this.createdAt,
    this.exchangeId,
    this.proposalId,
    this.messageId,
    this.chatId,
    this.symbol,
    this.summary = '',
  });

  final String id;
  final AgentActivityKind kind;
  final String roleId;
  final DateTime createdAt;
  final String? exchangeId;
  final String? proposalId;
  final String? messageId;

  /// Owning agent chat when known (scheduled runs, chat-scoped timeline rows).
  final String? chatId;
  final String? symbol;
  final String summary;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'roleId': roleId,
        'createdAt': createdAt.toIso8601String(),
        if (exchangeId != null) 'exchangeId': exchangeId,
        if (proposalId != null) 'proposalId': proposalId,
        if (messageId != null) 'messageId': messageId,
        if (chatId != null) 'chatId': chatId,
        if (symbol != null) 'symbol': symbol,
        'summary': summary,
      };

  factory AgentActivityEvent.fromJson(Map<String, dynamic> json) {
    return AgentActivityEvent(
      id: json['id'] as String? ?? '',
      kind: AgentActivityKindX.parse(json['kind'] as String?),
      roleId: json['roleId'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      exchangeId: json['exchangeId'] as String?,
      proposalId: json['proposalId'] as String?,
      messageId: json['messageId'] as String?,
      chatId: json['chatId'] as String?,
      symbol: json['symbol'] as String?,
      summary: json['summary'] as String? ?? '',
    );
  }

  static String newId() => 'ae_${DateTime.now().microsecondsSinceEpoch}';
}
