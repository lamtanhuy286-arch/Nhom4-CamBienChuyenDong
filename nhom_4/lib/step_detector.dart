class StepDetector {
  double filtered = 0;
  double _older = 0;
  int? _last;
  bool _armed = true;

  bool add(double magnitude, int ms) {
    final previous = filtered;
    filtered = 0.7 * previous + 0.3 * magnitude;
    final peak = previous > _older && previous > filtered;
    _older = previous;
    if (filtered < 1.05) _armed = true;
    if (!peak || !_armed || previous <= 1.3 || previous > 12) return false;
    _armed = false;
    if (_last != null && ms - _last! < 220) return false;
    _last = ms;
    return true;
  }
}
