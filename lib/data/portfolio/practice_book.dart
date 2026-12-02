import 'models.dart';
import 'portfolio_catalog.dart';

/// One named practice (paper) portfolio book.
class PracticeBook {
  const PracticeBook({
    required this.id,
    required this.displayName,
    required this.state,
    required this.startingCash,
  });

  final String id;
  final String displayName;
  final PortfolioState state;
  final double startingCash;

  PracticeBook copyWith({
    String? id,
    String? displayName,
    PortfolioState? state,
    double? startingCash,
  }) {
    return PracticeBook(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      state: state ?? this.state,
      startingCash: startingCash ?? this.startingCash,
    );
  }

  Map<String, dynamic> toJson() => {
        'displayName': displayName,
        'cash': state.cash,
        'holdings': state.holdings.map((h) => h.toJson()).toList(),
        'startingCash': startingCash,
      };

  factory PracticeBook.fromJson(String id, Map<String, dynamic> json) {
    final rawStart = json['startingCash'];
    final starting = (rawStart is num && rawStart > 0)
        ? rawStart.toDouble()
        : PortfolioState.defaultStartingCash;
    final name = (json['displayName'] as String?)?.trim();
    return PracticeBook(
      id: id,
      displayName: (name != null && name.isNotEmpty) ? name : 'Practice',
      state: PortfolioState.fromJson(json),
      startingCash: starting,
    );
  }

  factory PracticeBook.fresh({
    required String id,
    required String displayName,
    double startingCash = PortfolioState.defaultStartingCash,
  }) {
    return PracticeBook(
      id: id,
      displayName: displayName,
      state: PortfolioState.fresh(cash: startingCash),
      startingCash: startingCash,
    );
  }

  /// Legacy default book (stable id for migrations / chat prefs).
  factory PracticeBook.legacyDefault() => PracticeBook.fresh(
        id: PortfolioDescriptor.practiceId,
        displayName: 'Practice',
      );
}
