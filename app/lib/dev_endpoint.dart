// SPDX-License-Identifier: AGPL-3.0-or-later
// خادم تجربة تحليل مؤقت: ربط «إصغاء» بخادم Kaggle المؤقت
// (kaggle/muaalem_api_tunnel.py) لاختبار Quran Muaalem الحقيقي قبل
// وجود باك إند إنتاجي. الخادم يشغّل الباك إند نفسه بعقده الحالي
// حرفيًا (تسجيل جهاز + مهمة تحليل + متابعة)، فالتحليل هنا يمرّ
// بعميل الباك إند نفسه ([AnalysisClient]) ولا عقد موازٍ:
//
//   GET  /health               + X-API-Key (بوابة التجربة)
//   POST /v1/devices/register  + X-API-Key -> هوية جهاز مجهولة
//   POST /v1/analyze           + X-API-Key + Bearer -> 202 مهمة
//   GET  /v1/jobs/{id}        + X-API-Key + Bearer
//
// قواعد هذه الطبقة:
// - لا رابط ولا مفتاح مثبّتان في الكود. المستخدم يلصقهما بنفسه من
//   جلسة Kaggle الحالية في [DevEndpointSettingsView]؛ العنوان في
//   SharedPreferences والمفتاح في مخزن المنصة الآمن، على هذا
//   الجهاز فقط، ولا يُرسلان إلا إلى العنوان الذي أدخله هو.
// - بوابة بناء صارمة ([kDevTunnelEnabled] في trial_gate.dart):
//   debug أو نسخة تجربة صريحة بالـdart-define فقط. النسخة العادية
//   لا تعرض القسم ولا تقرأ الإعداد ولا تبني عميلًا، وتمسح أي
//   عنوان/مفتاح قديم ذاتيًا بدل تركه سرًا نائمًا.
// - الافتراضي مغلق حتى في نسخة التجربة: بلا إعداد محفوظ لا شبكة
//   أصلًا، وزر التحليل يعرض رسالة صادقة أن الخدمة غير مفعّلة.
// - العنوان https فقط: الصوت والمفتاح والتوكن لا تسافر بنص صريح.
// - هوية جهاز التجربة في خانة مخزن آمن منفصلة عن هوية الإنتاج،
//   فلا يُقدَّم توكن خادم لخادم آخر.
// - نتائج خادم التجربة لا تغذّي خطة الحفظ ولا إحصاءات الأخطاء
//   (انظر tasmee_session.dart): مصدرها مؤقت يدخله المستخدم،
//   فلا يسمّم خادم شاذ بياناته المحلية. التصحيح لحفص فقط كالعادة.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'analysis_client.dart';
import 'device_identity.dart';
import 'i18n.dart';
import 'safe_prefs.dart';
import 'trial_gate.dart';

export 'trial_gate.dart';

// --- نموذج الإعدادات والتحقق ---

/// إعدادات خادم التجربة كما يدخلها المستخدم محليًا: عنوان https
/// ومفتاح بوابة. لا قيم افتراضية إطلاقًا؛ الفارغ يعني «غير مضبوط».
class DevEndpointSettings {
  const DevEndpointSettings({this.baseUrl = '', this.apiKey = ''});

  factory DevEndpointSettings.fromJson(Map<String, dynamic> json) =>
      DevEndpointSettings(
        baseUrl: _asString(json['base_url']),
        apiKey: _asString(json['api_key']),
      );

  /// عنوان الخادم كما أُدخل (قد يحمل `/` أخيرة؛
  /// [normalizedBaseUrl] ينظّفه). فارغ = غير مضبوط.
  final String baseUrl;

  /// مفتاح بوابة التجربة (X-API-Key). لا يُطبع ولا يُسجَّل أبدًا.
  final String apiKey;

