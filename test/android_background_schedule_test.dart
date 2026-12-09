import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/android_background_schedule.dart';

void main() {
  test('isSupported is false on non-Android hosts', () {
    expect(AndroidBackgroundSchedule.isSupported, isFalse);
  });
}
