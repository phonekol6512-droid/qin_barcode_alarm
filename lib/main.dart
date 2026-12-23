import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel kAlarm = MethodChannel('com.phonekol.alarm/native');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BarcodeAlarmApp());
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

class BarcodeAlarmApp extends StatelessWidget {
  const BarcodeAlarmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'שעון ברקוד',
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

  int _hour = 7;
  int _minute = 0;
  bool _enabled = false;
  bool _ringing = false;
  // mission: 'barcode' | 'shake' | 'photo' | 'math' | 'taps'
  String _mission = 'barcode';
  List<String> _barcodes = [];
  String _statusMsg = '';

  int _shakesDone = 0;
  static const int _shakesTarget = 25;
  int _tapsDone = 0;
  static const int _tapsTarget = 30;
  int _mathDone = 0;
  static const int _mathTarget = 3;
  int _mathA = 12;
  int _mathB = 7;

  static const _missionNames = {
    'barcode': 'סריקת ברקוד',
    'shake': 'ניעור המכשיר (25 פעמים)',
    'photo': 'צילום תמונת בוקר',
    'math': 'פתרון 3 תרגילי חשבון',
    'taps': '30 הקשות רצופות',
  };

  @override
  void initState() {
    super.initState();
    kAlarm.setMethodCallHandler((call) async {
      if (call.method == 'onAlarmFired') {
        _enterRingingUi();
      } else if (call.method == 'onShake' && _ringing && _mission == 'shake') {
        setState(() => _shakesDone++);
        if (_shakesDone >= _shakesTarget) {
          await _finishAlarm();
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
    final savedList = p.getStringList('ba_codes') ?? [];
    final legacy = p.getString('ba_code') ?? '';
    if (savedList.isEmpty && legacy.isNotEmpty) {
      savedList.add(legacy);
    }
    setState(() {
      _hour = p.getInt('ba_hour') ?? 7;
      _minute = p.getInt('ba_min') ?? 0;
      _enabled = p.getBool('ba_enabled') ?? false;
      _mission = p.getString('ba_mission') ?? 'barcode';
      _barcodes = savedList;
    });
    final ringingNow = await kAlarm.invokeMethod<bool>('isRinging') ?? false;
    if (ringingNow) {
      _enterRingingUi();
    }
  }

  void _nextMathQuestion() {
    _mathA = 11 + _rng.nextInt(38);
    _mathB = 6 + _rng.nextInt(29);
    _mathCtrl.clear();
  }

  void _enterRingingUi() {
    _nextMathQuestion();
    setState(() {
      _ringing = true;
      _shakesDone = 0;
      _tapsDone = 0;
      _mathDone = 0;
      _statusMsg = 'השלם את משימת "${_missionNames[_mission]}" לכיבוי השעון';
    });
    if (_mission == 'barcode' || _mission == 'photo') {
      unawaited(_openCameraChallenge());
    }
  }

  Future<void> _triggerTestAlarm() async {
    await kAlarm.invokeMethod('startRing');
    _enterRingingUi();
  }

  Future<void> _openCameraChallenge() async {
    final res = await kAlarm.invokeMethod<String>('scanBarcode', {
          'allowed': _mission == 'barcode' ? _barcodes : <String>[],
          'photoMode': _mission == 'photo',
        }) ??
        '';
    if (res.trim().isNotEmpty) {
      await _finishAlarm();
    }
  }

  Future<void> _finishAlarm() async {
    await kAlarm.invokeMethod('stopRing');
    if (_enabled) {
      await kAlarm.invokeMethod('scheduleAlarm', {
        'hour': _hour,
        'minute': _minute,
      });
    }
    if (mounted) {
      setState(() {
        _ringing = false;
        _statusMsg = 'בוקר טוב! המשימה הושלמה והשעון כובה';
      });
    }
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
      setState(() {
        _statusMsg = 'הברקוד נוסף לרשימה: $clean';
      });
    }
  }

  Future<void> _removeBarcode(String code) async {
    _barcodes.remove(code);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('ba_codes', _barcodes);
    setState(() {
      _statusMsg = 'הברקוד הוסר מהרשימה';
    });
  }

  Future<void> _scanNewBarcode() async {
    final code = await kAlarm.invokeMethod<String>('scanBarcode', {
          'allowed': <String>[],
          'photoMode': false,
        }) ??
        '';
    if (code.trim().isNotEmpty) {
      await _addBarcode(code);
    }
  }

  Future<void> _setMission(String m) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('ba_mission', m);
    setState(() => _mission = m);
  }

  Future<void> _adjustTime(int dHour, int dMin) async {
    var nh = (_hour + dHour) % 24;
    if (nh < 0) nh += 24;
    var nm = (_minute + dMin) % 60;
    if (nm < 0) nm += 60;
    final p = await SharedPreferences.getInstance();
    await p.setInt('ba_hour', nh);
    await p.setInt('ba_min', nm);
    setState(() {
      _hour = nh;
      _minute = nm;
    });
    if (_enabled) {
      await kAlarm.invokeMethod('scheduleAlarm', {'hour': nh, 'minute': nm});
    }
  }

  Future<void> _toggleAlarm() async {
    if (_mission == 'barcode' && _barcodes.isEmpty && !_enabled) {
      setState(() {
        _statusMsg = 'הוסף לפחות ברקוד אחד או בחר משימת כיבוי אחרת';
      });
      return;
    }
    final next = !_enabled;
    final p = await SharedPreferences.getInstance();
    await p.setBool('ba_enabled', next);
    if (next) {
      await kAlarm.invokeMethod('scheduleAlarm', {
        'hour': _hour,
        'minute': _minute,
      });
    } else {
      await kAlarm.invokeMethod('cancelAlarm');
    }
    setState(() {
      _enabled = next;
      _statusMsg = next
          ? 'השעון מכוון ל-${fmtTwo(_hour)}:${fmtTwo(_minute)} (פועל גם מחוץ לאפליקציה)'
          : 'השעון המעורר כבוי';
    });
  }

  Widget _chipBtn(String label, IconData icon, VoidCallback onTap,
      {bool active = false}) {
    final c = active ? const Color(0xFF38BDF8) : const Color(0xFFCBD5E1);
    return _GlowFocus(
      radius: 14,
      onActivate: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
            Icon(icon, size: 16, color: c),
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
          child: Center(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(18),
              children: [
                Text(
                  '${fmtTwo(_hour)}:${fmtTwo(_minute)} • לקום!',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFF472B6),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _statusMsg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                if (_mission == 'barcode' || _mission == 'photo')
                  Center(
                    child: _chipBtn(
                      _mission == 'photo' ? 'פתח מצלמה לצילום' : 'פתח סורק ברקוד',
                      Icons.qr_code_scanner_rounded,
                      _openCameraChallenge,
                      active: true,
                    ),
                  ),
                if (_mission == 'shake')
                  Text(
                    'נער את המכשיר חזק: $_shakesDone / $_shakesTarget',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF38BDF8)),
                  ),
                if (_mission == 'taps')
                  Center(
                    child: _chipBtn(
                      'לחץ כאן / OK ($_tapsDone / $_tapsTarget)',
                      Icons.touch_app_rounded,
                      () async {
                        setState(() => _tapsDone++);
                        if (_tapsDone >= _tapsTarget) {
                          await _finishAlarm();
                        }
                      },
                      active: true,
                    ),
                  ),
                if (_mission == 'math') ...[
                  Text(
                    'תרגיל ${_mathDone + 1} מתוך $_mathTarget:  $_mathA + $_mathB = ?',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 10),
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
                  const SizedBox(height: 8),
                  Center(
                    child: _chipBtn(
                      'בדיקת תשובה',
                      Icons.check_rounded,
                      () async {
                        if (int.tryParse(_mathCtrl.text.trim()) == _mathA + _mathB) {
                          _mathDone++;
                          if (_mathDone >= _mathTarget) {
                            await _finishAlarm();
                          } else {
                            setState(_nextMathQuestion);
                          }
                        } else {
                          setState(() => _statusMsg = 'תשובה שגויה — נסה שוב');
                        }
                      },
                      active: true,
                    ),
                  ),
                ],
              ],
            ),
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
            const Text(
              'שעון ברקוד • מבית פוֹן קוֹל',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1321),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: _enabled ? const Color(0x8838BDF8) : const Color(0x22FFFFFF),
                ),
              ),
              child: Column(
                children: [
                  Text(
                    '${fmtTwo(_hour)}:${fmtTwo(_minute)}',
                    style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w900, letterSpacing: 2),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      _chipBtn('שעה +', Icons.add_rounded, () => _adjustTime(1, 0)),
                      _chipBtn('שעה -', Icons.remove_rounded, () => _adjustTime(-1, 0)),
                      _chipBtn('דקה +', Icons.add_rounded, () => _adjustTime(0, 1)),
                      _chipBtn('5 דק׳ +', Icons.fast_forward_rounded, () => _adjustTime(0, 5)),
                      _chipBtn('דקה -', Icons.remove_rounded, () => _adjustTime(0, -1)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _GlowFocus(
                    radius: 16,
                    onActivate: _toggleAlarm,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(
                          colors: _enabled
                              ? const [Color(0xFF10B981), Color(0xFF059669)]
                              : const [Color(0xFF38BDF8), Color(0xFF818CF8)],
                        ),
                      ),
                      child: Text(
                        _enabled ? 'השעון פעיל ברקע (לחץ לכיבוי)' : 'הפעל שעון מעורר',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: Color(0xFF04070D)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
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
                  const Text('משימת כיבוי (100% אופליין):', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _chipBtn('ברקוד', Icons.qr_code_scanner_rounded, () => _setMission('barcode'), active: _mission == 'barcode'),
                      _chipBtn('ניעור', Icons.vibration_rounded, () => _setMission('shake'), active: _mission == 'shake'),
                      _chipBtn('צילום תמונה', Icons.camera_alt_rounded, () => _setMission('photo'), active: _mission == 'photo'),
                      _chipBtn('חשבון', Icons.calculate_rounded, () => _setMission('math'), active: _mission == 'math'),
                      _chipBtn('הקשות', Icons.touch_app_rounded, () => _setMission('taps'), active: _mission == 'taps'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _chipBtn('בדיקת צלצול ומשימה עכשיו', Icons.notifications_active_rounded, _triggerTestAlarm, active: true),
                ],
              ),
            ),
            const SizedBox(height: 12),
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
                  Text('ניהול ברקודים שמורים (${_barcodes.length}):', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  _chipBtn('הוסף ברקוד חדש בסריקת לייזר', Icons.qr_code_2_rounded, _scanNewBarcode, active: true),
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
                          .map((code) => _chipBtn('$code (מחק)', Icons.delete_outline_rounded, () => _removeBarcode(code)))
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
