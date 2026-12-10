import 'dart:async';

import 'package:flutter/foundation.dart';

/// Single 30s ticker for Agents sidebar Schedule tooltips while the Agents
/// tab is visible. Avoids one [Timer] per [ScheduleStatusPill] row.
class ScheduleUiClock extends ChangeNotifier {
  ScheduleUiClock();

  Timer? _timer;
  DateTime _now = DateTime.now().toUtc();

  DateTime get now => _now;

  bool get isRunning => _timer != null;

  void start() {
    if (_timer != null) return;
    _now = DateTime.now().toUtc();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      _now = DateTime.now().toUtc();
      notifyListeners();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
