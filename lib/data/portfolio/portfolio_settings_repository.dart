import 'package:flutter/foundation.dart';

import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'portfolio_catalog.dart';
import 'portfolio_diversification_settings.dart';

/// Persisted per-portfolio diversification settings (`portfolioSettings` slice).
class PortfolioSettingsRepository extends ChangeNotifier {
  PortfolioSettingsRepository({this.store});

  UserConfigStore? store;
  final Map<String, PortfolioDiversificationSettings> _byId = {};
  bool _ready = false;

  bool get isReady => _ready;

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    _byId
      ..clear()
      ..addAll(_parseSlice(this.store?.getSlice(UserConfigKeys.portfolioSettings)));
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

  Future<void> _persist() async {
    final map = <String, dynamic>{
      for (final e in _byId.entries) e.key: e.value.toJson(),
    };
    await store?.setSlice(UserConfigKeys.portfolioSettings, {
      'byPortfolioId': map,
    });
  }

  static Map<String, PortfolioDiversificationSettings> _parseSlice(
    Object? slice,
  ) {
    final out = <String, PortfolioDiversificationSettings>{};
    if (slice is! Map) return out;
    final raw = slice['byPortfolioId'];
    if (raw is! Map) return out;
    for (final entry in raw.entries) {
      final key = entry.key?.toString().trim() ?? '';
      if (key.isEmpty) continue;
      final value = entry.value;
      final map = value is Map
          ? Map<String, dynamic>.from(value)
          : <String, dynamic>{};
      out[key] = PortfolioDiversificationSettings.fromJson(map);
    }
    return out;
  }
}
