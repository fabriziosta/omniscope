import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/runtime/scheduler_owner_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late SchedulerOwnerLock lock;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    lock = SchedulerOwnerLock(prefs: prefs);
  });

  test('tryAcquire grants free lock and heartbeat', () async {
    expect(await lock.tryAcquire(SchedulerOwnerLock.ui), isTrue);
    expect(await lock.currentOwner(), SchedulerOwnerLock.ui);
    expect(await lock.isUiActive(), isTrue);
  });

  test('second owner is refused while first heartbeat is fresh', () async {
    expect(await lock.tryAcquire(SchedulerOwnerLock.ui), isTrue);
    expect(await lock.tryAcquire(SchedulerOwnerLock.background), isFalse);
    expect(await lock.currentOwner(), SchedulerOwnerLock.ui);
  });

  test('release frees the lock for the other owner', () async {
    expect(await lock.tryAcquire(SchedulerOwnerLock.ui), isTrue);
    await lock.release(SchedulerOwnerLock.ui);
    expect(await lock.currentOwner(), isNull);
    expect(await lock.tryAcquire(SchedulerOwnerLock.background), isTrue);
  });

  test('stale heartbeat is treated as free', () async {
    expect(await lock.tryAcquire(SchedulerOwnerLock.ui), isTrue);
    final stale = DateTime.now()
        .toUtc()
        .subtract(SchedulerOwnerLock.heartbeatTtl + const Duration(seconds: 1));
    await prefs.setInt(
      SchedulerOwnerLock.prefsHeartbeatMs,
      stale.millisecondsSinceEpoch,
    );
    expect(await lock.currentOwner(), isNull);
    expect(await lock.tryAcquire(SchedulerOwnerLock.background), isTrue);
  });

  test('release by non-owner is a no-op', () async {
    expect(await lock.tryAcquire(SchedulerOwnerLock.ui), isTrue);
    await lock.release(SchedulerOwnerLock.background);
    expect(await lock.currentOwner(), SchedulerOwnerLock.ui);
  });
}
