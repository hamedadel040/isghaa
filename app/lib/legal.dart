// SPDX-License-Identifier: AGPL-3.0-or-later
/// مسودة سياسة الخصوصية وشروط الاستخدام لتطبيق «إصغاء» داخل التطبيق.
///
/// النص هنا ملخّص أمين للمسودة الكاملة في `docs/privacy-policy.md`
/// و`docs/terms-of-use.md`، ومبني على سلوك الكود الحالي فعلًا
/// (تدقيق 2026-12-20) لا على وعود مستقبلية:
///
/// - حساب اختياري (Supabase Auth) ومزامنة تقدم بزر صريح في
///   الكود لكنهما خاملان بلا إعداد dart-define، ولا مزامنة
///   تلقائية ولا تحليلات/إعلانات/تتبّع؛ الضيف كامل، والمخطط
///   الأساسي مطبق حيًا (٨ جداول) وجدولا الخطة/الإحصاءات غير
///   مطبقين بعد، والمزامنة لم تُختبر ضد خادم حي ولم تُفعَّل
///   لمستخدمين.
/// - التقدم والإعدادات والعائلة والأطفال والموقع المختار محلية على
///   الجهاز (SharedPreferences وملفات مستندات التطبيق).
/// - التسجيل يبقى ملفًا محليًا حتى يحذفه المستخدم أو «حذف كل
///   البيانات»؛ لا يُحذف تلقائيًا بعد التحليل.
/// - سجلّ ملحوظات التسميع الشخصي (error_stats.dart) محلي فقط:
///   من تقارير تحليل حقيقية لحفص أو علامات يدوية، والتجريبي
///   وخادم تجربة التحليل لا يدخلانه، ولا يُرسل لأي خادم.
/// - عند طلب التحليل يُرفع الصوت + نطاق الآيات (+ معرّف حصة اختياري
///   إن ضُبط) إلى خدمة التحليل؛ الباك إند الحالي يكتب الصوت ملفًا
///   مؤقتًا ويحذفه بعد انتهاء المهمة/الرفض، لكن نتيجة المهمة
///   ونتيجة المهمة تُحذف بعد ساعة افتراضيًا وعدّادات الحصة
///   بعد ~48 ساعة (ذاكرة عملية أو مخزن دائم اختياري بلا صوت).
/// - لا خدمة إنتاج ولا جهة اتصال ولا مضيف نهائي بعد؛ لذلك هذه
///   **مسودة قبل الإطلاق** ويجب تحديثها قبل أي نشر عام.
///
/// أي تغيير في سلوك البيانات يجب أن يحدّث هذا الملف وملفي `docs/`
/// معًا في نفس التعديل.
library;

import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'design_system.dart';

/// تاريخ آخر تدقيق للكود بُنيت عليه هذه المسودة.
const String kLegalDraftDate = '2026-12-20';

/// قسم واحد من السياسة/الشروط بالعربية والإنجليزية.
class LegalSection {
  const LegalSection({
    required this.titleAr,
    required this.bodyAr,
    required this.titleEn,
    required this.bodyEn,
    required this.titleId,
    required this.bodyId,
  });

  final String titleAr;
  final String bodyAr;
  final String titleEn;
  final String bodyEn;

  /// Indonesian rendering of the same draft, carrying the same
  /// pre-launch caveats; a translation of the draft, not a legal
  /// review or approval.
  final String titleId;
  final String bodyId;

  String titleFor({required bool english}) => english ? titleEn : titleAr;
  String bodyFor({required bool english}) => english ? bodyEn : bodyAr;

  String titleForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => titleAr,
    AppLanguage.en => titleEn,
    AppLanguage.id => titleId,
  };

  String bodyForLanguage(AppLanguage language) => switch (language) {
    AppLanguage.ar => bodyAr,
    AppLanguage.en => bodyEn,
    AppLanguage.id => bodyId,
  };
}

