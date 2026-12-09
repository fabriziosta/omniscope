/// Per-chat work mode derived from orchestrator specialty handoffs.
///
/// Set after each Genkit turn from `delegatedRoleIds` — not user-picked.
/// Schedule is only available for [investing], [opportunitySearch], and
/// [tutoring].
enum ChatOperation {
  /// Never chatted / no specialty handoff yet.
  unset,

  /// Trade checks / investing workflow (`intradayTrading`).
  investing,

  /// Market research / Invest interest discovery (`marketResearch`).
  opportunitySearch,

  /// Markets or crypto literacy (`marketsLiteracy` / `cryptoSpotGuide`).
  tutoring,

  /// Other specialties (balances, portfolio guide) or orchestrator alone.
  other,
}

extension ChatOperationX on ChatOperation {
  bool get isSchedulable =>
      this == ChatOperation.investing ||
      this == ChatOperation.opportunitySearch ||
      this == ChatOperation.tutoring;

  /// Pill badge text: `Operation: investing` / `none` / …
  String get pillLabel => 'Operation: $shortLabel';

  String get shortLabel => switch (this) {
        ChatOperation.unset => 'none',
        ChatOperation.investing => 'investing',
        ChatOperation.opportunitySearch => 'opportunity search',
        ChatOperation.tutoring => 'tutoring',
        ChatOperation.other => 'other',
      };

  String get tooltip => switch (this) {
        ChatOperation.unset =>
          'No operation yet — chat first so the agent picks a specialty. '
              'Schedule is unavailable until then.',
        ChatOperation.investing =>
          'Schedule replays research then a trade check on focus symbols '
              '(or Markets → Invest interest when focus is empty).',
        ChatOperation.opportunitySearch =>
          'Schedule replays market research on focus symbols '
              '(or Markets → Invest interest when focus is empty).',
        ChatOperation.tutoring =>
          'Schedule replays a tutor Run on focus symbols '
              '(or a Markets refresher when focus is empty).',
        ChatOperation.other =>
          'Schedule is not available for this operation '
              '(balances / portfolio review / general chat).',
      };

  /// Noun used in Schedule status lines (`investing check`, …).
  String get scheduleNoun => switch (this) {
        ChatOperation.investing => 'investing check',
        ChatOperation.opportunitySearch => 'opportunity search',
        ChatOperation.tutoring => 'tutoring',
        ChatOperation.unset || ChatOperation.other => 'scheduled run',
      };

  static ChatOperation parse(String? raw) {
    return ChatOperation.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => ChatOperation.unset,
    );
  }

  /// Map orchestrator handoff role ids → Operation.
  ///
  /// Priority: Investing > Opportunity search > Tutoring > other.
  /// Empty / only `orchestrator` → [ChatOperation.unset] when never set from
  /// a real specialty; callers that already have a prior operation should
  /// treat `orchestrator`-only as [ChatOperation.other] via [forceOtherForOrchestrator].
  static ChatOperation fromDelegatedRoleIds(
    List<String> roleIds, {
    bool forceOtherForOrchestrator = true,
  }) {
    final ids = <String>[
      for (final raw in roleIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    if (ids.isEmpty) return ChatOperation.unset;

    final hasTrading = ids.contains('intradayTrading');
    final hasResearch = ids.contains('marketResearch');
    final hasTutor = ids.contains('marketsLiteracy') ||
        ids.contains('cryptoSpotGuide');

    if (hasTrading) return ChatOperation.investing;
    if (hasResearch) return ChatOperation.opportunitySearch;
    if (hasTutor) return ChatOperation.tutoring;

    final onlyOrchestrator =
        ids.every((id) => id == 'orchestrator') || ids.length == 1 && ids.first == 'orchestrator';
    if (onlyOrchestrator) {
      return forceOtherForOrchestrator
          ? ChatOperation.other
          : ChatOperation.unset;
    }
    return ChatOperation.other;
  }

  /// Primary specialty id to prefer for scheduled Runs (tutoring role, etc.).
  static String? primaryRoleId(List<String> roleIds) {
    final ids = <String>[
      for (final raw in roleIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    if (ids.contains('intradayTrading')) return 'intradayTrading';
    if (ids.contains('marketResearch')) return 'marketResearch';
    if (ids.contains('marketsLiteracy')) return 'marketsLiteracy';
    if (ids.contains('cryptoSpotGuide')) return 'cryptoSpotGuide';
    for (final id in ids) {
      if (id != 'orchestrator') return id;
    }
    return null;
  }

  /// Relative priority for sticky merges (higher wins upgrades).
  static int priority(ChatOperation op) => switch (op) {
        ChatOperation.investing => 4,
        ChatOperation.opportunitySearch => 3,
        ChatOperation.tutoring => 2,
        ChatOperation.other => 1,
        ChatOperation.unset => 0,
      };

  /// Resolve the next persisted Operation after a turn.
  ///
  /// - [freeze]: Schedule batches pin a schedulable Operation (e.g. Investing
  ///   stays Investing across a Market Research tick).
  /// - Never downgrade a schedulable [prior] to [ChatOperation.other] when the
  ///   model answered without a specialty handoff (orchestrator-only).
  static ChatOperation resolveNext({
    required ChatOperation prior,
    required ChatOperation computed,
    ChatOperation? freeze,
  }) {
    final pinned = freeze;
    if (pinned != null && pinned.isSchedulable) {
      return pinned;
    }
    if (prior.isSchedulable && computed == ChatOperation.other) {
      return prior;
    }
    if (prior == ChatOperation.unset && computed == ChatOperation.unset) {
      return ChatOperation.unset;
    }
    return computed;
  }

  /// Role id to persist alongside [resolveNext].
  static String? resolveNextRoleId({
    required ChatOperation prior,
    required String? priorRoleId,
    required ChatOperation next,
    required String? computedRoleId,
    ChatOperation? freeze,
  }) {
    if (freeze != null && freeze.isSchedulable && next == freeze) {
      final priorTrim = priorRoleId?.trim();
      if (prior == freeze && priorTrim != null && priorTrim.isNotEmpty) {
        return priorTrim;
      }
      return switch (freeze) {
        ChatOperation.investing => 'intradayTrading',
        ChatOperation.opportunitySearch => 'marketResearch',
        ChatOperation.tutoring =>
          (priorTrim == 'cryptoSpotGuide' || priorTrim == 'marketsLiteracy')
              ? priorTrim
              : 'marketsLiteracy',
        _ => computedRoleId,
      };
    }
    if (prior.isSchedulable &&
        next == prior &&
        (computedRoleId == null || computedRoleId.trim().isEmpty)) {
      return priorRoleId;
    }
    return computedRoleId;
  }
}