  /// العنوان منظّفًا (بلا مسافات ولا `/` أخيرة)، أو null إن كان
  /// فارغًا أو غير صالح.
  Uri? get normalizedBaseUrl {
    if (validateBaseUrl(baseUrl) != null) return null;
    return Uri.parse(baseUrl.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  /// مضبوط بما يكفي للتحليل: عنوان https صالح + مفتاح غير فارغ.
  bool get isConfigured =>
      normalizedBaseUrl != null && apiKey.trim().isNotEmpty;

  /// رسالة عربية لسبب رفض العنوان، أو null إن كان صالحًا.
  ///
  /// الصالح: https فقط، مضيف غير فارغ، بلا بيانات اعتماد مضمّنة
  /// ولا query ولا fragment ولا مسافات. مسار بادئة مسموح.
  static String? validateBaseUrl(
    String raw, [
    AppLanguage language = AppLanguage.ar,
  ]) {
    final value = raw.trim();
    if (value.isEmpty) return ('أدخل عنوان النفق أولًا.').tr(language);
    if (value.contains(RegExp(r'\s'))) {
      return ('العنوان يحتوي مسافات؛ انسخه كما هو من جلسة Kaggle.').tr(
        language,
      );
    }
    if (value.contains('\\')) {
      return ('العنوان يحتوي شرطة مائلة عكسية؛ انسخه كما هو من جلسة Kaggle.')
          .tr(language);
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) {
      return ('عنوان غير مفهوم. الصقه كاملًا كما ظهر في جلسة Kaggle.').tr(
        language,
      );
    }
    if (uri.scheme != 'https') {
      return ('العنوان يجب أن يبدأ بـ https:// حتى لا يسافر صوتك '
              'ومفتاحك بنص صريح.')
          .tr(language);
    }
    if (uri.host.isEmpty) return ('العنوان بلا مضيف صالح.').tr(language);
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      return ('منفذ العنوان خارج النطاق الصالح.').tr(language);
    }
    if (uri.userInfo.isNotEmpty) {
      return ('لا تضع بيانات اعتماد داخل العنوان؛ المفتاح في خانته.').tr(
        language,
      );
    }
    if (uri.hasQuery || uri.hasFragment) {
      return ('العنوان يجب أن يكون عنوان النفق الأساسي فقط، '
              'بلا إضافات بعد ؟ أو #.')
          .tr(language);
    }
    return null;
  }

  /// رسالة عربية لسبب رفض المفتاح، أو null إن كان مقبولًا شكليًا.
  /// صحة المفتاح الفعلية لا تظهر إلا عند اختبار الاتصال/أول تحليل.
  static String? validateApiKey(
    String raw, [
    AppLanguage language = AppLanguage.ar,
  ]) => raw.trim().isEmpty
      ? 'أدخل مفتاح النفق (X-API-Key) أولًا.'.tr(language)
      : null;

  Map<String, dynamic> toJson() => {
    'base_url': baseUrl.trim(),
    'api_key': apiKey.trim(),
  };

  @override
  bool operator ==(Object other) =>
      other is DevEndpointSettings &&
      other.baseUrl == baseUrl &&
      other.apiKey == apiKey;

  @override
  int get hashCode => Object.hash(baseUrl, apiKey);

  /// لا يكشف العنوان ولا المفتاح أبدًا، حتى في السجلات ورسائل
  /// الأخطاء: رابط النفق نفسه معلومة حساسة نسبيًا ما دام حيًا.
  @override
  String toString() =>
      'DevEndpointSettings('
      'baseUrl: ${baseUrl.isEmpty ? '(فارغ)' : '(محفوظ محليًا)'}, '
      'apiKey: ${apiKey.isEmpty ? '(فارغ)' : '(محفوظ محليًا)'})';
}

String _asString(Object? v) => v is String ? v : '';

// --- الحفظ المحلي فقط ---

/// حفظ إعدادات خادم التجربة. التنفيذ الإنتاجي الوحيد هنا محلي على
/// الجهاز؛ لا مزامنة ولا حساب ولا خادم وسيط.
abstract interface class DevEndpointStore {
  /// الإعدادات المحفوظة، أو فارغة إن لم يُضبط شيء بعد.
  Future<DevEndpointSettings> load();
  Future<void> save(DevEndpointSettings settings);

  /// مسح العنوان والمفتاح من الجهاز نهائيًا.
  Future<void> clear();
}

/// العنوان في SharedPreferences والمفتاح في مخزن المنصة الآمن
/// (Android KeyStore / iOS Keychain) تحت
/// [kTrialEndpointApiKeyStorageKey]. نسخ أقدم حفظت المفتاح في
/// SharedPreferences؛ عند أول قراءة يُنقل للمخزن الآمن ويُمسح من
/// التفضيلات، فلا يبقى بنص صريح.
class SharedPrefsDevEndpointStore implements DevEndpointStore {
  const SharedPrefsDevEndpointStore({
    this.enabled = kDevTunnelEnabled,
    this._secureStorage = const FlutterSecureStorage(),
  });

