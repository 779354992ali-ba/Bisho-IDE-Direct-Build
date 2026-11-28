import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ProgrammingLearningScreen extends StatefulWidget {
  const ProgrammingLearningScreen({super.key, this.onOpenInEditor});

  final Future<void> Function(String language, String fileName, String code)? onOpenInEditor;
  @override
  State<ProgrammingLearningScreen> createState() => _ProgrammingLearningScreenState();
}

class _ProgrammingLearningScreenState extends State<ProgrammingLearningScreen> {
  static const blue = Color(0xFF38BDF8);
  static const muted = Color(0xFF91A4BE);
  final tracks = _tracks();
  final done = <String>{};
  final drafts = <String, String>{};
  late final TextEditingController editor;
  Timer? _saveTimer;
  int trackIndex = 0, lessonIndex = 0;
  String feedback = '';
  String? selectedQuiz;
  bool quizAnswered = false;
  final searchController = TextEditingController();
  String search = '';
  _Track get track => tracks[trackIndex];
  _Lesson get lesson => track.lessons[lessonIndex];

  @override
  void initState() {
    super.initState();
    editor = TextEditingController(text: tracks.first.lessons.first.starter);
    _restoreProgress();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    drafts[lesson.id] = editor.text;
    unawaited(_persistProgress());
    searchController.dispose();
    editor.dispose();
    super.dispose();
  }

