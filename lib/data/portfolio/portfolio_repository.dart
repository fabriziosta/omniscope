import 'package:flutter/foundation.dart';

import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'models.dart';
import 'portfolio_catalog.dart';
import 'practice_book.dart';

/// Multi-book practice (paper) portfolio store (`paperPortfolio` config slice).
///
/// Soft cap [maxPracticePortfolios]; always keeps at least one book. Legacy
/// flat `{ cash, holdings, startingCash }` documents migrate to
/// `byId.practice` on load.
class PracticePortfolioStore extends ChangeNotifier {
  PracticePortfolioStore({this.store});

  /// Soft cap on named practice books.
  static const maxPracticePortfolios = 5;

  UserConfigStore? store;
  final Map<String, PracticeBook> _byId = {};
  List<String> _order = [];
  bool _ready = false;

  bool get isReady => _ready;

  /// Ordered practice book ids.
  List<String> get order => List.unmodifiable(_order);

  /// Ordered practice books.
  List<PracticeBook> get books => [
        for (final id in _order)
          if (_byId.containsKey(id)) _byId[id]!,
      ];

  /// First book in [order] (always present once [isReady]).
  String get primaryId =>
      _order.isNotEmpty ? _order.first : PortfolioDescriptor.practiceId;

  PracticeBook? bookFor(String id) {
    final key = id.trim();
    if (key.isEmpty) return null;
    return _byId[key];
  }

  bool containsId(String id) => _byId.containsKey(id.trim());

  bool get canCreate => _byId.length < maxPracticePortfolios;

  bool get canDelete => _byId.length > 1;

  PortfolioState stateFor(String id) {
    final book = bookFor(id);
    if (book != null) return book.state;
    return PortfolioState.fresh();
  }

  double startingCashFor(String id) {
    final book = bookFor(id);
    if (book != null) return book.startingCash;
    return PortfolioState.defaultStartingCash;
  }

  String displayNameFor(String id) {
    final book = bookFor(id);
    if (book != null) return book.displayName;
    return id.trim().isEmpty ? 'Practice' : id.trim();
  }

  /// Compat: primary book state (legacy single-practice call sites).
  PortfolioState get state => stateFor(primaryId);

