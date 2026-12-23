import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel kAlarm = MethodChannel('com.phonekol.alarm/native');
const String kPhoneKolUrl = 'https://onrender.com';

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
  final _mathCtrl = TextEditingController();
  final _rng = Random();

  int _tab = 0; // 0: שעונים, 1: משימות וברקודים
  List<Map<String, dynamic>> _alarms = [];
  List<Map<String, String>> _barcodeEntries = [];
  Set<String> _missions = {'barcode'};
  int _shakeTarget = 12;
  int _mathTarget = 2;
  int _tapsTarget = 20;
  String _greetingText = 'בוקר טוב';

  bool _ringing = false;
  bool _inMissionStage = false;
  String _ringingAlarmId = '';
  String _ringingLabel = 'שעון מעורר';
  List<String> _stageQueue = [];
  int _stageIdx = 0;
  int _shakesDone = 0;
  int _mathDone = 0;
  int _tapsDone = 0;
  int _mathA = 14;
  int _mathB = 9;
  String _statusMsg = '';

  static const _missionLabels = {
    'barcode': 'סריקת ברקוד',
    'shake': 'ניעור המכשיר',
    'math': 'תרגילי חשבון',
    'taps': 'הקשות רצופות',
    'photo': 'צילום תמונה',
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
          _inMissionStage &&
          _currentTask == 'shake') {
        setState(() => _shakesDone++);
        if (_shakesDone >= _shakeTarget) {
          await _advanceStage();
        }
      }
    });
    _boot();
  }

  @override
  void dispose() {
    _mathCtrl.dispose();
    super.dispose();
  }

  String get _currentTask =>
      (_stageIdx >= 0 && _stageIdx < _stageQueue.length)
          ? _stageQueue[_stageIdx]
          : '';

  Future<void> _boot() async {
    await kAlarm.invokeMethod('requestPerms');
    final p = await SharedPreferences.getInstance();

    final rawAlarms = p.getString('sa_alarms_json');
    final parsedAlarms = <Map<String, dynamic>>[];
    if (rawAlarms != null && rawAlarms.isNotEmpty) {
      try {
        for (final item in jsonDecode(rawAlarms) as List) {
          parsedAlarms.add(Map<String, dynamic>.from(item as Map));
        }
      } catch (_) {}
    }
    if (parsedAlarms.isEmpty) {
      parsedAlarms.add({
        'id': 'a1',
        'reqCode': 4401,
        'label': 'קימה לתפילה',
        'hour': 7,
        'minute': 0,
        'enabled': false,
      });
    }

    final parsedCodes = <Map<String, String>>[];
    final rawEntries = p.getString('sa_barcode_entries');
    if (rawEntries != null && rawEntries.isNotEmpty) {
      try {
        for (final item in jsonDecode(rawEntries) as List) {
          final m = Map<String, dynamic>.from(item as Map);
          parsedCodes.add({
            'code': (m['code'] ?? '').toString(),
            'hint': (m['hint'] ?? '').toString(),
          });
        }
      } catch (_) {}
    } else {
      for (final old in p.getStringList('ba_codes') ?? <String>[]) {
        if (old.trim().isNotEmpty) {
          parsedCodes.add({'code': old.trim(), 'hint': ''});
        }
      }
    }

    final savedMissions = p.getStringList('sa_missions') ?? ['barcode'];
    setState(() {
      _alarms = parsedAlarms;
      _barcodeEntries = parsedCodes;
      _missions = savedMissions.isEmpty ? {'barcode'} : savedMissions.toSet();
      _shakeTarget = p.getInt('sa_shake_target') ?? 12;
      _mathTarget = p.getInt('sa_math_target') ?? 2;
      _tapsTarget = p.getInt('sa_taps_target') ?? 20;
      _greetingText = p.getString('sa_greeting') ?? 'בוקר טוב';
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

  Future<void> _persistBarcodes() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('sa_barcode_entries', jsonEncode(_barcodeEntries));
    await p.setStringList(
      'ba_codes',
      _barcodeEntries.map((e) => e['code'] ?? '').toList(),
    );
  }

  Future<void> _persistSettings() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('sa_missions', _missions.toList());
    await p.setInt('sa_shake_target', _shakeTarget);
    await p.setInt('sa_math_target', _mathTarget);
    await p.setInt('sa_taps_target', _tapsTarget);
    await p.setString('sa_greeting', _greetingText);
  }

  String _encouragement(int done, int total) {
    final left = max(0, total - done);
    if (done == 0) return 'יוצאים לדרך — מתחילים את השלב';
    if (left == 0) return 'מעולה, השלב הושלם';
    if (left == 1) return 'עוד צעד אחד אחרון וסיימת את השלב';
    if (done * 2 >= total) return 'עברת את החצי, נשארו עוד $left';
    return 'קצב מעולה, נותרו עוד $left להשלמת השלב';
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
      _inMissionStage = false;
      _ringingAlarmId = alarmId;
      _ringingLabel = label.trim().isEmpty ? 'שעון מעורר' : label.trim();
      _stageQueue = tasks;
      _stageIdx = 0;
      _shakesDone = 0;
      _mathDone = 0;
      _tapsDone = 0;
    });
  }

  Future<void> _advanceStage() async {
    if (_stageIdx + 1 < _stageQueue.length) {
      _nextMathQuestion();
      setState(() {
        _stageIdx++;
        _shakesDone = 0;
        _mathDone = 0;
        _tapsDone = 0;
      });
      return;
    }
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
        _inMissionStage = false;
        _statusMsg = 'כל השלבים הושלמו והשעון כובה';
      });
    }
  }

  String _combinedBarcodeHint() {
    final hints = _barcodeEntries
        .map((e) => (e['hint'] ?? '').trim())
        .where((h) => h.isNotEmpty)
        .toList();
    return hints.isEmpty
        ? 'סרקו אחד הברקודים השמורים בתוך המסגרת'
        : hints.join(' • ');
  }

  Future<void> _runCameraStage(String task) async {
    final codes = _barcodeEntries
        .map((e) => (e['code'] ?? '').trim())
        .where((c) => c.isNotEmpty)
        .toList();
    final res = await kAlarm.invokeMethod<String>('scanBarcode', {
          'allowed': task == 'barcode' ? codes : <String>[],
          'photoMode': task == 'photo',
          'hintText': task == 'barcode' ? _combinedBarcodeHint() : '',
        }) ??
        '';
    if (res.trim().isNotEmpty) {
      await _advanceStage();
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
    final label =
        nameCtrl.text.trim().isEmpty ? 'שעון מעורר' : nameCtrl.text.trim();
    nameCtrl.dispose();
    if (saved != true) return;

    if (existing == null) {
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      final reqCode = 4400 + (_alarms.length + 1) * 7;
      _alarms.add({
        'id': id,
        'reqCode': reqCode,
        'label': label,
        'hour': h,
        'minute': m,
        'enabled': true,
      });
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

  Future<void> _editBarcodeDialog({int? index, String? initialCode}) async {
    final existing = (index != null && index >= 0 && index < _barcodeEntries.length)
        ? _barcodeEntries[index]
        : null;
    final codeCtrl = TextEditingController(
      text: initialCode ?? existing?['code'] ?? '',
    );
    final hintCtrl = TextEditingController(
      text: existing?['hint'] ?? '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF0D1424),
          title: Text(existing == null ? 'הוספת ברקוד והוראת מיקום' : 'עריכת ברקוד והוראה'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'מספר / קוד הברקוד',
                  filled: true,
                  fillColor: Color(0xFF060A14),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: hintCtrl,
                decoration: const InputDecoration(
                  labelText: 'הוראה מה לסרוק ואיפה נמצא',
                  hintText: 'למשל: בארון העליון במטבח',
                  filled: true,
                  fillColor: Color(0xFF060A14),
                ),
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
    );
    final code = codeCtrl.text.trim();
    final hint = hintCtrl.text.trim();
    codeCtrl.dispose();
    hintCtrl.dispose();
    if (ok != true || code.isEmpty) return;

    if (existing != null && index != null) {
      _barcodeEntries[index] = {'code': code, 'hint': hint};
    } else {
      _barcodeEntries.add({'code': code, 'hint': hint});
    }
    await _persistBarcodes();
    setState(() => _statusMsg = 'הברקוד וההוראה נשמרו');
  }

  Future<void> _editGreetingDialog() async {
    final ctrl = TextEditingController(text: _greetingText);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF0D1424),
          title: const Text('כותרת מסך הקימה'),
          content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              hintText: 'לדוגמה: בוקר טוב',
              filled: true,
              fillColor: Color(0xFF060A14),
            ),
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
    );
    final val = ctrl.text.trim();
    ctrl.dispose();
    if (ok == true && val.isNotEmpty) {
      setState(() => _greetingText = val);
      await _persistSettings();
    }
  }
  void _openPhoneKolSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0B1222),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF475569),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'שעון מעורר • מבית פוֹן קוֹל',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                const Text(
                  'האפליקציה פותחה על ידי פוֹן קוֹל — כל מה שצריך לפלאפון הכשר במקום אחד. מעבר לכלים שלפניכם מחכות לכם מערכות ושירותים ייעודיים שפועלים בסנכרון מלא ביניהם (פוֹן גוֹ, מגדיר פוֹן, פוֹן מֵייל ופוֹן AI), עם זמינות רציפה וגישה נוחה גם מהמכשיר וגם מהקו. לעוד אפליקציות, שירותים ועדכונים אתם מוזמנים להיכנס לאתר שלנו או לחייג אלינו ישירות מהפלאפון.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFFCBD5E1),
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _chipBtn(
                      'כניסה לאתר פוֹן קוֹל',
                      Icons.public_rounded,
                      () => kAlarm.invokeMethod('openExternal', {'url': kPhoneKolUrl}),
                      active: true,
                    ),
                    _chipBtn(
                      'חיוג לקו: 077-301-6512',
                      Icons.call_rounded,
                      () => kAlarm.invokeMethod('openExternal', {'url': 'tel:0773016512'}),
                      active: true,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'תמיכה ופניות: phonekol6512@gmail.com',
                  style: TextStyle(fontSize: 11.8, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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

  Widget _buildWakeWelcomeScreen() {
    final now = TimeOfDay.now();
    final stageList = _stageQueue
        .asMap()
        .entries
        .map((e) => '${e.key + 1}. ${_missionLabels[e.value] ?? e.value}')
        .join('\n');
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF081426), Color(0xFF04070D)],
            ),
          ),
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const SizedBox(height: 18),
                Text(
                  _greetingText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF38BDF8),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${fmtTwo(now.hour)}:${fmtTwo(now.minute)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  _ringingLabel,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xCC0D1424),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0x3338BDF8)),
                  ),
                  child: Text(
                    'שלבים לכיבוי השעון (${_stageQueue.length}):\n$stageList',
                    style: const TextStyle(fontSize: 13.5, height: 1.6),
                  ),
                ),
                const SizedBox(height: 22),
                _GlowFocus(
                  radius: 18,
                  onActivate: () => setState(() => _inMissionStage = true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF38BDF8), Color(0xFF818CF8)],
                      ),
                    ),
                    child: const Text(
                      'כיבוי — מעבר למשימה הראשונה',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF04070D),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSingleStageScreen() {
    final task = _currentTask;
    final stepTitle = 'שלב ${_stageIdx + 1} מתוך ${_stageQueue.length}';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF060B16),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text(
                stepTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF38BDF8),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _missionLabels[task] ?? task,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 16),
              if (task == 'barcode') ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1424),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0x3338BDF8)),
                  ),
                  child: Text(
                    _combinedBarcodeHint(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                ),
                const SizedBox(height: 14),
                Center(
                  child: _chipBtn(
                    'פתיחת מצלמה לסריקת ברקוד',
                    Icons.qr_code_scanner_rounded,
                    () => _runCameraStage('barcode'),
                    active: true,
                  ),
                ),
              ],
              if (task == 'photo')
                Center(
                  child: _chipBtn(
                    'פתיחת מצלמה לצילום תמונה',
                    Icons.camera_alt_rounded,
                    () => _runCameraStage('photo'),
                    active: true,
                  ),
                ),
              if (task == 'shake') ...[
                Text(
                  '$_shakesDone / $_shakeTarget',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF38BDF8),
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (_shakesDone / max(1, _shakeTarget)).clamp(0.0, 1.0),
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(99),
                ),
                const SizedBox(height: 10),
                Text(
                  _encouragement(_shakesDone, _shakeTarget),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, color: Color(0xFFCBD5E1)),
                ),
              ],
              if (task == 'taps') ...[
                Text(
                  '$_tapsDone / $_tapsTarget',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF38BDF8),
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (_tapsDone / max(1, _tapsTarget)).clamp(0.0, 1.0),
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(99),
                ),
                const SizedBox(height: 10),
                Text(
                  _encouragement(_tapsDone, _tapsTarget),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, color: Color(0xFFCBD5E1)),
                ),
                const SizedBox(height: 14),
                Center(
                  child: _chipBtn(
                    'לחיצה / OK',
                    Icons.touch_app_rounded,
                    () async {
                      setState(() => _tapsDone++);
                      if (_tapsDone >= _tapsTarget) {
                        await _advanceStage();
                      }
                    },
                    active: true,
                  ),
                ),
              ],
              if (task == 'math') ...[
                Text(
                  '$_mathA + $_mathB = ?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                Text(
                  _encouragement(_mathDone, _mathTarget),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13.5, color: Color(0xFFCBD5E1)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _mathCtrl,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    hintText: 'הקלד תשובה',
                    filled: true,
                    fillColor: Color(0xFF0D1424),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: _chipBtn(
                    'אישור תשובה',
                    Icons.check_rounded,
                    () async {
                      if (int.tryParse(_mathCtrl.text.trim()) == _mathA + _mathB) {
                        _mathDone++;
                        if (_mathDone >= _mathTarget) {
                          await _advanceStage();
                        } else {
                          setState(_nextMathQuestion);
                        }
                      } else {
                        setState(() => _statusMsg = 'תשובה לא נכונה, נסו שוב');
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
    );
  }

  Widget _buildAlarmsTab() {
    return ListView(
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
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: enabled
                    ? const [Color(0xFF0E1F38), Color(0xFF091120)]
                    : const [Color(0xFF0B101B), Color(0xFF080C14)],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: enabled ? const Color(0x8838BDF8) : const Color(0x1EFFFFFF),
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
                      onChanged: (_) async {
                        final next = !enabled;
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
                      },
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
                    _chipBtn(
                      'מחק',
                      Icons.delete_outline_rounded,
                      () async {
                        await kAlarm.invokeMethod('cancelAlarm', {'reqCode': a['reqCode']});
                        _alarms.removeWhere((x) => x['id'] == a['id']);
                        await _persistAlarms();
                        setState(() {});
                      },
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMissionsAndBarcodesTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1321),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x26FFFFFF)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'כותרת מסך הקימה: $_greetingText',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
              _chipBtn('עריכה', Icons.edit_rounded, _editGreetingDialog, active: true),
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
              const Text(
                'שלבי משימות לכיבוי (כל שלב נפתח בדף נפרד):',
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
                      await _persistSettings();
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
                    _chipBtn('-2', Icons.remove, () async {
                      setState(() => _shakeTarget = max(2, _shakeTarget - 2));
                      await _persistSettings();
                    }),
                    _chipBtn('+2', Icons.add, () async {
                      setState(() => _shakeTarget = min(80, _shakeTarget + 2));
                      await _persistSettings();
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
                      await _persistSettings();
                    }),
                    _chipBtn('+1', Icons.add, () async {
                      setState(() => _mathTarget = min(10, _mathTarget + 1));
                      await _persistSettings();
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
                      await _persistSettings();
                    }),
                    _chipBtn('+5', Icons.add, () async {
                      setState(() => _tapsTarget = min(120, _tapsTarget + 5));
                      await _persistSettings();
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
                'ברקודים והוראות מיקום (${_barcodeEntries.length}):',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _chipBtn(
                    'סרוק ברקוד חדש',
                    Icons.qr_code_scanner_rounded,
                    () async {
                      final code = await kAlarm.invokeMethod<String>('scanBarcode', {
                            'allowed': <String>[],
                            'photoMode': false,
                            'hintText': 'מקמו את הברקוד בתוך המסגרת לשמירה',
                          }) ??
                          '';
                      if (code.trim().isNotEmpty && mounted) {
                        await _editBarcodeDialog(initialCode: code.trim());
                      }
                    },
                    active: true,
                  ),
                  _chipBtn(
                    'הוספה ידנית',
                    Icons.add_rounded,
                    () => _editBarcodeDialog(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ..._barcodeEntries.asMap().entries.map((entry) {
                final i = entry.key;
                final item = entry.value;
                final code = item['code'] ?? '';
                final hint = item['hint'] ?? '';
                return Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF070C17),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hint.isEmpty ? code : '$hint ($code)',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          _chipBtn('עריכה', Icons.edit_rounded, () => _editBarcodeDialog(index: i)),
                          _chipBtn(
                            'מחק',
                            Icons.delete_outline_rounded,
                            () async {
                              _barcodeEntries.removeAt(i);
                              await _persistBarcodes();
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        if (_statusMsg.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _statusMsg,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF38BDF8)),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_ringing) {
      return _inMissionStage ? _buildSingleStageScreen() : _buildWakeWelcomeScreen();
    }

    return Scaffold(
      body: SafeArea(
        child: _tab == 0 ? _buildAlarmsTab() : _buildMissionsAndBarcodesTab(),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: const Color(0xE00B111E),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x28FFFFFF)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _chipBtn(
                'שעונים',
                Icons.alarm_rounded,
                () => setState(() => _tab = 0),
                active: _tab == 0,
              ),
              _chipBtn(
                'משימות',
                Icons.tune_rounded,
                () => setState(() => _tab = 1),
                active: _tab == 1,
              ),
              _chipBtn(
                'פוֹן קוֹל',
                Icons.menu_rounded,
                _openPhoneKolSheet,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