  Future<void> _restoreProgress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedDone = prefs.getStringList('bisho_learning_done') ?? <String>[];
      final rawDrafts = prefs.getString('bisho_learning_drafts');
      final restoredDrafts = rawDrafts == null ? <String, String>{}
          : Map<String, String>.from(jsonDecode(rawDrafts) as Map);
      final savedTrack = (prefs.getInt('bisho_learning_track') ?? 0).clamp(0, tracks.length - 1).toInt();
      final savedLesson = (prefs.getInt('bisho_learning_lesson') ?? 0).clamp(0, tracks[savedTrack].lessons.length - 1).toInt();
      if (!mounted) return;
      setState(() {
        done.addAll(savedDone);
        drafts.addAll(restoredDrafts);
        trackIndex = savedTrack;
        lessonIndex = savedLesson;
        editor.text = drafts[lesson.id] ?? lesson.starter;
      });
    } catch (_) {
      // Local progress is optional; lessons remain available if restore fails.
    }
  }

  Future<void> _persistProgress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('bisho_learning_done', done.toList());
      await prefs.setString('bisho_learning_drafts', jsonEncode(drafts));
      await prefs.setInt('bisho_learning_track', trackIndex);
      await prefs.setInt('bisho_learning_lesson', lessonIndex);
    } catch (_) {
      // Persistence must never interrupt learning.
    }
  }

  void _queueSave() {
    drafts[lesson.id] = editor.text;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 450), _persistProgress);
  }

  void chooseTrack(int i) {
    drafts[lesson.id] = editor.text;
    setState(() {
      selectedQuiz = null;
      quizAnswered = false;
      trackIndex = i;
      lessonIndex = 0;
      editor.text = drafts[lesson.id] ?? lesson.starter;
      feedback = '';
    });
    _queueSave();
  }

  void chooseLesson(int i) {
    drafts[lesson.id] = editor.text;
    setState(() {
      selectedQuiz = null;
      quizAnswered = false;
      lessonIndex = i;
      editor.text = drafts[lesson.id] ?? lesson.starter;
      feedback = '';
    });
    _queueSave();
  }

  String get _editorLanguage {
    switch (track.name) {
      case 'Python': return 'Python';
      case 'Dart': return 'Dart';
      case 'JavaScript': return 'JavaScript';
      case 'Flutter': return 'Dart';
      case 'SQL': return 'SQL';
      default: return 'HTML';
    }
  }

  String get _fileExtension {
    switch (_editorLanguage) {
      case 'Python': return 'py';
      case 'Dart': return 'dart';
      case 'JavaScript': return 'js';
      case 'SQL': return 'sql';
      default: return 'html';
    }
  }

  Future<void> _openInEditor(String code, String title) async {
    final callback = widget.onOpenInEditor;
    if (callback == null) {
      await copy(code);
      return;
    }
    final safeName = title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    await callback(_editorLanguage, '$safeName.$_fileExtension', code);
  }

  Future<void> copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('تم نسخ الكود'), behavior: SnackBarBehavior.floating,
    ));
  }

  List<String> _analyzeCode(String source) {
    final errors = <String>[];
    if (source.trim().isEmpty) return ['اكتب حلاً قبل التحقق.'];
    final stack = <String>[];
    String? quote;
    var escaped = false;
    var line = 1;
    var lineComment = false;
    for (var i = 0; i < source.length; i++) {
      final ch = source[i];
      final next = i + 1 < source.length ? source[i + 1] : '';
      if (ch == String.fromCharCode(10)) { line++; lineComment = false; continue; }
      if (lineComment) continue;
      if (quote != null) {
        if (escaped) { escaped = false; continue; }
        if (ch == String.fromCharCode(92)) { escaped = true; continue; }
        if (ch == quote) quote = null;
        continue;
      }
      if ((ch == '/' && next == '/') || (ch == '#' && (track.name == 'Python' || track.name == 'SQL'))) { lineComment = true; continue; }
      if (ch == '"' || ch == "'" || ch == String.fromCharCode(96)) { quote = ch; continue; }
      if ('([{'.contains(ch)) { stack.add(ch); continue; }
      if (')]}'.contains(ch)) {
        if (stack.isEmpty) { errors.add('السطر $line: قوس إغلاق دون افتتاح.'); }
        else {
          final open = stack.removeLast();
          final valid = (open == '(' && ch == ')') || (open == '[' && ch == ']') || (open == '{' && ch == '}');
          if (!valid) errors.add('السطر $line: الأقواس غير متطابقة.');
        }
      }
    }
    if (quote != null) errors.add('يوجد نص لم يُغلق بعلامة اقتباس.');
    if (stack.isNotEmpty) errors.add('يوجد قوس افتتاح دون إغلاق.');
    if (track.name == 'Python') {
      for (final rawLine in source.split(String.fromCharCode(10))) {
        final item = rawLine.trim();
        final blockStart = item.startsWith('if ') || item.startsWith('elif ') || item == 'else' || item.startsWith('for ') || item.startsWith('while ') || item.startsWith('def ') || item.startsWith('class ') || item == 'try' || item.startsWith('except');
        if (blockStart && !item.endsWith(':')) { errors.add('قد ينقص الرمز : في نهاية السطر: $item'); break; }
      }
    } else if (track.name == 'SQL') {
      final lower = source.toLowerCase();
      if (lower.contains('select') && !lower.contains('from')) errors.add('استعلام SELECT يحتاج عادةً إلى FROM لتحديد الجدول.');
      if ((lower.contains('create table') || lower.contains('insert into') || lower.contains('update ')) && !source.trimRight().endsWith(';')) errors.add('تأكد من إنهاء تعليمة SQL بالفاصلة المنقوطة ;');
    } else if (track.name == 'HTML / CSS') {
      if (source.contains('<') && !source.contains('>')) errors.add('يبدو أن هناك وسم HTML غير مكتمل؛ تحقق من الرمز >.');
      if (source.contains('style') && source.contains('{') && !source.contains('}')) errors.add('كتلة CSS تحتاج إلى قوس إغلاق }.');
    }
    for (final required in lesson.required) {
      if (!source.toLowerCase().contains(required.toLowerCase())) errors.add('العنصر المطلوب غير موجود: $required');
    }
    return errors.take(5).toList();
  }

  void verify() {
    final errors = _analyzeCode(editor.text);
    final ok = errors.isEmpty;
    setState(() {
      feedback = ok ? 'اجتاز الفحص البنيوي ومتطلبات التمرين. لم يتم تشغيل الكود فعلياً.' : errors.map((e) => '• $e').join(String.fromCharCode(10));
      if (ok) done.add(lesson.id); else done.remove(lesson.id);
      drafts[lesson.id] = editor.text;
    });
    _queueSave();
  }
  @override
  Widget build(BuildContext context) {
    final total = tracks.fold<int>(0, (n, t) => n + t.lessons.length);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF080D19),
        appBar: AppBar(
          backgroundColor: const Color(0xFF101B2D), foregroundColor: Colors.white,
          elevation: 0,
          title: const Row(children: [
            Icon(Icons.school_rounded, color: blue), SizedBox(width: 9),
            Text('أكاديمية Bisho', style: TextStyle(fontWeight: FontWeight.w800)),
          ]),
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          _hero(done.length, total),
          const SizedBox(height: 22),
          _heading('مسارات البرمجة', 'اختر اللغة وابدأ من الأساسيات'),
          const SizedBox(height: 10),
          TextField(controller: searchController, onChanged: (v) => setState(() => search = v),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search, color: blue), hintText: 'ابحث عن درس في هذا المسار...', hintStyle: const TextStyle(color: muted), filled: true, fillColor: const Color(0xFF111C2E), border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)))),
          const SizedBox(height: 11),
          SizedBox(height: 100, child: ListView.separated(
            scrollDirection: Axis.horizontal, itemCount: tracks.length,
            separatorBuilder: (_, __) => const SizedBox(width: 9),
            itemBuilder: (context, i) {
              final t = tracks[i]; final selected = i == trackIndex;
              return InkWell(
                onTap: () => chooseTrack(i), borderRadius: BorderRadius.circular(15),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160), width: 112,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFF15334A) : const Color(0xFF111C2E),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: selected ? blue : const Color(0xFF26374E)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Icon(t.icon, color: t.color, size: 26),
                      Text(t.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      Text(t.lessons.length.toString() + ' دروس',
                        style: const TextStyle(color: muted, fontSize: 10)),
                    ]),
                ),
              );
            },
          )),
          const SizedBox(height: 21),
          _heading('خطة ${track.name}', track.description),
          const SizedBox(height: 10),
          ...List.generate(track.lessons.length, (i) {
            final item = track.lessons[i];
            if (search.trim().isNotEmpty && !(item.title + ' ' + item.explanation + ' ' + item.challenge).toLowerCase().contains(search.trim().toLowerCase())) return const SizedBox.shrink();
            final selected = i == lessonIndex, completed = done.contains(item.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                onTap: () => chooseLesson(i),
                tileColor: selected ? const Color(0xFF142B40) : const Color(0xFF111C2E),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                  side: BorderSide(color: selected ? blue : const Color(0xFF26374E)),
                ),
                leading: CircleAvatar(
                  backgroundColor: completed ? const Color(0xFF123C32) : const Color(0xFF203149),
                  child: Icon(completed ? Icons.check : Icons.menu_book_rounded,
                    color: completed ? const Color(0xFF4ADE80) : blue, size: 19),
                ),
                title: Text(item.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                subtitle: Text('${item.duration} • ${item.level}',
                  style: const TextStyle(color: muted, fontSize: 11)),
                trailing: const Icon(Icons.chevron_left, color: muted),
              ),
            );
          }),
          const SizedBox(height: 9),
          _lessonNavigation(),
          const SizedBox(height: 9),
          _lessonCard(),
          const SizedBox(height: 14),
          _commonErrorsCard(),
          const SizedBox(height: 14),
          _quizCard(),
          const SizedBox(height: 23),
          _heading('مشاريع صغيرة', 'أفكار عملية مع خطوات وقوالب بداية'),
          const SizedBox(height: 10),
          ...track.projects.map(_projectCard),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF132A27), borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF245247)),
            ),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.lightbulb_outline, color: Color(0xFF4ADE80)), SizedBox(width: 9),
              Expanded(child: Text(
                'نصيحة: اكتب الأمثلة بنفسك، غيّر القيم، جرّب أخطاء مختلفة، ثم نفّذ المشروع دون النظر إلى القالب.',
                style: TextStyle(color: Color(0xFFC5E5D7), fontSize: 12, height: 1.6),
              )),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _hero(int completed, int total) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        colors: [Color(0xFF173B57), Color(0xFF17243B), Color(0xFF211F3D)],
        begin: Alignment.topRight, end: Alignment.bottomLeft,
      ),
      border: Border.all(color: const Color(0xFF31506D)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.auto_awesome, color: Color(0xFFFBBF24), size: 19), SizedBox(width: 7),
        Text('تعلّم بالتدرّج وطبّق بنفسك',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 8),
      const Text('دروس عربية مبسطة وأمثلة مشروحة وتمارين ومشاريع صغيرة لبناء مهارتك خطوة بخطوة.',
        style: TextStyle(color: Color(0xFFC3D2E5), height: 1.6, fontSize: 12)),
      const SizedBox(height: 15),
      ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(
        value: total == 0 ? 0 : completed / total, minHeight: 7,
        backgroundColor: const Color(0xFF34445A), valueColor: const AlwaysStoppedAnimation(blue),
      )),
      const SizedBox(height: 6),
      Text('$completed من $total درس مكتمل', style: const TextStyle(color: Colors.white, fontSize: 11)),
    ]),
  );

  Widget _heading(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(subtitle, style: const TextStyle(color: muted, fontSize: 11)),
    ],
  );

  Widget _lessonNavigation() {
    final hasPrevious = lessonIndex > 0;
    final hasNext = lessonIndex < track.lessons.length - 1;
    return Row(children: [
      Expanded(child: OutlinedButton.icon(onPressed: hasPrevious ? () => chooseLesson(lessonIndex - 1) : null, icon: const Icon(Icons.arrow_forward, size: 17), label: const Text('الدرس السابق'), style: OutlinedButton.styleFrom(foregroundColor: blue))),
      const SizedBox(width: 8),
      Text('${lessonIndex + 1} / ${track.lessons.length}', style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
      const SizedBox(width: 8),
      Expanded(child: FilledButton.icon(onPressed: hasNext ? () => chooseLesson(lessonIndex + 1) : null, icon: const Icon(Icons.arrow_back, size: 17), label: const Text('الدرس التالي'), style: FilledButton.styleFrom(backgroundColor: const Color(0xFF087EAC)))),
    ]);
  }

  Widget _commonErrorsCard() {
    final tips = <String, List<String>>{
      'Python': ['IndentationError: وحّد المسافات البادئة داخل الكتلة.', 'NameError: تحقق من تعريف المتغير وتهجئة اسمه.', 'TypeError: تحقق من توافق الأنواع قبل تنفيذ العملية.'],
      'Dart': ['Expected ;: أضف الفاصلة المنقوطة في نهاية التعليمة.', 'Undefined name: عرّف الاسم أو صحح تهجئته.', 'Type mismatch: استخدم النوع الصحيح أو التحويل المناسب.'],
      'JavaScript': ['ReferenceError: تحقق من تعريف المتغير ونطاقه.', 'TypeError: افحص القيمة قبل استدعاء خصائصها.', 'Unexpected token: راجع الأقواس والفواصل والاقتباسات.'],
      'HTML / CSS': ['عنصر لا يظهر: تحقق من إغلاق الوسوم وصحة المحدد.', 'CSS لا يعمل: افحص اسم class ورابط ملف التنسيق.', 'تداخل العناصر: راجع ترتيب الوسوم وبنية الصفحة.'],
    };
    return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFF211D2B), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFF59415A))), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [Icon(Icons.build_circle_outlined, color: Color(0xFFFBBF24)), SizedBox(width: 8), Text('أخطاء شائعة وكيفية إصلاحها', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))]),
      const SizedBox(height: 8),
      ...(tips[track.name] ?? const <String>['راجع رسالة الخطأ ورقم السطر.', 'تحقق من أسماء المتغيرات والأقواس والفواصل.']).map((tip) => Padding(padding: const EdgeInsets.only(bottom: 5), child: Text('• ' + tip, style: const TextStyle(color: Color(0xFFD6C9DE), fontSize: 12, height: 1.5)))),
    ]));
  }
  Widget _quizCard() {
    final questions = <String, List<Map<String, Object>>>{
      'Python': [
        {'q': 'ما وظيفة print؟', 'o': ['تعريف متغير', 'عرض النتيجة', 'إنشاء حلقة'], 'a': 'عرض النتيجة', 'why': 'print تعرض النصوص والقيم.'},
        {'q': 'أي كلمة تبدأ تعريف دالة؟', 'o': ['def', 'class فقط', 'loop'], 'a': 'def', 'why': 'def تبدأ تعريف الدالة في Python.'},
        {'q': 'ما نوع البيانات الذي يحفظ عدة عناصر مرتبة؟', 'o': ['list', 'int', 'bool'], 'a': 'list', 'why': 'القائمة تحفظ مجموعة عناصر بترتيب.'},
        {'q': 'أي كلمة تختبر شرطاً؟', 'o': ['if', 'print', 'input'], 'a': 'if', 'why': 'if تنفذ كتلة عند تحقق الشرط.'},
      ],
      'Dart': [
        {'q': 'من أين يبدأ تنفيذ Dart؟', 'o': ['start()', 'main()', 'run()'], 'a': 'main()', 'why': 'main هي نقطة بداية التنفيذ.'},
        {'q': 'أي نوع يخزن نصاً؟', 'o': ['String', 'int', 'double'], 'a': 'String', 'why': 'String يمثل النصوص.'},
        {'q': 'ما الذي تعيده الدالة؟', 'o': ['return', 'import', 'void فقط'], 'a': 'return', 'why': 'return تعيد قيمة من الدالة.'},
        {'q': 'ما الكلمة المستخدمة لتعريف قالب كائن؟', 'o': ['class', 'for', 'switch'], 'a': 'class', 'why': 'class يعرّف نوعاً وكائناً.'},
      ],
      'JavaScript': [
        {'q': 'أي كلمة تعرّف قيمة لا يعاد إسنادها؟', 'o': ['const', 'let', 'while'], 'a': 'const', 'why': 'const تمنع إعادة إسناد المتغير.'},
        {'q': 'أي دالة تطبع في console؟', 'o': ['console.log', 'print', 'echo'], 'a': 'console.log', 'why': 'console.log تعرض القيم في وحدة التحكم.'},
        {'q': 'ما الذي يضيف عنصراً إلى المصفوفة؟', 'o': ['push', 'pop فقط', 'join'], 'a': 'push', 'why': 'push تضيف عنصراً في نهاية المصفوفة.'},
        {'q': 'أي واجهة تستهدف عناصر الصفحة؟', 'o': ['DOM', 'SQL', 'JVM'], 'a': 'DOM', 'why': 'DOM يمثل بنية مستند HTML.'},
      ],
      'HTML / CSS': [
        {'q': 'ما وظيفة HTML؟', 'o': ['بنية الصفحة', 'تنسيق الألوان', 'قاعدة البيانات'], 'a': 'بنية الصفحة', 'why': 'HTML يحدد بنية ومحتوى الصفحة.'},
        {'q': 'ما وظيفة CSS؟', 'o': ['تنسيق الصفحة', 'تخزين البيانات', 'تشغيل الخادم'], 'a': 'تنسيق الصفحة', 'why': 'CSS تتحكم في مظهر الصفحة.'},
        {'q': 'أي وسم ينشئ حقلاً للإدخال؟', 'o': ['input', 'footer', 'title'], 'a': 'input', 'why': 'input ينشئ عنصر إدخال.'},
        {'q': 'أي خاصية تفعّل CSS Grid؟', 'o': ['display: grid', 'position: fixed', 'float: left'], 'a': 'display: grid', 'why': 'display: grid يحول الحاوية إلى شبكة.'},
      ],
      'Flutter': [
        {'q': 'ما الوحدة الأساسية لبناء واجهة Flutter؟', 'o': ['Widget', 'Activity', 'Servlet'], 'a': 'Widget', 'why': 'واجهة Flutter تتكون من Widgets.'},
        {'q': 'ما وظيفة Scaffold؟', 'o': ['هيكل الشاشة', 'تخزين SQL', 'إدارة الشبكة'], 'a': 'هيكل الشاشة', 'why': 'Scaffold يوفر هيكل صفحة Material.'},
      ],
      'SQL': [
        {'q': 'أي أمر ينشئ جدولاً؟', 'o': ['CREATE TABLE', 'SELECT', 'UPDATE'], 'a': 'CREATE TABLE', 'why': 'CREATE TABLE ينشئ جدولاً جديداً.'},
        {'q': 'أي أمر يقرأ البيانات؟', 'o': ['SELECT', 'DELETE', 'DROP'], 'a': 'SELECT', 'why': 'SELECT يسترجع البيانات من الجداول.'},
      ],
    };
    final trackQuestions = questions[track.name]!;
    final q = trackQuestions[lessonIndex % trackQuestions.length];
    final options = q['o'] as List<String>;
    final answer = q['a'] as String;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: const Color(0xFF101B2D), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFF2A405A))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [Icon(Icons.quiz_outlined, color: blue), SizedBox(width: 8), Text('اختبار هذا الدرس', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15))]),
        const SizedBox(height: 10),
        Text(q['q'] as String, style: const TextStyle(color: Color(0xFFC7D4E5), fontSize: 13)),
        const SizedBox(height: 8),
        ...options.map((option) => Padding(padding: const EdgeInsets.only(bottom: 6), child: InkWell(
          onTap: quizAnswered ? null : () => setState(() { selectedQuiz = option; quizAnswered = true; }),
          borderRadius: BorderRadius.circular(10),
          child: Container(width: double.infinity, padding: const EdgeInsets.all(11), decoration: BoxDecoration(
            color: selectedQuiz == option ? (option == answer ? const Color(0xFF123C32) : const Color(0xFF49252B)) : const Color(0xFF080D19),
            borderRadius: BorderRadius.circular(10), border: Border.all(color: selectedQuiz == option ? (option == answer ? const Color(0xFF4ADE80) : const Color(0xFFF87171)) : const Color(0xFF26374E))),
            child: Text(option, style: const TextStyle(color: Colors.white, fontSize: 12)),
          ),
        ))),
        if (quizAnswered) Padding(padding: const EdgeInsets.only(top: 5), child: Text(
          selectedQuiz == answer ? 'إجابة صحيحة! ${q['why']}' : 'إجابة غير صحيحة. الإجابة: $answer. ${q['why']}',
          style: TextStyle(color: selectedQuiz == answer ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24), fontSize: 12, height: 1.6))),
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => setState(() { selectedQuiz = null; quizAnswered = false; }),
          icon: const Icon(Icons.refresh, size: 17), label: const Text('إعادة الاختبار'), style: TextButton.styleFrom(foregroundColor: blue))),
      ]),
    );
  }
  Widget _lessonCard() => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: const Color(0xFF101B2D), borderRadius: BorderRadius.circular(17),
      border: Border.all(color: const Color(0xFF2A405A)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.menu_book_rounded, color: blue), const SizedBox(width: 8),
        Expanded(child: Text(lesson.title, style: const TextStyle(
          color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16))),
        Text(lesson.level, style: const TextStyle(color: blue, fontSize: 10)),
      ]),
      const SizedBox(height: 10),
      Text(lesson.explanation, style: const TextStyle(color: Color(0xFFC7D4E5), height: 1.8, fontSize: 13)),
      const SizedBox(height: 13),
      const Text('مثال عملي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const SizedBox(height: 7),
      Container(
        width: double.infinity, padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF080D19), borderRadius: BorderRadius.circular(11),
          border: Border.all(color: const Color(0xFF26374E)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Align(alignment: Alignment.centerLeft, child: IconButton(
            onPressed: () => copy(lesson.example), tooltip: 'نسخ المثال',
            icon: const Icon(Icons.copy_rounded, color: blue, size: 18),
          )),
          SelectableText(lesson.example, textDirection: TextDirection.ltr,
            style: const TextStyle(color: Color(0xFFB8E4FF), fontFamily: 'monospace', fontSize: 12, height: 1.6)),
        ]),
      ),
      const SizedBox(height: 11),
      const Text('الشرح خطوة بخطوة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const SizedBox(height: 5),
      ...lesson.points.map((p) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('• ', style: TextStyle(color: blue)),
          Expanded(child: Text(p, style: const TextStyle(color: muted, fontSize: 12, height: 1.5))),
        ]),
      )),
      const Divider(color: Color(0xFF26374E), height: 24),
      const Text('تحدّيك العملي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      const SizedBox(height: 5),
      Text(lesson.challenge, style: const TextStyle(color: muted, fontSize: 12, height: 1.6)),
      const SizedBox(height: 9),
      TextField(
        controller: editor, onChanged: (_) => _queueSave(), minLines: 4, maxLines: 8, textDirection: TextDirection.ltr,
        style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12),
        decoration: InputDecoration(
          filled: true, fillColor: const Color(0xFF080D19), hintText: 'عدّل الكود هنا...',
          hintStyle: const TextStyle(color: muted),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF2A405A))),
        ),
      ),
      const SizedBox(height: 9),
      Row(children: [
        Expanded(child: FilledButton.icon(
          onPressed: verify, icon: const Icon(Icons.fact_check_rounded, size: 18),
          label: const Text('تحقق من التمرين'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF087EAC), foregroundColor: Colors.white),
        )),
        IconButton(
          onPressed: () => setState(() { editor.text = lesson.starter; feedback = ''; }),
          tooltip: 'إعادة المثال', icon: const Icon(Icons.refresh, color: blue),
        ),
      ]),
      if (feedback.isNotEmpty) Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(feedback, style: TextStyle(
          color: feedback.startsWith('أحسنت') ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24),
          fontSize: 12, height: 1.5)),
      ),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: () => _openInEditor(editor.text, lesson.title),
          icon: const Icon(Icons.open_in_new_rounded, size: 17),
          label: const Text('فتح في محرر Bisho'),
          style: OutlinedButton.styleFrom(foregroundColor: blue),
        )),
        IconButton(
          onPressed: () { setState(() => done.add(lesson.id)); _queueSave(); },
          tooltip: 'تحديد الدرس كمكتمل',
          icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80)),
        ),
      ]),
    ]),
  );

  Widget _projectCard(_Project p) => Container(
    margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xFF111C2E), borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFF26374E)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(p.icon, color: blue, size: 25), const SizedBox(width: 9),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          Text(p.level, style: const TextStyle(color: muted, fontSize: 10)),
        ])),
        IconButton(onPressed: () => copy(p.starter), tooltip: 'نسخ قالب المشروع',
          icon: const Icon(Icons.copy_rounded, color: blue, size: 18)),
      ]),
      const SizedBox(height: 7),
      Text(p.description, style: const TextStyle(color: Color(0xFFC3D2E5), fontSize: 12, height: 1.6)),
      const SizedBox(height: 7),
      const Text('خطوات التنفيذ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
      const SizedBox(height: 4),
      ...p.steps.asMap().entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text('${e.key}. ${e.value}',
          style: const TextStyle(color: muted, fontSize: 11, height: 1.5)),
      )),
      Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
        onPressed: () => _openInEditor(p.starter, p.title), icon: const Icon(Icons.code_rounded, size: 17),
        label: const Text('فتح المشروع في المحرر'),
        style: OutlinedButton.styleFrom(foregroundColor: blue, side: const BorderSide(color: Color(0xFF31506D))),
      )),
    ]),
  );

  static List<_Track> _tracks() => [
    _Track('Flutter', 'ابنِ واجهات تطبيقات الهاتف', Icons.phone_android_rounded, const Color(0xFF54C5F8), [
      _Lesson('f1', 'بنية تطبيق Flutter', '15 دقيقة', 'مبتدئ',
        'Flutter يبني الواجهات من Widgets. تبدأ نقطة التنفيذ من main ويعرض runApp عنصر الواجهة الجذر.',
        "import 'package:flutter/material.dart';\nvoid main() => runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('مرحباً')))));",
        ['main نقطة البداية.', 'runApp تعرض Widget الجذر.', 'Scaffold يوفر هيكل الشاشة.'],
        'غيّر النص وأضف AppBar بعنوان الأكاديمية.',
        "import 'package:flutter/material.dart';\nvoid main() => runApp(const MaterialApp(home: Scaffold(appBar: AppBar(title: Text('أكاديمي')), body: Center(child: Text('مرحباً')))));",
        ['runApp', 'Scaffold']),
      _Lesson('f2', 'الحالة والتفاعل', '20 دقيقة', 'متوسط',
        'StatefulWidget مناسب للواجهة المتغيرة. استخدم setState لإعادة بناء الواجهة بعد تعديل الحالة.',
        'int count = 0;\nsetState(() { count++; });',
        ['StatefulWidget يحتفظ بحالة قابلة للتغيير.', 'setState يطلب إعادة بناء الواجهة.', 'تحقق من mounted قبل تحديث الحالة بعد عمليات غير متزامنة.'],
        'أضف زر إنقاص ولا تسمح للعداد بالنزول تحت الصفر.',
        'setState(() { if (count > 0) count--; });',
        ['setState', 'count']),
    ], [
      _Project('عداد Flutter', 'مبتدئ', Icons.add_circle_outline, 'واجهة عداد مع زيادة وإنقاص وإعادة ضبط.', ['أنشئ StatefulWidget.', 'أضف متغير count.', 'اربط الأزرار بتحديث الحالة.'], 'int count = 0;\nsetState(() => count++);'),
      _Project('بطاقة شخصية', 'متوسط', Icons.account_circle_outlined, 'بطاقة تعرض صورة واسم ووصفاً وزر تواصل.', ['استخدم Card وColumn.', 'رتب العناصر بـ CircleAvatar.', 'أضف زر تفاعل.'], "Card(child: ListTile(leading: CircleAvatar(child: Icon(Icons.person)), title: Text('المتعلم')));"),
    ]),
    _Track('SQL', 'استعلم عن قواعد البيانات ونظّمها', Icons.storage_rounded, const Color(0xFF4ADE80), [
      _Lesson('s1', 'إنشاء الجداول وإضافة البيانات', '15 دقيقة', 'مبتدئ',
        'CREATE TABLE ينشئ جدولاً بأعمدة وأنواع محددة، وINSERT INTO يضيف صفوفاً جديدة.',
        "CREATE TABLE students (id INTEGER PRIMARY KEY, name TEXT, score INTEGER);\nINSERT INTO students (name, score) VALUES ('Ali', 90);",
        ['PRIMARY KEY يميز كل صف.', 'TEXT يخزن النصوص.', 'INSERT INTO يضيف سجلاً.'],
        'أضف عمود المدينة وأدخل طالباً جديداً.',
        "CREATE TABLE students (id INTEGER PRIMARY KEY, name TEXT, city TEXT);\nINSERT INTO students (name, city) VALUES ('Ali', 'Taiz');",
        ['CREATE TABLE', 'INSERT INTO']),
      _Lesson('s2', 'الاستعلام والتصفية والترتيب', '20 دقيقة', 'متوسط',
        'SELECT يقرأ البيانات، وWHERE يرشح الصفوف، وORDER BY يرتب النتائج.',
        'SELECT name, score FROM students WHERE score >= 50 ORDER BY score DESC;',
        ['حدد الأعمدة بعد SELECT.', 'WHERE يحدد شرط التصفية.', 'DESC يرتب تنازلياً.'],
        'اعرض الطلاب الناجحين من أعلى درجة إلى أدناها.',
        'SELECT name, score FROM students WHERE score >= 50 ORDER BY score DESC;',
        ['SELECT', 'WHERE']),
    ], [
      _Project('قاعدة درجات', 'مبتدئ', Icons.school_outlined, 'أنشئ جدول طلاب واستخرج الناجحين.', ['أنشئ جدول students.', 'أدخل ثلاثة طلاب.', 'استعلم عن الدرجات الناجحة.'], 'SELECT name, score FROM students WHERE score >= 50;'),
      _Project('متجر مصغر', 'متوسط', Icons.storefront_outlined, 'أنشئ جدول منتجات واستخرج المتاح منها.', ['أنشئ جدول products.', 'أضف الاسم والسعر والكمية.', 'استخدم WHERE وORDER BY.'], 'SELECT name, price FROM products WHERE quantity > 0 ORDER BY price;'),
    ]),
    _Track('Python', 'ابدأ البرمجة بأسلوب بسيط', Icons.terminal_rounded, const Color(0xFFFFD166), [
      _Lesson('p1', 'المتغيرات والطباعة', '10 دقائق', 'مبتدئ',
        'المتغير يخزن قيمة باسم واضح. print تعرض النصوص والأرقام.',
        'name = "Ali"\nage = 20\nprint("Hello", name)\nprint(age)',
        ['name يخزن نصاً وage يخزن عدداً.', 'علامات الاقتباس تحيط بالنص.', 'print تعرض النتيجة.'],
        'غيّر الاسم والعمر وأضف سطراً يطبع مدينتك.',
        'name = "Ali"\nage = 20\nprint(name)\nprint(age)', ['print', 'name']),
      _Lesson('p2', 'الشروط والحلقات', '15 دقيقة', 'مبتدئ',
        'if تختبر شرطاً، وfor تكرر الأوامر على عناصر القائمة.',
        'score = 85\nif score >= 50:\n    print("ناجح")\nelse:\n    print("راسب")\nfor n in [1, 2, 3]:\n    print(n)',
        ['>= تعني أكبر من أو يساوي.', 'else للحالة البديلة.', 'for تمر على عناصر القائمة.'],
        'أضف شرطاً لدرجة 90 واجعل الحلقة تطبع أربعة أرقام.',
        'score = 85\nif score >= 50:\n    print("ناجح")\nelse:\n    print("راسب")', ['if', 'else']),
      _Lesson('p3', 'الدوال وإعادة الاستخدام', '15 دقيقة', 'مبتدئ',
        'الدالة تجمع أوامر في اسم واحد. المعاملات تستقبل البيانات وreturn تعيد النتيجة.',
        'def greet(name):\n    return f"Hello, {name}!"\n\nmessage = greet("Ali")\nprint(message)',
        ['def تبدأ تعريف الدالة.', 'name معامل تستقبله الدالة.', 'return تعيد القيمة إلى مكان الاستدعاء.'],
        'أنشئ دالة تجمع رقمين وتعيد الناتج.',
        'def add(a, b):\n    return a + b\n\nprint(add(3, 4))', ['def', 'return']),
      _Lesson('p4', 'القوائم والقواميس', '20 دقيقة', 'متوسط',
        'القائمة List تحفظ عناصر مرتبة، والقاموس Dictionary يربط كل مفتاح بقيمة.',
        'student = {"name": "Ali", "score": 90}\nprint(student["name"])\nstudent["score"] = 95\nprint(student["score"])',
        ['المفاتيح تكتب كنصوص غالباً.', 'الأقواس المربعة للوصول إلى القيمة.', 'يمكن تعديل قيمة المفتاح.'],
        'أضف مفتاح city ثم اطبع المدينة والدرجة.',
        'student = {"name": "Ali", "score": 90}\nstudent["city"] = "Taiz"\nprint(student["city"])', ['student', 'print']),
    ], [
      _Project('قائمة المهام', 'مبتدئ', Icons.checklist_rounded,
        'أضف مهاماً جديدة إلى قائمة واعرضها.',
        ['أنشئ قائمة أولية.', 'استقبل مهمة بـ input.', 'أضفها بـ append واطبع العناصر.'],
        'tasks = ["تعلم Python"]\nnew_task = input("مهمة: ")\ntasks.append(new_task)\nfor task in tasks:\n    print(task)'),
      _Project('آلة حاسبة', 'مبتدئ', Icons.calculate_rounded,
        'استقبل رقمين من المستخدم واطبع مجموعهما.',
        ['استقبل الرقمين.', 'حوّلهما إلى float.', 'اطبع ناتج الجمع.'],
        'a = float(input("الأول: "))\nb = float(input("الثاني: "))\nprint(a + b)'),
    ]),
    _Track('Dart', 'اللغة الأساسية لتطبيقات Flutter', Icons.code_rounded, const Color(0xFF54C5F8), [
      _Lesson('d1', 'المتغيرات والأنواع', '10 دقائق', 'مبتدئ',
        'String للنصوص وint للأعداد الصحيحة. يبدأ التنفيذ من main.',
        'void main() {\n  String name = "Bisho";\n  int version = 1;\n  print("\$name IDE v\$version");\n}',
        ['main نقطة البداية.', 'String للنصوص وint للأعداد.', 'علامة \$ تدرج المتغير في النص.'],
        'أضف متغيراً لاسمك واطبعه.',
        'void main() {\n  String name = "Bisho";\n  int version = 1;\n  print(name);\n}', ['void main', 'String']),
      _Lesson('d2', 'الدوال والقوائم', '15 دقيقة', 'مبتدئ',
        'الدالة تنظم الأوامر وتعيد قيمة بـ return. List تحفظ عناصر متعددة.',
        'int add(int a, int b) => a + b;\nvoid main() {\n  final values = [2, 4, 6];\n  print(add(values[0], values[1]));\n}',
        ['add تستقبل رقمين.', '=> تعيد نتيجة التعبير.', 'فهرسة القائمة تبدأ من صفر.'],
        'أنشئ دالة تضرب رقمين وأضف عنصراً للقائمة.',
        'int add(int a, int b) => a + b;\nvoid main() { print(add(2, 3)); }', ['int', 'return']),
      _Lesson('d3', 'الشروط والتكرار', '15 دقيقة', 'مبتدئ',
        'تسمح if باتخاذ قرار، وتكرر for مجموعة تعليمات بعدد مرات محدد.',
        'void main() {\n  final score = 78;\n  if (score >= 50) {\n    print("ناجح");\n  } else {\n    print("حاول مجدداً");\n  }\n}',
        ['if تنفذ عند تحقق الشرط.', 'else تنفذ عند عدم تحققه.', 'استخدم الأقواس لتنظيم الكتل.'],
        'غيّر الدرجة واختبر حالة النجاح والرسوب.',
        'void main() {\n  final score = 78;\n  if (score >= 50) { print("ناجح"); } else { print("راسب"); }\n}', ['if', 'else']),
      _Lesson('d4', 'الكلاسات والكائنات', '20 دقيقة', 'متوسط',
        'class قالب يجمع البيانات والسلوك. ننشئ كائناً من القالب باستخدام constructor.',
        'class Student {\n  final String name;\n  Student(this.name);\n  void introduce() => print("Hello \\$name");\n}\nvoid main() {\n  final student = Student("Ali");\n  student.introduce();\n}',
        ['class يعرّف نوعاً جديداً.', 'constructor يهيئ خصائص الكائن.', 'introduce دالة مرتبطة بالكائن.'],
        'أضف خاصية age ودالة تعرض الاسم والعمر.',
        'class Student {\n  final String name;\n  Student(this.name);\n  void introduce() => print(name);\n}\nvoid main() { Student("Ali").introduce(); }', ['class', 'Student']),
    ], [
      _Project('محول الحرارة', 'مبتدئ', Icons.thermostat_rounded,
        'حوّل الحرارة من Celsius إلى Fahrenheit.',
        ['أنشئ دالة تستقبل double.', 'استخدم C × 9 / 5 + 32.', 'اطبع النتيجة.'],
        'double toFahrenheit(double c) => c * 9 / 5 + 32;\nvoid main() { print(toFahrenheit(25)); }'),
      _Project('متتبع المصروفات', 'متوسط', Icons.account_balance_wallet_rounded,
        'اجمع مصروفات أسبوع واحسب مجموعها.',
        ['أنشئ List<double>.', 'استخدم reduce للجمع.', 'اطبع الناتج.'],
        'void main() {\n  final expenses = <double>[10, 15, 8];\n  final total = expenses.reduce((a, b) => a + b);\n  print(total);\n}'),
    ]),
    _Track('JavaScript', 'لغة الويب والتفاعل مع الصفحات', Icons.code_rounded, const Color(0xFFF7DF1E), [
      _Lesson('j1', 'المتغيرات والطباعة', '10 دقائق', 'مبتدئ',
        'const للقيمة الثابتة وlet للمتغير القابل للتغيير. console.log تعرض النتيجة.',
        'const app = "Bisho";\nlet version = 1;\nconsole.log(app, version);',
        ['const وlet لتعريف المتغيرات.', 'النص يوضع بين اقتباسين.', 'console.log تطبع النتيجة.'],
        'غيّر version إلى 2 وأضف متغيراً لاسم اللغة.',
        'const app = "Bisho";\nlet version = 1;\nconsole.log(app, version);', ['const', 'console.log']),
      _Lesson('j2', 'الدوال والمصفوفات', '15 دقيقة', 'مبتدئ',
        'الدالة تنفذ مهمة عند استدعائها، والمصفوفة تجمع عناصر متعددة.',
        'function greet(name) { return "Hello " + name; }\nconst names = ["Ali", "Sara"];\nnames.push("Noor");\nnames.forEach((n) => console.log(greet(n)));',
        ['function تعرّف دالة.', 'push تضيف عنصراً.', 'forEach تمر على كل عنصر.'],
        'أضف اسماً رابعاً وأنشئ دالة تعرض رسالة ترحيب.',
        'function greet(name) { return "Hello " + name; }\nconsole.log(greet("Ali"));', ['function', 'return']),
      _Lesson('j3', 'الشروط والحلقات', '15 دقيقة', 'مبتدئ',
        'if تختار مسار التنفيذ حسب الشرط، والحلقة for of تمر على عناصر المصفوفة.',
        'const scores = [80, 45, 90];\nfor (const score of scores) {\n  if (score >= 50) {\n    console.log("ناجح", score);\n  }\n}',
        ['for of تمر على كل عنصر.', 'if تختبر الدرجة.', '>= تقارن القيمة بالحد الأدنى.'],
        'اطبع الدرجات الراسبة أيضاً برسالة مختلفة.',
        'const scores = [80, 45, 90];\nfor (const score of scores) {\n  if (score >= 50) console.log("ناجح");\n}', ['for', 'if']),
      _Lesson('j4', 'التعامل مع عناصر الصفحة DOM', '20 دقيقة', 'متوسط',
        'DOM يتيح لـ JavaScript قراءة عناصر HTML وتغييرها والاستجابة للنقرات.',
        'const button = document.querySelector("#hello");\nconst output = document.querySelector("#output");\nbutton?.addEventListener("click", () => {\n  output.textContent = "مرحباً بك!";\n});',
        ['querySelector يختار عنصراً بواسطة CSS selector.', 'addEventListener يستمع لحدث.', 'textContent يغيّر النص الظاهر.'],
        'غيّر الرسالة واجعل الزر يبدّل بين رسالتين.',
        'const output = document.querySelector("#output");\noutput.textContent = "جاهز للتفاعل";', ['querySelector', 'textContent']),
    ], [
      _Project('قائمة تسوق', 'مبتدئ', Icons.shopping_cart_rounded,
        'أضف عناصر إلى قائمة تسوق ثم اعرضها.',
        ['أنشئ مصفوفة items.', 'أضف عنصراً باستخدام push.', 'اعرضها بـ forEach.'],
        'const items = ["قلم", "دفتر"];\nitems.push("كتاب");\nitems.forEach((item) => console.log(item));'),
      _Project('عداد النقرات', 'مبتدئ', Icons.touch_app_rounded,
        'اكتب منطق عداد يزيد واحداً عند كل نقرة.',
        ['ابدأ count بصفر.', 'أنشئ دالة increment.', 'زد القيمة واطبعها.'],
        'let count = 0;\nfunction increment() { count += 1; console.log(count); }\nincrement();'),
    ]),
    _Track('HTML / CSS', 'صمّم صفحات ويب متجاوبة', Icons.web_rounded, const Color(0xFFFF8A65), [
      _Lesson('h1', 'هيكل صفحة HTML', '10 دقائق', 'مبتدئ',
        'HTML تصف بنية الصفحة. العناوين والفقرات عناصر داخل body.',
        '<!doctype html>\n<html lang="ar" dir="rtl">\n<head><meta charset="UTF-8"><title>صفحتي</title></head>\n<body><h1>مرحباً</h1><p>أول صفحة لي</p></body>\n</html>',
        ['doctype يحدد HTML5.', 'head يحتوي بيانات الصفحة.', 'body يحتوي المحتوى الظاهر.'],
        'أضف عنواناً فرعياً ورابطاً إلى صفحة أخرى.',
        '<h1>مرحباً</h1>\n<p>أول صفحة لي</p>', ['<h1>', '<p>']),
      _Lesson('h2', 'CSS والتصميم المتجاوب', '15 دقيقة', 'مبتدئ',
        'CSS تضيف الألوان والمسافات. Media Query تغير التنسيق حسب عرض الشاشة.',
        '.card { color: white; padding: 20px; border-radius: 14px; }\n@media (max-width: 600px) {\n .card { padding: 10px; }\n}',
        ['.card يحدد عناصر class.', 'padding مساحة داخلية.', 'media query تستهدف الشاشات الصغيرة.'],
        'غيّر لون النص والخلفية وأضف تنسيقاً للهاتف.',
        '.card { color: white; padding: 20px; }\n@media (max-width: 600px) { .card { padding: 10px; } }', ['.card', '@media']),
      _Lesson('h3', 'النماذج والعناصر الدلالية', '15 دقيقة', 'مبتدئ',
        'العناصر الدلالية توضح معنى أجزاء الصفحة، والنماذج تجمع مدخلات المستخدم.',
        '<main>\n  <form>\n    <label for="name">اسمك</label>\n    <input id="name" name="name" required>\n    <button type="submit">إرسال</button>\n  </form>\n</main>',
        ['label يصف حقل الإدخال.', 'for يربط الوصف بمعرّف الحقل.', 'required يجعل الإدخال إلزامياً.'],
        'أضف حقلاً للبريد الإلكتروني واجعله مطلوباً.',
        '<form>\n  <label for="email">البريد</label>\n  <input id="email" type="email" required>\n  <button>إرسال</button>\n</form>', ['<form>', '<input>']),
      _Lesson('h4', 'تخطيطات CSS Grid', '20 دقيقة', 'متوسط',
        'CSS Grid تنظم العناصر في صفوف وأعمدة، وتساعد auto-fit على ملاءمة البطاقات للشاشة.',
        '<style>\n.cards {\n  display: grid;\n  grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));\n  gap: 16px;\n}\n</style>\n<div class="cards"><article>الأول</article><article>الثاني</article></div>',
        ['display: grid يفعّل الشبكة.', 'minmax يحدد أصغر وأكبر عرض.', 'auto-fit يوزع الأعمدة حسب المساحة.'],
        'أضف بطاقة ثالثة وغيّر أقل عرض للبطاقة إلى 220px.',
        '<style>\n.cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; }\n</style>', ['display: grid', 'minmax']),
    ], [
      _Project('بطاقة شخصية', 'مبتدئ', Icons.badge_rounded,
        'أنشئ بطاقة باسمك ووصفك ورابط تواصل.',
        ['اكتب هيكل HTML.', 'أنشئ class للبطاقة.', 'نسّق الألوان والمسافات.'],
        '<div class="profile">\n <h1>اسمك هنا</h1>\n <p>مطور ويب مبتدئ</p>\n <a href="#">تواصل معي</a>\n</div>'),
      _Project('قائمة طعام', 'متوسط', Icons.restaurant_menu_rounded,
        'صمم بطاقات تعرض اسم الطبق وسعره.',
        ['أنشئ بطاقة لكل طبق.', 'استخدم CSS Grid.', 'اجعلها متجاوبة للهاتف.'],
        '<section class="menu">\n <article><h2>بيتزا</h2><p>5\$</p></article>\n <article><h2>سلطة</h2><p>3\$</p></article>\n</section>'),
    ]),
  ];
}

