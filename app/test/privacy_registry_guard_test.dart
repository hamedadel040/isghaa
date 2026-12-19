// SPDX-License-Identifier: AGPL-3.0-or-later
/// حارس سجلّ الخصوصية: كل مفتاح تخزين محلي يكتبه الكود يجب أن يكون
/// مسجلًا في `kLocalDataRegistry` (فيظهر في الجرد ويدخل/يُستثنى من
/// النسخة الاحتياطية بقرار صريح)، وكل مجلد مستندات يملكه التطبيق
/// يجب أن يكون في `kWipedDocumentDirs` (فيشمله الحذف الشامل).
/// مفتاح/مجلد جديد بلا تسجيل = فشل هنا، لا فجوة خصوصية صامتة.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/settings.dart';

/// ليست مفاتيح SharedPreferences: قنوات إشعارات أندرويد، ومفتاحا
/// المخزن الآمن لهوية الجهاز وجلسة الحساب الاختياري (مسجلان في
/// الجرد/الحذف بمسارهما الخاص)،
/// وبادئة فحص في settings.dart نفسها.
const _notPrefsKeys = {
  'isghaa_prayer',
  'isghaa_wird',
  'isghaa_smart',
  'isghaa_local',
  'isghaa.device_identity.v1',
  'isghaa.account_session.v1',
  'isghaa.dev_endpoint.',
};

void main() {
  final libDir = Directory('lib');
  final sources = {
    for (final f in libDir.listSync().whereType<File>())
      if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
  };

  test('كل مفتاح isghaa في الكود مسجل في سجلّ البيانات المحلية', () {
    final registered = {for (final item in kLocalDataRegistry) item.key};
    final keyPattern = RegExp(r"""['"](isghaa[._][a-z0-9_.-]+)['"]""");
    final unregistered = <String>{};
    for (final entry in sources.entries) {
      if (entry.key.endsWith('settings.dart')) continue; // السجلّ نفسه
      for (final m in keyPattern.allMatches(entry.value)) {
        final key = m.group(1)!;
        if (!registered.contains(key) && !_notPrefsKeys.contains(key)) {
          unregistered.add('$key (${entry.key})');
        }
      }
    }
    expect(
      unregistered,
      isEmpty,
      reason:
          'مفاتيح تخزين غير مسجلة: أضفها إلى kLocalDataRegistry '
          'في lib/settings.dart مع حساسيتها، أو إلى قائمة الاستثناء '
          'هنا إن لم تكن مفاتيح SharedPreferences فعلًا.',
    );
    // ولا مفاتيح مسجلة ميتة بلا مالك في الكود.
    final allCode = sources.values.join('\n');
    for (final key in registered) {
      expect(allCode, contains(key), reason: 'مفتاح مسجل بلا مالك: $key');
    }
  });

  test('كل مجلد مستندات في الكود يشمله الحذف الشامل', () {
    final dirPattern = RegExp(r"""\$\{docs\.path\}/([a-z_]+)""");
    final found = <String>{};
    for (final entry in sources.entries) {
      if (entry.key.endsWith('settings.dart')) continue;
      for (final m in dirPattern.allMatches(entry.value)) {
        found.add(m.group(1)!);
      }
    }
    expect(found, isNotEmpty);
    expect(
      found.difference(kWipedDocumentDirs.toSet()),
      isEmpty,
      reason:
          'مجلدات مستندات لا يشملها الحذف الشامل: '
          '${found.difference(kWipedDocumentDirs.toSet())}',
    );
  });
}
