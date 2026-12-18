import 'dart:collection';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'motion_sensor.dart';
import 'step_detector.dart';
import 'step_api.dart';
import 'step_journal.dart';
import 'step_source.dart';
import 'pedometer_stub.dart' if (dart.library.io) 'pedometer_native.dart';

void main() => runApp(const MotionApp());

class MotionApp extends StatelessWidget {
  const MotionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nhóm 4 - Cảm biến chuyển động',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const MotionPage(),
    );
  }
}

enum Activity { idle, walking, running }

String _two(int n) => n.toString().padLeft(2, '0');
String _dayKey(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

class MotionPage extends StatefulWidget {
  const MotionPage({super.key});

  @override
  State<MotionPage> createState() => _MotionPageState();
}

class _MotionPageState extends State<MotionPage> with WidgetsBindingObserver {
  // ===== Tham số thuật toán =====
  static const double strideMeters = 0.7; // độ dài sải chân
  static const double kcalPerStep = 0.04;

  late StepJournal _journal;
  late StepApi _api;
  bool _ready = false;
  bool _online = false;
  bool _syncing = false, _again = false;
  Timer? _schedule, _networkDelay;
  StepSource _source = StepSource.accelerometer;
  final _counter = SessionCounter();
  StreamSubscription<int>? _ped;
  int _session = 0, _waitingPeaks = 0, _startedAt = 0;
  bool _baselineSeen = false, _fallbackBusy = false;

  StreamSubscription<MotionSample>? _sub;
  bool _running = false;

  // ===== Dữ liệu trong ngày =====
  String _today = _dayKey(DateTime.now());
  int _steps = 0;
  List<int> _hourly = List.filled(24, 0);
  int _goal = 10000;
  bool _goalNotified = false;
  bool _dirty = false;

  // ===== Cảm biến =====
  double _magnitude = 0;
  StepDetector _detector = StepDetector();
  static const _channel = MethodChannel('nhom4/steps');
  bool get _hardware => _source != StepSource.accelerometer;
  bool _starting = false;
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Activity _activity = Activity.idle;
  final _window = ListQueue<double>(101);
  double _sum = 0;

  bool _foreground = true;
  int _lastPaint = -250;
  final Stopwatch _timer = Stopwatch();
  Timer? _ui;

  double get _distance => _steps * strideMeters;
  double get _kcal => _steps * kcalPerStep;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_android) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'networkChanged') _networkChanged();
        if (call.method == 'steps' &&
            mounted &&
            _running &&
            (_source == StepSource.counter || _source == StepSource.detector)) {
          final count = call.arguments as int;
          if (count > 0) {
            _countStep(DateTime.now(), count);
          }
        }
      });
    }
    _api = StepApi();
    _load();
  }

  // ---------- Lưu / tải dữ liệu ----------
  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _journal = StepJournal(prefs);
    _today = _dayKey(DateTime.now());
    _goal = _journal.goal;
    _readLocal();
    setState(() => _ready = true);
    _schedule = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!_foreground || !mounted) return;
      _rollDay(DateTime.now());
      unawaited(_sync());
    });
    if (_android) await _allowLan();
    if (mounted) unawaited(_sync());
  }

  Future<void> _allowLan() async {
    try {
      await _channel.invokeMethod<bool>('allowLan');
    } on PlatformException {
      // Local tracking stays available without LAN access.
    } on MissingPluginException {
      // Tests and platforms without the Android channel.
    }
  }

  void _readLocal() {
    final row = _journal[_today];
    _steps = row?.steps ?? 0;
    _hourly = row == null ? List.filled(24, 0) : List.of(row.hourly);
    _goal = row?.goal ?? _goal;
    _goalNotified = _steps >= _goal;
  }

  void _rollDay(DateTime now) {
    final key = _dayKey(now);
    if (_today == key) return;
    if (_dirty) unawaited(_save());
    _today = key;
    _readLocal();
    if (mounted) setState(() {});
  }

  StepRecord _currentRecord() => StepRecord(
    date: _today,
    steps: _steps,
    goal: _goal,
    hourly: List.of(_hourly),
  );

  Future<void> _save({bool reset = false}) async {
    if (!_ready) return;
    _dirty = false;
    await _journal.save(_currentRecord(), reset: reset);
    if (mounted && _journal.storageFailed) setState(() {});
  }

  void _networkChanged() {
    if (!_ready || !mounted) return;
    if (_online) setState(() => _online = false);
    _api.invalidate();
    _networkDelay?.cancel();
    _networkDelay = Timer(const Duration(milliseconds: 850), () {
      if (mounted && _foreground) unawaited(_sync());
    });
  }

  Future<void> _retryApi() async {
    if (_android) await _allowLan();
    if (mounted) await _sync();
  }

  Future<void> _sync() async {
    if (!_ready || !mounted) return;
    if (_syncing) {
      _again = true;
      return;
    }
    _syncing = true;
    try {
      await _api.connect();
      final history = await _api.getHistory();
      if (!mounted) return;
      _rollDay(DateTime.now());
      // No await between snapshot and merge. Never replace unsaved new steps.
      if (_dirty) unawaited(_save());
      _journal.reconcile(history, _today);
      _readLocal();
      await _journal.upload(_api.putDay);
      _online = true;
    } on StepApiException catch (e) {
      _online = false;
      debugPrint('Đồng bộ sẽ tự thử lại. ${e.message}');
    } finally {
      _syncing = false;
      if (mounted) {
        setState(() {});
        if (_again) {
          _again = false;
          unawaited(_sync());
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_ready) return;
    if (!_foreground && _dirty) unawaited(_save());
    if (_foreground) {
      _rollDay(DateTime.now());
      _networkChanged();
    }
  }

  Future<StepSource> _startNative(bool allowPlugin) async {
    if (!_android) return StepSource.accelerometer;
    try {
      return sourceFor(
        await _channel.invokeMethod<String>('start', allowPlugin),
      );
    } on PlatformException {
      return StepSource.accelerometer;
    } on MissingPluginException {
      return StepSource.accelerometer;
    }
  }

  Future<void> _stopNative() async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // The Android service can already have stopped.
    } on MissingPluginException {
      // No native service on this target.
    }
  }

  Future<void> _start() async {
    if (_starting || _running) return;
    setState(() => _starting = true);
    final session = ++_session;
    _rollDay(DateTime.now());
    _detector = StepDetector();
    _counter.reset();
    _window.clear();
    _sum = 0;
    _lastPaint = -250;
    _magnitude = 0;
    _waitingPeaks = 0;
    _baselineSeen = false;
    _fallbackBusy = false;
    _source = _android ? await _startNative(true) : StepSource.accelerometer;
    if (!mounted || session != _session) return;
    _running = true;
    _timer.start();
    _startedAt = _timer.elapsedMilliseconds;
    if (_source == StepSource.pedometer) {
      try {
        _ped = cumulativeSteps().listen(
          (total) {
            if (!mounted ||
                session != _session ||
                _source != StepSource.pedometer ||
                _fallbackBusy) {
              return;
            }
            _baselineSeen = true;
            final delta = _counter.add(total);
            if (delta > 0) _countStep(DateTime.now(), delta);
          },
          onError: (Object _) => unawaited(_fallback(session)),
          onDone: () => unawaited(_fallback(session)),
          cancelOnError: true,
        );
      } catch (_) {
        unawaited(_fallback(session));
      }
    }

    try {
      final stream = await startMotionStream();
      if (!mounted || session != _session) return;
      _sub = stream.listen(
        (sample) {
          if (session == _session) _onData(sample);
        },
        onError: (Object _) => _motionUnavailable(session),
        onDone: () => _motionUnavailable(session),
        cancelOnError: true,
      );
    } catch (_) {
      _motionUnavailable(session);
    }
    if (!mounted || session != _session) return;
    _ui = Timer.periodic(const Duration(seconds: 1), (timer) {
      _rollDay(DateTime.now());
      if (_dirty && timer.tick % 3 == 0) unawaited(_save());
      if (mounted && _foreground) setState(() {});
    });
    setState(() {
      _starting = false;
    });
  }

  Future<void> _fallback(int session) async {
    if (!_running ||
        !mounted ||
        session != _session ||
        _fallbackBusy ||
        _source != StepSource.pedometer) {
      return;
    }
    _fallbackBusy = true;
    final subscription = _ped;
    _ped = null;
    unawaited(subscription?.cancel());
    if (!mounted || session != _session) return;
    final alternative = await _startNative(false);
    if (!mounted || session != _session) return;
    _fallbackBusy = false;
    _source = alternative == StepSource.pedometer
        ? StepSource.accelerometer
        : alternative;
    if (!_hardware && !_starting && _sub == null) {
      _motionUnavailable(session);
      return;
    }
    setState(() {});
  }

  void _motionUnavailable(int session) {
    if (!mounted || session != _session) return;
    _sub = null;
    if (_hardware) {
      setState(() {
        _magnitude = 0;
      });
      return;
    }
    _stop();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Thiết bị chưa cung cấp dữ liệu bước chân hoặc gia tốc. Hãy kiểm tra quyền Hoạt động thể chất.',
        ),
      ),
    );
  }

  void _stop() {
    ++_session;
    _running = false;
    _starting = false;
    _ped?.cancel();
    _ped = null;
    _sub?.cancel();
    _sub = null;
    _ui?.cancel();
    _timer.stop();
    unawaited(_stopNative());
    if (_dirty) unawaited(_save());
    unawaited(_sync());
    setState(() {
      _magnitude = 0;
      _activity = Activity.idle;
    });
  }

  void _reset() {
    _rollDay(DateTime.now());
    _startedAt = 0;
    _waitingPeaks = 0;
    _detector = StepDetector();
    _timer.reset();
    setState(() {
      _steps = 0;
      _hourly = List.filled(24, 0);
      _goalNotified = false;
      _magnitude = 0;
      _window.clear();
      _sum = 0;
      _lastPaint = -250;
      _activity = Activity.idle;
    });
    unawaited(_save(reset: true));
    unawaited(_sync());
  }

  // ---------- Xử lý cảm biến ----------
  void _onData(MotionSample e) {
    if (!mounted || !_running) return;
    final m = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    final detected = _detector.add(m, _timer.elapsedMilliseconds);
    if (detected &&
        _source == StepSource.pedometer &&
        !_baselineSeen &&
        ++_waitingPeaks >= 8 &&
        _timer.elapsedMilliseconds - _startedAt > 15000) {
      unawaited(_fallback(_session));
    }
    if (!_hardware && detected) _countStep(DateTime.now());
    _window.addLast(_detector.filtered);
    _sum += _detector.filtered;
    if (_window.length > 100) _sum -= _window.removeFirst();
    final elapsed = _timer.elapsedMilliseconds;
    if (!_foreground || elapsed - _lastPaint < 250) return;
    _lastPaint = elapsed;
    final avg = _sum / _window.length;
    final act = avg < 0.5
        ? Activity.idle
        : (avg < 3.0 ? Activity.walking : Activity.running);

    setState(() {
      _magnitude = _detector.filtered;
      _activity = act;
    });
  }

  void _countStep(DateTime now, [int count = 1]) {
    _rollDay(now);
    _steps += count;
    _hourly[now.hour] += count;
    _dirty = true;

    if (!_goalNotified && _steps >= _goal) {
      _goalNotified = true;
      _save();
      HapticFeedback.heavyImpact();
      WidgetsBinding.instance.addPostFrameCallback((_) => _showGoalDialog());
    }
  }

  void _showGoalDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        icon: const Icon(Icons.emoji_events, size: 40, color: Colors.amber),
        title: const Text('Đạt mục tiêu!'),
        content: Text('Bạn đã đi đủ $_goal bước hôm nay. Tuyệt vời!'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _editGoal() async {
    final c = TextEditingController(text: '$_goal');
    final v = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Mục tiêu bước mỗi ngày'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(suffixText: 'bước'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, int.tryParse(c.text)),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    if (mounted && v != null && v > 0) {
      setState(() {
        _goal = v;
        _goalNotified = _steps >= _goal;
      });
      unawaited(_save());
      unawaited(_sync());
    }
  }

  @override
  void dispose() {
    ++_session;
    _schedule?.cancel();
    _networkDelay?.cancel();
    _api.close();
    _ped?.cancel();
    if (_android) {
      _channel.setMethodCallHandler(null);
      if (_running || _starting) unawaited(_stopNative());
    }
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _ui?.cancel();
    if (_dirty) unawaited(_save());
    super.dispose();
  }

  // ---------- Giao diện ----------
  String get _activityText => switch (_activity) {
    Activity.idle => 'Đứng yên',
    Activity.walking => 'Đang đi bộ',
    Activity.running => 'Đang chạy',
  };

  IconData get _activityIcon => switch (_activity) {
    Activity.idle => Icons.accessibility_new,
    Activity.walking => Icons.directions_walk,
    Activity.running => Icons.directions_run,
  };

  String _fmt(Duration d) =>
      '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Nhóm 4 - Theo dõi vận động'),
          backgroundColor: cs.primaryContainer,
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.directions_walk), text: 'Hôm nay'),
              Tab(icon: Icon(Icons.bar_chart), text: 'Theo giờ'),
              Tab(icon: Icon(Icons.history), text: 'Lịch sử'),
            ],
          ),
        ),
        body: !_ready
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Material(
                    color: cs.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16, right: 6),
                      child: Row(
                        children: [
                          Icon(
                            _journal.storageFailed
                                ? Icons.warning_amber
                                : (_online
                                      ? Icons.cloud_done_outlined
                                      : Icons.phone_android),
                            size: 18,
                            color: _journal.storageFailed
                                ? cs.error
                                : cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _journal.storageFailed
                                  ? 'Cần kiểm tra bộ nhớ điện thoại'
                                  : _online
                                  ? ((_journal.hasPending || _dirty)
                                        ? 'Đã kết nối • Chờ đồng bộ'
                                        : 'Đã đồng bộ với máy tính')
                                  : 'Lưu trên máy • Tự tìm API qua Wi-Fi',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            onPressed: _retryApi,
                            tooltip: 'Tìm và đồng bộ ngay',
                            icon: const Icon(Icons.sync),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _todayTab(cs),
                        _hourlyTab(cs),
                        _historyTab(cs),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ----- Tab 1: Hôm nay -----
  Widget _todayTab(ColorScheme cs) {
    final progress = (_steps / _goal).clamp(0.0, 1.0);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          if (_running || _starting)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _starting
                    ? 'Đang kiểm tra cảm biến…'
                    : switch (_source) {
                        StepSource.pedometer => 'Đếm bước bằng pedometer',
                        StepSource.detector => 'Đếm bước bằng Step Detector',
                        StepSource.counter =>
                          'Đếm bước bằng Step Counter Android',
                        StepSource.accelerometer =>
                          'Ước tính bằng sensors_plus • Giữ ứng dụng mở',
                      },
                textAlign: TextAlign.center,
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(_activityIcon, color: cs.primary),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _running && !_starting && _sub == null
                              ? 'Chỉ đếm bước'
                              : _activityText,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 170,
                    height: 170,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 170,
                          height: 170,
                          child: CircularProgressIndicator(
                            value: progress,
                            strokeWidth: 12,
                            backgroundColor: cs.surfaceContainerHighest,
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '$_steps',
                                style: Theme.of(context).textTheme.displaySmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ),
                            const Text('bước chân'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          'Mục tiêu: $_goal bước (${(progress * 100).toStringAsFixed(0)}%)',
                        ),
                      ),
                      IconButton(
                        onPressed: _editGoal,
                        icon: const Icon(Icons.edit, size: 18),
                        tooltip: 'Đổi mục tiêu',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _stat(
                'Quãng đường',
                '${(_distance / 1000).toStringAsFixed(2)} km',
                Icons.route,
              ),
              _stat(
                'Calo',
                '${_kcal.toStringAsFixed(1)} kcal',
                Icons.local_fire_department,
              ),
              _stat('Thời gian', _fmt(_timer.elapsed), Icons.timer),
            ],
          ),
          const SizedBox(height: 8),
          Text('Cường độ chuyển động: ${_magnitude.toStringAsFixed(2)} m/s²'),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: (_magnitude / 10).clamp(0.0, 1.0),
            minHeight: 10,
            borderRadius: BorderRadius.circular(6),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _starting ? null : (_running ? _stop : _start),
                  icon: Icon(_running ? Icons.pause : Icons.play_arrow),
                  label: Text(_running ? 'Tạm dừng' : 'Bắt đầu'),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _starting ? null : _reset,
                icon: const Icon(Icons.restart_alt),
                label: const Text('Đặt lại'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, IconData icon) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            children: [
              Icon(icon, size: 22),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ),
              Text(label, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

  // ----- Tab 2: Biểu đồ theo giờ -----
  Widget _hourlyTab(ColorScheme cs) {
    final maxV = max(1, _hourly.reduce(max));
    final best = _hourly.indexOf(_hourly.reduce(max));
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Số bước theo từng giờ hôm nay',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            _hourly[best] == 0
                ? 'Chưa có dữ liệu. Bấm Bắt đầu rồi di chuyển.'
                : 'Cao nhất: ${_two(best)}h với ${_hourly[best]} bước',
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(24, (h) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: max(2.0, 200 * _hourly[h] / maxV),
                        decoration: BoxDecoration(
                          color: h == best && _hourly[h] > 0
                              ? cs.primary
                              : cs.primary.withValues(alpha: 0.45),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: List.generate(
              24,
              (h) => Expanded(
                child: Text(
                  h % 6 == 0 ? '$h' : '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
          const Text('Giờ trong ngày', style: TextStyle(fontSize: 11)),
        ],
      ),
    );
  }

  // ----- Tab 3: Lịch sử -----
  Widget _historyTab(ColorScheme cs) {
    final data = _journal.history;
    data[_today] = _steps; // luôn lấy số mới nhất của hôm nay
    final days = data.keys.toList()..sort((a, b) => b.compareTo(a));

    // 7 ngày gần nhất, cũ -> mới
    final last7 = List.generate(7, (i) {
      final d = DateTime.now().subtract(Duration(days: 6 - i));
      return MapEntry(d, data[_dayKey(d)] ?? 0);
    });
    final maxV = max(1, last7.map((e) => e.value).reduce(max));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('7 ngày gần nhất', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: 160,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: last7.map((e) {
              final reached = e.value >= _goal;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('${e.value}', style: const TextStyle(fontSize: 10)),
                      const SizedBox(height: 2),
                      Container(
                        height: max(2.0, 110 * e.value / maxV),
                        decoration: BoxDecoration(
                          color: reached ? Colors.green : cs.primary,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_two(e.key.day)}/${_two(e.key.month)}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Cột xanh lá = đã đạt mục tiêu',
          style: TextStyle(fontSize: 11),
        ),
        const Divider(height: 32),
        Text('Tất cả các ngày', style: Theme.of(context).textTheme.titleMedium),
        ...days.map((d) {
          final s = data[d]!;
          return ListTile(
            leading: Icon(
              s >= _goal ? Icons.check_circle : Icons.circle_outlined,
              color: s >= _goal ? Colors.green : null,
            ),
            title: Text(d),
            subtitle: Text(
              '${(s * strideMeters / 1000).toStringAsFixed(2)} km · ${(s * kcalPerStep).toStringAsFixed(1)} kcal',
            ),
            trailing: Text(
              '$s bước',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          );
        }),
      ],
    );
  }
}