/// أقسام مسودة سياسة الخصوصية كما يعمل الكود اليوم.
const List<LegalSection> kPrivacySections = [
  LegalSection(
    titleAr: 'حالة هذه الوثيقة',
    bodyAr:
        'هذه مسودة قبل الإطلاق (آخر تدقيق للكود: $kLegalDraftDate)، '
        'وليست وعدًا نهائيًا. لا توجد بعد خدمة تحليل إنتاجية ولا '
        'مضيف نهائي ولا جهة اتصال منشورة؛ قبل أي نشر عام يجب '
        'تحديث هذه السياسة بالمضيف الفعلي وبلد الاستضافة وسجلات '
        'الخادم وجهة الاتصال، ومراجعتها قانونيًا.',
    titleEn: 'Status of this document',
    bodyEn:
        'This is a pre-launch draft (code last audited: '
        '$kLegalDraftDate), not a final promise. There is no '
        'production analysis service, final host, or published '
        'contact yet; before any public release this policy must '
        'be updated with the actual host, hosting country, server '
        'logs, and contact, and reviewed legally.',
    titleId: 'Status dokumen ini',
    bodyId:
        'Ini draf prapeluncuran (kode terakhir diaudit: $kLegalDraftDate), bukan janji final. Belum ada layanan analisis produksi, host final, atau kontak yang diterbitkan; sebelum rilis publik apa pun, kebijakan ini harus diperbarui dengan host sebenarnya, negara hosting, log server, dan kontak, serta ditinjau secara hukum.',
  ),
  LegalSection(
    titleAr: 'الحساب اختياري والضيف كامل',
    bodyAr:
        'الاستخدام كامل كضيف على الجهاز دائمًا، ولا شيء محجوب '
        'خلف حساب. يوجد في الكود عميل حساب اختياري (Supabase '
        'Auth) للمزامنة والعائلة لاحقًا، لكنه خامل تمامًا ما لم '
        'يُهيَّأ البناء بعنوان مشروع ومفتاح عام وقت البناء؛ عندها '
        'فقط، وبفعل صريح منك، يُرسل بريدك وكلمة مرورك إلى خادم '
        'الحساب المضبوط، وتُحفظ توكنات الجلسة وحدها في مخزن '
        'جهازك الآمن (لا كلمة المرور)، وتظهر في جرد الخصوصية '
        'ويشملها «حذف كل البيانات». وإن انتهى توكن الوصول المحفوظ فقد يُرسل توكن التحديث وحده تلقائيًا عند فتح قسم الحساب لتجديد الجلسة، بلا كلمة مرور وبلا مزامنة. مزامنة التقدم بزر صريح فقط '
        'داخل قسم الحساب ولا مزامنة تلقائية أبدًا: عند ضغطك '
        'الزر وأنت مسجّل تُرفع وتُنزَّل آياتك المحفوظة '
        'وعلاماتك المرجعية وآخر موضع قراءة وخطة حفظك منقّاة '
        'من إشارات تسميع الذكاء الاصطناعي وإحصاءات نشاطك '
        'اليومية المجمّعة لحسابك فقط، ولا تُزامَن إعدادات التطبيق '
        'أو الأذكار أو ملحوظات الأخطاء أو التسجيلات. عائلة '
        'الخادم الاختيارية مساحة مستقلة بأفعال صريحة فقط '
        '(إنشاء/انضمام بدعوة/إدارة أعضاء) وتُرسل فيها الأسماء التي تدخلها (اسم العائلة واسم العرض، واسم الطفل المُدار وعمره الاختياري ودوره) وبصمة كود الدعوة (والكود نفسه عند قبوله) وإصدار الموافقة وملخص التقدم ووقت تحديثه: عائلتك المحلية على '
        'الجهاز لا تُرفع أبدًا، وملخص تقدم أي طفل (آيات محفوظة '
        'وورد ونقاط فقط) لا يُشارك مع أولياء أمور عائلته إلا '
        'بموافقة صريحة مسجلة — من ولي أمر لطفل بلا حساب، ومن '
        'صاحب الحساب نفسه لطفل مرتبط مع تأكيد ولي إن كان عمره '
        'المذكور دون ١٨ — ويمكن إلغاؤها وحذف الملخص في أي وقت. '
        'لم تُختبر المزامنة ضد خادم حي بعد، وجدولا '
        'الخطة/الإحصاءات غير مطبقين على المشروع الحي بعد فتعلن '
        'الواجهة تعذّرهما جزئيًا، وإن كان باقي المخطط مطبقًا، '
        'فالحساب غير مفعّل لمستخدمين بعد، وجدول موافقة مشاركة '
        'تقدم الطفل غير مطبق على المشروع الحي بعد فترفض الواجهة '
        'مشاركة تقدم أي طفل حتى تطبيقه. ملفات العائلة المحلية '
        'والأطفال والحلقات والمعلمين المتطوعين سجلات محلية على '
        'هذا الجهاز فقط ولا تُرسل لأي خادم. استعادة كلمة '
        'المرور وحذف الحساب مبنيّان بتنفيذ إنتاجي لكنهما خاملان '
        'ما لم يُهيَّأ البناء بخادم حساب وقت البناء (والاستعادة '
        'تحتاج رابط عودة مضبوطًا أيضًا): في بناء غير مهيأ لا '
        'يُرسل بريد استعادة ولا يُحذف حساب، والواجهة تعلن ذلك. '
        'في بناء مهيأ وبفعل صريح منك يُرسل بريدك لطلب الاستعادة '
        'ويُحفظ مُتحقق مؤقت في مخزن جهازك الآمن ساعتين (يظهر في '
        'الجرد ويشمله حذف كل البيانات، وإن كان بند الجرد لا يفحص حضوره الفعلي حاليًا)، وحذف الحساب يعيد '
        'مصادقتك ثم يحذف الحساب وبياناته الخادمية فقط وتبقى '
        'بياناتك المحلية. قبل تفعيل الحساب '
        'لمستخدمين تُحدَّث هذه السياسة بالمضيف الفعلي وحقوق '
        'الحذف.',
    titleEn: 'Optional account, complete guest use',
    bodyEn:
        'Guest use on the device is always complete, and '
        'nothing is locked behind an account. The code '
        'contains an optional account client (Supabase Auth) '
        'for later sync and family features, but it is fully '
        'inactive unless the build is configured with a '
        'project URL and public key at build time; only then, '
        'and only by your explicit action, are your email and '
        'password sent to the configured account server, and '
        'only the session tokens are kept in your device '
        'secure storage (never the password), shown in the '
        'privacy inventory and covered by "Delete all data". If a saved access token has expired, opening the account section may automatically send the refresh token alone to renew the session, with no password and no sync. '
        'Progress sync is by explicit button only inside the '
        'account section, never automatic: when you tap it '
        'while signed in, only your memorized ayahs, bookmarks, '
        'last reading position, your memorization plan stripped '
        'of AI tasmee signals, and your daily aggregated '
        'activity statistics for your account are uploaded and '
        'downloaded; app settings, adhkar, error notes, and '
        'recordings are not synced. The optional server family '
        'is a separate space with explicit actions only '
        '(create/join by invite/manage members), sending the names you enter (family and display names, a managed child name, optional age, and role), the invite-code fingerprint (and the code itself when accepting), the consent version, and the progress summary with its update time: your local '
        'family on the device is never uploaded, and any '
        'child progress summary (memorized ayahs, wird, and '
        'points only) is shared with the family guardians '
        'only with recorded explicit consent — from a guardian '
        'for a child without an account, and from the account '
        'holder themselves for a linked child, with guardian '
        'confirmation if their stated age is under 18 — and '
        'can be revoked and the summary deleted at any time. '
        'Sync has not '
        'been tested against a live server yet, and the '
        'plan/statistics tables are not applied to the live '
        'project yet, so the interface declares that part '
        'unavailable; although the rest of the schema is '
        'applied, accounts are not enabled for users yet, and '
        'the child progress-sharing consent table is not '
        'applied to the live project yet, so the interface '
        'refuses sharing any child progress until it is. '
        'Local family, kids, '
        'circles, and volunteer-teacher records are local '
        'records on this device only and are not sent to any '
        'server. Password recovery and account deletion are '
        'built with a production implementation but stay '
        'inactive unless the build is configured with an '
        'account server at build time (recovery also needs a '
        'configured return link): in an unconfigured build no '
        'recovery email is sent and no account is deleted, and '
        'the interface says so. In a configured build, by your '
        'explicit action, your email is sent for the recovery '
        'request and a temporary verifier is kept in your '
        'device secure storage for two hours (listed in the '
        'inventory, covered by delete-all, though the inventory entry does not currently check its actual presence), and account '
        'deletion re-authenticates you, then deletes only the '
        'account and its server data while your local data '
        'stays. Before the account is enabled for users, this '
        'policy will be updated with the actual host and '
        'deletion rights.',
    titleId: 'Akun opsional, tamu lengkap',
    bodyId: 'Penggunaan tamu di perangkat selalu lengkap, dan tidak ada yang terkunci di balik akun. Kode berisi klien akun opsional (Supabase Auth) untuk sinkronisasi dan keluarga nanti, tetapi sepenuhnya tidak aktif kecuali build dikonfigurasi dengan URL proyek dan kunci publik saat build; hanya saat itu, dan hanya atas tindakan eksplisit Anda, email dan kata sandi Anda dikirim ke server akun yang dikonfigurasi, dan hanya token sesi yang disimpan di penyimpanan aman perangkat Anda (tidak pernah kata sandi), ditampilkan dalam inventaris privasi dan tercakup "Hapus semua data". Jika token akses tersimpan telah kedaluwarsa, membuka bagian akun dapat otomatis mengirim token penyegaran saja untuk memperbarui sesi, tanpa kata sandi dan tanpa sinkronisasi. Sinkronisasi kemajuan hanya melalui tombol eksplisit di bagian akun, tidak pernah otomatis: saat Anda mengetuknya dalam keadaan masuk, hanya ayat yang dihafal, penanda, posisi bacaan terakhir, rencana hafalan Anda yang dibersihkan dari sinyal setoran AI, dan statistik aktivitas harian teragregasi akun Anda yang diunggah dan diunduh; pengaturan aplikasi, zikir, catatan kesalahan, dan rekaman tidak disinkronkan. Keluarga server opsional adalah ruang terpisah dengan tindakan eksplisit saja (buat/bergabung dengan undangan/kelola anggota), mengirim nama yang Anda masukkan (nama keluarga dan nama tampilan, nama anak yang dikelola, usia opsional, dan perannya), sidik jari kode undangan (dan kode itu sendiri saat menerima), versi persetujuan, serta ringkasan kemajuan dengan waktu pembaruannya: keluarga lokal Anda di perangkat tidak pernah diunggah, dan ringkasan kemajuan anak mana pun (ayat hafalan, wirid, dan poin saja) hanya dibagikan dengan wali keluarganya dengan persetujuan eksplisit tercatat — dari wali untuk anak tanpa akun, dan dari pemilik akun sendiri untuk anak terhubung, dengan konfirmasi wali jika usia yang disebutkan di bawah 18 — dan dapat dicabut serta ringkasannya dihapus kapan saja. Sinkronisasi belum diuji terhadap server langsung, dan tabel rencana/statistik belum diterapkan ke proyek langsung sehingga antarmuka menyatakan bagian itu belum tersedia; meskipun sisa skema sudah diterapkan, akun belum diaktifkan untuk pengguna, dan tabel persetujuan berbagi kemajuan anak belum diterapkan ke proyek langsung sehingga antarmuka menolak berbagi kemajuan anak mana pun sampai diterapkan. Catatan keluarga lokal, anak, halaqah, dan guru sukarelawan adalah catatan lokal hanya di perangkat ini dan tidak dikirim ke server mana pun. Pemulihan kata sandi dan penghapusan akun dibangun dengan implementasi produksi tetapi tetap tidak aktif kecuali build dikonfigurasi dengan server akun saat build (pemulihan juga memerlukan tautan kembali yang dikonfigurasi): dalam build yang tidak dikonfigurasi tidak ada email pemulihan yang dikirim dan tidak ada akun yang dihapus, dan antarmuka menyatakannya. Dalam build yang dikonfigurasi, atas tindakan eksplisit Anda, email Anda dikirim untuk permintaan pemulihan dan verifikator sementara disimpan di penyimpanan aman perangkat Anda selama dua jam (tercantum dalam inventaris, tercakup hapus-semua, meski entri inventaris saat ini tidak memeriksa keberadaan sebenarnya), dan penghapusan akun mengautentikasi ulang Anda, lalu hanya menghapus akun dan data servernya sedangkan data lokal Anda tetap ada. Sebelum akun diaktifkan untuk pengguna, kebijakan ini akan diperbarui dengan host sebenarnya dan hak penghapusan.',
  ),
  LegalSection(
    titleAr: 'ما يُخزَّن على جهازك',
    bodyAr:
        'محليًا فقط: آخر موضع قراءة والعلامات والآيات المحفوظة، '
        'خطط الورد والحفظ والمراجعة، نتائج الاختبارات وتقدم '
        'التجويد وسجل النشاط، سجلّ ملحوظات التسميع الشخصي '
        '(نوع كل ملحوظة وسورتها وآيتها وتاريخها ومصدرها من '
        'تحليل حقيقي لحفص أو علامة يدوية، وجلسات التحليل '
        'المسجلة؛ النتائج التجريبية لا تدخله ولا يُرسل لأي '
        'خادم)، اختيارات الإعداد الأول الاختياري '
        '(هدف الحفظ والمستوى والرواية الافتراضية والورد) وعلامة '
        'رؤية الترحيب، سجلّ أسباب التذكيرات الهادئة وأوقاتها، '
        'إعدادات التطبيق والإشعارات واللغة '
        'وتصحيح التاريخ الهجري، الموقع المختار (انظر أدناه)، '
        'حالة مزامنة التقدم الاختيارية (ربط الحساب وقواعد الدمج وآخر وقت مزامنة، بلا توكنات)، ونسختان تلقائيتان على الجهاز من بياناتك المحلية المؤهلة (ومنها الموقع والعائلة والأطفال) في التخزين المحلي العادي لا المشفر بكلمة مرور: نسخة ما قبل ترقية شكل البيانات ونسخة أمان قبل الاسترجاع اليدوي؛ لا تدخلان النسخة الاحتياطية ولا تغادران الجهاز، ويمكن حذف كل منهما من صفحة الاسترجاع اليدوي ويشملهما حذف كل البيانات، وعلامة إصدار مخطط البيانات، وبيانات العائلة والأطفال والحلقات وحجوزات المتطوعين '
        'التي تدخلها، وبصمة مملّحة لرقم قفل الوالدين (لا الرقم '
        'نفسه). تُحفظ في تخزين التطبيق المحلي (SharedPreferences) '
        'وملفات مستندات التطبيق، وتظهر في جرد الخصوصية داخل '
        'الإعدادات. على أندرويد النسخ الاحتياطي التلقائي للنظام '
        'معطّل لهذا التطبيق (allowBackup=false)؛ على iOS قد تشملها '
        'نسخة جهازك الاحتياطية بحسب إعداداتك. في مخزن المنصة '
        'الآمن وحده: توكن هوية الجهاز، وتوكنات جلسة الحساب '
        'الاختياري ومُتحقق استعادة كلمة المرور المؤقت إن وُجدا؛ '
        'ويظهر حضور هوية الجهاز وجلسة الحساب في الجرد، أما بند مُتحقق الاستعادة فلا يُفحص حضوره الفعلي حاليًا.',
    titleEn: 'What is stored on your device',
    bodyEn:
        'Locally only: last reading position, bookmarks and '
        'memorized ayahs, wird/memorization/review plans, quiz '
        'results, tajweed progress and activity log, your '
        'personal recitation-note log (each note\'s kind, surah, '
        'ayah, date, and source — real Hafs analysis or a manual '
        'mark — plus recorded analysis sessions; experimental '
        'results never enter it and it is never sent to any '
        'server), your '
        'optional first-setup choices (memorization goal, level, '
        'default riwaya, and wird) and the welcome-seen marker, '
        'the gentle-reminder reason/time ledger, app, '
        'notification and language settings and the Hijri date '
        'correction, your chosen location (below), the family, '
        'the optional progress-sync state (account binding, merge bases, and last sync time, no tokens), two automatic on-device copies of your eligible local data (including location, family, and kids data) in ordinary local storage, not password-encrypted: a pre-upgrade copy and a pre-restore safety copy; neither enters backups or leaves the device, each can be deleted from the manual-restore page, and delete-all covers both, the local data-schema version marker, the family, kids, circles and volunteer-booking data you enter, '
        'and a salted fingerprint of the parent-lock PIN (not '
        'the PIN itself). These live in the app\'s local storage '
        '(SharedPreferences) and app documents, and are listed '
        'in the privacy inventory in Settings. On Android the '
        'OS automatic backup is disabled for this app '
        '(allowBackup=false); on iOS your device backup may '
        'include them depending on your settings. Platform '
        'secure storage alone holds the device identity token '
        'and, if present, the optional account session tokens '
        'and the temporary password-recovery verifier; the device identity and account session presence are '
        'shown in the inventory, while the recovery verifier entry does not currently check its actual presence.',
    titleId: 'Apa yang tersimpan di perangkat Anda',
    bodyId: 'Hanya lokal: posisi membaca terakhir, penanda dan ayat yang dihafal, rencana wirid/hafalan/ulangan, hasil kuis, kemajuan tajwid dan log aktivitas, log catatan bacaan pribadi Anda (jenis setiap catatan, surah, ayat, tanggal, dan sumbernya — analisis Hafs sebenarnya atau tanda manual — ditambah sesi analisis yang tercatat; hasil percobaan tidak pernah masuk ke dalamnya dan ia tidak pernah dikirim ke server mana pun), pilihan pengaturan pertama opsional Anda (target hafalan, tingkat, riwayat bawaan, dan wirid) dan penanda sambutan telah dilihat, catatan alasan/waktu pengingat lembut, pengaturan aplikasi, notifikasi dan bahasa serta koreksi tanggal Hijriah, lokasi pilihan Anda (di bawah), keadaan sinkronisasi kemajuan opsional (ikatan akun, basis penggabungan, dan waktu sinkronisasi terakhir, tanpa token), dua salinan otomatis di perangkat dari data lokal Anda yang memenuhi syarat (termasuk lokasi, keluarga, dan data anak) dalam penyimpanan lokal biasa, bukan terenkripsi kata sandi: salinan sebelum peningkatan dan salinan pengaman sebelum pemulihan; keduanya tidak masuk cadangan atau meninggalkan perangkat, masing-masing dapat dihapus dari halaman pemulihan manual, dan hapus-semua mencakup keduanya, penanda versi skema data lokal, data keluarga, anak, halaqah dan pemesanan sukarelawan yang Anda masukkan, dan sidik jari bergaram PIN kunci orang tua (bukan PIN itu sendiri). Semua ini berada di penyimpanan lokal aplikasi (SharedPreferences) dan dokumen aplikasi, dan tercantum dalam inventaris privasi di Pengaturan. Di Android cadangan otomatis sistem operasi dinonaktifkan untuk aplikasi ini (allowBackup=false); di iOS cadangan perangkat Anda mungkin mencakupnya tergantung pengaturan Anda. Penyimpanan aman platform saja yang menyimpan token identitas perangkat dan, jika ada, token sesi akun opsional serta verifikator pemulihan kata sandi sementara; keberadaan identitas perangkat dan sesi akun ditampilkan dalam inventaris, sedangkan entri verifikator pemulihan saat ini tidak memeriksa keberadaan sebenarnya.',
  ),
  LegalSection(
    titleAr: 'التسجيل الصوتي على الجهاز',
    bodyAr:
        'لا يُستخدم الميكروفون إلا عندما تضغط زر التسجيل بنفسك '
        'وتمنح الإذن. يُحفظ التسجيل ملفًا صوتيًا في مجلد '
        'تسجيلات التطبيق على جهازك، ويبقى هناك حتى تحذفه بنفسك '
        'من شاشة التسميع أو عبر «حذف كل البيانات المحلية» في '
        'الإعدادات؛ لا يُحذف تلقائيًا بعد التحليل. ملفات الصوت '
        'التي تختارها من جهازك للمشغل المحلي تُنسخ إلى مجلد '
        'التطبيق وتبقى حتى تحذفها من المشغل أو عبر «حذف كل '
        'البيانات» الذي يشملها والدروس المحلية وحزم المحتوى. '
        'لا بحث صوتيًا في '
        'التطبيق: حقول البحث نصية، وإن أمليت بزر ميكروفون لوحة '
        'مفاتيح جهازك فالإملاء خدمة جهازك/لوحة مفاتيحك وقد '
        'يعالج الصوت على خوادم مقدّمها بحسب إعداداتك؛ التطبيق '
        'لا يسجّل صوت البحث ولا يتعرّف عليه ولا يتحكم في ذلك.',
    titleEn: 'Voice recording on the device',
    bodyEn:
        'The microphone is used only when you press record '
        'yourself and grant permission. The recording is saved '
        'as an audio file in the app\'s recordings folder on '
        'your device and stays there until you delete it from '
        'the tasmee screen or via "Delete all local data" in '
        'Settings; it is not auto-deleted after analysis. Audio '
        'files you pick from your device for the local player '
        'are copied into the app folder and remain until you '
        'delete them from the player or via "Delete all data", '
        'which also covers local lessons and content packs. '
        'The app has no voice '
        'search: search fields are text fields, and if you '
        'dictate with your device keyboard\'s microphone button, '
        'dictation is your device/keyboard service and may '
        'process audio on its provider\'s servers depending on '
        'your settings; the app does not record or recognize '
        'search audio and does not control that.',
    titleId: 'Rekaman suara di perangkat',
    bodyId: 'Mikrofon hanya digunakan saat Anda sendiri menekan rekam dan memberikan izin. Rekaman tersimpan sebagai berkas audio di folder rekaman aplikasi di perangkat Anda dan tetap di sana sampai Anda menghapusnya dari layar setoran atau melalui "Hapus semua data lokal" di Pengaturan; ia tidak dihapus otomatis setelah analisis. Berkas audio yang Anda pilih dari perangkat untuk pemutar lokal disalin ke folder aplikasi dan tetap ada sampai Anda menghapusnya dari pemutar atau melalui "Hapus semua data", yang juga mencakup pelajaran lokal dan paket konten. Aplikasi tidak memiliki pencarian suara: kolom pencarian adalah kolom teks, dan jika Anda mendikte dengan tombol mikrofon papan ketik perangkat, dikte adalah layanan perangkat/papan ketik Anda dan mungkin memproses audio di server penyedianya tergantung pengaturan Anda; aplikasi tidak merekam atau mengenali audio pencarian dan tidak mengendalikan hal itu.',
  ),
  LegalSection(
    titleAr: 'ما يُرسل عند طلب التحليل',
    bodyAr:
        'لا يُرفع أي صوت إلا عندما تطلب التحليل بنفسك. يُرسل '
        'حينها: ملف التسجيل، ورقم السورة ونطاق الآيات والرواية '
        '(حفص فقط للتصحيح الآلي)، ومدة الصوت عند الحاجة، '
        'ومفتاح منع تكرار عشوائي في ذاكرة التطبيق فقط '
        '(Idempotency-Key) لا يخزّن الخادم خامَه بل هاشه مع هاش '
        'بصمة التسجيل والنطاق وهاش الهوية افتراضيًا ٢٤ ساعة '
        'لإعادة مهمتك نفسها عند إعادة الرفع بلا خصم حصة ثانٍ، '
        'وعند أول تحليل فقط يسجّل التطبيق هوية جهاز مجهولة لدى '
        'خدمة التحليل: معرّف عشوائي يولّده الخادم بلا حساب ولا '
        'بيانات شخصية، ويُحفظ توكنه في مخزن جهازك الآمن ويُرفق '
        'بطلبات التحليل للحصة اليومية وملكية المهمة؛ لا تسجيل '
        'عند فتح التطبيق ولا بلا تحليل، ولا يُرسل معرّف '
        'X-Client-Id القديم مع توكن الجهاز. اسم الملف المرفوع '
        'مشتق من اسم ملف التسجيل المحلي (طابع زمني). لا يُرسل '
        'موقعك ولا تقدمك ولا بيانات عائلتك مع طلب التحليل. '
        'عنوان خدمة التحليل الافتراضي في الكود محلي للتطوير في '
        'debug فقط؛ لا خدمة إنتاج مضبوطة بعد، وبناء الإصدار '
        'بلا عنوان مضبوط يرفض الرفع محليًا. خادم تجربة التحليل '
        'المؤقت يوجد في debug ونسخة التجربة فقط: إن أدخلت عنوانه '
        'ومفتاحه بنفسك يُحفظان على جهازك فقط (المفتاح في مخزن '
        'المنصة الآمن، ولا يدخلان النسخة الاحتياطية) ويُرسل '
        'الصوت ونطاق الآيات ومفتاح البوابة وهوية جهاز تجربة '
        'منفصلة ومفتاح منع تكرار إلى العنوان الذي اخترته، '
        'واختبار الاتصال بضغطتك يتصل به بمفتاح البوابة وبلا صوت '
        'فيكشف عنوان IP كأي طلب شبكة؛ في النسخة العادية لا شاشة '
        'تجربة وأي بقايا تجربة تُمسح تلقائيًا، وبلا إدخال لا '
        'يُرسل شيء.',
    titleEn: 'What is sent when you request analysis',
    bodyEn:
        'No audio is uploaded unless you request analysis '
        'yourself. Then the app sends: the recording file, the '
        'surah and ayah range and riwaya (Hafs only for AI '
        'correction), the audio duration when needed, a random '
        'anti-duplicate key held only in app memory '
        '(Idempotency-Key); the server stores only its hash, with '
        'hashes of the recording fingerprint and identity, for 24 '
        'hours by default so a re-upload returns your original job '
        'with no second quota charge, and — '
        'only at your first analysis — an anonymous device '
        'identity registered with the analysis service: a '
        'random server-generated identifier with no account and '
        'no personal data, whose token is kept in your device '
        'secure storage and attached to analysis requests for '
        'the daily quota and job ownership. Nothing is '
        'registered when you merely open the app or without '
        'analysis, and the legacy X-Client-Id is not sent '
        'alongside the device token. '
        'The uploaded filename derives from the local recording '
        'filename (a timestamp). Your location, progress, and '
        'family data are not sent with an analysis request. '
        'The default analysis address in code is a local '
        'development one in debug only; no production service '
        'is configured yet, and a release build with no '
        'configured address refuses upload locally. The '
        'temporary trial analysis server exists in debug and '
        'trial builds only: if you enter its address and key '
        'yourself they are stored only on your device (the key '
        'in platform secure storage, never in backups) and '
        'audio, ayah range, the gate key, a separate trial '
        'device identity, and an anti-duplicate key go to the '
        'address you chose; the connection test, at your tap, '
        'contacts it with the gate key and no audio, revealing '
        'your IP as any network request does; ordinary builds '
        'have no trial screen, any trial leftovers are wiped '
        'automatically, and with nothing entered nothing is '
        'sent.',
    titleId: 'Apa yang dikirim saat Anda meminta analisis',
    bodyId: 'Tidak ada audio yang diunggah kecuali Anda sendiri meminta analisis. Kemudian aplikasi mengirim: berkas rekaman, rentang surah dan ayat serta riwayat (hanya Hafs untuk koreksi AI), durasi audio bila diperlukan, kunci antiduplikat acak yang hanya disimpan dalam memori aplikasi (Idempotency-Key); server hanya menyimpan hash-nya, beserta hash sidik jari rekaman dan identitas, selama 24 jam secara bawaan agar unggahan ulang mengembalikan pekerjaan asli Anda tanpa biaya kuota kedua, dan — hanya pada analisis pertama Anda — identitas perangkat anonim yang didaftarkan ke layanan analisis: pengenal acak yang dibuat server tanpa akun dan tanpa data pribadi, yang tokennya disimpan di penyimpanan aman perangkat Anda dan dilampirkan pada permintaan analisis untuk kuota harian dan kepemilikan pekerjaan. Tidak ada yang didaftarkan saat Anda sekadar membuka aplikasi atau tanpa analisis, dan X-Client-Id lama tidak dikirim bersama token perangkat. Nama berkas yang diunggah berasal dari nama berkas rekaman lokal (stempel waktu). Lokasi, kemajuan, dan data keluarga Anda tidak dikirim bersama permintaan analisis. Alamat analisis bawaan dalam kode adalah alamat pengembangan lokal hanya dalam debug; belum ada layanan produksi yang dikonfigurasi, dan build rilis tanpa alamat yang dikonfigurasi menolak unggahan secara lokal. Server analisis uji coba sementara hanya ada dalam build debug dan uji coba: jika Anda sendiri memasukkan alamat dan kuncinya, keduanya hanya tersimpan di perangkat Anda (kunci di penyimpanan aman platform, tidak pernah dalam cadangan) dan audio, rentang ayat, kunci gerbang, identitas perangkat uji coba terpisah, dan kunci antiduplikat pergi ke alamat yang Anda pilih; uji koneksi, atas ketukan Anda, menghubunginya dengan kunci gerbang dan tanpa audio, mengungkapkan IP Anda sebagaimana permintaan jaringan mana pun; build biasa tidak memiliki layar uji coba, sisa uji coba apa pun dihapus otomatis, dan tanpa masukan tidak ada yang dikirim.',
  ),
  LegalSection(
    titleAr: 'ماذا يفعل الباك إند الحالي بالصوت',
    bodyAr:
        'الباك إند الحالي في المشروع يخزّن جسم الطلب مؤقتًا أثناء الرفع (ذاكرة حتى 1MiB ثم ملف مؤقت يُغلق بنهاية الطلب)، ويكتب الصوت ملفًا '
        'مؤقتًا أثناء الانتظار في الطابور والتحليل، ثم يحذفه '
        'عند انتهاء المهمة نجاحًا أو فشلًا، وكذلك عند رفض '
        'الطلب أو امتلاء الطابور، ويعيد علم audio_deleted. '
        'الكود نفسه لا يكتب الصوت في قاعدة بيانات ولا يسجّله '
        'في سجلّات. نتيجة المهمة (نطاق الآيات والأخطاء '
        'المكتشفة والطوابع الزمنية ومعرّف هوية الجهاز) تُحفظ '
        'لقراءتها بعد انتهائها ثم تُحذف تلقائيًا بعد مدة '
        'احتفاظ قصيرة (ساعة افتراضيًا في الكود الحالي)؛ '
        'وعدّادات الحصة اليومية تُحذف بعد ~48 ساعة. عنوان IP '
        'اتصالك يُستخدم في ذاكرة العملية فقط لحدّ معدل '
        'الطلبات (نافذة 60 ثانية) ولا يُكتب في قاعدة أو '
        'سجلّات التطبيق، والمقاييس التشغيلية مجمعة بلا '
        'هويات. افتراضيًا '
        'هذا كله في ذاكرة عملية الخادم، واختياريًا في مخزن '
        'دائم (Redis/Postgres) بلا صوت أبدًا إن فعّله المشغّل. '
        'وإن توقفت العملية قسرًا أثناء مهمة فقد يبقى الملف المؤقت: مسح اليتامى عند الإقلاع التالي يعمل فقط إن ضبط المشغّل مجلدًا مؤقتًا مخصصًا، وبلا ضبطه يبقى الملف في مجلد النظام المؤقت حتى تنظيفه. سجلات أي مضيف '
        ''
        'مستقبلي (مثل عناوين IP) خارج هذا الكود ويجب توثيقها '
        'قبل الإطلاق.',
    titleEn: 'What the current backend does with audio',
    bodyEn:
        'The current backend in this project spools the request body while it uploads (memory up to 1 MiB, then a temp file closed at the end of the request), and writes the uploaded '
        'audio to a temporary file while it waits in the queue '
        'and is analyzed, then deletes it when the job finishes '
        '(success or failure), and also on rejection or a full '
        'queue, returning an audio_deleted flag. The code '
        'itself does not put audio in a database or log it. '
        'The job result (ayah range, detected errors, '
        'timestamps, device identity) is kept so you can read '
        'it, then deleted automatically after a short retention '
        '(one hour by default in the current code); daily '
        'quota counters are deleted after ~48 hours. Your '
        'connection IP is used only in process memory for '
        'rate limiting (a 60-second window), is not written '
        'to a database or the application logs, and '
        'operational metrics are aggregate with no identities. '
        'By default this '
        'all lives in the server process memory, and optionally '
        'in a durable store (Redis/Postgres) — never with '
        'audio — if the operator enables it. If the process is '
        'killed mid-job the temp file may remain: the orphan sweep at next startup runs only if the operator configured a dedicated temp directory; without one the file stays in the system temp folder until that is cleaned. Any future host logs (such '
        ''
        'as IP addresses) are outside this code and must be '
        'documented before launch.',
    titleId: 'Apa yang dilakukan backend saat ini dengan audio',
    bodyId: 'Backend saat ini dalam proyek ini menampung badan permintaan sementara selama pengunggahan (memori hingga 1 MiB, lalu berkas sementara yang ditutup pada akhir permintaan), dan menulis audio ke berkas sementara selama menunggu dalam antrean dan dianalisis, lalu menghapusnya saat pekerjaan selesai (berhasil atau gagal), dan juga saat penolakan atau antrean penuh, mengembalikan tanda audio_deleted. Kode itu sendiri tidak menaruh audio dalam basis data atau mencatatnya. Hasil pekerjaan (rentang ayat, kesalahan yang terdeteksi, stempel waktu, identitas perangkat) disimpan agar Anda dapat membacanya, lalu dihapus otomatis setelah retensi singkat (satu jam secara bawaan dalam kode saat ini); penghitung kuota harian dihapus setelah ~48 jam. IP koneksi Anda hanya digunakan dalam memori proses untuk pembatasan laju (jendela 60 detik), tidak ditulis ke basis data atau log aplikasi, dan metrik operasional bersifat agregat tanpa identitas. Secara bawaan semua ini berada dalam memori proses server, dan secara opsional dalam penyimpanan tahan lama (Redis/Postgres) — tidak pernah bersama audio — jika operator mengaktifkannya. Jika proses dimatikan di tengah pekerjaan, berkas sementara mungkin tetap ada: pembersihan berkas yatim pada awal berikutnya hanya berjalan jika operator mengonfigurasi folder sementara khusus; tanpanya berkas tetap di folder sementara sistem sampai folder itu dibersihkan. Log host masa depan mana pun (seperti alamat IP) berada di luar kode ini dan harus didokumentasikan sebelum peluncuran.',
  ),
  LegalSection(
    titleAr: 'الموقع',
    bodyAr:
        'الموقع اختياري تمامًا: لا يُطلب الإذن إلا عندما تضغط '
        '«استخدام موقعي الحالي» بنفسك، وتُقرأ قراءة واحدة بدقة '
        'متوسطة بلا تتبّع مستمر، وتُقرَّب الإحداثيات لثلاث '
        'خانات عشرية (~100 متر) قبل حفظها على جهازك لمواقيت '
        'الصلاة والقبلة فقط. لا يُرسل الموقع لأي خادم من '
        'التطبيق الحالي. البديل دائمًا: اختيار مدينة أو إدخال '
        'إحداثيات يدويًا بلا إذن، أو الافتراضي (القاهرة).',
    titleEn: 'Location',
    bodyEn:
        'Location is fully optional: permission is requested '
        'only when you press "Use my current location" '
        'yourself, one medium-accuracy reading is taken with '
        'no continuous tracking, and coordinates are rounded '
        'to three decimal places (~100 m) before being saved '
        'on your device for prayer times and qibla only. The '
        'current app does not send location to any server. '
        'Alternatives always exist: pick a city or enter '
        'coordinates manually with no permission, or use the '
        'default (Cairo).',
    titleId: 'Lokasi',
    bodyId: 'Lokasi sepenuhnya opsional: izin hanya diminta saat Anda sendiri menekan "Gunakan lokasi saya saat ini", satu pembacaan akurasi sedang diambil tanpa pelacakan terus-menerus, dan koordinat dibulatkan ke tiga tempat desimal (~100 m) sebelum disimpan di perangkat Anda hanya untuk waktu salat dan kiblat. Aplikasi saat ini tidak mengirim lokasi ke server mana pun. Alternatif selalu ada: pilih kota atau masukkan koordinat manual tanpa izin, atau gunakan bawaan (Kairo).',
  ),
  LegalSection(
    titleAr: 'الإشعارات',
    bodyAr:
        'إشعارات الأذان والورد والتذكيرات الهادئة الاختيارية '
        '(مراجعة مستحقة أو ورد متأخر، بحد أقصى إشعارين في '
        'اليوم) محلية مجدولة على جهازك '
        '(flutter_local_notifications)، بلا خادم دفع وبلا '
        'معرّف دفع. تُحسب من مواقيت مكانك المختار وخططك '
        'وإعداداتك المحلية، ويُحفظ سجلّ صغير بأسباب التذكيرات '
        'الهادئة وأوقاتها على الجهاز فقط لمنع التكرار. تتحكم '
        'فيها من الإعدادات ومن أذونات النظام (الإشعارات، '
        'والجدولة الدقيقة على أندرويد).',
    titleEn: 'Notifications',
    bodyEn:
        'Adhan, wird, and optional gentle smart reminders (a '
        'due review or a behind wird, at most two a day) are '
        'local, scheduled on your device '
        '(flutter_local_notifications), with no push server and '
        'no push identifier. They are computed from your chosen '
        'place\'s prayer times, your plans, and your local '
        'settings; a small on-device ledger of reminder reasons '
        'and times prevents repeats. You control them in '
        'Settings and in OS permissions (notifications, and '
        'exact alarms on Android).',
    titleId: 'Notifikasi',
    bodyId: 'Azan, wirid, dan pengingat cerdas lembut opsional (ulangan yang jatuh tempo atau wirid yang tertinggal, paling banyak dua sehari) bersifat lokal, terjadwal di perangkat Anda (flutter_local_notifications), tanpa server push dan tanpa pengenal push. Keduanya dihitung dari waktu salat tempat pilihan Anda, rencana Anda, dan pengaturan lokal Anda; catatan kecil di perangkat tentang alasan dan waktu pengingat mencegah pengulangan. Anda mengendalikannya di Pengaturan dan dalam izin sistem operasi (notifikasi, dan alarm eksak di Android).',
  ),
  LegalSection(
    titleAr: 'لا إعلانات ولا تتبّع ولا بيع بيانات',
    bodyAr:
        'الكود الحالي لا يحتوي حزم إعلانات أو تحليلات أو '
        'تتبّع أو تقارير أعطال خارجية، ولا يبيع بيانات. المحتوى '
        'الديني (المصحف والأذكار والحديث والتفسير والدروس) '
        'مدمج في التطبيق ويعمل دون شبكة. بث/تنزيل تسجيلات '
        'القراء غير مفعّل بعد لعدم اكتمال تحقق التراخيص، فلا '
        'يتصل التطبيق الحالي بمصدر صوت خارجي للقراء. وتنزيل '
        'حزم المحتوى الاختيارية (ترجمات/روايات) مفعّل من '
        'صفحة الحزم أو بوابة تنزيل المحتوى وبضغطتك فقط: تُجلب الملفات عبر HTTPS من '
        'isghaa.vercel.app/packs (استضافة Vercel لموقع '
        'المشروع) وتُتحقق بصمة SHA-256 لكل ملف قبل تثبيته '
        'محليًا، دون حساب أو معرّف تتبّع؛ لكن التنزيل نفسه '
        'يكشف للمضيف عنوان IP والحزمة المطلوبة وبيانات طلب '
        'الشبكة المعتادة. المصحف (حفص) والأذكار والصلاة '
        'وترجمتا الإنجليزية والإندونيسية مضمّنة في التطبيق '
        'وتعمل دون اتصال؛ بقية الترجمات والروايات تُنزَّل '
        'مرة واحدة بضغطتك ثم تعمل دون اتصال، وإن حذفت '
        'حزمتها أو تلفت طُلب تنزيلها من جديد، ولا يُعرض '
        'بديل من لغة أو رواية أخرى مكانها. والحزم المنزلة '
        'تُحذف من '
        'صفحة الحزم أو بحذف كل البيانات المحلية.',
    titleEn: 'No ads, tracking, or data sale',
    bodyEn:
        'The current code contains no advertising, analytics, '
        'tracking, or external crash-reporting packages, and '
        'does not sell data. Religious content (mushaf, '
        'adhkar, hadith, tafsir, lessons) is bundled in the '
        'app and works offline. Reciter streaming/downloads '
        'are not enabled yet pending license verification, so '
        'the current app does not contact an external reciter-'
        'audio source. Optional content-pack downloads '
        '(translations/riwayat) are enabled from the packs '
        'page or a content download gate, at your tap only: files are fetched over '
        'HTTPS from isghaa.vercel.app/packs (the project '
        'site hosting on Vercel) and every file is verified '
        'by its SHA-256 fingerprint before local install, '
        'with no account or tracking identifier; but the '
        'download itself reveals your IP address, the '
        'requested pack, and ordinary network request data '
        'to the host. The mushaf (Hafs), adhkar, prayer times '
        'and the English and Indonesian translations are '
        'bundled in the app and work offline; the other '
        'translations and riwayat download once at your tap '
        'and then work offline, and if a pack is deleted or '
        'corrupt you will be asked to download it again — no '
        'other language or riwaya is shown in its place. '
        'Downloaded packs can be deleted from the packs page '
        'or by deleting all local data.',
    titleId: 'Tanpa iklan, pelacakan, atau penjualan data',
    bodyId: 'Kode saat ini tidak mengandung paket iklan, analitik, pelacakan, atau pelaporan kerusakan eksternal, dan tidak menjual data. Konten keagamaan (mushaf, zikir, hadis, tafsir, pelajaran) dibundel dalam aplikasi dan bekerja luring. Streaming/unduhan qari belum diaktifkan menunggu verifikasi lisensi, jadi aplikasi saat ini tidak menghubungi sumber audio qari eksternal. Unduhan paket konten opsional (terjemahan/riwayat) diaktifkan hanya dari halaman paket atau gerbang unduhan konten, atas ketukan Anda: berkas diambil melalui HTTPS dari isghaa.vercel.app/packs (hosting situs proyek di Vercel) dan setiap berkas diverifikasi dengan sidik jari SHA-256 sebelum dipasang secara lokal, tanpa akun atau pengenal pelacakan; tetapi unduhan itu sendiri mengungkapkan alamat IP Anda, paket yang diminta, dan data permintaan jaringan biasa kepada host. Mushaf (Hafs), zikir, waktu salat, serta terjemahan Inggris dan Indonesia terpasang di aplikasi dan bekerja luring; terjemahan lain dan riwayat diunduh sekali atas ketukan Anda lalu bekerja luring, dan jika paket dihapus atau rusak Anda akan diminta mengunduhnya lagi — bahasa atau riwayat lain tidak ditampilkan menggantikannya. Paket terunduh dapat dihapus dari halaman paket atau dengan menghapus semua data lokal.',
  ),
  LegalSection(
    titleAr: 'النسخ الاحتياطي والتصدير بيدك',
    bodyAr:
        'النسخة الاحتياطية المحلية التي تصنعها من الإعدادات '
        'ملف مشفّر بكلمة مرور تختارها بتشفير قياسي (Argon2id + '
        'XChaCha20-Poly1305، صيغة v2) يشمل بياناتك المحلية '
        'المعروفة (ومنها الموقع والعائلة والأطفال) ولا يشمل '
        'أبدًا عنوان/مفتاح خادم التجربة ولا توكن هوية الجهاز '
        'ولا ملفات الصوت نفسها ولا حزم المحتوى ومانيفستها؛ '
        'نسيان كلمة المرور يعني تعذّر الاستعادة نهائيًا، فاحفظ '
        'الملف وكلمة المرور منفصلين. النسخ القديمة غير المشفّرة '
        '(v1) تُستورد للترحيل فقط مع تحذير، ولا تُنشأ من جديد. '
        'تصدير العائلة منفصل ومحمي بكلمة مرور بتشفير قياسي '
        '(Argon2id + ChaCha20-Poly1305). أي ملف تشاركه بنفسك '
        'يخرج عن سيطرة التطبيق.',
    titleEn: 'Backups and exports are in your hands',
    bodyEn:
        'The local backup you create in Settings is a file '
        'encrypted with a password you choose, using standard '
        'encryption (Argon2id + XChaCha20-Poly1305, format v2), '
        'containing your known local data (including location, '
        'family, and kids data), never the development-tunnel '
        'address/key, never the device identity token, and '
        'never the audio files themselves, and never content '
        'packs or their manifest; '
        'forgetting the password makes restore impossible, so '
        'keep the file and password separate. Old unencrypted '
        'backups (v1) import for migration only, with a warning, '
        'and are never created again. Family export is separate '
        'and password-protected with standard encryption '
        '(Argon2id + ChaCha20-Poly1305). Any file you share '
        'yourself leaves the app\'s control.',
    titleId: 'Cadangan dan ekspor ada di tangan Anda',
    bodyId: 'Cadangan lokal yang Anda buat di Pengaturan adalah berkas terenkripsi dengan kata sandi pilihan Anda, menggunakan enkripsi standar (Argon2id + XChaCha20-Poly1305, format v2), berisi data lokal Anda yang dikenal (termasuk lokasi, keluarga, dan data anak), tidak pernah alamat/kunci server uji coba, tidak pernah token identitas perangkat, dan tidak pernah berkas audio itu sendiri, dan tidak pernah paket konten atau manifesnya; melupakan kata sandi membuat pemulihan mustahil, jadi simpan berkas dan kata sandi terpisah. Cadangan lama tanpa enkripsi (v1) diimpor hanya untuk migrasi, dengan peringatan, dan tidak pernah dibuat lagi. Ekspor keluarga terpisah dan terlindungi kata sandi dengan enkripsi standar (Argon2id + ChaCha20-Poly1305). Berkas apa pun yang Anda bagikan sendiri keluar dari kendali aplikasi.',
  ),
  LegalSection(
    titleAr: 'الحذف والتحكم',
    bodyAr:
        'من الإعدادات ترى جرد مفاتيح التخزين المحلي وحضور هوية الجهاز وجلسة الحساب في المخزن الآمن (لا حضور مُتحقق الاستعادة، ولا قائمة بملفات الصوت/الحزم التي تُدار من شاشاتها)، '
        'وتستطيع «حذف كل البيانات المحلية» (بتأكيد مزدوج): '
        'يحذف كل مفاتيح التخزين المحلي بما فيها الأسرار، '
        'وتوكن هوية الجهاز من المخزن الآمن، '
        'ومجلدات التسجيلات والصوت المستورد والدروس المحلية '
        'وحزم المحتوى، وملفي تصدير العائلة والنسخة '
        'الاحتياطية داخل مستندات التطبيق، ونسخة تقرير PDF '
        'المؤقتة لمشاركة النظام في ذاكرة التطبيق المؤقتة، '
        'ويلغي الإشعارات '
        'المجدولة، ويحذف تنزيلات القراء إن كان مديرها مربوطًا، '
        'مع تقرير بما نجح وفشل. حدوده الحالية: لا يشمل '
        'نسخًا صنعتها خارج التطبيق ولا نسخة نظام التشغيل '
        'الاحتياطية. حذف التطبيق نفسه يخضع لسلوك نظام '
        'التشغيل.',
    titleEn: 'Deletion and control',
    bodyEn:
        'In Settings you can see an inventory of local-storage keys and whether the device identity and account session are present in secure storage (not the recovery verifier presence, and not a list of audio files or packs, which are managed from their own screens) and use '
        '"Delete all '
        'local data" (double confirmation): it removes all '
        'local-storage keys including secrets, the device '
        'identity token from secure storage, the recordings, '
        'imported-audio, local-lessons, and content-pack '
        'folders, the family-export and backup files inside '
        'app documents, and the temporary progress-report PDF '
        'copy for system sharing in the app cache, cancels '
        'scheduled notifications, and '
        'deletes reciter downloads if their manager is '
        'connected, with a report of what succeeded and '
        'failed. Its current limits: it does not cover '
        'copies you made outside the app, or your OS backup. '
        'Deleting the app itself follows OS behavior.',
    titleId: 'Penghapusan dan kendali',
    bodyId: 'Di Pengaturan Anda dapat melihat inventaris kunci penyimpanan lokal dan apakah identitas perangkat serta sesi akun ada di penyimpanan aman (bukan keberadaan verifikator pemulihan, dan bukan daftar berkas audio atau paket, yang dikelola dari layarnya sendiri) dan menggunakan "Hapus semua data lokal" (konfirmasi ganda): ia menghapus semua kunci penyimpanan lokal termasuk rahasia, token identitas perangkat dari penyimpanan aman, folder rekaman, audio impor, pelajaran lokal, dan paket konten, berkas ekspor keluarga dan cadangan di dalam dokumen aplikasi, dan salinan sementara PDF laporan kemajuan untuk berbagi sistem dalam tembolok aplikasi, membatalkan notifikasi terjadwal, dan menghapus unduhan qari jika pengelolanya terhubung, dengan laporan apa yang berhasil dan gagal. Batasnya saat ini: ia tidak mencakup salinan yang Anda buat di luar aplikasi, atau cadangan sistem operasi Anda. Menghapus aplikasi itu sendiri mengikuti perilaku sistem operasi.',
  ),
  LegalSection(
    titleAr: 'الأطفال',
    bodyAr:
        'وضع الأطفال محلي بالكامل: اسم مستعار اختياري وعمر '
        'تقريبي اختياري وتقدم ونجوم على الجهاز، بلا حساب طفل '
        'ولا محادثة ولا إعلانات ولا مقارنة/ترتيب. لا يُنشأ ملف '
        'الطفل ولا يُضاف ابن إلى العائلة إلا بتأكيد موافقة ولي '
        'الأمر داخل التطبيق. قفل الوالدين برقم سري تُحفظ بصمته '
        'المملّحة فقط. بيانات العائلة المحلية يدخلها وليّ الأمر '
        'على الجهاز نفسه ولا تُرسل لخادم. عائلة الخادم '
        'الاختيارية لا تُنشأ ولا يُشارك فيها ملخص تقدم طفل إلا '
        'بأفعال صريحة وموافقة مسجلة كما في قسم الحساب أعلاه، '
        'وهي غير مفعّلة لمستخدمين بعد. يمكن حذف '
        'بيانات الأطفال أو العائلة وحدها من الإعدادات ← '
        'الخصوصية، أو حذف ملف الطفل من إعدادات ولي الأمر داخل '
        'وضع الأطفال.',
    titleEn: 'Children',
    bodyEn:
        'Kids mode is fully local: an optional nickname, '
        'optional approximate age, progress and stars on the '
        'device, with no child account, chat, ads, or '
        'comparison/ranking. A child profile is created, and a '
        'child is added to the family, only after guardian '
        'consent is confirmed in the app. The parent lock '
        'stores only a salted fingerprint of the PIN. Local '
        'family data is entered by the guardian on the same '
        'device and is not sent to a server. The optional '
        'server family is created, and a child progress '
        'summary shared in it, only by explicit actions with '
        'recorded consent as in the account section above, '
        'and it is not enabled for users yet. Kids '
        'or family data can be deleted on its own from '
        'Settings → Privacy, or the child profile from the '
        'parent settings inside kids mode.',
    titleId: 'Anak-anak',
    bodyId: 'Mode anak sepenuhnya lokal: nama panggilan opsional, perkiraan usia opsional, kemajuan dan bintang di perangkat, tanpa akun anak, obrolan, iklan, atau perbandingan/peringkat. Profil anak dibuat, dan anak ditambahkan ke keluarga, hanya setelah persetujuan wali dikonfirmasi di aplikasi. Kunci orang tua hanya menyimpan sidik jari bergaram PIN. Data keluarga lokal dimasukkan oleh wali di perangkat yang sama dan tidak dikirim ke server. Keluarga server opsional dibuat, dan ringkasan kemajuan anak dibagikan di dalamnya, hanya dengan tindakan eksplisit dan persetujuan tercatat sebagaimana bagian akun di atas, dan belum diaktifkan untuk pengguna. Data anak atau keluarga dapat dihapus sendiri dari Pengaturan → Privasi, atau profil anak dari pengaturan orang tua di mode anak.',
  ),
  LegalSection(
    titleAr: 'تغيّرات مستقبلية',
    bodyAr:
        'تفعيل الحساب الاختياري لمستخدمين والمزامنة وبث '
        'القراء وجلسات المعلمين المباشرة وخدمة التحليل '
        'الإنتاجية ليست مفعّلة لمستخدمين بعد (بعض عميلها موجود خاملًا بلا إعداد بناء). قبل تفعيل أيٍّ منها يجب '
        'تحديث هذه السياسة بما يُجمع فعلًا وأين يُحفظ ومدة '
        'حفظه وحقوق الحذف، وإعلام المستخدم داخل التطبيق.',
    titleEn: 'Future changes',
    bodyEn:
        'Enabling the optional account for users, sync, '
        'reciter streaming, live teacher sessions, and a '
        'production analysis service are not enabled for users '
        'yet (some client code exists, inactive without build configuration). Before enabling '
        'any of them, this policy must be updated with what '
        'is actually collected, where it is stored, retention, '
        'and deletion rights, and users informed in the app.',
    titleId: 'Perubahan masa depan',
    bodyId: 'Mengaktifkan akun opsional untuk pengguna, sinkronisasi, streaming qari, sesi guru langsung, dan layanan analisis produksi belum diaktifkan untuk pengguna (sebagian kode klien ada, tidak aktif tanpa konfigurasi build). Sebelum mengaktifkan salah satunya, kebijakan ini harus diperbarui dengan apa yang sebenarnya dikumpulkan, di mana disimpan, retensi, dan hak penghapusan, dan pengguna diberi tahu dalam aplikasi.',
  ),
];

