import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../notifications/os_notification_bridge.dart';
import '../runtime/omniscope_runtime.dart';
import '../runtime/platform_android_stub.dart'
    if (dart.library.io) '../runtime/platform_android_io.dart';
import '../runtime/scheduler_owner_lock.dart';

/// Android WorkManager entry for Schedule ticks while the UI is closed.
abstract final class AndroidBackgroundSchedule {
  static const uniqueName = 'omniscope.agent.schedule';
  static const taskName = 'agentScheduleTick';

  static final SchedulerOwnerLock _lock = SchedulerOwnerLock();
  static var _initialized = false;

  /// Real Android OS only (`Platform.isAndroid`) — not flutter_test's
  /// default [TargetPlatform.android] override on desktop hosts.
  static bool get isSupported => isAndroidOs;

  static Future<void> ensureInitialized() async {
    if (!isSupported || _initialized) return;
    await Workmanager().initialize(agentScheduleCallbackDispatcher);
    _initialized = true;
  }

  /// Register or cancel the periodic worker based on Schedule-enabled chats.
  static Future<void> syncRegistration({
    required bool anyScheduleEnabled,
  }) async {
    if (!isSupported) return;
    await ensureInitialized();
    if (!anyScheduleEnabled) {
      await Workmanager().cancelByUniqueName(uniqueName);
      return;
    }
    await Workmanager().registerPeriodicTask(
      uniqueName,
      taskName,
      frequency: const Duration(minutes: 15),
      flexInterval: const Duration(minutes: 5),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
      foregroundServiceConfig: ForegroundServiceConfig(
        notificationTitle: 'Omniscope Schedule',
        notificationText: 'Running scheduled agent operations…',
        notificationChannelId: 'omniscope_schedule_running',
        notificationChannelName: 'Scheduled agent runs',
        notificationId: 77001,
        foregroundServiceType: ForegroundServiceType.dataSync,
      ),
    );
  }

  /// Headless tick used by [agentScheduleCallbackDispatcher].
  static Future<bool> runBackgroundTick() async {
    if (!isSupported) return true;
    if (await _lock.isUiActive()) {
      return true;
    }
    final acquired = await _lock.tryAcquire(SchedulerOwnerLock.background);
    if (!acquired) return true;

    OmniscopeRuntime? runtime;
    try {
      await OsNotificationBridge.instance.ensureInitialized();
      runtime = await OmniscopeRuntime.bootstrap(
        persistDebounce: Duration.zero,
        syncConfigureAgentsReminder: false,
      );
      runtime.appNotifications.osBridge = OsNotificationBridge.instance;
      runtime.agentSchedule.markResumedForBackgroundTick();
      await runtime.agentSchedule.tick();
      await runtime.flushAndDisposeSchedule();
      runtime = null;
      return true;
    } catch (e, st) {
      debugPrint('Android background Schedule failed: $e\n$st');
      try {
        await runtime?.flushAndDisposeSchedule();
      } catch (_) {}
      return false;
    } finally {
      await _lock.release(SchedulerOwnerLock.background);
    }
  }
}

/// Top-level WorkManager dispatcher (must stay reachable for background starts).
@pragma('vm:entry-point')
void agentScheduleCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != AndroidBackgroundSchedule.taskName) {
      // Ignore unknown tasks (boot / iOS leftovers).
      return true;
    }
    WidgetsFlutterBinding.ensureInitialized();
    return AndroidBackgroundSchedule.runBackgroundTick();
  });
}
