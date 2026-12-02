import 'package:flutter/foundation.dart';

import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'portfolio_catalog.dart';
import 'portfolio_diversification_settings.dart';

/// Persisted per-portfolio diversification + display nicknames
/// (`portfolioSettings` slice).
class PortfolioSettingsRepository extends ChangeNotifier {
  PortfolioSettingsRepository({this.store});

  UserConfigStore? store;
  final Map<String, PortfolioDiversificationSettings> _byId = {};
  final Map<String, String> _nicknames = {};
  bool _ready = false;

  bool get isReady => _ready;

  /// Live (and optional practice) display-name overrides. Empty string omitted.
  Map<String, String> get nicknames => Map.unmodifiable(_nicknames);

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    final parsed = _parseSlice(this.store?.getSlice(UserConfigKeys.portfolioSettings));
    _byId
      ..clear()
      ..addAll(parsed.byId);
    _nicknames
      ..clear()
      ..addAll(parsed.nicknames);
    if (!_byId.containsKey(PortfolioDescriptor.practiceId)) {
      _byId[PortfolioDescriptor.practiceId] =
          PortfolioDiversificationSettings.defaults;
    }
    _ready = true;
    notifyListeners();
  }

  /// Settings for [portfolioId], or defaults when never edited.
  PortfolioDiversificationSettings settingsFor(String portfolioId) {
    final id = portfolioId.trim();
    if (id.isEmpty) return PortfolioDiversificationSettings.defaults;
    return _byId[id] ?? PortfolioDiversificationSettings.defaults;
  }

  /// Replace settings for one portfolio and persist.
  Future<void> update(
    String portfolioId,
    PortfolioDiversificationSettings settings,
  ) async {
    final id = portfolioId.trim();
    if (id.isEmpty) return;
    final next = settings.clamped();
    final prev = _byId[id];
    if (prev == next) return;
    _byId[id] = next;
    notifyListeners();
    await _persist();
  }

  /// Seeds default diversification for a newly created practice book.
  Future<void> ensureDefaultsFor(String portfolioId) async {
    final id = portfolioId.trim();
    if (id.isEmpty || _byId.containsKey(id)) return;
    _byId[id] = PortfolioDiversificationSettings.defaults;
    notifyListeners();
    await _persist();
  }

  /// Removes diversification + nickname rows for a deleted practice book.
  Future<void> removePortfolio(String portfolioId) async {
    final id = portfolioId.trim();
    if (id.isEmpty) return;
    final hadSettings = _byId.remove(id) != null;
    final hadNick = _nicknames.remove(id) != null;
    if (!hadSettings && !hadNick) return;
    notifyListeners();
    await _persist();
  }

  /// Nickname overlay for [portfolioId], or null when unset.
  String? nicknameFor(String portfolioId) {
    final id = portfolioId.trim();
    if (id.isEmpty) return null;
    final nick = _nicknames[id]?.trim();
    if (nick == null || nick.isEmpty) return null;
    return nick;
  }

  /// Sets or clears a display nickname. Empty [nickname] clears the override.
  Future<void> setNickname(String portfolioId, String? nickname) async {
    final id = portfolioId.trim();
    if (id.isEmpty) return;
    final next = nickname?.trim() ?? '';
    final prev = _nicknames[id] ?? '';
    if (next.isEmpty) {
      if (!_nicknames.containsKey(id)) return;
      _nicknames.remove(id);
    } else {
      if (prev == next) return;
      _nicknames[id] = next;
    }
    notifyListeners();
    await _persist();
  }

  /// Resolved label: nickname, else [fallback].
  String displayNameFor(String portfolioId, String fallback) {
    return nicknameFor(portfolioId) ?? fallback;
  }

  Future<void> _persist() async {
    final map = <String, dynamic>{
      for (final e in _byId.entries) e.key: e.value.toJson(),
    };
    await store?.setSlice(UserConfigKeys.portfolioSettings, {
      'byPortfolioId': map,
      'nicknames': {
        for (final e in _nicknames.entries)
          if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
      },
    });
  }

  static ({
    Map<String, PortfolioDiversificationSettings> byId,
    Map<String, String> nicknames,
  }) _parseSlice(Object? slice) {
    final byId = <String, PortfolioDiversificationSettings>{};
    final nicknames = <String, String>{};
    if (slice is! Map) return (byId: byId, nicknames: nicknames);
    final raw = slice['byPortfolioId'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final key = entry.key?.toString().trim() ?? '';
        if (key.isEmpty) continue;
        final value = entry.value;
        final map = value is Map
            ? Map<String, dynamic>.from(value)
            : <String, dynamic>{};
        byId[key] = PortfolioDiversificationSettings.fromJson(map);
      }
    }
    final rawNicks = slice['nicknames'];
    if (rawNicks is Map) {
      for (final entry in rawNicks.entries) {
        final key = entry.key?.toString().trim() ?? '';
        final value = entry.value?.toString().trim() ?? '';
        if (key.isEmpty || value.isEmpty) continue;
        nicknames[key] = value;
      }
    }
    return (byId: byId, nicknames: nicknames);
  }
}
