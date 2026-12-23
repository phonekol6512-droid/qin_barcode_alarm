import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel kAlarm = MethodChannel('com.phonekol.alarm/native');
final String kPhoneKolUrl = 'https://' + 'phonekol' + '.' + 'onrender' + '.com';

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

  int _tab = 0;
  int? _editingAlarmIdx;
  List<Map<String, dynamic>> _alarms = [];
  List<Map<String, String>> _barcodeEntries = [];
  String _greetingText = 'בוקר טוב';

  bool _ringing = false;
  bool _inMissionStage = false;
  String _ringingAlarmId = '';
  String _ringingLabel = 'שעון מעורר';
  List<String> _stageQueue = [];
  int _stageIdx = 0;
  int _activeShakeTarget = 12;
  int _activeMathTarget = 2;
  int _activeTapsTarget = 20;
  int _shakesDone = 0;
  int _mathDone = 0;
  int _tapsDone = 0;
  double _pulseScale = 1.0;
  int _mathA = 14;
  int _mathB = 9;
  String _statusMsg = '';

  static const _missionLabels = {
    'barcode': '📷 סריקת ברקוד',
    'shake': '📳 ניעור המכשיר',
    'math': '🧮 תרגילי חשבון',
    'taps': '👆 הקשות רצופות',
    'photo': '📸 צילום תמונה',
  };

  static const _soundNames = {
    'alarm': 'צלצול שעון מעורר',
    'ringtone': 'צלצול טלפון ראשי',
    'notification': 'צליל התראה קצר',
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
        _triggerBounce();
        setState(() => _shakesDone++);
        if (_shakesDone >= _activeShakeTarget) {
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

  void _triggerBounce() {
    setState(() => _pulseScale = 1.24);
    Future<void>.delayed(const Duration(milliseconds: 110), () {
      if (mounted) setState(() => _pulseScale = 1.0);
    });
  }
  Map<String, dynamic> _normalizeAlarm(Map<String, dynamic> raw, int idx) {
    final mList = (raw['missions'] is List)
        ? (raw['missions'] as List).map((e) => e.toString()).toList()
        : <String>['barcode'];
    return {
      'id': (raw['id'] ?? 'a${idx + 1}').toString(),
      'reqCode': (raw['reqCode'] is num)
          ? (raw['reqCode'] as num).toInt()
          : 4401 + idx * 7,
      'label': (raw['label'] ?? 'קימה לתפילה').toString(),
      'hour': (raw['hour'] is num) ? (raw['hour'] as num).toInt() : 7,
      'minute': (raw['minute'] is num) ? (raw['minute'] as num).toInt() : 0,
      'enabled': raw['enabled'] == true,
      'sound': (raw['sound'] ?? 'alarm').toString(),
      'missions': mList.isEmpty ? <String>['barcode'] : mList,
      'shakeTarget':
          (raw['shakeTarget'] is num) ? (raw['shakeTarget'] as num).toInt() : 12,
      'mathTarget':
          (raw['mathTarget'] is num) ? (raw['mathTarget'] as num).toInt() : 2,
      'tapsTarget':
          (raw['tapsTarget'] is num) ? (raw['tapsTarget'] as num).toInt() : 20,
    };
  }

  Future<void> _boot() async {
    await kAlarm.invokeMethod('requestPerms');
    final p = await SharedPreferences.getInstance();

    final rawAlarms = p.getString('sa_alarms_json');
    final parsedAlarms = <Map<String, dynamic>>[];
    if (rawAlarms != null && rawAlarms.isNotEmpty) {
      try {
        final list = jsonDecode(rawAlarms) as List;
        for (var i = 0; i < list.length; i++) {
          parsedAlarms.add(
            _normalizeAlarm(Map<String, dynamic>.from(list[i] as Map), i),
          );
        }
      } catch (_) {}
    }
    if (parsedAlarms.isEmpty) {
      parsedAlarms.add(_normalizeAlarm({}, 0));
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
    }

    setState(() {
      _alarms = parsedAlarms;
      _barcodeEntries = parsedCodes;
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

  Future<void> _scheduleIfEnabled(Map<String, dynamic> a) async {
    if (a['enabled'] == true) {
      await kAlarm.invokeMethod('scheduleAlarm', {
        'reqCode': a['reqCode'],
        'alarmId': a['id'],
        'label': a['label'],
        'hour': a['hour'],
        'minute': a['minute'],
        'sound': a['sound'] ?? 'alarm',
      });
    } else {
      await kAlarm.invokeMethod('cancelAlarm', {'reqCode': a['reqCode']});
    }
  }

  String _encouragement(int done, int total) {
    final left = max(0, total - done);
    if (done == 0) return 'מתחילים — בצעו את הפעולה המוצגת למעלה';
    if (left == 0) return 'השלב הושלם בהצלחה';
    if (left == 1) return 'נשאר עוד 1 אחרון וסיימתם את השלב';
    if (done * 2 >= total) return 'עברתם את החצי — נשארו עוד $left';
    return 'התקדמות מעולה — נשארו עוד $left';
  }

  void _nextMathQuestion() {
    _mathA = 11 + _rng.nextInt(38);
    _mathB = 6 + _rng.nextInt(29);
    _mathCtrl.clear();
  }

  void _enterRingingUi({required String alarmId, required String label}) {
    Map<String, dynamic>? matched;
    for (final a in _alarms) {
      if (a['id'].toString() == alarmId) {
        matched = a;
        break;
      }
    }
    matched ??= _alarms.isNotEmpty ? _alarms.first : null;
    final tasks = (matched?['missions'] is List)
        ? (matched!['missions'] as List).map((e) => e.toString()).toList()
        : <String>['taps'];
    _nextMathQuestion();
    setState(() {
      _ringing = true;
      _inMissionStage = false;
      _ringingAlarmId = alarmId;
      _ringingLabel = label.trim().isEmpty ? 'שעון מעורר' : label.trim();
      _stageQueue = tasks.isEmpty ? ['taps'] : tasks;
      _stageIdx = 0;
      _activeShakeTarget = (matched?['shakeTarget'] as int?) ?? 12;
      _activeMathTarget = (matched?['mathTarget'] as int?) ?? 2;
      _activeTapsTarget = (matched?['tapsTarget'] as int?) ?? 20;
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
      if (a['id'] == _ringingAlarmId) {
        await _scheduleIfEnabled(a);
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

  void _handleBackStep() {
    if (_ringing) {
      if (_inMissionStage) {
        if (_stageIdx > 0) {
          setState(() => _stageIdx--);
        } else {
          setState(() => _inMissionStage = false);
        }
      }
      return;
    }
    if (_editingAlarmIdx != null) {
      setState(() => _editingAlarmIdx = null);
      return;
    }
    if (_tab != 0) {
      setState(() => _tab = 0);
    }
  }
  String _combinedBarcodeHint() {
    final hints = _barcodeEntries
        .map((e) => (e['hint'] ?? '').trim())
        .where((h) => h.isNotEmpty)
        .toList();
    return hints.isEmpty
        ? 'כוונו את המצלמה לברקוד השמור בתוך המסגרת'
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

  Future<void> _createNewAlarm() async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final reqCode = 4400 + (_alarms.length + 1) * 7;
    final item = _normalizeAlarm({
      'id': id,
      'reqCode': reqCode,
      'label': 'שעון ${_alarms.length + 1}',
      'hour': 7,
      'minute': 0,
      'enabled': true,
      'sound': 'alarm',
      'missions': ['barcode'],
      'shakeTarget': 12,
      'mathTarget': 2,
      'tapsTarget': 20,
    }, _alarms.length);
    _alarms.add(item);
    await _scheduleIfEnabled(item);
    await _persistAlarms();
    setState(() => _editingAlarmIdx = _alarms.length - 1);
  }

  String _soundDisplay(String key) {
    if (_soundNames.containsKey(key)) return _soundNames[key]!;
    if (key.startsWith('content://') || key.startsWith('file://')) {
      return 'קובץ שמע אישי מהמכשיר';
    }
    return 'צלצול שעון מעורר';
  }

  Future<void> _editBarcodeDialog({int? index, String? initialCode}) async {
    final existing =
        (index != null && index >= 0 && index < _barcodeEntries.length)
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
          title:
              Text(existing == null ? 'הוספת ברקוד והסבר' : 'עריכת ברקוד והסבר'),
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
                  labelText: 'הסבר ברור מה לסרוק ואיפה הוא נמצא',
                  hintText: 'לדוגמה: במטבח על המדף העליון',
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
    setState(() => _statusMsg = 'הברקוד וההסבר נשמרו');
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
      final p = await SharedPreferences.getInstance();
      await p.setString('sa_greeting', val);
      setState(() => _greetingText = val);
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
                      () => kAlarm
                          .invokeMethod('openExternal', {'url': kPhoneKolUrl}),
                      active: true,
                    ),
                    _chipBtn(
                      'חיוג לקו: 077-301-6512',
                      Icons.call_rounded,
                      () => kAlarm.invokeMethod(
                          'openExternal', {'url': 'tel:0773016512'}),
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
              style:
                  TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c),
            ),
          ],
        ),
      ),
    );
  }

  Widget _smallBackArrow() {
    return _GlowFocus(
      radius: 12,
      onActivate: _handleBackStep,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF111827),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x3338BDF8)),
        ),
        child: const Icon(
          Icons.arrow_forward_rounded,
          size: 18,
          color: Color(0xFF38BDF8),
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
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 16),
        Text(
          '⏰ $_greetingText',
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
            'כדי לכבות את השעון יש להשלים לפי הסדר:\n$stageList',
            style: const TextStyle(fontSize: 13.5, height: 1.65),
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
              'כיבוי — התחל משימה ראשונה',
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
    );
  }

  Widget _buildSingleStageScreen() {
    final task = _currentTask;
    final stepTitle = 'שלב ${_stageIdx + 1} מתוך ${_stageQueue.length}';
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            _smallBackArrow(),
            Expanded(
              child: Text(
                stepTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF38BDF8),
                ),
              ),
            ),
            const SizedBox(width: 38),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _missionLabels[task] ?? task,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900),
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
          Center(
            child: AnimatedScale(
              scale: _pulseScale,
              duration: const Duration(milliseconds: 110),
              child: const Text('📳', style: TextStyle(fontSize: 58)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '$_shakesDone / $_activeShakeTarget',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w900,
              color: Color(0xFF38BDF8),
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (_shakesDone / max(1, _activeShakeTarget)).clamp(0.0, 1.0),
            minHeight: 8,
            borderRadius: BorderRadius.circular(99),
          ),
          const SizedBox(height: 10),
          Text(
            _encouragement(_shakesDone, _activeShakeTarget),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFFCBD5E1)),
          ),
        ],
        if (task == 'taps') ...[
          Center(
            child: AnimatedScale(
              scale: _pulseScale,
              duration: const Duration(milliseconds: 110),
              child: const Text('👆', style: TextStyle(fontSize: 58)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '$_tapsDone / $_activeTapsTarget',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w900,
              color: Color(0xFF38BDF8),
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (_tapsDone / max(1, _activeTapsTarget)).clamp(0.0, 1.0),
            minHeight: 8,
            borderRadius: BorderRadius.circular(99),
          ),
          const SizedBox(height: 10),
          Text(
            _encouragement(_tapsDone, _activeTapsTarget),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFFCBD5E1)),
          ),
          const SizedBox(height: 14),
          Center(
            child: _chipBtn(
              'לחץ כאן או על OK',
              Icons.touch_app_rounded,
              () async {
                unawaited(kAlarm.invokeMethod('vibrateShort', {'ms': 40}));
                _triggerBounce();
                setState(() => _tapsDone++);
                if (_tapsDone >= _activeTapsTarget) {
                  await _advanceStage();
                }
              },
              active: true,
            ),
          ),
        ],
        if (task == 'math') ...[
          Text(
            '🧮  $_mathA + $_mathB = ?',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          Text(
            _encouragement(_mathDone, _activeMathTarget),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFFCBD5E1)),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _mathCtrl,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              hintText: 'הקלד את התשובה כאן',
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
                  unawaited(kAlarm.invokeMethod('vibrateShort', {'ms': 55}));
                  _mathDone++;
                  if (_mathDone >= _activeMathTarget) {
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
    );
  }

  Widget _buildAlarmEditorPage(int idx) {
    final a = _alarms[idx];
    final h = a['hour'] as int;
    final m = a['minute'] as int;
    final missions = (a['missions'] as List).map((e) => e.toString()).toList();
    final sound = (a['sound'] ?? 'alarm').toString();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            _smallBackArrow(),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'הגדרות שעון מעורר',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1424),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x3338BDF8)),
          ),
          child: Column(
            children: [
              Text(
                '${fmtTwo(h)}:${fmtTwo(m)}',
                style:
                    const TextStyle(fontSize: 42, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  _chipBtn(
                    'בחירה בחוגה',
                    Icons.access_time_rounded,
                    () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(hour: h, minute: m),
                      );
                      if (picked != null) {
                        a['hour'] = picked.hour;
                        a['minute'] = picked.minute;
                        await _scheduleIfEnabled(a);
                        await _persistAlarms();
                        setState(() {});
                      }
                    },
                    active: true,
                  ),
                  _chipBtn('שעה+', Icons.add, () async {
                    a['hour'] = (h + 1) % 24;
                    await _scheduleIfEnabled(a);
                    await _persistAlarms();
                    setState(() {});
                  }),
                  _chipBtn('שעה-', Icons.remove, () async {
                    a['hour'] = (h + 23) % 24;
                    await _scheduleIfEnabled(a);
                    await _persistAlarms();
                    setState(() {});
                  }),
                  _chipBtn('5 דק+', Icons.add, () async {
                    a['minute'] = (m + 5) % 60;
                    await _scheduleIfEnabled(a);
                    await _persistAlarms();
                    setState(() {});
                  }),
                  _chipBtn('1 דק+', Icons.add, () async {
                    a['minute'] = (m + 1) % 60;
                    await _scheduleIfEnabled(a);
                    await _persistAlarms();
                    setState(() {});
                  }),
                ],
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: ValueKey('label_${a['id']}'),
                initialValue: a['label'].toString(),
                decoration: const InputDecoration(
                  labelText: 'שם השעון (יוצג על המסך בזמן הצלצול)',
                  filled: true,
                  fillColor: Color(0xFF060A14),
                ),
                onChanged: (val) async {
                  a['label'] = val.trim().isEmpty ? 'שעון מעורר' : val.trim();
                  await _persistAlarms();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1424),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x26FFFFFF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'צליל הצלצול: ${_soundDisplay(sound)}',
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ..._soundNames.entries.map((e) => _chipBtn(
                        e.value,
                        Icons.music_note_rounded,
                        () async {
                          a['sound'] = e.key;
                          await _scheduleIfEnabled(a);
                          await _persistAlarms();
                          setState(() {});
                          unawaited(kAlarm
                              .invokeMethod('previewSound', {'sound': e.key}));
                        },
                        active: sound == e.key,
                      )),
                  _chipBtn(
                    'בחירת קובץ שמע מהמכשיר',
                    Icons.folder_open_rounded,
                    () async {
                      final pickedUri =
                          await kAlarm.invokeMethod<String>('pickAudioFile') ??
                              '';
                      if (pickedUri.isNotEmpty) {
                        a['sound'] = pickedUri;
                        await _scheduleIfEnabled(a);
                        await _persistAlarms();
                        setState(() {});
                        unawaited(kAlarm.invokeMethod(
                            'previewSound', {'sound': pickedUri}));
                      }
                    },
                    active: sound.startsWith('content://') ||
                        sound.startsWith('file://'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1424),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0x26FFFFFF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'אילו משימות יכבו את השעון הזה? (אפשר לסמן כמה יחד):',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _missionLabels.entries.map((e) {
                  final active = missions.contains(e.key);
                  return _chipBtn(
                    e.value,
                    active
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    () async {
                      if (active && missions.length > 1) {
                        missions.remove(e.key);
                      } else if (!active) {
                        missions.add(e.key);
                      }
                      a['missions'] = missions;
                      await _persistAlarms();
                      setState(() {});
                    },
                    active: active,
                  );
                }).toList(),
              ),
              if (missions.contains('shake')) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    Text('מספר ניעורים נדרש: ${a['shakeTarget']}',
                        style: const TextStyle(fontSize: 12.5)),
                    _chipBtn('-2', Icons.remove, () async {
                      a['shakeTarget'] = max(2, (a['shakeTarget'] as int) - 2);
                      await _persistAlarms();
                      setState(() {});
                    }),
                    _chipBtn('+2', Icons.add, () async {
                      a['shakeTarget'] = min(80, (a['shakeTarget'] as int) + 2);
                      await _persistAlarms();
                      setState(() {});
                    }),
                  ],
                ),
              ],
              if (missions.contains('math')) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    Text('מספר תרגילי חשבון: ${a['mathTarget']}',
                        style: const TextStyle(fontSize: 12.5)),
                    _chipBtn('-1', Icons.remove, () async {
                      a['mathTarget'] = max(1, (a['mathTarget'] as int) - 1);
                      await _persistAlarms();
                      setState(() {});
                    }),
                    _chipBtn('+1', Icons.add, () async {
                      a['mathTarget'] = min(10, (a['mathTarget'] as int) + 1);
                      await _persistAlarms();
                      setState(() {});
                    }),
                  ],
                ),
              ],
              if (missions.contains('taps')) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    Text('מספר הקשות נדרש: ${a['tapsTarget']}',
                        style: const TextStyle(fontSize: 12.5)),
                    _chipBtn('-5', Icons.remove, () async {
                      a['tapsTarget'] = max(5, (a['tapsTarget'] as int) - 5);
                      await _persistAlarms();
                      setState(() {});
                    }),
                    _chipBtn('+5', Icons.add, () async {
                      a['tapsTarget'] = min(120, (a['tapsTarget'] as int) + 5);
                      await _persistAlarms();
                      setState(() {});
                    }),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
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
            _chipBtn('שעון חדש', Icons.alarm_add_rounded, _createNewAlarm,
                active: true),
          ],
        ),
        const SizedBox(height: 10),
        ..._alarms.asMap().entries.map((entry) {
          final idx = entry.key;
          final a = entry.value;
          final enabled = a['enabled'] == true;
          final mList = (a['missions'] as List)
              .map((e) => _missionLabels[e.toString()] ?? e.toString())
              .join(' + ');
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
                color:
                    enabled ? const Color(0x8838BDF8) : const Color(0x1EFFFFFF),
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
                        style: const TextStyle(
                            fontSize: 32, fontWeight: FontWeight.w900),
                      ),
                    ),
                    Switch(
                      value: enabled,
                      onChanged: (_) async {
                        a['enabled'] = !enabled;
                        await _scheduleIfEnabled(a);
                        await _persistAlarms();
                        setState(() {});
                      },
                    ),
                  ],
                ),
                Text(
                  '${a['label']} • $mList',
                  style: const TextStyle(
                    fontSize: 12.8,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF38BDF8),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _chipBtn(
                      'עריכת שעון ומשימות',
                      Icons.edit_rounded,
                      () => setState(() => _editingAlarmIdx = idx),
                      active: true,
                    ),
                    _chipBtn(
                      'בדיקה',
                      Icons.notifications_active_rounded,
                      () async {
                        await kAlarm.invokeMethod('startRing', {
                          'alarmId': a['id'],
                          'label': a['label'],
                          'sound': a['sound'] ?? 'alarm',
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
                        await kAlarm.invokeMethod(
                            'cancelAlarm', {'reqCode': a['reqCode']});
                        _alarms.removeAt(idx);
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

  Widget _buildBarcodesTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            _smallBackArrow(),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'ברקודים והודעת בוקר',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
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
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
              _chipBtn('עריכה', Icons.edit_rounded, _editGreetingDialog,
                  active: true),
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
                'ברקודים שמורים והסבר איפה לסרוק (${_barcodeEntries.length}):',
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w800),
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
                      final code = await kAlarm
                              .invokeMethod<String>('scanBarcode', {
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
                  _chipBtn('הוספה ידנית', Icons.add_rounded,
                      () => _editBarcodeDialog()),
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
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          _chipBtn('עריכה', Icons.edit_rounded,
                              () => _editBarcodeDialog(index: i)),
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
    Widget bodyWidget;
    if (_ringing) {
      bodyWidget =
          _inMissionStage ? _buildSingleStageScreen() : _buildWakeWelcomeScreen();
    } else if (_editingAlarmIdx != null &&
        _editingAlarmIdx! >= 0 &&
        _editingAlarmIdx! < _alarms.length) {
      bodyWidget = _buildAlarmEditorPage(_editingAlarmIdx!);
    } else {
      bodyWidget = _tab == 0 ? _buildAlarmsTab() : _buildBarcodesTab();
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackStep();
      },
      child: Scaffold(
        body: SafeArea(child: bodyWidget),
        bottomNavigationBar: _ringing
            ? null
            : SafeArea(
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
                        () => setState(() {
                          _editingAlarmIdx = null;
                          _tab = 0;
                        }),
                        active: _tab == 0 && _editingAlarmIdx == null,
                      ),
                      _chipBtn(
                        'ברקודים',
                        Icons.qr_code_2_rounded,
                        () => setState(() {
                          _editingAlarmIdx = null;
                          _tab = 1;
                        }),
                        active: _tab == 1 && _editingAlarmIdx == null,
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
      ),
    );
  }
}