class _Track {
  const _Track(this.name, this.description, this.icon, this.color, this.lessons, this.projects);
  final String name, description;
  final IconData icon;
  final Color color;
  final List<_Lesson> lessons;
  final List<_Project> projects;
}
class _Lesson {
  const _Lesson(this.id, this.title, this.duration, this.level, this.explanation,
    this.example, this.points, this.challenge, this.starter, this.required);
  final String id, title, duration, level, explanation, example, challenge, starter;
  final List<String> points, required;
}
class _Project {
  const _Project(this.title, this.level, this.icon, this.description, this.steps, this.starter);
  final String title, level, description, starter;
  final IconData icon;
  final List<String> steps;
}
, multiLine: true);
      for (final match in badBlock.allMatches(code)) {
        final statement = match.group(0)!.trim();
        if (!statement.endsWith(':') && !statement.startsWith('#')) {
          errors.add('قد ينقص النقطتان (:) في نهاية: $statement');
          break;
        }
      }
      if (code.contains('\\t') && code.contains('    ')) errors.add('لا تخلط Tab وأربع مسافات في المسافة البادئة.');
    } else if (track.name == 'SQL') {
      if (RegExp(r'\\bselect\\b', caseSensitive: false).hasMatch(code) &&
          !RegExp(r'\\bfrom\\b', caseSensitive: false).hasMatch(code)) {
        errors.add('استعلام SELECT يحتاج عادةً إلى FROM لتحديد الجدول.');
      }
      if (RegExp(r'\\b(create|insert|update|delete)\\b', caseSensitive: false).hasMatch(code) &&
          !code.contains(';')) errors.add('تأكد من إنهاء تعليمة SQL بالفاصلة المنقوطة ;');
    } else if (track.name == 'HTML / CSS') {
      final tags = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)\\b[^>]*>').allMatches(code);
      final openTags = <String>[];
      const voidTags = {'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr'};
      for (final match in tags) {
        final closing = match.group(1) == '/';
        final tag = match.group(2)!.toLowerCase();
        final raw = match.group(0)!;
        if (voidTags.contains(tag) || raw.endsWith('/>')) continue;
        if (closing) {
          if (openTags.isEmpty || openTags.last != tag) {
            errors.add('وسم الإغلاق </$tag> لا يطابق ترتيب الوسوم المفتوحة.');
            break;
          }
          openTags.removeLast();
        } else {
          openTags.add(tag);
        }
      }
      if (openTags.isNotEmpty) errors.add('تأكد من إغلاق الوسم <${openTags.last}>.');
    }

    for (final word in lesson.required) {
      if (!lower.contains(word.toLowerCase())) {
        errors.add('العنصر المطلوب غير موجود: $word');
      }
    }
    return errors.take(5).toList();
  }

  void verify() {
    final errors = _analyzeCode(editor.text);
    final ok = errors.isEmpty;
    setState(() {
      feedback = ok
          ? 'اجتاز الفحص البنيوي ومتطلبات التمرين. لم يتم تشغيل الكود فعلياً.'
          : errors.map((error) => '• $error').join('\\n');
      if (ok) done.add(lesson.id);
      else done.remove(lesson.id);
      drafts[lesson.id] = editor.text;
    });
    _queueSave();
  }

  @override
  Widget build(BuildContext context) {
    final total = tracks.fold<int>(0, (n, t) => n + t.lessons.length);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF080D19),
        appBar: AppBar(
          backgroundColor: const Color(0xFF101B2D), foregroundColor: Colors.white,
          elevation: 0,
          title: const Row(children: [
            Icon(Icons.school_rounded, color: blue), SizedBox(width: 9),
            Text('أكاديمية Bisho', style: TextStyle(fontWeight: FontWeight.w800)),
          ]),
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          _hero(done.length, total),
          const SizedBox(height: 22),
          _heading('مسارات البرمجة', 'اختر اللغة وابدأ من الأساسيات'),
          const SizedBox(height: 10),
          TextField(controller: searchController, onChanged: (v) => setState(() => search = v),
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search, color: blue), hintText: 'ابحث عن درس في هذا المسار...', hintStyle: const TextStyle(color: muted), filled: true, fillColor: const Color(0xFF111C2E), border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)))),
          const SizedBox(height: 11),
          SizedBox(height: 100, child: ListView.separated(
            scrollDirection: Axis.horizontal, itemCount: tracks.length,
            separatorBuilder: (_, __) => const SizedBox(width: 9),
            itemBuilder: (context, i) {
              final t = tracks[i]; final selected = i == trackIndex;
              return InkWell(
                onTap: () => chooseTrack(i), borderRadius: BorderRadius.circular(15),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160), width: 112,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFF15334A) : const Color(0xFF111C2E),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: selected ? blue : const Color(0xFF26374E)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Icon(t.icon, color: t.color, size: 26),
                      Text(t.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      Text(t.lessons.length.toString() + ' دروس',
                        style: const TextStyle(color: muted, fontSize: 10)),
                    ]),
                ),
              );
            },
          )),
          const SizedBox(height: 21),
          _heading('خطة ${track.name}', track.description),
          const SizedBox(height: 10),
          ...List.generate(track.lessons.length, (i) {
            final item = track.lessons[i];
            if (search.trim().isNotEmpty && !(item.title + ' ' + item.explanation + ' ' + item.challenge).toLowerCase().contains(search.trim().toLowerCase())) return const SizedBox.shrink();
            final selected = i == lessonIndex, completed = done.contains(item.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                onTap: () => chooseLesson(i),
                tileColor: selected ? const Color(0xFF142B40) : const Color(0xFF111C2E),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                  side: BorderSide(color: selected ? blue : const Color(0xFF26374E)),
                ),
                leading: CircleAvatar(
                  backgroundColor: completed ? const Color(0xFF123C32) : const Color(0xFF203149),
                  child: Icon(completed ? Icons.check : Icons.menu_book_rounded,
                    color: completed ? const Color(0xFF4ADE80) : blue, size: 19),
                ),
                title: Text(item.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                subtitle: Text('${item.duration} • ${item.level}',
                  style: const TextStyle(color: muted, fontSize: 11)),
                trailing: const Icon(Icons.chevron_left, color: muted),
              ),
            );
          }),
          const SizedBox(height: 9),
          _lessonNavigation(),
          const SizedBox(height: 9),
          _lessonCard(),
          const SizedBox(height: 14),
          _commonErrorsCard(),
          const SizedBox(height: 14),
          _quizCard(),
          const SizedBox(height: 23),
          _heading('مشاريع صغيرة', 'أفكار عملية مع خطوات وقوالب بداية'),
          const SizedBox(height: 10),
          ...track.projects.map(_projectCard),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF132A27), borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF245247)),
            ),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.lightbulb_outline, color: Color(0xFF4ADE80)), SizedBox(width: 9),
              Expanded(child: Text(
                'نصيحة: اكتب الأمثلة بنفسك، غيّر القيم، جرّب أخطاء مختلفة، ثم نفّذ المشروع دون النظر إلى القالب.',
                style: TextStyle(color: Color(0xFFC5E5D7), fontSize: 12, height: 1.6),
              )),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _hero(int completed, int total) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        colors: [Color(0xFF173B57), Color(0xFF17243B), Color(0xFF211F3D)],
        begin: Alignment.topRight, end: Alignment.bottomLeft,
      ),
      border: Border.all(color: const Color(0xFF31506D)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.auto_awesome, color: Color(0xFFFBBF24), size: 19), SizedBox(width: 7),
        Text('تعلّم بالتدرّج وطبّق بنفسك',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 8),
      const Text('دروس عربية مبسطة وأمثلة مشروحة وتمارين ومشاريع صغيرة لبناء مهارتك خطوة بخطوة.',
        style: TextStyle(color: Color(0xFFC3D2E5), height: 1.6, fontSize: 12)),
      const SizedBox(height: 15),
      ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(
        value: total == 0 ? 0 : completed / total, minHeight: 7,
        backgroundColor: const Color(0xFF34445A), valueColor: const AlwaysStoppedAnimation(blue),
      )),
      const SizedBox(height: 6),
      Text('$completed من $total درس مكتمل', style: const TextStyle(color: Colors.white, fontSize: 11)),
    ]),
  );

  Widget _heading(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(subtitle, style: const TextStyle(color: muted, fontSize: 11)),
    ],
  );

  Widget _lessonNavigation() {
    final hasPrevious = lessonIndex > 0;
    final hasNext = lessonIndex < track.lessons.length - 1;
    return Row(children: [
      Expanded(child: OutlinedButton.icon(onPressed: hasPrevious ? () => chooseLesson(lessonIndex - 1) : null, icon: const Icon(Icons.arrow_forward, size: 17), label: const Text('الدرس السابق'), style: OutlinedButton.styleFrom(foregroundColor: blue))),
      const SizedBox(width: 8),
      Text('${lessonIndex + 1} / ${track.lessons.length}', style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
      const SizedBox(width: 8),
      Expanded(child: FilledButton.icon(onPressed: hasNext ? () => chooseLesson(lessonIndex + 1) : null, icon: const Icon(Icons.arrow_back, size: 17), label: const Text('الدرس التالي'), style: FilledButton.styleFrom(backgroundColor: const Color(0xFF087EAC)))),
    ]);
  }

  Widget _commonErrorsCard() {
    final tips = <String, List<String>>{
      'Python': ['IndentationError: وحّد المسافات البادئة داخل الكتلة.', 'NameError: تحقق من تعريف المتغير وتهجئة اسمه.', 'TypeError: تحقق من توافق الأنواع قبل تنفيذ العملية.'],
      'Dart': ['Expected ;: أضف الفاصلة المنقوطة في نهاية التعليمة.', 'Undefined name: عرّف الاسم أو صحح تهجئته.', 'Type mismatch: استخدم النوع الصحيح أو التحويل المناسب.'],
      'JavaScript': ['ReferenceError: تحقق من تعريف المتغير ونطاقه.', 'TypeError: افحص القيمة قبل استدعاء خصائصها.', 'Unexpected token: راجع الأقواس والفواصل والاقتباسات.'],
      'HTML / CSS': ['عنصر لا يظهر: تحقق من إغلاق الوسوم وصحة المحدد.', 'CSS لا يعمل: افحص اسم class ورابط ملف التنسيق.', 'تداخل العناصر: راجع ترتيب الوسوم وبنية الصفحة.'],
    };
    return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFF211D2B), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFF59415A))), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [Icon(Icons.build_circle_outlined, color: Color(0xFFFBBF24)), SizedBox(width: 8), Text('أخطاء شائعة وكيفية إصلاحها', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))]),
      const SizedBox(height: 8),
      ...(tips[track.name] ?? const <String>['راجع رسالة الخطأ ورقم السطر.', 'تحقق من أسماء المتغيرات والأقواس والفواصل.']).map((tip) => Padding(padding: const EdgeInsets.only(bottom: 5), child: Text('• ' + tip, style: const TextStyle(color: Color(0xFFD6C9DE), fontSize: 12, height: 1.5)))),
    ]));
  }
  Widget _quizCard() {
    final questions = <String, List<Map<String, Object>>>{
      'Python': [
        {'q': 'ما وظيفة print؟', 'o': ['تعريف متغير', 'عرض النتيجة', 'إنشاء حلقة'], 'a': 'عرض النتيجة', 'why': 'print تعرض النصوص والقيم.'},
        {'q': 'أي كلمة تبدأ تعريف دالة؟', 'o': ['def', 'class فقط', 'loop'], 'a': 'def', 'why': 'def تبدأ تعريف الدالة في Python.'},
        {'q': 'ما نوع البيانات الذي يحفظ عدة عناصر مرتبة؟', 'o': ['list', 'int', 'bool'], 'a': 'list', 'why': 'القائمة تحفظ مجموعة عناصر بترتيب.'},
        {'q': 'أي كلمة تختبر شرطاً؟', 'o': ['if', 'print', 'input'], 'a': 'if', 'why': 'if تنفذ كتلة عند تحقق الشرط.'},
      ],
      'Dart': [
        {'q': 'من أين يبدأ تنفيذ Dart؟', 'o': ['start()', 'main()', 'run()'], 'a': 'main()', 'why': 'main هي نقطة بداية التنفيذ.'},
        {'q': 'أي نوع يخزن نصاً؟', 'o': ['String', 'int', 'double'], 'a': 'String', 'why': 'String يمثل النصوص.'},
        {'q': 'ما الذي تعيده الدالة؟', 'o': ['return', 'import', 'void فقط'], 'a': 'return', 'why': 'return تعيد قيمة من الدالة.'},
        {'q': 'ما الكلمة المستخدمة لتعريف قالب كائن؟', 'o': ['class', 'for', 'switch'], 'a': 'class', 'why': 'class يعرّف نوعاً وكائناً.'},
      ],
      'JavaScript': [
        {'q': 'أي كلمة تعرّف قيمة لا يعاد إسنادها؟', 'o': ['const', 'let', 'while'], 'a': 'const', 'why': 'const تمنع إعادة إسناد المتغير.'},
        {'q': 'أي دالة تطبع في console؟', 'o': ['console.log', 'print', 'echo'], 'a': 'console.log', 'why': 'console.log تعرض القيم في وحدة التحكم.'},
        {'q': 'ما الذي يضيف عنصراً إلى المصفوفة؟', 'o': ['push', 'pop فقط', 'join'], 'a': 'push', 'why': 'push تضيف عنصراً في نهاية المصفوفة.'},
        {'q': 'أي واجهة تستهدف عناصر الصفحة؟', 'o': ['DOM', 'SQL', 'JVM'], 'a': 'DOM', 'why': 'DOM يمثل بنية مستند HTML.'},
      ],
      'HTML / CSS': [
        {'q': 'ما وظيفة HTML؟', 'o': ['بنية الصفحة', 'تنسيق الألوان', 'قاعدة البيانات'], 'a': 'بنية الصفحة', 'why': 'HTML يحدد بنية ومحتوى الصفحة.'},
        {'q': 'ما وظيفة CSS؟', 'o': ['تنسيق الصفحة', 'تخزين البيانات', 'تشغيل الخادم'], 'a': 'تنسيق الصفحة', 'why': 'CSS تتحكم في مظهر الصفحة.'},
        {'q': 'أي وسم ينشئ حقلاً للإدخال؟', 'o': ['input', 'footer', 'title'], 'a': 'input', 'why': 'input ينشئ عنصر إدخال.'},
        {'q': 'أي خاصية تفعّل CSS Grid؟', 'o': ['display: grid', 'position: fixed', 'float: left'], 'a': 'display: grid', 'why': 'display: grid يحول الحاوية إلى شبكة.'},
      ],
      'Flutter': [
        {'q': 'ما الوحدة الأساسية لبناء واجهة Flutter؟', 'o': ['Widget', 'Activity', 'Servlet'], 'a': 'Widget', 'why': 'واجهة Flutter تتكون من Widgets.'},
        {'q': 'ما وظيفة Scaffold؟', 'o': ['هيكل الشاشة', 'تخزين SQL', 'إدارة الشبكة'], 'a': 'هيكل الشاشة', 'why': 'Scaffold يوفر هيكل صفحة Material.'},
      ],
      'SQL': [
        {'q': 'أي أمر ينشئ جدولاً؟', 'o': ['CREATE TABLE', 'SELECT', 'UPDATE'], 'a': 'CREATE TABLE', 'why': 'CREATE TABLE ينشئ جدولاً جديداً.'},
        {'q': 'أي أمر يقرأ البيانات؟', 'o': ['SELECT', 'DELETE', 'DROP'], 'a': 'SELECT', 'why': 'SELECT يسترجع البيانات من الجداول.'},
      ],
    };
    final trackQuestions = questions[track.name]!;
    final q = trackQuestions[lessonIndex % trackQuestions.length];
    final options = q['o'] as List<String>;
    final answer = q['a'] as String;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: const Color(0xFF101B2D), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFF2A405A))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [Icon(Icons.quiz_outlined, color: blue), SizedBox(width: 8), Text('اختبار هذا الدرس', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15))]),
        const SizedBox(height: 10),
        Text(q['q'] as String, style: const TextStyle(color: Color(0xFFC7D4E5), fontSize: 13)),
        const SizedBox(height: 8),
        ...options.map((option) => Padding(padding: const EdgeInsets.only(bottom: 6), child: InkWell(
          onTap: quizAnswered ? null : () => setState(() { selectedQuiz = option; quizAnswered = true; }),
          borderRadius: BorderRadius.circular(10),
          child: Container(width: double.infinity, padding: const EdgeInsets.all(11), decoration: BoxDecoration(
            color: selectedQuiz == option ? (option == answer ? const Color(0xFF123C32) : const Color(0xFF49252B)) : const Color(0xFF080D19),
            borderRadius: BorderRadius.circular(10), border: Border.all(color: selectedQuiz == option ? (option == answer ? const Color(0xFF4ADE80) : const Color(0xFFF87171)) : const Color(0xFF26374E))),
            child: Text(option, style: const TextStyle(color: Colors.white, fontSize: 12)),
          ),
        ))),
        if (quizAnswered) Padding(padding: const EdgeInsets.only(top: 5), child: Text(
          selectedQuiz == answer ? 'إجابة صحيحة! ${q['why']}' : 'إجابة غير صحيحة. الإجابة: $answer. ${q['why']}',
          style: TextStyle(color: selectedQuiz == answer ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24), fontSize: 12, height: 1.6))),
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => setState(() { selectedQuiz = null; quizAnswered = false; }),
          icon: const Icon(Icons.refresh, size: 17), label: const Text('إعادة الاختبار'), style: TextButton.styleFrom(foregroundColor: blue))),
      ]),
    );
  }
  Widget _lessonCard() => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: const Color(0xFF101B2D), borderRadius: BorderRadius.circular(17),
      border: Border.all(color: const Color(0xFF2A405A)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.menu_book_rounded, color: blue), const SizedBox(width: 8),
        Expanded(child: Text(lesson.title, style: const TextStyle(
          color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16))),
        Text(lesson.level, style: const TextStyle(color: blue, fontSize: 10)),
      ]),
      const SizedBox(height: 10),
      Text(lesson.explanation, style: const TextStyle(color: Color(0xFFC7D4E5), height: 1.8, fontSize: 13)),
      const SizedBox(height: 13),
      const Text('مثال عملي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const SizedBox(height: 7),
      Container(
        width: double.infinity, padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF080D19), borderRadius: BorderRadius.circular(11),
          border: Border.all(color: const Color(0xFF26374E)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Align(alignment: Alignment.centerLeft, child: IconButton(
            onPressed: () => copy(lesson.example), tooltip: 'نسخ المثال',
            icon: const Icon(Icons.copy_rounded, color: blue, size: 18),
          )),
          SelectableText(lesson.example, textDirection: TextDirection.ltr,
            style: const TextStyle(color: Color(0xFFB8E4FF), fontFamily: 'monospace', fontSize: 12, height: 1.6)),
        ]),
      ),
      const SizedBox(height: 11),
      const Text('الشرح خطوة بخطوة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const SizedBox(height: 5),
      ...lesson.points.map((p) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('• ', style: TextStyle(color: blue)),
          Expanded(child: Text(p, style: const TextStyle(color: muted, fontSize: 12, height: 1.5))),
        ]),
      )),
      const Divider(color: Color(0xFF26374E), height: 24),
      const Text('تحدّيك العملي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      const SizedBox(height: 5),
      Text(lesson.challenge, style: const TextStyle(color: muted, fontSize: 12, height: 1.6)),
      const SizedBox(height: 9),
      TextField(
        controller: editor, onChanged: (_) => _queueSave(), minLines: 4, maxLines: 8, textDirection: TextDirection.ltr,
        style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12),
        decoration: InputDecoration(
          filled: true, fillColor: const Color(0xFF080D19), hintText: 'عدّل الكود هنا...',
          hintStyle: const TextStyle(color: muted),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF2A405A))),
        ),
      ),
      const SizedBox(height: 9),
      Row(children: [
        Expanded(child: FilledButton.icon(
          onPressed: verify, icon: const Icon(Icons.fact_check_rounded, size: 18),
          label: const Text('تحقق من التمرين'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF087EAC), foregroundColor: Colors.white),
        )),
        IconButton(
          onPressed: () => setState(() { editor.text = lesson.starter; feedback = ''; }),
          tooltip: 'إعادة المثال', icon: const Icon(Icons.refresh, color: blue),
        ),
      ]),
      if (feedback.isNotEmpty) Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(feedback, style: TextStyle(
          color: feedback.startsWith('أحسنت') ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24),
          fontSize: 12, height: 1.5)),
      ),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: () => _openInEditor(editor.text, lesson.title),
          icon: const Icon(Icons.open_in_new_rounded, size: 17),
          label: const Text('فتح في محرر Bisho'),
          style: OutlinedButton.styleFrom(foregroundColor: blue),
        )),
        IconButton(
          onPressed: () { setState(() => done.add(lesson.id)); _queueSave(); },
          tooltip: 'تحديد الدرس كمكتمل',
          icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80)),
        ),
      ]),
    ]),
  );

  Widget _projectCard(_Project p) => Container(
    margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xFF111C2E), borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFF26374E)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(p.icon, color: blue, size: 25), const SizedBox(width: 9),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          Text(p.level, style: const TextStyle(color: muted, fontSize: 10)),
        ])),
        IconButton(onPressed: () => copy(p.starter), tooltip: 'نسخ قالب المشروع',
          icon: const Icon(Icons.copy_rounded, color: blue, size: 18)),
      ]),
      const SizedBox(height: 7),
      Text(p.description, style: const TextStyle(color: Color(0xFFC3D2E5), fontSize: 12, height: 1.6)),
      const SizedBox(height: 7),
      const Text('خطوات التنفيذ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
      const SizedBox(height: 4),
      ...p.steps.asMap().entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text('${e.key}. ${e.value}',
          style: const TextStyle(color: muted, fontSize: 11, height: 1.5)),
      )),
      Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
        onPressed: () => _openInEditor(p.starter, p.title), icon: const Icon(Icons.code_rounded, size: 17),
        label: const Text('فتح المشروع في المحرر'),
        style: OutlinedButton.styleFrom(foregroundColor: blue, side: const BorderSide(color: Color(0xFF31506D))),
      )),
    ]),
  );

  static List<_Track> _tracks() => [
    _Track('Flutter', 'ابنِ واجهات تطبيقات الهاتف', Icons.phone_android_rounded, const Color(0xFF54C5F8), [
      _Lesson('f1', 'بنية تطبيق Flutter', '15 دقيقة', 'مبتدئ',
        'Flutter يبني الواجهات من Widgets. تبدأ نقطة التنفيذ من main ويعرض runApp عنصر الواجهة الجذر.',
        "import 'package:flutter/material.dart';\nvoid main() => runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('مرحباً')))));",
        ['main نقطة البداية.', 'runApp تعرض Widget الجذر.', 'Scaffold يوفر هيكل الشاشة.'],
        'غيّر النص وأضف AppBar بعنوان الأكاديمية.',
        "import 'package:flutter/material.dart';\nvoid main() => runApp(const MaterialApp(home: Scaffold(appBar: AppBar(title: Text('أكاديمي')), body: Center(child: Text('مرحباً')))));",
        ['runApp', 'Scaffold']),
      _Lesson('f2', 'الحالة والتفاعل', '20 دقيقة', 'متوسط',
        'StatefulWidget مناسب للواجهة المتغيرة. استخدم setState لإعادة بناء الواجهة بعد تعديل الحالة.',
        'int count = 0;\nsetState(() { count++; });',
        ['StatefulWidget يحتفظ بحالة قابلة للتغيير.', 'setState يطلب إعادة بناء الواجهة.', 'تحقق من mounted قبل تحديث الحالة بعد عمليات غير متزامنة.'],
        'أضف زر إنقاص ولا تسمح للعداد بالنزول تحت الصفر.',
        'setState(() { if (count > 0) count--; });',
        ['setState', 'count']),
    ], [
      _Project('عداد Flutter', 'مبتدئ', Icons.add_circle_outline, 'واجهة عداد مع زيادة وإنقاص وإعادة ضبط.', ['أنشئ StatefulWidget.', 'أضف متغير count.', 'اربط الأزرار بتحديث الحالة.'], 'int count = 0;\nsetState(() => count++);'),
      _Project('بطاقة شخصية', 'متوسط', Icons.account_circle_outlined, 'بطاقة تعرض صورة واسم ووصفاً وزر تواصل.', ['استخدم Card وColumn.', 'رتب العناصر بـ CircleAvatar.', 'أضف زر تفاعل.'], "Card(child: ListTile(leading: CircleAvatar(child: Icon(Icons.person)), title: Text('المتعلم')));"),
    ]),
    _Track('SQL', 'استعلم عن قواعد البيانات ونظّمها', Icons.storage_rounded, const Color(0xFF4ADE80), [
      _Lesson('s1', 'إنشاء الجداول وإضافة البيانات', '15 دقيقة', 'مبتدئ',
        'CREATE TABLE ينشئ جدولاً بأعمدة وأنواع محددة، وINSERT INTO يضيف صفوفاً جديدة.',
        "CREATE TABLE students (id INTEGER PRIMARY KEY, name TEXT, score INTEGER);\nINSERT INTO students (name, score) VALUES ('Ali', 90);",
        ['PRIMARY KEY يميز كل صف.', 'TEXT يخزن النصوص.', 'INSERT INTO يضيف سجلاً.'],
        'أضف عمود المدينة وأدخل طالباً جديداً.',
        "CREATE TABLE students (id INTEGER PRIMARY KEY, name TEXT, city TEXT);\nINSERT INTO students (name, city) VALUES ('Ali', 'Taiz');",
        ['CREATE TABLE', 'INSERT INTO']),
      _Lesson('s2', 'الاستعلام والتصفية والترتيب', '20 دقيقة', 'متوسط',
        'SELECT يقرأ البيانات، وWHERE يرشح الصفوف، وORDER BY يرتب النتائج.',
        'SELECT name, score FROM students WHERE score >= 50 ORDER BY score DESC;',
        ['حدد الأعمدة بعد SELECT.', 'WHERE يحدد شرط التصفية.', 'DESC يرتب تنازلياً.'],
        'اعرض الطلاب الناجحين من أعلى درجة إلى أدناها.',
        'SELECT name, score FROM students WHERE score >= 50 ORDER BY score DESC;',
        ['SELECT', 'WHERE']),
    ], [
      _Project('قاعدة درجات', 'مبتدئ', Icons.school_outlined, 'أنشئ جدول طلاب واستخرج الناجحين.', ['أنشئ جدول students.', 'أدخل ثلاثة طلاب.', 'استعلم عن الدرجات الناجحة.'], 'SELECT name, score FROM students WHERE score >= 50;'),
      _Project('متجر مصغر', 'متوسط', Icons.storefront_outlined, 'أنشئ جدول منتجات واستخرج المتاح منها.', ['أنشئ جدول products.', 'أضف الاسم والسعر والكمية.', 'استخدم WHERE وORDER BY.'], 'SELECT name, price FROM products WHERE quantity > 0 ORDER BY price;'),
    ]),
    _Track('Python', 'ابدأ البرمجة بأسلوب بسيط', Icons.terminal_rounded, const Color(0xFFFFD166), [
      _Lesson('p1', 'المتغيرات والطباعة', '10 دقائق', 'مبتدئ',
        'المتغير يخزن قيمة باسم واضح. print تعرض النصوص والأرقام.',
        'name = "Ali"\nage = 20\nprint("Hello", name)\nprint(age)',
        ['name يخزن نصاً وage يخزن عدداً.', 'علامات الاقتباس تحيط بالنص.', 'print تعرض النتيجة.'],
        'غيّر الاسم والعمر وأضف سطراً يطبع مدينتك.',
        'name = "Ali"\nage = 20\nprint(name)\nprint(age)', ['print', 'name']),
      _Lesson('p2', 'الشروط والحلقات', '15 دقيقة', 'مبتدئ',
        'if تختبر شرطاً، وfor تكرر الأوامر على عناصر القائمة.',
        'score = 85\nif score >= 50:\n    print("ناجح")\nelse:\n    print("راسب")\nfor n in [1, 2, 3]:\n    print(n)',
        ['>= تعني أكبر من أو يساوي.', 'else للحالة البديلة.', 'for تمر على عناصر القائمة.'],
        'أضف شرطاً لدرجة 90 واجعل الحلقة تطبع أربعة أرقام.',
        'score = 85\nif score >= 50:\n    print("ناجح")\nelse:\n    print("راسب")', ['if', 'else']),
      _Lesson('p3', 'الدوال وإعادة الاستخدام', '15 دقيقة', 'مبتدئ',
        'الدالة تجمع أوامر في اسم واحد. المعاملات تستقبل البيانات وreturn تعيد النتيجة.',
        'def greet(name):\n    return f"Hello, {name}!"\n\nmessage = greet("Ali")\nprint(message)',
        ['def تبدأ تعريف الدالة.', 'name معامل تستقبله الدالة.', 'return تعيد القيمة إلى مكان الاستدعاء.'],
        'أنشئ دالة تجمع رقمين وتعيد الناتج.',
        'def add(a, b):\n    return a + b\n\nprint(add(3, 4))', ['def', 'return']),
      _Lesson('p4', 'القوائم والقواميس', '20 دقيقة', 'متوسط',
        'القائمة List تحفظ عناصر مرتبة، والقاموس Dictionary يربط كل مفتاح بقيمة.',
        'student = {"name": "Ali", "score": 90}\nprint(student["name"])\nstudent["score"] = 95\nprint(student["score"])',
        ['المفاتيح تكتب كنصوص غالباً.', 'الأقواس المربعة للوصول إلى القيمة.', 'يمكن تعديل قيمة المفتاح.'],
        'أضف مفتاح city ثم اطبع المدينة والدرجة.',
        'student = {"name": "Ali", "score": 90}\nstudent["city"] = "Taiz"\nprint(student["city"])', ['student', 'print']),
    ], [
      _Project('قائمة المهام', 'مبتدئ', Icons.checklist_rounded,
        'أضف مهاماً جديدة إلى قائمة واعرضها.',
        ['أنشئ قائمة أولية.', 'استقبل مهمة بـ input.', 'أضفها بـ append واطبع العناصر.'],
        'tasks = ["تعلم Python"]\nnew_task = input("مهمة: ")\ntasks.append(new_task)\nfor task in tasks:\n    print(task)'),
      _Project('آلة حاسبة', 'مبتدئ', Icons.calculate_rounded,
        'استقبل رقمين من المستخدم واطبع مجموعهما.',
        ['استقبل الرقمين.', 'حوّلهما إلى float.', 'اطبع ناتج الجمع.'],
        'a = float(input("الأول: "))\nb = float(input("الثاني: "))\nprint(a + b)'),
    ]),
    _Track('Dart', 'اللغة الأساسية لتطبيقات Flutter', Icons.code_rounded, const Color(0xFF54C5F8), [
      _Lesson('d1', 'المتغيرات والأنواع', '10 دقائق', 'مبتدئ',
        'String للنصوص وint للأعداد الصحيحة. يبدأ التنفيذ من main.',
        'void main() {\n  String name = "Bisho";\n  int version = 1;\n  print("\$name IDE v\$version");\n}',
        ['main نقطة البداية.', 'String للنصوص وint للأعداد.', 'علامة \$ تدرج المتغير في النص.'],
        'أضف متغيراً لاسمك واطبعه.',
        'void main() {\n  String name = "Bisho";\n  int version = 1;\n  print(name);\n}', ['void main', 'String']),
      _Lesson('d2', 'الدوال والقوائم', '15 دقيقة', 'مبتدئ',
        'الدالة تنظم الأوامر وتعيد قيمة بـ return. List تحفظ عناصر متعددة.',
        'int add(int a, int b) => a + b;\nvoid main() {\n  final values = [2, 4, 6];\n  print(add(values[0], values[1]));\n}',
        ['add تستقبل رقمين.', '=> تعيد نتيجة التعبير.', 'فهرسة القائمة تبدأ من صفر.'],
        'أنشئ دالة تضرب رقمين وأضف عنصراً للقائمة.',
        'int add(int a, int b) => a + b;\nvoid main() { print(add(2, 3)); }', ['int', 'return']),
      _Lesson('d3', 'الشروط والتكرار', '15 دقيقة', 'مبتدئ',
        'تسمح if باتخاذ قرار، وتكرر for مجموعة تعليمات بعدد مرات محدد.',
        'void main() {\n  final score = 78;\n  if (score >= 50) {\n    print("ناجح");\n  } else {\n    print("حاول مجدداً");\n  }\n}',
        ['if تنفذ عند تحقق الشرط.', 'else تنفذ عند عدم تحققه.', 'استخدم الأقواس لتنظيم الكتل.'],
        'غيّر الدرجة واختبر حالة النجاح والرسوب.',
        'void main() {\n  final score = 78;\n  if (score >= 50) { print("ناجح"); } else { print("راسب"); }\n}', ['if', 'else']),
      _Lesson('d4', 'الكلاسات والكائنات', '20 دقيقة', 'متوسط',
        'class قالب يجمع البيانات والسلوك. ننشئ كائناً من القالب باستخدام constructor.',
        'class Student {\n  final String name;\n  Student(this.name);\n  void introduce() => print("Hello \\$name");\n}\nvoid main() {\n  final student = Student("Ali");\n  student.introduce();\n}',
        ['class يعرّف نوعاً جديداً.', 'constructor يهيئ خصائص الكائن.', 'introduce دالة مرتبطة بالكائن.'],
        'أضف خاصية age ودالة تعرض الاسم والعمر.',
        'class Student {\n  final String name;\n  Student(this.name);\n  void introduce() => print(name);\n}\nvoid main() { Student("Ali").introduce(); }', ['class', 'Student']),
    ], [
      _Project('محول الحرارة', 'مبتدئ', Icons.thermostat_rounded,
        'حوّل الحرارة من Celsius إلى Fahrenheit.',
        ['أنشئ دالة تستقبل double.', 'استخدم C × 9 / 5 + 32.', 'اطبع النتيجة.'],
        'double toFahrenheit(double c) => c * 9 / 5 + 32;\nvoid main() { print(toFahrenheit(25)); }'),
      _Project('متتبع المصروفات', 'متوسط', Icons.account_balance_wallet_rounded,
        'اجمع مصروفات أسبوع واحسب مجموعها.',
        ['أنشئ List<double>.', 'استخدم reduce للجمع.', 'اطبع الناتج.'],
        'void main() {\n  final expenses = <double>[10, 15, 8];\n  final total = expenses.reduce((a, b) => a + b);\n  print(total);\n}'),
    ]),
    _Track('JavaScript', 'لغة الويب والتفاعل مع الصفحات', Icons.code_rounded, const Color(0xFFF7DF1E), [
      _Lesson('j1', 'المتغيرات والطباعة', '10 دقائق', 'مبتدئ',
        'const للقيمة الثابتة وlet للمتغير القابل للتغيير. console.log تعرض النتيجة.',
        'const app = "Bisho";\nlet version = 1;\nconsole.log(app, version);',
        ['const وlet لتعريف المتغيرات.', 'النص يوضع بين اقتباسين.', 'console.log تطبع النتيجة.'],
        'غيّر version إلى 2 وأضف متغيراً لاسم اللغة.',
        'const app = "Bisho";\nlet version = 1;\nconsole.log(app, version);', ['const', 'console.log']),
      _Lesson('j2', 'الدوال والمصفوفات', '15 دقيقة', 'مبتدئ',
        'الدالة تنفذ مهمة عند استدعائها، والمصفوفة تجمع عناصر متعددة.',
        'function greet(name) { return "Hello " + name; }\nconst names = ["Ali", "Sara"];\nnames.push("Noor");\nnames.forEach((n) => console.log(greet(n)));',
        ['function تعرّف دالة.', 'push تضيف عنصراً.', 'forEach تمر على كل عنصر.'],
        'أضف اسماً رابعاً وأنشئ دالة تعرض رسالة ترحيب.',
        'function greet(name) { return "Hello " + name; }\nconsole.log(greet("Ali"));', ['function', 'return']),
      _Lesson('j3', 'الشروط والحلقات', '15 دقيقة', 'مبتدئ',
        'if تختار مسار التنفيذ حسب الشرط، والحلقة for of تمر على عناصر المصفوفة.',
        'const scores = [80, 45, 90];\nfor (const score of scores) {\n  if (score >= 50) {\n    console.log("ناجح", score);\n  }\n}',
        ['for of تمر على كل عنصر.', 'if تختبر الدرجة.', '>= تقارن القيمة بالحد الأدنى.'],
        'اطبع الدرجات الراسبة أيضاً برسالة مختلفة.',
        'const scores = [80, 45, 90];\nfor (const score of scores) {\n  if (score >= 50) console.log("ناجح");\n}', ['for', 'if']),
      _Lesson('j4', 'التعامل مع عناصر الصفحة DOM', '20 دقيقة', 'متوسط',
        'DOM يتيح لـ JavaScript قراءة عناصر HTML وتغييرها والاستجابة للنقرات.',
        'const button = document.querySelector("#hello");\nconst output = document.querySelector("#output");\nbutton?.addEventListener("click", () => {\n  output.textContent = "مرحباً بك!";\n});',
        ['querySelector يختار عنصراً بواسطة CSS selector.', 'addEventListener يستمع لحدث.', 'textContent يغيّر النص الظاهر.'],
        'غيّر الرسالة واجعل الزر يبدّل بين رسالتين.',
        'const output = document.querySelector("#output");\noutput.textContent = "جاهز للتفاعل";', ['querySelector', 'textContent']),
    ], [
      _Project('قائمة تسوق', 'مبتدئ', Icons.shopping_cart_rounded,
        'أضف عناصر إلى قائمة تسوق ثم اعرضها.',
        ['أنشئ مصفوفة items.', 'أضف عنصراً باستخدام push.', 'اعرضها بـ forEach.'],
        'const items = ["قلم", "دفتر"];\nitems.push("كتاب");\nitems.forEach((item) => console.log(item));'),
      _Project('عداد النقرات', 'مبتدئ', Icons.touch_app_rounded,
        'اكتب منطق عداد يزيد واحداً عند كل نقرة.',
        ['ابدأ count بصفر.', 'أنشئ دالة increment.', 'زد القيمة واطبعها.'],
        'let count = 0;\nfunction increment() { count += 1; console.log(count); }\nincrement();'),
    ]),
    _Track('HTML / CSS', 'صمّم صفحات ويب متجاوبة', Icons.web_rounded, const Color(0xFFFF8A65), [
      _Lesson('h1', 'هيكل صفحة HTML', '10 دقائق', 'مبتدئ',
        'HTML تصف بنية الصفحة. العناوين والفقرات عناصر داخل body.',
        '<!doctype html>\n<html lang="ar" dir="rtl">\n<head><meta charset="UTF-8"><title>صفحتي</title></head>\n<body><h1>مرحباً</h1><p>أول صفحة لي</p></body>\n</html>',
        ['doctype يحدد HTML5.', 'head يحتوي بيانات الصفحة.', 'body يحتوي المحتوى الظاهر.'],
        'أضف عنواناً فرعياً ورابطاً إلى صفحة أخرى.',
        '<h1>مرحباً</h1>\n<p>أول صفحة لي</p>', ['<h1>', '<p>']),
      _Lesson('h2', 'CSS والتصميم المتجاوب', '15 دقيقة', 'مبتدئ',
        'CSS تضيف الألوان والمسافات. Media Query تغير التنسيق حسب عرض الشاشة.',
        '.card { color: white; padding: 20px; border-radius: 14px; }\n@media (max-width: 600px) {\n .card { padding: 10px; }\n}',
        ['.card يحدد عناصر class.', 'padding مساحة داخلية.', 'media query تستهدف الشاشات الصغيرة.'],
        'غيّر لون النص والخلفية وأضف تنسيقاً للهاتف.',
        '.card { color: white; padding: 20px; }\n@media (max-width: 600px) { .card { padding: 10px; } }', ['.card', '@media']),
      _Lesson('h3', 'النماذج والعناصر الدلالية', '15 دقيقة', 'مبتدئ',
        'العناصر الدلالية توضح معنى أجزاء الصفحة، والنماذج تجمع مدخلات المستخدم.',
        '<main>\n  <form>\n    <label for="name">اسمك</label>\n    <input id="name" name="name" required>\n    <button type="submit">إرسال</button>\n  </form>\n</main>',
        ['label يصف حقل الإدخال.', 'for يربط الوصف بمعرّف الحقل.', 'required يجعل الإدخال إلزامياً.'],
        'أضف حقلاً للبريد الإلكتروني واجعله مطلوباً.',
        '<form>\n  <label for="email">البريد</label>\n  <input id="email" type="email" required>\n  <button>إرسال</button>\n</form>', ['<form>', '<input>']),
      _Lesson('h4', 'تخطيطات CSS Grid', '20 دقيقة', 'متوسط',
        'CSS Grid تنظم العناصر في صفوف وأعمدة، وتساعد auto-fit على ملاءمة البطاقات للشاشة.',
        '<style>\n.cards {\n  display: grid;\n  grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));\n  gap: 16px;\n}\n</style>\n<div class="cards"><article>الأول</article><article>الثاني</article></div>',
        ['display: grid يفعّل الشبكة.', 'minmax يحدد أصغر وأكبر عرض.', 'auto-fit يوزع الأعمدة حسب المساحة.'],
        'أضف بطاقة ثالثة وغيّر أقل عرض للبطاقة إلى 220px.',
        '<style>\n.cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; }\n</style>', ['display: grid', 'minmax']),
    ], [
      _Project('بطاقة شخصية', 'مبتدئ', Icons.badge_rounded,
        'أنشئ بطاقة باسمك ووصفك ورابط تواصل.',
        ['اكتب هيكل HTML.', 'أنشئ class للبطاقة.', 'نسّق الألوان والمسافات.'],
        '<div class="profile">\n <h1>اسمك هنا</h1>\n <p>مطور ويب مبتدئ</p>\n <a href="#">تواصل معي</a>\n</div>'),
      _Project('قائمة طعام', 'متوسط', Icons.restaurant_menu_rounded,
        'صمم بطاقات تعرض اسم الطبق وسعره.',
        ['أنشئ بطاقة لكل طبق.', 'استخدم CSS Grid.', 'اجعلها متجاوبة للهاتف.'],
        '<section class="menu">\n <article><h2>بيتزا</h2><p>5\$</p></article>\n <article><h2>سلطة</h2><p>3\$</p></article>\n</section>'),
    ]),
  ];
}

class _Track {
  const _Track(this.name, this.description, this.icon, this.color, this.lessons, this.projects);
  final String name, description;
  final IconData icon;
  final Color color;
  final List<_Lesson> lessons;
  final List<_Project> projects;
}
class _Lesson {
  const _Lesson(this.id, this.title, this.duration, this.level, this.explanation,
    this.example, this.points, this.challenge, this.starter, this.required);
  final String id, title, duration, level, explanation, example, challenge, starter;
  final List<String> points, required;
}
class _Project {
  const _Project(this.title, this.level, this.icon, this.description, this.steps, this.starter);
  final String title, level, description, starter;
  final IconData icon;
  final List<String> steps;
}