  /// بوابة البناء (seam اختبارات؛ الإنتاج لا يمرّرها). عند الإغلاق:
  /// [load] يمسح أي إعداد قديم ويرجع فارغًا، و[save] لا يكتب شيئًا،
  /// بينما [clear] يعمل دائمًا حتى في النسخة العادية.
  final bool enabled;
  final FlutterSecureStorage _secureStorage;

  static const _baseUrlKey = 'isghaa.dev_endpoint.base_url.v1';

  /// مفتاح التفضيلات القديم للمفتاح (قبل المخزن الآمن): يُقرأ
  /// للترحيل فقط ثم يُمسح، ولا يُكتب أبدًا.
  static const _legacyApiKeyKey = 'isghaa.dev_endpoint.api_key.v1';

  Future<String?> _readSecureKey() async {
    try {
      return await _secureStorage.read(key: kTrialEndpointApiKeyStorageKey);
    } catch (_) {
      // مخزن آمن غير متاح (منصة/اختبار): لا انهيار؛ يعامل كغير
      // مضبوط ويمكن الإدخال من جديد.
      return null;
    }
  }

  @override
  Future<DevEndpointSettings> load() async {
    if (!enabled) {
      // نسخة عادية على جهاز كان عليه إعداد تجربة: امسح السر
      // القديم بدل قراءته أو تركه نائمًا على الجهاز.
      await clear();
      return const DevEndpointSettings();
    }
    final prefs = await SharedPreferences.getInstance();
    var apiKey = await _readSecureKey() ?? '';
    final legacy = safePrefsString(prefs, _legacyApiKeyKey) ?? '';
    if (legacy.isNotEmpty) {
      if (apiKey.isEmpty) {
        apiKey = legacy;
        try {
          await _secureStorage.write(
            key: kTrialEndpointApiKeyStorageKey,
            value: legacy,
          );
        } catch (_) {
          // فشل الترحيل لا يفقد المفتاح هذه الجلسة؛ يبقى في
          // التفضيلات حتى قراءة ناجحة تالية.
          return DevEndpointSettings(
            baseUrl: safePrefsString(prefs, _baseUrlKey) ?? '',
            apiKey: apiKey,
          );
        }
      }
      await prefs.remove(_legacyApiKeyKey);
    }
    return DevEndpointSettings(
      baseUrl: safePrefsString(prefs, _baseUrlKey) ?? '',
      apiKey: apiKey,
    );
  }

