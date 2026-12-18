import 'dart:convert';
import 'dart:math' show max;
import 'package:shared_preferences/shared_preferences.dart';
import 'step_api.dart';

/// One snapshot per day, with its pending bit in the same local value.
/// The version 1.1 keys are read on upgrade, without deleting the originals.
class StepJournal {
  StepJournal(this._prefs) {
    final keys = _prefs.getKeys();
    for (final key in keys.where((key) => key.startsWith('steps_'))) {
      final date = key.substring(6);
      final hours = _prefs.getStringList('hourly_$date');
      final row = StepRecord(
        date: date,
        steps: _prefs.getInt(key) ?? 0,
        goal: goal,
        hourly: hours?.length == 24
            ? hours!.map((s) => int.tryParse(s) ?? 0).toList()
            : List.filled(24, 0),
      );
      try {
        _days[date] = StepRecord.fromJson(row.toJson());
        if (_prefs.getBool('pending_$date') == true) {
          _pending.add(date);
          if (row.steps == 0) _resets.add(date);
        }
      } on StepApiException {
        continue;
      }
    }
    for (final key in keys.where((key) => key.startsWith('journal_'))) {
      try {
        final json = jsonDecode(_prefs.getString(key) ?? '');
        final row = StepRecord.fromJson(json);
        if (key != 'journal_${row.date}') continue;
        _days[row.date] = row;
        _resets.remove(row.date);
        if (json['pending'] == true) {
          if (json['reset'] == true) _resets.add(row.date);
          _pending.add(row.date);
        } else {
          _pending.remove(row.date);
        }
      } on Exception {
        continue;
      }
    }
  }

  final SharedPreferences _prefs;
  final _days = <String, StepRecord>{};
  final _pending = <String>{};
  final _resets = <String>{};
  final _failed = <String>{};
  Future<void> _writes = Future.value();
  int get goal => _prefs.getInt('goal') ?? 10000;
  StepRecord? operator [](String date) => _days[date];
  Map<String, int> get history => _days.map((k, v) => MapEntry(k, v.steps));
  bool get hasPending => _pending.isNotEmpty;
  bool get storageFailed => _failed.isNotEmpty;
  bool isPending(String date) => _pending.contains(date);
  Future<void> get flushed => _writes;

  Future<void> _persist(StepRecord row, {bool updateGoal = false}) {
    final payload = jsonEncode({
      ...row.toJson(),
      'pending': isPending(row.date),
      'reset': _resets.contains(row.date),
    });
    _writes = _writes.then((_) async {
      try {
        final saved = await _prefs.setString('journal_${row.date}', payload);
        final savedGoal = !updateGoal || await _prefs.setInt('goal', row.goal);
        if (saved && savedGoal) {
          _failed.remove(row.date);
        } else {
          _failed.add(row.date);
        }
      } catch (_) {
        _failed.add(row.date);
      }
    });
    return _writes;
  }

  Future<void> save(StepRecord row, {bool reset = false}) {
    if (reset) _resets.add(row.date);
    _days[row.date] = row;
    _pending.add(row.date);
    return _persist(row, updateGoal: true);
  }

  // Reconcile before uploading. Pending local edits include an explicit reset
  // to zero, which must not be overwritten by a higher stale remote value.
  void reconcile(List<StepRecord> remote, String today) {
    final found = <String>{};
    for (final row in remote) {
      final date = row.date;
      found.add(date);
      final local = _days[date];
      if (isPending(date)) {
        // A new installation can take offline steps before its first sync.
        // Keep non-overlapping hours without summing two copies of the same hour.
        if (local != null &&
            !_resets.contains(date) &&
            row.steps > local.steps) {
          final hours = List<int>.generate(
            24,
            (i) => max(row.hourly[i], local.hourly[i]),
          );
          final merged = StepRecord(
            date: date,
            steps: max(row.steps, hours.fold<int>(0, (a, b) => a + b)),
            goal: local.goal,
            hourly: hours,
          );
          _days[date] = merged;
          _persist(merged, updateGoal: date == today);
        }
        continue;
      }
      if (local != null && local.steps > row.steps) {
        _pending.add(date);
        _persist(local);
      } else if (local == null ||
          jsonEncode(local.toJson()) != jsonEncode(row.toJson())) {
        _days[date] = row;
        _persist(row, updateGoal: date == today);
      }
    }
    for (final date in _days.keys) {
      if (!found.contains(date) && _pending.add(date)) _persist(_days[date]!);
    }
  }

  Future<void> upload(Future<void> Function(StepRecord) send) async {
    await _writes;
    for (final date in _pending.toList()..sort()) {
      final row = _days[date]!;
      await send(row);
      // Steps may have changed while a PUT was in progress.
      if (identical(row, _days[date])) {
        _pending.remove(date);
        _resets.remove(date);
        await _persist(row);
      }
    }
  }
}
