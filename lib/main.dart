import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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
  int _hour = 7;
  int _minute = 0;
  bool _enabled = false;
  bool _ringing = false;
  bool _enrollingBarcode = false;
  String _savedBarcode = '';
  String _statusMsg = '';
  Timer? _volGuard;

  @override
  void initState() {
    super.initState();
    kAlarm.setMethodCallHandler((call) async {
      if (call.method == 'onAlarmFired') {
        _enterRingingMode();
      }
    });
    _boot();
  }

  @override
  void dispose() {
    _volGuard?.cancel();
    _manualCtrl.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    await kAlarm.invokeMethod('requestPerms');
    final p = await SharedPreferences.getInstance();
    final h = p.getInt('ba_hour') ?? 7;
    final m = p.getInt('ba_min') ?? 0;
    final en = p.getBool('ba_enabled') ?? false;
    final code = p.getString('ba_code') ?? '';
    _manualCtrl.text = code;
    setState(() {
      _hour = h;
      _minute = m;
      _enabled = en;
      _savedBarcode = code;
    });
    final fired = await kAlarm.invokeMethod<bool>('consumePendingTrigger') ?? false;
    if (fired) {
      _enterRingingMode();
    }
  }

  void _enterRingingMode() {
    setState(() {
      _ringing = true;
      _enrollingBarcode = false;
      _statusMsg = 'סרקו את הברקוד השמור כדי לכבות את הצלצול';
    });
    kAlarm.invokeMethod('startRing');
    _volGuard?.cancel();
    _volGuard = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_ringing) {
        kAlarm.invokeMethod('boostVolume');
      }
    });
  }

  Future<void> _saveBarcode(String code) async {
    final clean = code.trim();
    if (clean.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setString('ba_code', clean);
    _manualCtrl.text = clean;
    setState(() {
      _savedBarcode = clean;
      _enrollingBarcode = false;
      _statusMsg = 'הברקוד נשמר: $clean';
    });
  }

  Future<void> _onScanDuringAlarm(String scanned) async {
    final clean = scanned.trim();
    if (clean.isEmpty) return;
    if (_savedBarcode.isEmpty || clean == _savedBarcode) {
      _volGuard?.cancel();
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
          _statusMsg = 'בוקר טוב! הברקוד זוהה והשעון כובה';
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _statusMsg = 'ברקוד שגוי ($clean) — צריך את הברקוד השמור';
        });
      }
    }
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
    if (_savedBarcode.isEmpty && !_enabled) {
      setState(() {
        _statusMsg = 'קודם סרקו או הגדירו ברקוד לכיבוי השעון';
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
          ? 'השעון מכוון ל-${fmtTwo(_hour)}:${fmtTwo(_minute)}'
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

  @override
  Widget build(BuildContext context) {
    if (_ringing) {
      return PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: const Color(0xFF1A060B),
          body: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 12),
                Text(
                  '${fmtTwo(_hour)}:${fmtTwo(_minute)} • לקום!',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFF472B6),
                  ),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Text(
                    _statusMsg,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: MobileScanner(
                      onDetect: (cap) {
                        for (final b in cap.barcodes) {
                          final v = b.rawValue;
                          if (v != null && v.isNotEmpty) {
                            _onScanDuringAlarm(v);
                            break;
                          }
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      );
    }

    if (_enrollingBarcode) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'כוונו את המצלמה לברקוד שתרצו לשמור',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    _chipBtn(
                      'ביטול',
                      Icons.close_rounded,
                      () => setState(() => _enrollingBarcode = false),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: MobileScanner(
                    onDetect: (cap) {
                      for (final b in cap.barcodes) {
                        final v = b.rawValue;
                        if (v != null && v.isNotEmpty) {
                          _saveBarcode(v);
                          break;
                        }
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      );
    }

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
                  color: _enabled
                      ? const Color(0x8838BDF8)
                      : const Color(0x22FFFFFF),
                ),
              ),
              child: Column(
                children: [
                  Text(
                    '${fmtTwo(_hour)}:${fmtTwo(_minute)}',
                    style: const TextStyle(
                      fontSize: 48,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2,
                    ),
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
                  const SizedBox(height: 14),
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
                        _enabled ? 'השעון פעיל (לחץ לכיבוי)' : 'הפעל שעון מעורר',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF04070D),
                        ),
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
                  Text(
                    _savedBarcode.isEmpty
                        ? 'טרם הוגדר ברקוד לכיבוי'
                        : 'ברקוד שמור: $_savedBarcode',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _chipBtn(
                        'סרוק ברקוד חדש במצלמה',
                        Icons.qr_code_scanner_rounded,
                        () => setState(() => _enrollingBarcode = true),
                        active: true,
                      ),
                      if (_savedBarcode.isNotEmpty)
                        _chipBtn(
                          'בדיקת צלצול עכשיו',
                          Icons.notifications_active_rounded,
                          _enterRingingMode,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualCtrl,
                          decoration: const InputDecoration(
                            hintText: 'או הקלד מספר ברקוד ידנית...',
                            isDense: true,
                            filled: true,
                            fillColor: Color(0xFF060A14),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _chipBtn(
                        'שמור',
                        Icons.save_rounded,
                        () => _saveBarcode(_manualCtrl.text),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_statusMsg.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _statusMsg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF38BDF8),
                  fontWeight: FontWeight.w700,
                ),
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