/// أقسام مسودة شروط الاستخدام كما يعمل الكود اليوم.
const List<LegalSection> kTermsSections = [
  LegalSection(
    titleAr: 'حالة هذه الوثيقة',
    bodyAr:
        'هذه مسودة شروط قبل الإطلاق (آخر تدقيق للكود: '
        '$kLegalDraftDate). لا خدمة إنتاجية ولا جهة مشغّلة '
        'منشورة بعد؛ قبل أي نشر عام تُستكمل هوية المشغّل وجهة '
        'الاتصال والقانون الواجب التطبيق بعد مراجعة قانونية. '
        'استخدامك نسخة تطويرية يعني قبولك أنها تجريبية.',
    titleEn: 'Status of this document',
    bodyEn:
        'These are pre-launch draft terms (code last audited: '
        '$kLegalDraftDate). There is no production service or '
        'published operator yet; before any public release the '
        'operator identity, contact, and governing law must be '
        'completed after legal review. Using a development '
        'build means accepting that it is experimental.',
    titleId: 'Status dokumen ini',
    bodyId:
        'Ini draf ketentuan prapeluncuran (kode terakhir diaudit: $kLegalDraftDate). Belum ada layanan produksi atau operator yang diterbitkan; sebelum rilis publik apa pun, identitas operator, kontak, dan hukum yang berlaku harus dilengkapi setelah peninjauan hukum. Menggunakan build pengembangan berarti menerima bahwa ia percobaan.',
  ),
  LegalSection(
    titleAr: 'مجاني بالكامل',
    bodyAr:
        'إصغاء مجاني للمستخدم بلا إعلانات وبلا اشتراكات في '
        'الكود الحالي، وكود التطبيق والباك إند برخصة '
        'AGPL-3.0-or-later (النص الرسمي في ملف LICENSE). '
        'المحتوى الديني وخطوط المصحف وتسجيلات القراء ونموذج '
        'التحليل ليست تحت AGPL؛ لكلٍّ منها شروط مصدره الموثقة '
        'في صفحة «حول / المصادر»، ولا يجوز تجاوزها بحجة رخصة '
        'الكود.',
    titleEn: 'Fully free',
    bodyEn:
        'Isghaa is free for users, with no ads and no '
        'subscriptions in the current code, and the app and '
        'backend code are under AGPL-3.0-or-later (official '
        'text in the LICENSE file). Religious content, mushaf '
        'fonts, reciter recordings, and the analysis model '
        'are not under AGPL; each keeps its source terms as '
        'documented on the About / Sources page, and the code '
        'license does not override them.',
    titleId: 'Sepenuhnya gratis',
    bodyId: 'Isghaa gratis bagi pengguna, tanpa iklan dan tanpa langganan dalam kode saat ini, dan kode aplikasi serta backend berada di bawah AGPL-3.0-or-later (teks resmi dalam berkas LICENSE). Konten keagamaan, huruf mushaf, rekaman qari, dan model analisis tidak berada di bawah AGPL; masing-masing mempertahankan ketentuan sumbernya sebagaimana didokumentasikan di halaman Tentang / Sumber, dan lisensi kode tidak mengesampingkannya.',
  ),
  LegalSection(
    titleAr: 'الذكاء الاصطناعي مساعد لا معلّم مجاز',
    bodyAr:
        'تصحيح التلاوة بنموذج Quran Muaalem على خادم، وهو '
        'مساعد قد يخطئ في كشف الأخطاء أو يفوّت أخطاء، وليس '
        'بديلًا عن شيخ أو معلّم متقن مجاز، ولا يمنح إجازة. '
        'اعرض تلاوتك على معلّم مجاز للضبط النهائي والإجازة. '
        'التصحيح الآلي حاليًا لرواية حفص فقط حتى لا يُحسب '
        'اختلاف رواية صحيح خطأً؛ باقي الروايات للمصحف '
        'والاستماع والحفظ اليدوي. نتائج أي نموذج تجريبي/'
        'وهمي موسومة كذلك ولا تُعتمد تصحيحًا حقيقيًا.',
    titleEn: 'AI is an aid, not a certified teacher',
    bodyEn:
        'Recitation correction uses the Quran Muaalem model '
        'on a server; it is an aid that can wrongly flag or '
        'miss errors, is not a substitute for a qualified '
        'certified teacher, and grants no ijazah. Present '
        'your recitation to a certified teacher for final '
        'precision and ijazah. AI correction is currently '
        'Hafs-only so a correct riwaya difference is never '
        'marked wrong; other riwayat are for mushaf, '
        'listening, and manual memorization. Any experimental/'
        'fake-model results are labelled as such and must not '
        'be relied on as real correction.',
    titleId: 'AI adalah alat bantu, bukan guru bersanad',
    bodyId: 'Koreksi bacaan menggunakan model Quran Muaalem di server; ia alat bantu yang dapat keliru menandai atau melewatkan kesalahan, bukan pengganti guru ahli bersanad, dan tidak memberikan ijazah. Setorkan bacaan Anda kepada guru bersanad untuk ketelitian akhir dan ijazah. Koreksi AI saat ini hanya Hafs agar perbedaan riwayat yang benar tidak pernah dianggap salah; riwayat lain untuk mushaf, mendengarkan, dan menghafal manual. Hasil model percobaan/palsu apa pun diberi label demikian dan tidak boleh diandalkan sebagai koreksi sebenarnya.',
  ),
  LegalSection(
    titleAr: 'المحتوى الديني وحدوده',
    bodyAr:
        'نص المصحف والأذكار والتفسير والترجمات منقولة من '
        'مصادرها الموثقة في «حول / المصادر» دون تعديل منا؛ '
        'إن لاحظت خطأ فالمصدر المرجعي هو المصحف المطبوع '
        'المعتمد ومعلّمك. الأحاديث المعروضة بلا درجات في '
        'مصدرها الحالي فلا نعرض درجة مخترعة، ويلزمها مراجعة '
        'شرعية قبل الإطلاق. مواقيت الصلاة والقبلة والتاريخ '
        'الهجري حسابات تقريبية تعتمد على موقعك المختار '
        'وطريقة الحساب، وقد تختلف عن إعلان جهتك المحلية؛ '
        'اعتمد إعلان جهتك عند الاختلاف. حاسبة الزكاة أداة '
        'حساب مساعدة لا فتوى.',
    titleEn: 'Religious content and its limits',
    bodyEn:
        'Mushaf text, adhkar, tafsir, and translations are '
        'reproduced from their documented sources on the '
        'About / Sources page without alteration by us; if '
        'you spot an error, the reference is the approved '
        'printed mushaf and your teacher. Displayed hadith '
        'have no grades in their current source, so we show '
        'no invented grade, and they require scholarly review '
        'before launch. Prayer times, qibla, and the Hijri '
        'date are approximate calculations depending on your '
        'chosen location and calculation method and may '
        'differ from your local authority\'s announcement; '
        'follow your local authority where they differ. The '
        'zakat calculator is a calculation aid, not a fatwa.',
    titleId: 'Konten keagamaan dan batasnya',
    bodyId: 'Teks mushaf, zikir, tafsir, dan terjemahan direproduksi dari sumber terdokumentasinya di halaman Tentang / Sumber tanpa perubahan oleh kami; jika Anda menemukan kesalahan, rujukannya adalah mushaf cetak yang disetujui dan guru Anda. Hadis yang ditampilkan tidak memiliki derajat dalam sumbernya saat ini, jadi kami tidak menampilkan derajat karangan, dan hadis itu memerlukan peninjauan syariah sebelum peluncuran. Waktu salat, kiblat, dan tanggal Hijriah adalah perhitungan perkiraan tergantung lokasi dan metode perhitungan pilihan Anda dan dapat berbeda dari pengumuman pihak berwenang lokal Anda; ikuti pihak berwenang lokal Anda bila berbeda. Kalkulator zakat adalah alat bantu perhitungan, bukan fatwa.',
  ),
  LegalSection(
    titleAr: 'الاستخدام المقبول وحدود الخدمة',
    bodyAr:
        'استخدم التطبيق لغرضه: حفظ القرآن وتلاوته وتعلّمه. '
        'لا ترفع صوتًا لا تملك حق استخدامه، ولا تحاول تعطيل '
        'خدمة التحليل أو تجاوز حدودها التقنية (حجم/مدة الصوت، '
        'سعة الطابور) أو الوصول لبيانات غيرك. الحصة اليومية '
        'الحالية في الباك إند (٣٠ دقيقة محللة افتراضيًا) لا '
        'ترفض الطلب عند تجاوزها بل تخفض أولويته في الطابور؛ '
        'وقد تتغير الحدود والحصص مع السعة الفعلية وتُعلن في '
        'التطبيق. لا ضمان توفر: الخدمة قد تتوقف أو تتأخر، '
        'خصوصًا في مرحلة التطوير.',
    titleEn: 'Acceptable use and service limits',
    bodyEn:
        'Use the app for its purpose: memorizing, reciting, '
        'and learning the Quran. Do not upload audio you have '
        'no right to use, and do not try to disrupt the '
        'analysis service, bypass its technical limits (audio '
        'size/duration, queue capacity), or access others\' '
        'data. The backend\'s current daily quota (30 analyzed '
        'minutes by default) does not reject requests when '
        'exceeded; it lowers their queue priority. Limits and '
        'quotas may change with real capacity and will be '
        'announced in the app. No availability is guaranteed: '
        'the service may stop or be delayed, especially '
        'during development.',
    titleId: 'Penggunaan yang dapat diterima dan batas layanan',
    bodyId: 'Gunakan aplikasi untuk tujuannya: menghafal, membaca, dan mempelajari Al-Qur\'an. Jangan unggah audio yang tidak Anda miliki hak untuk menggunakannya, dan jangan mencoba mengganggu layanan analisis, melewati batas teknisnya (ukuran/durasi audio, kapasitas antrean), atau mengakses data orang lain. Kuota harian backend saat ini (30 menit teranalisis secara bawaan) tidak menolak permintaan saat terlampaui; ia menurunkan prioritas antreannya. Batas dan kuota dapat berubah mengikuti kapasitas sebenarnya dan akan diumumkan dalam aplikasi. Tidak ada ketersediaan yang dijamin: layanan dapat berhenti atau tertunda, terutama selama pengembangan.',
  ),
  LegalSection(
    titleAr: 'بياناتك ومسؤوليتك عنها',
    bodyAr:
        'تقدمك وبياناتك محلية على جهازك؛ أنت مسؤول عن نسخها '
        'الاحتياطي وحماية جهازك وكلمات مرور تصديرك وأرقام '
        'قفل الوالدين. فقدان الجهاز أو حذف البيانات أو نسيان '
        'كلمة مرور التصدير قد يعني فقدانًا لا نستطيع '
        'استرجاعه في الاستخدام المحلي كضيف، إذ لا نسخة خادمية عندها. وإن فعّلت حسابًا/مزامنة في بناء مهيأ فالنسخة الخادمية جزئية بحسب سياسة الخصوصية ولا تشمل التسجيلات وملحوظات الأخطاء والإعدادات. انظر سياسة '
        'الخصوصية لتفاصيل ما يُحفظ وما يُرسل عند التحليل.',
    titleEn: 'Your data and your responsibility',
    bodyEn:
        'Your progress and data are local on your device; you '
        'are responsible for backing them up and protecting '
        'your device, export passwords, and parent-lock PINs. '
        'Losing the device, deleting data, or forgetting an '
        'export password may mean loss we cannot recover, '
        'in local guest use, where there is no server copy. If you enable an account/sync in a configured build, the server copy is partial per the privacy policy and excludes recordings, error notes, and settings. See '
        'the privacy policy for what is stored and what is '
        'sent for analysis.',
    titleId: 'Data Anda dan tanggung jawab Anda',
    bodyId: 'Kemajuan dan data Anda lokal di perangkat Anda; Anda bertanggung jawab mencadangkannya dan melindungi perangkat, kata sandi ekspor, dan PIN kunci orang tua Anda. Kehilangan perangkat, menghapus data, atau melupakan kata sandi ekspor dapat berarti kehilangan yang tidak dapat kami pulihkan, dalam penggunaan tamu lokal, di mana tidak ada salinan server. Jika Anda mengaktifkan akun/sinkronisasi dalam build terkonfigurasi, salinan server bersifat sebagian menurut kebijakan privasi dan tidak mencakup rekaman, catatan kesalahan, dan pengaturan. Lihat kebijakan privasi untuk apa yang tersimpan dan apa yang dikirim untuk analisis.',
  ),
  LegalSection(
    titleAr: 'الأطفال والعائلة والمعلمون',
    bodyAr:
        'وضع الأطفال والعائلة المحلية والحلقات سجلات محلية '
        'يديرها وليّ الأمر/المشرف على الجهاز نفسه؛ لا محادثة '
        'ولا جلسات مباشرة مفعّلة في الكود الحالي. عائلة الخادم '
        'الاختيارية بأفعال صريحة وموافقة مشاركة مسجلة لكل طفل '
        'كما في سياسة الخصوصية، وغير مفعّلة لمستخدمين بعد. '
        'شارات/حجوزات المعلمين المتطوعين الحالية سجل محلي '
        'تجريبي لا يثبت هوية أو إجازة أي شخص في الواقع، ولا '
        'يجوز الاعتماد عليها وحدها للتواصل مع قاصر أو '
        'تسليمه. قبل تفعيل جلسات حقيقية يلزم تحقق هوية '
        'وإشراف وقواعد حماية قاصرين على خادم، وتحديث هذه '
        'الشروط.',
    titleEn: 'Children, family, and teachers',
    bodyEn:
        'Kids mode, local family, and circles are local '
        'records managed by the guardian/supervisor on the '
        'same device; there is no chat or live sessions '
        'enabled in the current code. The optional server '
        'family works by explicit actions with recorded '
        'sharing consent per child as in the privacy policy, '
        'and is not enabled for users yet. Current '
        'volunteer-teacher badges/bookings are an experimental '
        'local record and do not prove anyone\'s real identity '
        'or ijazah, and must not alone be relied on to contact '
        'or entrust a minor. Before real sessions are enabled, '
        'server-side identity verification, moderation, and '
        'minor-protection rules are required, and these terms '
        'must be updated.',
    titleId: 'Anak, keluarga, dan guru',
    bodyId: 'Mode anak, keluarga lokal, dan halaqah adalah catatan lokal yang dikelola wali/pembimbing di perangkat yang sama; tidak ada obrolan atau sesi langsung yang diaktifkan dalam kode saat ini. Keluarga server opsional bekerja dengan tindakan eksplisit dan persetujuan berbagi tercatat per anak sebagaimana kebijakan privasi, dan belum diaktifkan untuk pengguna. Lencana/pemesanan guru sukarelawan saat ini adalah catatan lokal percobaan dan tidak membuktikan identitas atau ijazah siapa pun yang sebenarnya, dan tidak boleh semata diandalkan untuk menghubungi atau mempercayakan anak di bawah umur. Sebelum sesi sebenarnya diaktifkan, verifikasi identitas sisi server, moderasi, dan kaidah perlindungan anak di bawah umur diperlukan, dan ketentuan ini harus diperbarui.',
  ),
  LegalSection(
    titleAr: 'إخلاء مسؤولية وتغيّر الشروط',
    bodyAr:
        'يُقدَّم التطبيق «كما هو» في مرحلته الحالية دون '
        'ضمانات صريحة أو ضمنية بحدود ما يسمح به القانون، ولا '
        'نضمن خلوه من الأخطاء أو استمرار أي ميزة. قد تتغير '
        'الميزات والحدود وهذه الشروط؛ التغيير الجوهري يُعلن '
        'داخل التطبيق قبل سريانه على خدمة إنتاجية. رخصة AGPL '
        'تحكم الكود، وشروط مصادر المحتوى تحكم محتواها، وهذه '
        'الشروط تحكم استخدام الخدمة.',
    titleEn: 'Disclaimer and changes to terms',
    bodyEn:
        'The app is provided "as is" at its current stage, '
        'without express or implied warranties to the extent '
        'permitted by law, and we do not guarantee it is '
        'error-free or that any feature will continue. '
        'Features, limits, and these terms may change; '
        'material changes will be announced in the app before '
        'taking effect on a production service. AGPL governs '
        'the code, source terms govern their content, and '
        'these terms govern use of the service.',
    titleId: 'Penafian dan perubahan ketentuan',
    bodyId: 'Aplikasi disediakan "apa adanya" pada tahapnya saat ini, tanpa jaminan tersurat atau tersirat sejauh diizinkan hukum, dan kami tidak menjamin ia bebas kesalahan atau fitur apa pun akan berlanjut. Fitur, batas, dan ketentuan ini dapat berubah; perubahan material akan diumumkan dalam aplikasi sebelum berlaku pada layanan produksi. AGPL mengatur kode, ketentuan sumber mengatur kontennya, dan ketentuan ini mengatur penggunaan layanan.',
  ),
];

