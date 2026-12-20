import 'project_template_marketplace.dart';

/// Built-in starter projects are bundled as source text and never require
/// network access or remote image URLs to be usable.
const bundledProjectTemplates = <ProjectTemplate>[
  ProjectTemplate(
    id: 'flutter-landing-offline',
    title: 'صفحة تعريفية',
    description: 'مشروع Flutter بسيط بواجهة تعريفية قابلة للتخصيص.',
    category: 'starter',
    version: 1,
    tags: ['flutter', 'landing', 'offline'],
    files: {
      'pubspec.yaml': '''
name: landing_starter
description: Bisho IDE offline landing starter
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''',
      'lib/main.dart': r'''
import 'package:flutter/material.dart';

void main() => runApp(const StarterApp());

class StarterApp extends StatelessWidget {
  const StarterApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
    home: Scaffold(
      appBar: AppBar(title: const Text('مشروعي الجديد')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.rocket_launch, size: 64),
            const SizedBox(height: 16),
            const Text('مرحباً بك', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
            const Text('ابدأ بتخصيص تطبيقك من هنا.'),
            const SizedBox(height: 20),
            FilledButton(onPressed: () {}, child: const Text('ابدأ الآن')),
          ]),
        ),
      ),
    ),
  );
}
''',
    },
  ),
  ProjectTemplate(
    id: 'flutter-login-offline',
    title: 'تسجيل الدخول',
    description: 'واجهة تسجيل دخول مع تحقق محلي من الحقول.',
    category: 'authentication',
    version: 1,
    tags: ['flutter', 'login', 'form', 'offline'],
    files: {
      'pubspec.yaml': '''
name: login_starter
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''',
      'lib/main.dart': r'''
import 'package:flutter/material.dart';

void main() => runApp(const LoginApp());

class LoginApp extends StatelessWidget {
  const LoginApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: const LoginScreen(),
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final formKey = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(key: formKey, child: Column(children: [
        const Icon(Icons.lock_outline, size: 64),
        const SizedBox(height: 20),
        const Text('تسجيل الدخول', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        TextFormField(controller: email, decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
          validator: (v) => (v == null || !v.contains('@')) ? 'أدخل بريداً صحيحاً' : null),
        TextFormField(controller: password, obscureText: true,
          decoration: const InputDecoration(labelText: 'كلمة المرور'),
          validator: (v) => (v == null || v.length < 6) ? 'ستة أحرف على الأقل' : null),
        const SizedBox(height: 20),
        FilledButton(onPressed: () {
          if (formKey.currentState!.validate()) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التحقق محلياً')));
          }
        }, child: const Text('متابعة')),
      ])),
    )),
  );
}
''',
    },
  ),
  ProjectTemplate(
    id: 'flutter-profile-offline',
    title: 'الملف الشخصي',
    description: 'صفحة ملف شخصي قابلة للتعديل دون صور أو موارد خارجية.',
    category: 'profile',
    version: 1,
    tags: ['flutter', 'profile', 'offline'],
    files: {
      'pubspec.yaml': '''
name: profile_starter
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''',
      'lib/main.dart': r'''
import 'package:flutter/material.dart';

void main() => runApp(const ProfileApp());

class ProfileApp extends StatelessWidget {
  const ProfileApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      appBar: AppBar(title: const Text('الملف الشخصي')),
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const CircleAvatar(radius: 48, child: Icon(Icons.person, size: 48)),
        const SizedBox(height: 16),
        const Text('اسم المستخدم', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const Text('نبذة قصيرة عن المستخدم'),
        const SizedBox(height: 16),
        OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.edit), label: const Text('تعديل الملف')),
      ])),
    ),
  );
}
''',
    },
  ),
  ProjectTemplate(
    id: 'flutter-products-offline',
    title: 'كتالوج المنتجات',
    description: 'قائمة منتجات محلية باستخدام بيانات تجريبية مضمّنة.',
    category: 'commerce',
    version: 1,
    tags: ['flutter', 'products', 'store', 'offline'],
    files: {
      'pubspec.yaml': '''
name: products_starter
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''',
      'lib/main.dart': r'''
import 'package:flutter/material.dart';

void main() => runApp(const ProductsApp());

class ProductsApp extends StatelessWidget {
  const ProductsApp({super.key});
  static const products = [
    ('حقيبة عملية', '12.00'),
    ('سماعات لاسلكية', '24.00'),
    ('ساعة ذكية', '39.00'),
  ];

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      appBar: AppBar(title: const Text('المنتجات')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: products.length,
        itemBuilder: (context, index) => Card(
          child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.shopping_bag_outlined)),
            title: Text(products[index].$1),
            subtitle: Text(products[index].$2),
            trailing: IconButton(onPressed: () {}, icon: const Icon(Icons.add_shopping_cart)),
          ),
        ),
      ),
    ),
  );
}
''',
    },
  ),
  ProjectTemplate(
    id: 'flutter-bottom-navigation-offline',
    title: 'تنقل سفلي',
    description: 'تطبيق متعدد الصفحات مع شريط تنقل سفلي.',
    category: 'navigation',
    version: 1,
    tags: ['flutter', 'navigation', 'offline'],
    files: {
      'pubspec.yaml': '''
name: navigation_starter
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
flutter:
  uses-material-design: true
''',
      'lib/main.dart': r'''
import 'package:flutter/material.dart';

void main() => runApp(const NavigationApp());

class NavigationApp extends StatefulWidget {
  const NavigationApp({super.key});
  @override
  State<NavigationApp> createState() => _NavigationAppState();
}

class _NavigationAppState extends State<NavigationApp> {
  int index = 0;
  static const pages = [
    (Icons.home_outlined, 'الرئيسية'),
    (Icons.search, 'بحث'),
    (Icons.person_outline, 'حسابي'),
  ];

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      appBar: AppBar(title: Text(pages[index].$2)),
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(pages[index].$1, size: 64),
        Text(pages[index].$2, style: const TextStyle(fontSize: 24)),
      ])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (value) => setState(() => index = value),
        destinations: pages.map((page) => NavigationDestination(
          icon: Icon(page.$1), label: page.$2,
        )).toList(),
      ),
    ),
  );
}
''',
    },
  ),
];
