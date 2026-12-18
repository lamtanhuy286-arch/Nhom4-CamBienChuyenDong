enum StepSource { pedometer, detector, counter, accelerometer }

/// Cumulative Android values include steps before the tracking session.
/// Use the first sample only as a baseline, never as a delta.
class SessionCounter {
  int? _previous;
  int add(int value) {
    if (value < 0) return 0;
    final last = _previous;
    _previous = value;
    if (last == null || value <= last) return 0;
    return value - last;
  }

  void reset() => _previous = null;
}

StepSource sourceFor(String? mode) => switch (mode) {
  'pedometer' => StepSource.pedometer,
  'detector' => StepSource.detector,
  'counter' => StepSource.counter,
  _ => StepSource.accelerometer,
};