/// تبويبا الصفحة القانونية.
enum LegalTab { privacy, terms }

/// صفحة «الخصوصية والشروط»: مسودة عربي/إنجليزي بحسب لغة الواجهة،
/// مع تبديل يدوي للغة وتبويب خصوصية/شروط. نص قابل للتحديد للنسخ.
class LegalPage extends StatefulWidget {
  const LegalPage({super.key, this.initialTab = LegalTab.privacy});

  final LegalTab initialTab;

  @override
  State<LegalPage> createState() => _LegalPageState();
}

class _LegalPageState extends State<LegalPage> {
  late LegalTab _tab = widget.initialTab;

  /// null = اتبع لغة الواجهة؛ غير ذلك اختيار يدوي داخل الصفحة فقط
  /// (لا يُحفظ، فلا يغيّر لغة التطبيق).
  AppLanguage? _languageOverride;

  @override
  Widget build(BuildContext context) {
    final language = _languageOverride ?? context.language;
    final nextLanguage =
        AppLanguage.values[(language.index + 1) % AppLanguage.values.length];
    final sections = _tab == LegalTab.privacy
        ? kPrivacySections
        : kTermsSections;
    final scheme = Theme.of(context).colorScheme;

    return Directionality(
      textDirection: language.textDirection,
      child: Scaffold(
        appBar: AppBar(
          title: Text(switch (language) {
            AppLanguage.ar => 'الخصوصية والشروط (مسودة)',
            AppLanguage.en => 'Privacy & Terms (draft)',
            AppLanguage.id => 'Privasi & Ketentuan (draf)',
          }),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(DsSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<LegalTab>(
                segments: [
                  ButtonSegment(
                    value: LegalTab.privacy,
                    icon: const Icon(Icons.privacy_tip_outlined),
                    label: Text(switch (language) {
                      AppLanguage.ar => 'الخصوصية',
                      AppLanguage.en => 'Privacy',
                      AppLanguage.id => 'Privasi',
                    }),
                  ),
                  ButtonSegment(
                    value: LegalTab.terms,
                    icon: const Icon(Icons.description_outlined),
                    label: Text(switch (language) {
                      AppLanguage.ar => 'الشروط',
                      AppLanguage.en => 'Terms',
                      AppLanguage.id => 'Ketentuan',
                    }),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (selected) =>
                    setState(() => _tab = selected.first),
              ),
              const SizedBox(height: DsSpacing.sm),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  key: const ValueKey('legal-language-toggle'),
                  icon: const Icon(Icons.translate_outlined),
                  label: Text(nextLanguage.nativeName),
                  onPressed: () =>
                      setState(() => _languageOverride = nextLanguage),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(DsSpacing.md),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(DsRadius.sm),
                ),
                child: SelectableText(
                  switch (language) {
                    AppLanguage.ar =>
                      'مسودة قبل الإطلاق مبنية على الكود الحالي '
                          '(تدقيق $kLegalDraftDate). لا خدمة إنتاج '
                          'ولا مضيف ولا جهة اتصال نهائية بعد؛ يجب '
                          'تحديث هذا النص ومراجعته قانونيًا قبل '
                          'النشر العام.',
                    AppLanguage.en =>
                      'Pre-launch draft based on the current code '
                          '(audited $kLegalDraftDate). No production '
                          'service, host, or contact is final yet; '
                          'this text must be updated and legally '
                          'reviewed before public release.',
                    AppLanguage.id =>
                      'Draf prapeluncuran berdasarkan kode saat ini '
                          '(diaudit $kLegalDraftDate). Belum ada layanan '
                          'produksi, host, atau kontak yang final; teks '
                          'ini harus diperbarui dan ditinjau secara '
                          'hukum sebelum rilis publik.',
                  },
                  style: TextStyle(
                    color: scheme.onSecondaryContainer,
                    fontSize: 13.5,
                    height: 1.6,
                  ),
                ),
              ),
              const SizedBox(height: DsSpacing.md),
              for (final section in sections) ...[
                Text(
                  section.titleForLanguage(language),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  section.bodyForLanguage(language),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 14.5,
                    height: 1.7,
                  ),
                ),
                const SizedBox(height: 18),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// بطاقة روابط قانونية جاهزة للتركيب في «حول» أو الإعدادات:
/// تفتح [LegalPage] على التبويب المطلوب. اللغة تتبع الواجهة.
class LegalLinksCard extends StatelessWidget {
  const LegalLinksCard({super.key});

  @override
  Widget build(BuildContext context) {
    final language = context.language;
    void open(LegalTab tab) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => LegalPage(initialTab: tab)));
    return Card(
      child: Column(
        children: [
          ListTile(
            key: const ValueKey('legal-open-privacy'),
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(switch (language) {
              AppLanguage.ar => 'سياسة الخصوصية (مسودة)',
              AppLanguage.en => 'Privacy policy (draft)',
              AppLanguage.id => 'Kebijakan privasi (draf)',
            }),
            subtitle: Text(switch (language) {
              AppLanguage.ar => 'ما يبقى على جهازك وما يُرسل عند التحليل',
              AppLanguage.en =>
                'What stays on your device and what analysis sends',
              AppLanguage.id => 'Apa yang tetap di perangkat Anda dan apa yang dikirim analisis',
            }),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(LegalTab.privacy),
          ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('legal-open-terms'),
            leading: const Icon(Icons.description_outlined),
            title: Text(switch (language) {
              AppLanguage.ar => 'شروط الاستخدام (مسودة)',
              AppLanguage.en => 'Terms of use (draft)',
              AppLanguage.id => 'Ketentuan penggunaan (draf)',
            }),
            subtitle: Text(switch (language) {
              AppLanguage.ar => 'المجانية وحدود تصحيح الذكاء الاصطناعي',
              AppLanguage.en =>
                'Free for everyone, and the limits of AI correction',
              AppLanguage.id => 'Gratis untuk semua, dan batas koreksi AI',
            }),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(LegalTab.terms),
          ),
        ],
      ),
    );
  }
}
