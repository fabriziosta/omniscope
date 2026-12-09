import 'package:shared_preferences/shared_preferences.dart';

/// Cross-isolate ownership so UI Schedule polling and the Android WorkManager
/// tick never mutate [UserConfigStore] at the same time.
class SchedulerOwnerLock {
  SchedulerOwnerLock({SharedPreferences? prefs}) : _prefsOverride = prefs;

  final SharedPreferences? _prefsOverride;

  /// Prefs storage ids (local coordination only — not credentials).
  static const prefsOwnerId = 'omniscope_sched_holder_v1';
  static const prefsHeartbeatMs = 'omniscope_sched_pulse_v1';

  static const ui = 'ui';
  static const background = 'background';

  /// Stale heartbeat ⇒ lock is free (process killed mid-hold).
  static const heartbeatTtl = Duration(minutes: 2);

  Future<SharedPreferences> _prefs() async =>
      _prefsOverride ?? SharedPreferences.getInstance();

  Future<bool> tryAcquire(String owner) async {
    final prefs = await _prefs();
    final now = DateTime.now().toUtc();
    final current = prefs.getString(prefsOwnerId);
    final beatMs = prefs.getInt(prefsHeartbeatMs);
    final beat = beatMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(beatMs, isUtc: true);
    final stale = beat == null || now.difference(beat) > heartbeatTtl;
    if (current != null && current != owner && !stale) {
      return false;
    }
    await prefs.setString(prefsOwnerId, owner);
    await prefs.setInt(prefsHeartbeatMs, now.millisecondsSinceEpoch);
    return true;
  }

  Future<void> heartbeat(String owner) async {
    final prefs = await _prefs();
    if (prefs.getString(prefsOwnerId) != owner) return;
    await prefs.setInt(
      prefsHeartbeatMs,
      DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }

  Future<void> release(String owner) async {
    final prefs = await _prefs();
    if (prefs.getString(prefsOwnerId) != owner) return;
    await prefs.remove(prefsOwnerId);
    await prefs.remove(prefsHeartbeatMs);
  }

  Future<String?> currentOwner() async {
    final prefs = await _prefs();
    final current = prefs.getString(prefsOwnerId);
    if (current == null) return null;
    final beatMs = prefs.getInt(prefsHeartbeatMs);
    if (beatMs == null) return null;
    final beat = DateTime.fromMillisecondsSinceEpoch(beatMs, isUtc: true);
    if (DateTime.now().toUtc().difference(beat) > heartbeatTtl) {
      return null;
    }
    return current;
  }

  Future<bool> isHeldBy(String owner) async =>
      (await currentOwner()) == owner;

  /// True when the foreground UI currently owns Schedule.
  Future<bool> isUiActive() => isHeldBy(ui);
}
