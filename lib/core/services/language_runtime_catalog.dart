/// Optional ARM64 language runtimes. Python retains its canonical Alpine path;
/// other downloadable languages use prebuilt, SHA-256-verified isolated packs.
/// Packs never modify the Flutter local build rootfs or the verified PRoot binary.
enum RuntimeReleaseState { preparing, available }

class LanguageRuntimeDescriptor {
  const LanguageRuntimeDescriptor({
    required this.id, required this.name, required this.description,
    required this.estimatedSize, required this.state,
    this.packageNames = const [], this.license,
  });
  final String id, name, description, estimatedSize;
  final RuntimeReleaseState state;
  final List<String> packageNames;
  final String? license;
  bool get canDownload => state == RuntimeReleaseState.available &&
      packageNames.isNotEmpty && license != null && license!.trim().isNotEmpty;
}

class LanguageRuntimeCatalog {
  LanguageRuntimeCatalog._();
  static const runtimes = <LanguageRuntimeDescriptor>[
    LanguageRuntimeDescriptor(id:'python',name:'Python',description:'مفسر Python 3.12 مع pip داخل حزمة ARM64 معزولة.',estimatedSize:'35–70 MB',state:RuntimeReleaseState.available,packageNames:['python3','py3-pip'],license:'PSF-2.0'),
    LanguageRuntimeDescriptor(id:'node',name:'Node.js',description:'بيئة Node.js لتشغيل JavaScript.',estimatedSize:'50–90 MB',state:RuntimeReleaseState.available,packageNames:['nodejs'],license:'MIT'),
    LanguageRuntimeDescriptor(id:'java',name:'Java JDK 17',description:'بيئة Java ومترجم javac لتطوير تطبيقات Java.',estimatedSize:'180–300 MB',state:RuntimeReleaseState.available,packageNames:['openjdk17-jdk'],license:'GPL-2.0-with-classpath-exception'),
    LanguageRuntimeDescriptor(id:'php',name:'PHP',description:'مفسر PHP لتشغيل السكربتات.',estimatedSize:'25–50 MB',state:RuntimeReleaseState.available,packageNames:['php84'],license:'PHP-3.01 BSD-3-Clause LGPL-2.0-or-later MIT Zend-2.0'),
    LanguageRuntimeDescriptor(id:'ruby',name:'Ruby',description:'مفسر Ruby وأدواته الأساسية.',estimatedSize:'35–60 MB',state:RuntimeReleaseState.available,packageNames:['ruby'],license:'Ruby AND BSD-2-Clause AND MIT'),
    LanguageRuntimeDescriptor(id:'go',name:'Go',description:'مترجم Go وأدوات بناء البرامج.',estimatedSize:'100–180 MB',state:RuntimeReleaseState.available,packageNames:['go'],license:'BSD-3-Clause'),
    LanguageRuntimeDescriptor(id:'rust',name:'Rust',description:'rustc وCargo لبناء مشاريع Rust.',estimatedSize:'180–350 MB',state:RuntimeReleaseState.available,packageNames:['rust','cargo'],license:'Apache-2.0 OR MIT'),
    LanguageRuntimeDescriptor(id:'clang',name:'C / C++',description:'Clang وLLD وMake لتجميع C وC++.',estimatedSize:'180–400 MB',state:RuntimeReleaseState.available,packageNames:['clang21','musl-dev','binutils'],license:'Apache-2.0 WITH LLVM-exception'),
    LanguageRuntimeDescriptor(id:'dotnet',name:'.NET 10 SDK',description:'مترجم وأدوات بناء وتشغيل C# و.NET على ARM64.',estimatedSize:'350–600 MB',state:RuntimeReleaseState.available,packageNames:['dotnet10-sdk'],license:'MIT'),
    LanguageRuntimeDescriptor(id:'lua',name:'Lua 5.4',description:'مفسر Lua للبرمجة النصية.',estimatedSize:'3–10 MB',state:RuntimeReleaseState.available,packageNames:['lua5.4'],license:'MIT'),
    LanguageRuntimeDescriptor(id:'perl',name:'Perl',description:'مفسر Perl وأدواته الأساسية.',estimatedSize:'15–35 MB',state:RuntimeReleaseState.available,packageNames:['perl'],license:'Artistic-1.0 OR GPL-1.0-or-later'),
    LanguageRuntimeDescriptor(id:'bash',name:'Bash',description:'مفسر أوامر Bash مستقل لسكربتات shell.',estimatedSize:'3–8 MB',state:RuntimeReleaseState.available,packageNames:['bash'],license:'GPL-3.0-or-later'),
    LanguageRuntimeDescriptor(id:'dart',name:'Dart SDK',description:'يحتاج حزمة ARM64 مستقلة متوافقة مع بيئة Android.',estimatedSize:'80–160 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'kotlin',name:'Kotlin 2.5',description:'مترجم Kotlin/JVM 2.5.0 مع JDK 17 معزول.',estimatedSize:'180–300 MB',state:RuntimeReleaseState.available,packageNames:['kotlin-compiler-2.5.0'],license:'Apache-2.0'),
    LanguageRuntimeDescriptor(id:'swift',name:'Swift',description:'حزمة Swift الرسمية لا تتوافق مباشرة مع بيئة Alpine الحالية.',estimatedSize:'150–300 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'powershell',name:'PowerShell',description:'نسخة ARM64 المتاحة تعتمد glibc ولا تتوافق حالياً مع Alpine musl.',estimatedSize:'70–150 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'typescript',name:'TypeScript',description:'مترجم TypeScript وأدوات فحص الأنواع؛ يعتمد على Node.js ويتطلب حزمة ARM64 مستقلة.',estimatedSize:'15–35 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'sql',name:'SQLite / SQL',description:'أدوات SQLite لتشغيل أوامر SQL محلياً داخل قاعدة بيانات مؤقتة.',estimatedSize:'8–20 MB',state:RuntimeReleaseState.available,packageNames:['sqlite'],license:'blessing'),
    LanguageRuntimeDescriptor(id:'r',name:'R',description:'بيئة R للتحليل الإحصائي والرسوم البيانية؛ نتحقق من توافق مكتبات ARM64 مع Alpine musl.',estimatedSize:'80–180 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'elixir',name:'Elixir',description:'لغة Elixir مع Erlang/OTP لتطبيقات التزامن والخدمات؛ قيد تجهيز حزمة musl.',estimatedSize:'90–180 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'haskell',name:'Haskell (GHC)',description:'مترجم GHC وأدوات Cabal؛ يتطلب حزمة ARM64 متوافقة مع Alpine.',estimatedSize:'250–500 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'julia',name:'Julia',description:'بيئة Julia للحوسبة العلمية؛ يجري التحقق من توافق مكتبات ARM64.',estimatedSize:'150–300 MB',state:RuntimeReleaseState.preparing),
    LanguageRuntimeDescriptor(id:'r',name:'R 4.5.2',description:'بيئة R ARM64 لتحليل البيانات والإحصاء؛ الحزمة قيد اختبار التثبيت والتشغيل على الهاتف.',estimatedSize:'60–120 MB',state:RuntimeReleaseState.preparing,packageNames:['R'],license:'GPL-2.0-only OR GPL-3.0-only'),
    LanguageRuntimeDescriptor(id:'typescript',name:'TypeScript 5.9.3',description:'مترجم TypeScript مع Node.js داخل حزمة ARM64 مستقلة؛ قيد اختبار التثبيت والتشغيل.',estimatedSize:'55–100 MB',state:RuntimeReleaseState.preparing,packageNames:['nodejs','npm','typescript'],license:'Apache-2.0'),
    LanguageRuntimeDescriptor(id:'powershell',name:'PowerShell 7.5.5',description:'مفسر PowerShell ARM64 مبني لحزمة Alpine/musl؛ قيد اختبار تثبيته وتشغيله على الجهاز.',estimatedSize:'70–130 MB',state:RuntimeReleaseState.preparing,packageNames:['powershell','dotnet9-runtime'],license:'MIT'),
    LanguageRuntimeDescriptor(id:'elixir',name:'Elixir 1.20.4 + Erlang OTP 27',description:'حزمة Elixir الرسمية المتوافقة مع Erlang 27 فوق بيئة Alpine ARM64/musl؛ قيد اختبار التشغيل.',estimatedSize:'45–90 MB',state:RuntimeReleaseState.preparing,packageNames:['erlang27','elixir'],license:'Apache-2.0'),
  ];
  static LanguageRuntimeDescriptor? byId(String id) {
    for (final runtime in runtimes) { if (runtime.id == id) return runtime; }
    return null;
  }
  static List<LanguageRuntimeDescriptor> get downloadable =>
      runtimes.where((runtime) => runtime.canDownload).toList(growable:false);
}