  @override
  Future<void> save(DevEndpointSettings settings) async {
    if (!enabled) return;
    // المفتاح أولًا في المخزن الآمن: فشله يعني لا حفظ أصلًا، بدل
    // عنوان محفوظ بمفتاح قديم أو بنص صريح في التفضيلات.
    await _secureStorage.write(
      key: kTrialEndpointApiKeyStorageKey,
      value: settings.apiKey.trim(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseUrlKey, settings.baseUrl.trim());
    await prefs.remove(_legacyApiKeyKey);
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_baseUrlKey);
    await prefs.remove(_legacyApiKeyKey);
    try {
      await _secureStorage.delete(key: kTrialEndpointApiKeyStorageKey);
    } catch (_) {
      // مسح التفضيلات تمّ؛ فشل المخزن الآمن لا يعيد العنوان،
      // والمفتاح وحده بلا عنوان لا يصل لأي مكان.
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات.
class MemoryDevEndpointStore implements DevEndpointStore {
  MemoryDevEndpointStore([this._settings = const DevEndpointSettings()]);

  DevEndpointSettings _settings;
  int saveCount = 0;
  int clearCount = 0;

  DevEndpointSettings get current => _settings;

  @override
  Future<DevEndpointSettings> load() async => _settings;

  @override
  Future<void> save(DevEndpointSettings settings) async {
    saveCount++;
    _settings = settings;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _settings = const DevEndpointSettings();
  }
}

// --- بناء عميل التحليل للتجربة ---

/// عميل باك إند مضبوط على خادم التجربة المدخل محليًا: نفس عقد
/// الإنتاج حرفيًا، مع مفتاح البوابة في كل طلب وهوية جهاز في خانة
/// مخزن آمن منفصلة. يرمي [ArgumentError] لعنوان غير صالح و
/// [StateError] خارج بوابة البناء، فلا يخرج طلب أبدًا من نسخة
/// عادية أو لعنوان http/مشوّه.
AnalysisClient buildTrialAnalysisClient(
  DevEndpointSettings settings, {
  http.Client? httpClient,
  DeviceTokenStore? deviceTokenStore,
  bool enabled = kDevTunnelEnabled,
}) {
  if (!enabled) {
    throw StateError('trial endpoint is not enabled in this build');
  }
  final baseUrl = settings.normalizedBaseUrl;
  if (baseUrl == null || settings.apiKey.trim().isEmpty) {
    // بلا قيمة العنوان/المفتاح في الرسالة: لا يتسربان إلى سجل.
    throw ArgumentError('trial endpoint settings are incomplete');
  }
  return AnalysisClient(
    baseUrl: baseUrl,
    httpClient: httpClient,
    trialApiKey: settings.apiKey.trim(),
    deviceTokenStore: deviceTokenStore ?? const SecureDeviceTokenStore.trial(),
    // https مفروض في التحقق أعلاه؛ لا سماح http في أي بناء هنا.
    allowInsecureHttp: false,
  );
}

/// يبني عميل تجربة من الإعدادات المحفوظة محليًا، أو null إن لم
/// تُضبط بعد (الحالة الطبيعية: لا شبكة ورسالة صادقة في الواجهة).
/// خارج بوابة البناء: null مع مسح أي إعداد قديم.
Future<AnalysisClient?> loadTrialAnalysisClient({
  DevEndpointStore? store,
  http.Client? httpClient,
  DeviceTokenStore? deviceTokenStore,
  bool enabled = kDevTunnelEnabled,
}) async {
  final effectiveStore = store ?? const SharedPrefsDevEndpointStore();
  if (!enabled) {
    try {
      await effectiveStore.clear();
    } catch (_) {
      // فشل المسح لا يفتح التجربة؛ تبقى غير متاحة في هذه النسخة.
    }
    return null;
  }
  final settings = await effectiveStore.load();
  if (!settings.isConfigured) return null;
  return buildTrialAnalysisClient(
    settings,
    httpClient: httpClient,
    deviceTokenStore: deviceTokenStore,
  );
}

// --- ويدجت الإعدادات ---

/// إعدادات خادم تجربة التحليل: إدخال العنوان والمفتاح من جلسة
/// Kaggle الحالية، حفظهما محليًا فقط، اختبار الاتصال، ومسحهما.
///
/// [store] و[clientFactory] قابلان للحقن للاختبارات. [onChanged]
/// يُستدعى بعد الحفظ (بالإعدادات) وبعد المسح (بـnull).
class DevEndpointSettingsView extends StatefulWidget {
  const DevEndpointSettingsView({
    super.key,
    this.store,
    this.clientFactory,
    this.onChanged,
    this.enabled = kDevTunnelEnabled,
  });

  /// بوابة البناء (seam اختبارات؛ الإنتاج لا يمرّرها). عند الإغلاق
  /// الويدجت خامل تمامًا: لا يعرض شيئًا، ولا يقرأ الإعداد المحفوظ
  /// (فلا يظهر سر قديم)، ولا يحفظ ولا يختبر اتصالًا.
  final bool enabled;

  final DevEndpointStore? store;

  /// يبني عميلًا من إعدادات مدخلة لاختبار الاتصال (MockClient في
  /// الاختبارات). الافتراضي [buildTrialAnalysisClient].
  final AnalysisClient Function(DevEndpointSettings settings)? clientFactory;

  final ValueChanged<DevEndpointSettings?>? onChanged;

  @override
  State<DevEndpointSettingsView> createState() =>
      _DevEndpointSettingsViewState();
}

class _DevEndpointSettingsViewState extends State<DevEndpointSettingsView> {
  late final DevEndpointStore _store =
      widget.store ?? const SharedPrefsDevEndpointStore();
  final _urlController = TextEditingController();
  final _keyController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _showKey = false;
  bool _hasSaved = false;
  // Stored as Arabic source templates so a language switch re-renders
  // them; display goes through tr/trf/messageFor.
  String? _urlError;
  String? _keyError;
  String? _statusTemplate;
  List<Object?> _statusArgs = const [];
  AnalysisClientException? _statusException;
  bool _statusIsError = false;

  bool get _hasStatus => _statusTemplate != null || _statusException != null;

  String _statusText(AppLanguage language) =>
      _statusException?.messageFor(language) ??
      _statusTemplate!.trf(language, _statusArgs);

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _loadSaved();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await _store.load();
      if (!mounted) return;
      setState(() {
        _urlController.text = saved.baseUrl;
        _keyController.text = saved.apiKey;
        _hasSaved = saved.isConfigured;
        _loading = false;
      });
    } catch (_) {
      // فشل قراءة التخزين المحلي لا يعلّق الواجهة على مؤشر تحميل
      // ولا يكشف تفاصيل؛ يعامل كغير مضبوط ويمكن الإدخال من جديد.
      if (!mounted) return;
      setState(() => _loading = false);
      _setStatus(
        'تعذّرت قراءة الإعدادات المحفوظة على هذا الجهاز؛ أدخلها من جديد.',
        isError: true,
      );
    }
  }

  DevEndpointSettings get _entered => DevEndpointSettings(
    baseUrl: _urlController.text.trim(),
    apiKey: _keyController.text.trim(),
  );

  void _setStatus(
    String template, {
    List<Object?> args = const [],
    bool isError = false,
  }) {
    setState(() {
      _statusTemplate = template;
      _statusArgs = args;
      _statusException = null;
      _statusIsError = isError;
    });
  }

  void _setStatusException(AnalysisClientException error) {
    setState(() {
      _statusException = error;
      _statusTemplate = null;
      _statusArgs = const [];
      _statusIsError = true;
    });
  }

  void _clearStatus() {
    _statusTemplate = null;
    _statusException = null;
    _statusArgs = const [];
  }

  Future<void> _save() async {
    if (!widget.enabled) return;
    final settings = _entered;
    final urlError = DevEndpointSettings.validateBaseUrl(settings.baseUrl);
    final keyError = DevEndpointSettings.validateApiKey(settings.apiKey);
    setState(() {
      _urlError = urlError;
      _keyError = keyError;
    });
    if (urlError != null || keyError != null) {
      _setStatus('راجع الحقول المظللة قبل الحفظ.', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _store.save(settings);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.', isError: true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasSaved = true;
    });
    _setStatus(
      'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن الخادم حي والنموذج جاهز.',
    );
    widget.onChanged?.call(settings);
  }

  Future<void> _testConnection() async {
    if (!widget.enabled) return;
    final settings = _entered;
    final urlError = DevEndpointSettings.validateBaseUrl(settings.baseUrl);
    final keyError = DevEndpointSettings.validateApiKey(settings.apiKey);
    setState(() {
      _urlError = urlError;
      _keyError = keyError;
    });
    if (urlError != null || keyError != null) {
      _setStatus(
        'صحّح العنوان والمفتاح أولًا ثم اختبر الاتصال.',
        isError: true,
      );
      return;
    }
    setState(() => _busy = true);
    final AnalysisClient client;
    try {
      client =
          widget.clientFactory?.call(settings) ??
          buildTrialAnalysisClient(settings);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus('تعذّر بناء عميل التجربة من العنوان المدخل.', isError: true);
      return;
    }
    try {
      // /health خلف بوابة المفتاح: نجاحه يثبت العنوان والمفتاح معًا،
      // وmodel_ready يفرّق «الخادم حي» عن «النموذج جاهز للتحليل».
      final health = await client.health();
      if (!mounted) return;
      if (health.status != 'ok') {
        _setStatus(
          'رد الخادم لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.',
          isError: true,
        );
      } else if (health.isFakeModel) {
        _setStatus(
          'تنبيه: هذا الخادم يعمل بنموذج وهمي تجريبي موسوم، لا بالنموذج الحقيقي؛ نتائجه لا تصف تلاوتك.',
          isError: true,
        );
      } else if (!health.deviceAuthEnabled) {
        _setStatus(
          'الخادم حي والمفتاح صحيح، لكن تسجيل هوية الجهاز غير مفعّل عليه؛ التحليل سيرفض حتى يُضبط سر الجهاز في الجلسة.',
          isError: true,
        );
      } else if (health.modelReady == false) {
        _setStatus(
          'الخادم حي والمفتاح صحيح، والنموذج ما زال يُحمَّل في جلسة Kaggle. انتظر ظهور MODEL READY هناك ثم أعد الاختبار.',
          isError: true,
        );
      } else {
        _setStatus(
          'متصل: خادم التجربة حي والنموذج {0} جاهز. هذا خادم مؤقت يموت بانتهاء جلسة Kaggle؛ حلّل الآن من التسميع، واقفل الجلسة عند الانتهاء.',
          args: [health.modelName],
        );
      }
    } on AnalysisClientException catch (e) {
      if (!mounted) return;
      _setStatusException(e);
    } catch (_) {
      if (!mounted) return;
      _setStatus(
        'تعذّر اختبار الاتصال بالخادم؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.',
        isError: true,
      );
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (!widget.enabled) return;
    setState(() => _busy = true);
    try {
      await _store.clear();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(
        'تعذّر مسح الإعدادات من هذا الجهاز؛ حاول مجددًا.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasSaved = false;
      _urlController.clear();
      _keyController.clear();
      _urlError = null;
      _keyError = null;
    });
    _setStatus('مُسح العنوان والمفتاح من هذا الجهاز نهائيًا.');
    widget.onChanged?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: _loading
          ? Center(
              child: Semantics(
                label: 'جارٍ تحميل إعدادات خادم التجربة'.tr(context.language),
                child: CircularProgressIndicator(),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'خادم تجربة التحليل (Kaggle، مؤقت)'.tr(context.language),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'هذه نسخة تجربة: تحليل التلاوة بالذكاء الاصطناعي يعمل فقط إن شغّلت جلسة Kaggle بنفسك ولصقت هنا الرابط والمفتاح اللذين تطبعها الجلسة. بلا ذلك لا يُرفع تسجيلك لأي مكان، والتسميع اليدوي يعمل كاملًا. العنوان والمفتاح يُحفظان على هذا الجهاز فقط (المفتاح في مخزن المنصة الآمن)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة فتتغير قيمتاهما كل جلسة جديدة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا الخادم. التحليل لحفص فقط، والتطبيق نفسه مجاني بالكامل بلا إعلانات.'
                      .tr(context.language),
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('devEndpointUrlField'),
                  controller: _urlController,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'عنوان خادم التجربة (https)'.tr(
                      context.language,
                    ),
                    hintText: 'https://…',
                    errorText: _urlError?.tr(context.language),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {
                    // تحديث فوري لزر المسح، ومسح حالة قديمة لم تعد
                    // تصف الحقول الحالية.
                    _urlError = null;
                    _clearStatus();
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('devEndpointKeyField'),
                  controller: _keyController,
                  textDirection: TextDirection.ltr,
                  obscureText: !_showKey,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!_busy) _save();
                  },
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'مفتاح خادم التجربة (X-API-Key)'.tr(
                      context.language,
                    ),
                    errorText: _keyError?.tr(context.language),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _showKey
                          ? 'إخفاء المفتاح'.tr(context.language)
                          : 'إظهار المفتاح'.tr(context.language),
                      icon: Icon(
                        _showKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setState(() => _showKey = !_showKey),
                    ),
                  ),
                  onChanged: (_) => setState(() {
                    _keyError = null;
                    _clearStatus();
                  }),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('devEndpointSave'),
                      onPressed: _busy ? null : _save,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.save_outlined),
                      label: Text('حفظ على هذا الجهاز'.tr(context.language)),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('devEndpointTest'),
                      onPressed: _busy ? null : _testConnection,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.network_check_outlined),
                      label: Text('اختبار الاتصال'.tr(context.language)),
                    ),
                    if (_hasSaved ||
                        _urlController.text.isNotEmpty ||
                        _keyController.text.isNotEmpty)
                      OutlinedButton.icon(
                        key: const ValueKey('devEndpointClear'),
                        onPressed: _busy ? null : _clear,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(
                          'مسح العنوان والمفتاح'.tr(context.language),
                        ),
                      ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(minHeight: 4),
                ],
                if (_hasStatus) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _statusIsError
                              ? Icons.error_outline
                              : Icons.check_circle_outline,
                          size: 20,
                          color: _statusIsError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusText(context.language),
                            style: TextStyle(
                              color: _statusIsError
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                              height: 1.6,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
