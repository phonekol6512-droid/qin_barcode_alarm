import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel kAlarm = MethodChannel('com.phonekol.alarm/native');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartAlarmApp());
}

String fmtTwo(int n) => n.toString().padLeft(2, '0');

class _GlowFocus extends StatefulWidget {
  final Widget child;
  final VoidCallback onActivate;
  final double radius;
  final EdgeInsetsGeometry? margin;

  const _GlowFocus({
    required this.child,
    required this.onActivate,
    this.radius = 16,
    this.margin,
  });

  @override
  State<_GlowFocus> createState() => _GlowFocusState();
}

class _GlowFocusState extends State<_GlowFocus> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, ev) {
        if (ev is KeyDownEvent &&
            (ev.logicalKey == LogicalKeyboardKey.enter ||
                ev.logicalKey == LogicalKeyboardKey.numpadEnter ||
                ev.logicalKey == LogicalKeyboardKey.select ||
                ev.logicalKey == LogicalKeyboardKey.space)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        margin: widget.margin,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: _focused ? const Color(0xFF38BDF8) : Colors.transparent,
            width: _focused ? 2.2 : 0,
          ),
          boxShadow: _focused
              ? const [
                  BoxShadow(
                    color: Color(0x6638BDF8),
                    blurRadius: 14,
                    spreadRadius: 1,
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(widget.radius),
          child: InkWell(
            borderRadius: BorderRadius.circular(widget.radius),
            onTap: widget.onActivate,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class SmartAlarmApp extends StatelessWidget {
  const SmartAlarmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'שעון מעורר',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF04070D),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF38BDF8),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: const AlarmHomePage(),
      ),
    );
  }
}

class AlarmHomePage extends StatefulWidget {
  const AlarmHomePage({super.key});

  @override
  State<AlarmHomePage> createState() => _AlarmHomePageState();
}

class _AlarmHomePageState extends State<AlarmHomePage> {
  final _manualCtrl = TextEditingController();
  final _mathCtrl = TextEditingController();
  final _rng = Random();

  List<Map<String, dynamic>> _alarms = [];
  List<String> _barcodes = [];
  Set<String> _missions = {'barcode'};
  int _shakeTarget = 20;
  int _mathTarget = 2;
  int _tapsTarget = 25;

  bool _ringing = false;
  String _ringingAlarmId = '';
  String _ringingLabel = 'שעון מעורר';
  List<String> _remainingTasks = [];
  int _shakesDone = 0;
  int _mathDone = 0;
  int _tapsDone = 0;
  int _mathA = 14;
  int _mathB = 9;
  String _statusMsg = '';

  static const _missionLabels = {
    'barcode': 'ברקוד',
    'shake': 'ניעור',
    'math': 'חשבון',
    'taps': 'הקשות',
    'photo': 'צילום',
  };

  @override
  void initState() {
    super.initState();
    kAlarm.setMethodCallHandler((call) async {
      if (call.method == 'onAlarmFired') {
        final m = (call.arguments as Map?) ?? {};
        _enterRingingUi(
          alarmId: (m['alarmId'] ?? '').toString(),
          label: (m['label'] ?? 'שעון מעורר').toString(),
        );
      } else if (call.method == 'onShake' &&
          _ringing &&
          _remainingTasks.contains('shake')) {
        setState(() => _shakesDone++);
        if (_shakesDone >= _shakeTarget) {
          await _completeTask('shake');
        }
      }
    });
    _boot();
  }

  @override
  void dispose() {
    _manualCtrl.dispose();
    _mathCtrl.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    await kAlarm.invokeMethod('requestPerms');
    final p = await SharedPreferences.getInstance();
    final rawAlarms = p.getString('sa_alarms_json');
    final parsed = <Map<String, dynamic>>[];
    if (rawAlarms != null && rawAlarms.isNotEmpty) {
      try {
        for (final item in jsonDecode(rawAlarms) as List) {
          parsed.add(Map<String, dynamic>.from(item as Map));
        }
      } catch (_) {}
    }
    if (parsed.isEmpty) {
      parsed.add({
        'id': 'a1',
        'reqCode': 4401,
        'label': 'קימה בבוקר',
        'hour': 7,
        'minute': 0,
        'enabled': false,
      });
    }
    final savedMissions = p.getStringList('sa_missions') ?? ['barcode'];
    setState(() {
      _alarms = parsed;
      _barcodes = p.getStringList('ba_codes') ?? [];
      _missions = savedMissions.isEmpty ? {'barcode'} : savedMissions.toSet();
      _shakeTarget = p.getInt('sa_shake_target') ?? 20;
      _mathTarget = p.getInt('sa_math_target') ?? 2;
      _tapsTarget = p.getInt('sa_taps_target') ?? 25;
    });

    final st = await kAlarm.invokeMapMethod<String, dynamic>('getRingState');
    if (st != null && st['ringing'] == true) {
      _enterRingingUi(
        alarmId: (st['alarmId'] ?? '').toString(),
        label: (st['label'] ?? 'שעון מעורר').toString(),
      );
    }
  }

