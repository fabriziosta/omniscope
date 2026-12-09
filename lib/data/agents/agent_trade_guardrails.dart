import 'genkit/agent_peer_delegation.dart';
import 'trade_proposal.dart';

/// Dart-side strategy gates for trade proposals (not prompt-only).
///
/// Soft checks clear [TradeProposal.riskApproved]; Confirm / Autopilot still
/// apply hard rails in [TradeProposalActions].
abstract final class AgentTradeGuardrails {
  /// Stable key for de-dupe / "from delegation" membership.
  static String tradeMapKey(Map<String, dynamic> map) {
    final symbol = '${map['ticker'] ?? map['symbol'] ?? ''}'
        .trim()
        .toUpperCase();
    final side = '${map['side'] ?? map['action'] ?? ''}'
        .trim()
        .toLowerCase();
    return '$symbol|$side';
  }

  static String proposalKey(TradeProposal proposal) =>
      '${proposal.symbol.trim().toUpperCase()}|${proposal.side.name}';

  /// Keys present in trading-delegation outputs (not orchestrator-invented).
  static Set<String> keysFromTradeMaps(Iterable<Map<String, dynamic>> maps) {
    return {
      for (final m in maps)
        if (tradeMapKey(m).split('|').first.isNotEmpty) tradeMapKey(m),
    };
  }

  /// Whether this turn shows Market Research handoff evidence Dart can see.
  ///
  /// Genkit nested `agents()` inside trading only returns response text to the
  /// parent — nested `delegate_to_*` calls never appear here. Autopilot
  /// `risk_approved` therefore requires a **top-level** Market Research
  /// handoff in the same turn (orchestrator → MR), not nested-only.
  static bool hasMarketResearchEvidence(
    Iterable<({String toolName, Object? output})> toolOutputs,
  ) {
    return AgentPeerDelegation.hasDelegatedTo(toolOutputs, 'marketResearch');
  }

  static bool hasPortfolioGuideEvidence(
    Iterable<({String toolName, Object? output})> toolOutputs,
  ) {
    return AgentPeerDelegation.hasDelegatedTo(toolOutputs, 'portfolioGuide');
  }

  /// Soft warnings that should clear [riskApproved] (empty = keep as-is).
  static List<String> softRiskWarnings({
    required TradeProposal proposal,
    required bool mandateAllowsSymbol,
    required String mandateUniverseLabel,
    required Iterable<({String toolName, Object? output})> toolOutputs,
    required bool tradeJsonFromDelegation,
    double? practiceHeldShares,
    double? practiceCash,
    double? quotePrice,
    double? mandateMaxNotional,
  }) {
    if (!proposal.riskApproved ||
        proposal.side == TradeProposalSide.hold ||
        proposal.quantity <= 0) {
      return const [];
    }

    final warnings = <String>[];

    if (!tradeJsonFromDelegation) {
      warnings.add(
        'Trade JSON not from trading specialty output '
        '(orchestrator-invented; Confirm only)',
      );
    }

    if (!mandateAllowsSymbol) {
      warnings.add(
        'Symbol ${proposal.symbol} outside Mandate universe '
        '($mandateUniverseLabel)',
      );
    }

    if (!hasMarketResearchEvidence(toolOutputs)) {
      warnings.add(
        'Missing Market Research handoff this turn '
        '(top-level MR required for risk_approved; nested-only is invisible)',
      );
    }

    if (proposal.side == TradeProposalSide.sell &&
        !hasPortfolioGuideEvidence(toolOutputs)) {
      warnings.add('Missing Portfolio Guide check for sell');
    }

    if (proposal.side == TradeProposalSide.sell && practiceHeldShares != null) {
      if (proposal.quantity > practiceHeldShares + 1e-9) {
        warnings.add(
          'Sell qty ${proposal.quantity} exceeds holdings $practiceHeldShares',
        );
      }
    }

    if (proposal.side == TradeProposalSide.buy && practiceCash != null) {
      final price = quotePrice;
      if (price == null || price <= 0) {
        warnings.add(
          'Could not verify buy affordability (no usable quote)',
        );
      } else {
        final notional = proposal.quantity * price;
        if (notional > practiceCash + 1e-6) {
          warnings.add(
            'Buy notional ≈${notional.toStringAsFixed(2)} exceeds cash '
            '${practiceCash.toStringAsFixed(2)}',
          );
        }
        final maxNotional = mandateMaxNotional;
        if (maxNotional != null &&
            maxNotional > 0 &&
            notional > maxNotional + 1e-6) {
          warnings.add(
            'Buy notional ≈${notional.toStringAsFixed(2)} exceeds Mandate '
            'max ${maxNotional.toStringAsFixed(2)}',
          );
        }
      }
    }

    return warnings;
  }

  /// Apply soft warnings: clear risk flag and tag rationale.
  static TradeProposal applySoftWarnings(
    TradeProposal proposal,
    List<String> warnings,
  ) {
    if (warnings.isEmpty) return proposal;
    final note = warnings.join('; ');
    final rationale = proposal.rationale.trim().isEmpty
        ? 'Soft check: $note'
        : '${proposal.rationale.trim()} [Soft check: $note]';
    return proposal.copyWith(
      riskApproved: false,
      rationale: rationale,
    );
  }
}