  /// Compat: primary book starting cash.
  double get startingCash => startingCashFor(primaryId);

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    _byId.clear();
    _order = [];
    final slice = this.store?.getSlice(UserConfigKeys.paperPortfolio);
    final parsed = _parseSlice(slice);
    for (final id in parsed.order) {
      final book = parsed.byId[id];
      if (book == null) continue;
      _byId[id] = book;
      _order.add(id);
    }
    if (_byId.isEmpty) {
      final fresh = PracticeBook.legacyDefault();
      _byId[fresh.id] = fresh;
      _order = [fresh.id];
    }
    _ready = true;
    notifyListeners();
    // Persist migrated shape when we healed a legacy flat document.
    if (parsed.migrated) {
      await _persist();
    }
  }

  Future<void> _persist() async {
    await store?.setSlice(UserConfigKeys.paperPortfolio, {
      'order': List<String>.from(_order),
      'byId': {
        for (final id in _order)
          if (_byId.containsKey(id)) id: _byId[id]!.toJson(),
      },
    });
  }

  void _replaceBook(PracticeBook book) {
    _byId[book.id] = book;
  }

  /// Creates a new practice book. Returns null when at the soft cap.
  Future<PracticeBook?> create({String? displayName}) async {
    if (!canCreate) return null;
    final name = _nextDefaultName(displayName);
    final id = _allocateId();
    final book = PracticeBook.fresh(id: id, displayName: name);
    _byId[id] = book;
    _order = [..._order, id];
    notifyListeners();
    await _persist();
    return book;
  }

  Future<bool> rename(String id, String displayName) async {
    final book = bookFor(id);
    if (book == null) return false;
    final name = displayName.trim();
    if (name.isEmpty) return false;
    if (book.displayName == name) return true;
    _replaceBook(book.copyWith(displayName: name));
    notifyListeners();
    await _persist();
    return true;
  }

  /// Deletes a practice book. Refuses when it would leave zero books.
  ///
  /// Returns the deleted id, or null if refused / missing.
  Future<String?> delete(String id) async {
    final key = id.trim();
    if (!canDelete || !_byId.containsKey(key)) return null;
    _byId.remove(key);
    _order = [for (final i in _order) if (i != key) i];
    notifyListeners();
    await _persist();
    return key;
  }

  Future<void> setStartingCash(String id, double amount) async {
    final book = bookFor(id);
    if (book == null) return;
    if (amount <= 0 || amount.isNaN) return;
    if ((book.startingCash - amount).abs() < 1e-9) return;
    _replaceBook(book.copyWith(startingCash: amount));
    notifyListeners();
    await _persist();
  }

  Future<TradeResult> buy({
    required String portfolioId,
    required String symbol,
    required double shares,
    required double price,
  }) async {
    final book = bookFor(portfolioId);
    if (book == null) {
      return const TradeResult.fail('Practice portfolio not found.');
    }
    if (shares <= 0) {
      return const TradeResult.fail('Share quantity must be positive.');
    }
    if (price <= 0) {
      return const TradeResult.fail('Price must be positive.');
    }

    final state = book.state;
    final cost = shares * price;
    if (cost > state.cash + 1e-9) {
      return const TradeResult.fail('Not enough cash for this purchase.');
    }

    final holdings = List<Holding>.from(state.holdings);
    final index = holdings.indexWhere((h) => h.symbol == symbol);
    if (index >= 0) {
      final existing = holdings[index];
      final totalShares = existing.shares + shares;
      final avgCost =
          ((existing.shares * existing.avgCost) + cost) / totalShares;
      holdings[index] = existing.copyWith(shares: totalShares, avgCost: avgCost);
    } else {
      holdings.add(Holding(symbol: symbol, shares: shares, avgCost: price));
    }

    final next = PortfolioState(cash: state.cash - cost, holdings: holdings);
    _replaceBook(book.copyWith(state: next));
    await _persist();
    notifyListeners();
    return TradeResult.ok(next);
  }

  Future<TradeResult> sell({
    required String portfolioId,
    required String symbol,
    required double shares,
    required double price,
  }) async {
    final book = bookFor(portfolioId);
    if (book == null) {
      return const TradeResult.fail('Practice portfolio not found.');
    }
    if (shares <= 0) {
      return const TradeResult.fail('Share quantity must be positive.');
    }
    if (price <= 0) {
      return const TradeResult.fail('Price must be positive.');
    }

    final state = book.state;
    final holdings = List<Holding>.from(state.holdings);
    final index = holdings.indexWhere((h) => h.symbol == symbol);
    if (index < 0) {
      return const TradeResult.fail('You do not hold this symbol.');
    }

    final existing = holdings[index];
    if (shares > existing.shares + 1e-9) {
      return const TradeResult.fail('Not enough shares to sell.');
    }

    final proceeds = shares * price;
    final remaining = existing.shares - shares;
    if (remaining <= 1e-9) {
      holdings.removeAt(index);
    } else {
      holdings[index] = existing.copyWith(shares: remaining);
    }

    final next = PortfolioState(cash: state.cash + proceeds, holdings: holdings);
    _replaceBook(book.copyWith(state: next));
    await _persist();
    notifyListeners();
    return TradeResult.ok(next);
  }

  Future<void> reset(String id) async {
    final book = bookFor(id);
    if (book == null) return;
    _replaceBook(
      book.copyWith(state: PortfolioState.fresh(cash: book.startingCash)),
    );
    await _persist();
    notifyListeners();
  }

  /// First practice book that holds [symbol], if any.
  Holding? holdingAnywhere(String symbol) {
    final want = symbol.trim().toUpperCase();
    if (want.isEmpty) return null;
    for (final book in books) {
      final h = book.state.holdingFor(want);
      if (h != null) return h;
    }
    return null;
  }

  String _allocateId() {
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    var id = 'practice_$stamp';
    var n = 0;
    while (_byId.containsKey(id) || id == PortfolioDescriptor.practiceId) {
      n += 1;
      id = 'practice_${stamp}_$n';
    }
    return id;
  }

  String _nextDefaultName(String? preferred) {
    final want = preferred?.trim();
    if (want != null && want.isNotEmpty) return want;
    final used = {for (final b in books) b.displayName.toLowerCase()};
    if (!used.contains('practice')) return 'Practice';
    for (var i = 2; i <= maxPracticePortfolios + 2; i++) {
      final candidate = 'Practice $i';
      if (!used.contains(candidate.toLowerCase())) return candidate;
    }
    return 'Practice ${books.length + 1}';
  }

  static ({
    List<String> order,
    Map<String, PracticeBook> byId,
    bool migrated,
  }) _parseSlice(Object? slice) {
    if (slice is! Map) {
      return (order: const [], byId: {}, migrated: false);
    }
    final map = Map<String, dynamic>.from(slice);

    // Multi-book shape.
    final rawById = map['byId'];
    if (rawById is Map) {
      final byId = <String, PracticeBook>{};
      for (final entry in rawById.entries) {
        final id = entry.key?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        final value = entry.value;
        if (value is! Map) continue;
        try {
          byId[id] = PracticeBook.fromJson(
            id,
            Map<String, dynamic>.from(value),
          );
        } catch (_) {
          // Skip corrupt book entries.
        }
      }
      final order = <String>[];
      final rawOrder = map['order'];
      if (rawOrder is List) {
        for (final item in rawOrder) {
          final id = item?.toString().trim() ?? '';
          if (id.isEmpty || !byId.containsKey(id) || order.contains(id)) {
            continue;
          }
          order.add(id);
        }
      }
      for (final id in byId.keys) {
        if (!order.contains(id)) order.add(id);
      }
      return (order: order, byId: byId, migrated: false);
    }

    // Legacy flat single-book shape.
    if (map.containsKey('cash') || map.containsKey('holdings')) {
      try {
        final book = PracticeBook.fromJson(
          PortfolioDescriptor.practiceId,
          {
            ...map,
            'displayName': 'Practice',
          },
        );
        return (
          order: [PortfolioDescriptor.practiceId],
          byId: {PortfolioDescriptor.practiceId: book},
          migrated: true,
        );
      } catch (_) {
        return (order: const [], byId: {}, migrated: true);
      }
    }

    return (order: const [], byId: {}, migrated: false);
  }
}

/// Backward-compatible name for [PracticePortfolioStore].
typedef PortfolioRepository = PracticePortfolioStore;
