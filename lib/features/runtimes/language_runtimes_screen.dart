import 'package:flutter/material.dart';

import '../../core/services/language_runtime_catalog.dart';

/// Management entry point for optional language runtimes.
///
/// Download actions intentionally remain unavailable until a signed-off,
/// immutable ARM64 package and independently published digest are available.
class LanguageRuntimesScreen extends StatelessWidget {
  const LanguageRuntimesScreen({super.key});

  static const _background = Color(0xFF08111F);
  static const _cyan = Color(0xFF38BDF8);

  @override
  Widget build(BuildContext context) {
    final runtimes = LanguageRuntimeCatalog.runtimes;
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        title: const Text('مترجمات ومحركات اللغات'),
        backgroundColor: const Color(0xFF101B2D),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                colors: [Color(0xFF123B70), Color(0xFF10243D)],
              ),
              border: Border.all(color: const Color(0xFF245887)),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.memory_rounded, color: _cyan, size: 28),
                  SizedBox(width: 10),
                  Expanded(child: Text('مركز المترجمات وبيئات التشغيل',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                ]),
                SizedBox(height: 9),
                Text(
                  'نزّل المحركات التي تحتاجها فقط. بعد تثبيتها ستعمل محلياً دون إنترنت، '
                  'مع إمكانية تحديثها أو حذفها وإدارة مساحة التخزين.',
                  style: TextStyle(color: Color(0xFFB8C9DC), height: 1.5, fontSize: 12),
                ),
                SizedBox(height: 10),
                Text(
                  'هذه المحركات مستقلة تماماً عن محرك Linux/PRoot وFlutter الحالي.',
                  style: TextStyle(color: Color(0xFF7DD3FC), fontSize: 11,
                    fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(children: [
            const Expanded(child: Text('المحركات المتاحة للتجهيز',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
            Text('${runtimes.length} محركات',
              style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ]),
          const SizedBox(height: 8),
          for (final runtime in runtimes)
            Card(
              color: const Color(0xFF111E30),
              margin: const EdgeInsets.only(bottom: 9),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFF263B54)),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                leading: Container(
                  width: 42, height: 42,
                  decoration: BoxDecoration(
                    color: _cyan.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.code_rounded, color: _cyan),
                ),
                title: Text(runtime.name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(runtime.description,
                        style: const TextStyle(fontSize: 11, color: Colors.white60)),
                      const SizedBox(height: 5),
                      Text('الحجم المتوقع: ${runtime.estimatedSize}',
                        style: const TextStyle(fontSize: 10, color: _cyan)),
                    ],
                  ),
                ),
                trailing: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.hourglass_top_rounded, color: Color(0xFFFBBF24), size: 19),
                    SizedBox(height: 3),
                    Text('قيد التجهيز',
                      style: TextStyle(fontSize: 9, color: Color(0xFFFBBF24))),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFF2A2414),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF725B25)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.verified_user_outlined, color: Color(0xFFFBBF24), size: 20),
                SizedBox(width: 9),
                Expanded(child: Text(
                  'التنزيل غير مفعّل لهذه الحزم بعد. لن يظهر زر تنزيل حتى تتوفر '
                  'حزمة Android ARM64 حقيقية مع رابط HTTPS ثابت وبصمة SHA-256 '
                  'وتحقق من الترخيص واختبار تشغيل فعلي.',
                  style: TextStyle(fontSize: 11, height: 1.5, color: Color(0xFFE8D8A8)),
                )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