  Future<void> _persistAlarms() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('sa_alarms_json', jsonEncode(_alarms));
  }

  Future<void> _persistMissions() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('sa_missions', _missions.toList());
    await p.setInt('sa_shake_target', _shakeTarget);
    await p.setInt('sa_math_target', _mathTarget);
    await p.setInt('sa_taps_target', _tapsTarget);
  }

  void _nextMathQuestion() {
    _mathA = 11 + _rng.nextInt(38);
    _mathB = 6 + _rng.nextInt(29);
    _mathCtrl.clear();
  }

  void _enterRingingUi({required String alarmId, required String label}) {
    final tasks = _missions.isEmpty ? ['taps'] : _missions.toList();
    _nextMathQuestion();
    setState(() {
      _ringing = true;
      _ringingAlarmId = alarmId;
      _ringingLabel = label.trim().isEmpty ? 'שעון מעורר' : label.trim();
      _remainingTasks = tasks;
      _shakesDone = 0;
      _mathDone = 0;
      _tapsDone = 0;
    });
  }

  Future<void> _completeTask(String task) async {
    _remainingTasks.remove(task);
    if (_remainingTasks.isEmpty) {
      await kAlarm.invokeMethod('stopRing');
      for (final a in _alarms) {
        if (a['id'] == _ringingAlarmId && a['enabled'] == true) {
          await kAlarm.invokeMethod('scheduleAlarm', {
            'reqCode': a['reqCode'],
            'alarmId': a['id'],
            'label': a['label'],
            'hour': a['hour'],
            'minute': a['minute'],
          });
        }
      }
      if (mounted) {
        setState(() {
          _ringing = false;
          _statusMsg = 'בוקר טוב! כל המשימות הושלמו והשעון כובה';
        });
      }
    } else if (mounted) {
      setState(() {
        _statusMsg = 'נשארו עוד ${_remainingTasks.length} משימות';
      });
    }
  }

  Future<void> _runCameraTask(String task) async {
    final res = await kAlarm.invokeMethod<String>('scanBarcode', {
          'allowed': task == 'barcode' ? _barcodes : <String>[],
          'photoMode': task == 'photo',
        }) ??
        '';
    if (res.trim().isNotEmpty) {
      await _completeTask(task);
    }
  }
  Future<void> _editAlarmDialog({Map<String, dynamic>? existing}) async {
    int h = (existing?['hour'] as int?) ?? 7;
    int m = (existing?['minute'] as int?) ?? 0;
    final nameCtrl = TextEditingController(
      text: (existing?['label'] ?? 'שעון בוקר').toString(),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF0D1424),
            title: Text(existing == null ? 'הוספת שעון מעורר' : 'עריכת שעון מעורר'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'שם השעון (יוצג בזמן הקימה)',
                    filled: true,
                    fillColor: Color(0xFF060A14),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '${fmtTwo(h)}:${fmtTwo(m)}',
                  style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                _chipBtn(
                  'בחר שעה בחוגה',
                  Icons.access_time_rounded,
                  () async {
                    final picked = await showTimePicker(
                      context: ctx,
                      initialTime: TimeOfDay(hour: h, minute: m),
                    );
                    if (picked != null) {
                      setDlg(() {
                        h = picked.hour;
                        m = picked.minute;
                      });
                    }
                  },
                  active: true,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    _chipBtn('שעה+', Icons.add, () => setDlg(() => h = (h + 1) % 24)),
                    _chipBtn('שעה-', Icons.remove, () => setDlg(() => h = (h + 23) % 24)),
                    _chipBtn('5דק+', Icons.add, () => setDlg(() => m = (m + 5) % 60)),
                    _chipBtn('1דק+', Icons.add, () => setDlg(() => m = (m + 1) % 60)),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('ביטול'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('שמור'),
              ),
            ],
          ),
        ),
      ),
    );
    nameCtrl.dispose();
    if (saved != true) return;

    final label = nameCtrl.text.trim().isEmpty ? 'שעון מעורר' : nameCtrl.text.trim();
    if (existing == null) {
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      final reqCode = 4400 + (_alarms.length + 1) * 7;
      final item = {
        'id': id,
        'reqCode': reqCode,
        'label': label,
        'hour': h,
        'minute': m,
        'enabled': true,
      };
      _alarms.add(item);
      await kAlarm.invokeMethod('scheduleAlarm', {
        'reqCode': reqCode,
        'alarmId': id,
        'label': label,
        'hour': h,
        'minute': m,
      });
    } else {
      existing['label'] = label;
      existing['hour'] = h;
      existing['minute'] = m;
      if (existing['enabled'] == true) {
        await kAlarm.invokeMethod('scheduleAlarm', {
          'reqCode': existing['reqCode'],
          'alarmId': existing['id'],
          'label': label,
          'hour': h,
          'minute': m,
        });
      }
    }
    await _persistAlarms();
    setState(() {});
  }

  Future<void> _toggleSingleAlarm(Map<String, dynamic> a) async {
    final next = !(a['enabled'] == true);
    a['enabled'] = next;
    if (next) {
      await kAlarm.invokeMethod('scheduleAlarm', {
        'reqCode': a['reqCode'],
        'alarmId': a['id'],
        'label': a['label'],
        'hour': a['hour'],
        'minute': a['minute'],
      });
    } else {
      await kAlarm.invokeMethod('cancelAlarm', {'reqCode': a['reqCode']});
    }
    await _persistAlarms();
    setState(() {});
  }

  Future<void> _deleteAlarm(Map<String, dynamic> a) async {
    await kAlarm.invokeMethod('cancelAlarm', {'reqCode': a['reqCode']});
    _alarms.removeWhere((x) => x['id'] == a['id']);
    await _persistAlarms();
    setState(() {});
  }

  Future<void> _addBarcode(String raw) async {
    final clean = raw.trim();
    if (clean.isEmpty) return;
    if (!_barcodes.contains(clean)) {
      _barcodes.add(clean);
      final p = await SharedPreferences.getInstance();
      await p.setStringList('ba_codes', _barcodes);
    }
    _manualCtrl.clear();
    if (mounted) {
      setState(() => _statusMsg = 'ברקוד נשמר: $clean');
    }
  }

  Future<void> _removeBarcode(String code) async {
    _barcodes.remove(code);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('ba_codes', _barcodes);
    setState(() {});
  }

  Widget _chipBtn(String label, IconData icon, VoidCallback onTap,
      {bool active = false}) {
    final c = active ? const Color(0xFF38BDF8) : const Color(0xFFCBD5E1);
    return _GlowFocus(
      radius: 14,
      onActivate: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0x2838BDF8) : const Color(0xFF111827),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? const Color(0x8838BDF8) : const Color(0x22FFFFFF),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: c),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRingingScreen() {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF19060C),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                _ringingLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFF472B6),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'משימות שנותרו לסיום: ${_remainingTasks.map((e) => _missionLabels[e] ?? e).join(' • ')}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              if (_remainingTasks.contains('barcode')) ...[
                _chipBtn(
                  'סרוק ברקוד לכיבוי',
                  Icons.qr_code_scanner_rounded,
                  () => _runCameraTask('barcode'),
                  active: true,
                ),
                const SizedBox(height: 10),
              ],
              if (_remainingTasks.contains('photo')) ...[
                _chipBtn(
                  'צלם תמונת בוקר',
                  Icons.camera_alt_rounded,
                  () => _runCameraTask('photo'),
                  active: true,
                ),
                const SizedBox(height: 10),
              ],
              if (_remainingTasks.contains('shake')) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1321),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'ניעור המכשיר: $_shakesDone / $_shakeTarget',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF38BDF8),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_remainingTasks.contains('taps')) ...[
                _chipBtn(
                  'לחץ כאן / OK ($_tapsDone / $_tapsTarget)',
                  Icons.touch_app_rounded,
                  () async {
                    setState(() => _tapsDone++);
                    if (_tapsDone >= _tapsTarget) {
                      await _completeTask('taps');
                    }
                  },
                  active: true,
                ),
                const SizedBox(height: 10),
              ],
              if (_remainingTasks.contains('math')) ...[
                Text(
                  'חשבון (${_mathDone + 1}/$_mathTarget):  $_mathA + $_mathB = ?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _mathCtrl,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    hintText: 'הקלד תשובה',
                    filled: true,
                    fillColor: Color(0xFF0A0F1D),
                  ),
                ),
                const SizedBox(height: 6),
                _chipBtn(
                  'בדוק תשובה',
                  Icons.check_rounded,
                  () async {
                    if (int.tryParse(_mathCtrl.text.trim()) == _mathA + _mathB) {
                      _mathDone++;
                      if (_mathDone >= _mathTarget) {
                        await _completeTask('math');
                      } else {
                        setState(_nextMathQuestion);
                      }
                    } else {
                      setState(() => _statusMsg = 'תשובה שגויה — נסה שוב');
                    }
                  },
                  active: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_ringing) return _buildRingingScreen();

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'שעון מעורר',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
                  ),
                ),
                _chipBtn(
                  'שעון חדש',
                  Icons.alarm_add_rounded,
                  () => _editAlarmDialog(),
                  active: true,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ..._alarms.map((a) {
              final enabled = a['enabled'] == true;
              return Container(
                margin: const EdgeInsets.only(bottom: 9),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: enabled
                        ? const [Color(0xFF0F2038), Color(0xFF0A1120)]
                        : const [Color(0xFF0B101B), Color(0xFF080C14)],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: enabled
                        ? const Color(0x8838BDF8)
                        : const Color(0x1EFFFFFF),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${fmtTwo(a['hour'] as int)}:${fmtTwo(a['minute'] as int)}',
                            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900),
                          ),
                        ),
                        Switch(
                          value: enabled,
                          onChanged: (_) => _toggleSingleAlarm(a),
                        ),
                      ],
                    ),
                    Text(
                      (a['label'] ?? 'שעון מעורר').toString(),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF38BDF8),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _chipBtn('עריכה', Icons.edit_rounded, () => _editAlarmDialog(existing: a)),
                        _chipBtn(
                          'בדיקה',
                          Icons.notifications_active_rounded,
                          () async {
                            await kAlarm.invokeMethod('startRing', {
                              'alarmId': a['id'],
                              'label': a['label'],
                            });
                            _enterRingingUi(
                              alarmId: a['id'].toString(),
                              label: a['label'].toString(),
                            );
                          },
                        ),
                        _chipBtn('מחק', Icons.delete_outline_rounded, () => _deleteAlarm(a)),
                      ],
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1321),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x26FFFFFF)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'משימות כיבוי משולבות (אפשר לבחור כמה יחד):',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _missionLabels.entries.map((e) {
                      final active = _missions.contains(e.key);
                      return _chipBtn(
                        e.value,
                        active ? Icons.check_circle_rounded : Icons.circle_outlined,
                        () async {
                          setState(() {
                            if (active && _missions.length > 1) {
                              _missions.remove(e.key);
                            } else {
                              _missions.add(e.key);
                            }
                          });
                          await _persistMissions();
                        },
                        active: active,
                      );
                    }).toList(),
                  ),
                  if (_missions.contains('shake')) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        Text('כמות ניעורים: $_shakeTarget', style: const TextStyle(fontSize: 12.5)),
                        _chipBtn('-5', Icons.remove, () async {
                          setState(() => _shakeTarget = max(5, _shakeTarget - 5));
                          await _persistMissions();
                        }),
                        _chipBtn('+5', Icons.add, () async {
                          setState(() => _shakeTarget = min(100, _shakeTarget + 5));
                          await _persistMissions();
                        }),
                      ],
                    ),
                  ],
                  if (_missions.contains('math')) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        Text('כמות תרגילי חשבון: $_mathTarget', style: const TextStyle(fontSize: 12.5)),
                        _chipBtn('-1', Icons.remove, () async {
                          setState(() => _mathTarget = max(1, _mathTarget - 1));
                          await _persistMissions();
                        }),
                        _chipBtn('+1', Icons.add, () async {
                          setState(() => _mathTarget = min(10, _mathTarget + 1));
                          await _persistMissions();
                        }),
                      ],
                    ),
                  ],
                  if (_missions.contains('taps')) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        Text('כמות הקשות: $_tapsTarget', style: const TextStyle(fontSize: 12.5)),
                        _chipBtn('-5', Icons.remove, () async {
                          setState(() => _tapsTarget = max(5, _tapsTarget - 5));
                          await _persistMissions();
                        }),
                        _chipBtn('+5', Icons.add, () async {
                          setState(() => _tapsTarget = min(150, _tapsTarget + 5));
                          await _persistMissions();
                        }),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1321),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x26FFFFFF)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'ברקודים שמורים (${_barcodes.length}):',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  _chipBtn(
                    'סרוק והוסף ברקוד חדש',
                    Icons.qr_code_scanner_rounded,
                    () async {
                      final code = await kAlarm.invokeMethod<String>('scanBarcode', {
                            'allowed': <String>[],
                            'photoMode': false,
                          }) ??
                          '';
                      if (code.trim().isNotEmpty) {
                        await _addBarcode(code);
                      }
                    },
                    active: true,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualCtrl,
                          decoration: const InputDecoration(
                            hintText: 'או הקלד ברקוד להוספה...',
                            isDense: true,
                            filled: true,
                            fillColor: Color(0xFF060A14),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _chipBtn('הוסף', Icons.add_rounded, () => _addBarcode(_manualCtrl.text)),
                    ],
                  ),
                  if (_barcodes.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _barcodes
                          .map((c) => _chipBtn('$c (מחק)', Icons.delete_outline_rounded, () => _removeBarcode(c)))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
            if (_statusMsg.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _statusMsg,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF38BDF8), fontWeight: FontWeight.w700),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'פוֹן קוֹל • קו המערכת: 077-301-6512',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
          ],
        ),
      ),
    );
  }
}
