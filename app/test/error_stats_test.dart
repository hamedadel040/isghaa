// SPDX-License-Identifier: AGPL-3.0-or-later
// إحصاءات ملحوظات التسميع المحلية: تسجيل من تقارير تحليل فعلية
// (حفص فقط، التجريبي لا يدخل أبدًا)، علامات يدوية، توزيع حسب
// النوع والسورة والزمن، اتجاه بمقام آيات، روابط دروس، وواجهة
// عربي/إنجليزي رحيمة. كل البيانات هنا وهمية موسومة للاختبار
// فقط ولا تظهر في واجهة التطبيق.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/analysis_client.dart';
import 'package:muaalem_app/error_stats.dart';
import 'package:muaalem_app/error_stats_page.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/legal.dart';
import 'package:muaalem_app/quran_data.dart';
import 'package:muaalem_app/settings.dart';
import 'package:muaalem_app/tajweed.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 19, 12);

RecitationErrorReport _error({
  int ayah = 2,
  String type = 'nun_ikhfa',
  String severity = 'medium',
  bool isFake = false,
  int? surah,
  bool? alignmentUncertain = false,
}) => RecitationErrorReport(
  ayah: ayah,
  type: type,
  severity: severity,
  messageAr: 'ملحوظة اختبار وهمية.',
  messageEn: 'Fake test note.',
  wordIndex: 1,
  isFake: isFake,
  surah: surah,
  alignmentUncertain: alignmentUncertain,
);

/// مهمة تحليل وهمية للاختبار فقط.
AnalysisJob _job({
  String jobId = 'job-1',
  String riwaya = 'hafs',
  bool isFake = false,
  List<RecitationErrorReport>? errors,
  int surah = 2,
  int ayahStart = 1,
  int ayahEnd = 5,
  bool withRequest = true,
  AnalysisJobStatus status = AnalysisJobStatus.succeeded,
  DateTime? finishedAt,
}) => AnalysisJob(
  jobId: jobId,
  status: status,
  priority: AnalysisPriority.normal,
  overQuota: false,
  request: withRequest
      ? AnalysisRequestEcho(
          surah: surah,
          ayahStart: ayahStart,
          ayahEnd: ayahEnd,
          riwaya: riwaya,
          durationSeconds: 60,
        )
      : null,
  report: AnalysisReport(
    modelName: isFake ? 'fake-test' : 'test-model',
    isFake: isFake,
    errors: errors ?? [_error()],
    warnings: const [],
  ),
  error: null,
  audioDeleted: true,
  createdAt: null,
  startedAt: null,
  finishedAt: finishedAt ?? _now,
);

ErrorStatsLog _logWithTrend({
  required int previousNotes,
  required int currentNotes,
}) {
  final log = ErrorStatsLog();
  // ٣ جلسات × ١٠ آيات في كل فترة: فوق حد الاتجاه الأدنى.
  for (var i = 0; i < 3; i++) {
    log.recordAnalysisJob(
      _job(
        jobId: 'prev-$i',
        ayahStart: 1,
        ayahEnd: 10,
        finishedAt: _now.subtract(Duration(days: 40 + i)),
        errors: [
          for (var n = 0; n < (i == 0 ? previousNotes : 0); n++)
            _error(ayah: 1 + n),
        ],
      ),
      now: _now,
    );
    log.recordAnalysisJob(
      _job(
        jobId: 'cur-$i',
        ayahStart: 1,
        ayahEnd: 10,
        finishedAt: _now.subtract(Duration(days: i)),
        errors: [
          for (var n = 0; n < (i == 0 ? currentNotes : 0); n++)
            _error(ayah: 1 + n),
        ],
      ),
      now: _now,
    );
  }
  return log;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('التسجيل من تقارير التحليل', () {
    test('تقرير حقيقي لحفص يسجل الجلسة وملحوظاتها مربوطة بدرسها', () {
      final log = ErrorStatsLog();
      final outcome = log.recordAnalysisJob(
        _job(
          errors: [
            _error(type: 'nun_ikhfa', ayah: 2),
            _error(type: 'madd_tabii', ayah: 3, alignmentUncertain: true),
            _error(type: 'madd_tabii', ayah: 4, alignmentUncertain: null),
          ],
        ),
        now: _now,
      );
      expect(outcome.status, ErrorStatsRecordStatus.recorded);
      expect(outcome.addedNotes, 3);
      expect(log.sessions, hasLength(1));
      expect(log.sessions.single.ayahCount, 5);
      expect(log.records.first.lessonId, 'nun-iqlab-ikhfa');
      // المؤكد صراحة فقط غير موسوم؛ true والغائب غير مؤكدين.
      expect(log.records.map((r) => r.uncertain), [false, true, true]);
      expect(
        log.records.every((r) => r.source == ErrorNoteSource.analysis),
        isTrue,
      );
    });

    test('جلسة بلا ملحوظات تُسجل مقامًا للاتجاه', () {
      final log = ErrorStatsLog();
      final outcome = log.recordAnalysisJob(_job(errors: []), now: _now);
      expect(outcome.recorded, isTrue);
      expect(outcome.addedNotes, 0);
      expect(log.sessions, hasLength(1));
      expect(log.records, isEmpty);
    });

    test('المهمة نفسها لا تُسجل مرتين', () {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      final again = log.recordAnalysisJob(_job(), now: _now);
      expect(again.status, ErrorStatsRecordStatus.alreadyRecorded);
      expect(log.records, hasLength(1));
      expect(log.sessions, hasLength(1));
    });

    test('التجريبي لا يدخل أبدًا: تقريرًا أو خطأً واحدًا', () {
      final log = ErrorStatsLog();
      expect(
        log.recordAnalysisJob(_job(isFake: true), now: _now).status,
        ErrorStatsRecordStatus.experimentalIgnored,
      );
      expect(
        log
            .recordAnalysisJob(
              _job(jobId: 'job-2', errors: [_error(isFake: true)]),
              now: _now,
            )
            .status,
        ErrorStatsRecordStatus.experimentalIgnored,
      );
      expect(log.isEmpty, isTrue);
    });

    test('غير حفص والناقص لا يُسجلان', () {
      final log = ErrorStatsLog();
      expect(
        log.recordAnalysisJob(_job(riwaya: 'warsh'), now: _now).status,
        ErrorStatsRecordStatus.notHafs,
      );
      expect(
        log
            .recordAnalysisJob(_job(jobId: 'j2', withRequest: false), now: _now)
            .status,
        ErrorStatsRecordStatus.incomplete,
      );
      expect(
        log
            .recordAnalysisJob(
              _job(jobId: 'j3', status: AnalysisJobStatus.failed),
              now: _now,
            )
            .status,
        ErrorStatsRecordStatus.incomplete,
      );
      expect(
        log
            .recordAnalysisJob(
              _job(jobId: 'j4', ayahStart: 5, ayahEnd: 2),
              now: _now,
            )
            .status,
        ErrorStatsRecordStatus.incomplete,
      );
      expect(log.isEmpty, isTrue);
    });

    test('موضع شاذ يُسقط ملحوظته وحدها وكود مجهول يُحفظ بلا درس', () {
      final log = ErrorStatsLog();
      final outcome = log.recordAnalysisJob(
        _job(
          errors: [
            _error(ayah: 999),
            _error(surah: 200),
            // سورة أخرى وآية بعد نهاية النطاق المسمّع (١-٥):
            // ليستا من هذه التلاوة فلا تنفخان المعدل.
            _error(surah: 3, ayah: 2),
            _error(ayah: 6),
            _error(type: 'future_code', ayah: 2),
            _error(type: 'BAD CODE!', ayah: 2),
          ],
        ),
        now: _now,
      );
      expect(outcome.addedNotes, 1);
      expect(outcome.skippedNotes, 5);
      expect(log.records.single.code, 'future_code');
      expect(log.records.single.type, isNull);
      expect(log.records.single.lessonId, isNull);
    });
  });

  group('العلامات اليدوية والحذف', () {
    test('علامة يدوية بنوع معروف وموضع صالح، والشاذ يُرفض', () {
      final log = ErrorStatsLog();
      final record = log.addManual(
        type: TajweedErrorType.maddTabii,
        surah: 1,
        ayah: 2,
        now: _now,
      );
      expect(record.source, ErrorNoteSource.manual);
      expect(record.lessonId, 'madd-asli');
      expect(
        () => log.addManual(
          type: TajweedErrorType.maddTabii,
          surah: 115,
          ayah: 1,
          now: _now,
        ),
        throwsArgumentError,
      );
      expect(
        () => log.addManual(
          type: TajweedErrorType.maddTabii,
          surah: 1,
          ayah: 0,
          now: _now,
        ),
        throwsArgumentError,
      );
    });

    test('آية خارج عدد آيات سورتها تُرفض يدويًا وعند الفك', () {
      final log = ErrorStatsLog();
      // الإخلاص ٤ آيات: الآية ٥ موضع مستحيل لا علامة.
      expect(
        () => log.addManual(
          type: TajweedErrorType.waqf,
          surah: 112,
          ayah: 5,
          now: _now,
        ),
        throwsArgumentError,
      );
      final decoded = ErrorStatsLog.decode(
        '{"v":1,"seq":0,"records":[{"id":"x","code":"waqf","surah":112,'
        '"ayah":286,"uncertain":false,"source":"manual",'
        '"at":"2026-12-19T10:00:00.000"}],"sessions":[{"jobId":"j",'
        '"at":"2026-12-19T10:00:00.000","surah":112,"ayahStart":1,'
        '"ayahEnd":286}]}',
      );
      expect(decoded.records, isEmpty);
      expect(decoded.sessions, isEmpty);
    });

    test('حذف فردي وحذف شامل', () {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      final manual = log.addManual(
        type: TajweedErrorType.ghunnah,
        surah: 2,
        ayah: 1,
        now: _now,
      );
      expect(log.removeRecord(manual.id), isTrue);
      expect(log.removeRecord(manual.id), isFalse);
      expect(log.records, hasLength(1));
      log.clear();
      expect(log.isEmpty, isTrue);
    });
  });

  group('الحفظ والاستعادة المحلية', () {
    test('encode/decode دورة كاملة بلا فقد', () {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      log.addManual(type: TajweedErrorType.waqf, surah: 36, ayah: 1, now: _now);
      final restored = ErrorStatsLog.decode(log.encode());
      expect(restored.records, hasLength(2));
      expect(restored.sessions, hasLength(1));
      expect(restored.seq, log.seq);
      expect(restored.records.last.code, 'waqf');
    });

    test('بيانات تالفة أو عناصر شاذة تُسقط وحدها ولا تنهار', () {
      expect(ErrorStatsLog.decode(null).isEmpty, isTrue);
      expect(ErrorStatsLog.decode('ليس json').isEmpty, isTrue);
      expect(ErrorStatsLog.decode('{"v":99}').isEmpty, isTrue);
      final raw = jsonEncode({
        'v': 1,
        'seq': 0,
        'records': [
          {
            'id': 'a',
            'code': 'nun_ikhfa',
            'surah': 2,
            'ayah': 1,
            'source': 'analysis',
            'at': _now.toIso8601String(),
          },
          // مكرر المعرف، وسورة شاذة، وكود حقن: كلها تُسقط.
          {
            'id': 'a',
            'code': 'waqf',
            'surah': 2,
            'ayah': 1,
            'source': 'manual',
            'at': _now.toIso8601String(),
          },
          {
            'id': 'b',
            'code': 'waqf',
            'surah': 999,
            'ayah': 1,
            'source': 'manual',
            'at': _now.toIso8601String(),
          },
          {
            'id': 'c',
            'code': 'x"; DROP',
            'surah': 2,
            'ayah': 1,
            'source': 'manual',
            'at': _now.toIso8601String(),
          },
        ],
        'sessions': [
          {
            'jobId': 'j',
            'surah': 2,
            'ayahStart': 1,
            'ayahEnd': 5,
            'at': _now.toIso8601String(),
          },
          {
            'jobId': 'j',
            'surah': 2,
            'ayahStart': 1,
            'ayahEnd': 5,
            'at': _now.toIso8601String(),
          },
        ],
      });
      final log = ErrorStatsLog.decode(raw);
      expect(log.records, hasLength(1));
      expect(log.sessions, hasLength(1));
    });

    test('فكّ نسخة متضخمة يُبقي الأحدث لا الأقدم', () {
      // أكثر من ضعف السقف: قصّ الرأس كان يُسقط أحدث الملحوظات
      // والجلسات من نسخة مستعادة متضخمة ويُبقي الأقدم.
      final total = ErrorStatsLog.maxRecords * 2 + 5;
      final raw = jsonEncode({
        'v': 1,
        'seq': 0,
        'records': [
          for (var i = 0; i < total; i++)
            {
              'id': 'r$i',
              'code': 'waqf',
              'surah': 2,
              'ayah': 1,
              'source': 'manual',
              'at': _now.add(Duration(minutes: i)).toIso8601String(),
            },
        ],
        'sessions': [
          for (var i = 0; i < ErrorStatsLog.maxSessions * 2 + 5; i++)
            {
              'jobId': 'j$i',
              'surah': 2,
              'ayahStart': 1,
              'ayahEnd': 5,
              'at': _now.add(Duration(minutes: i)).toIso8601String(),
            },
        ],
      });
      final log = ErrorStatsLog.decode(raw);
      expect(log.records, hasLength(ErrorStatsLog.maxRecords));
      expect(log.records.last.id, 'r${total - 1}');
      expect(log.sessions, hasLength(ErrorStatsLog.maxSessions));
      expect(log.sessions.last.jobId, 'j${ErrorStatsLog.maxSessions * 2 + 4}');
    });

    test('سقف الحجم يحذف أقدم جلسة بملحوظاتها معًا', () {
      final log = ErrorStatsLog(
        records: [
          for (var i = 0; i < ErrorStatsLog.maxRecords + 5; i++)
            ErrorNoteRecord(
              id: 'r$i',
              code: 'nun_ikhfa',
              surah: 2,
              ayah: 1,
              source: ErrorNoteSource.analysis,
              at: _now.add(Duration(minutes: i)),
              jobId: i < 10 ? 'old' : 'new',
            ),
        ],
        sessions: [
          AnalysisSessionRecord(
            jobId: 'old',
            at: _now,
            surah: 2,
            ayahStart: 1,
            ayahEnd: 5,
          ),
          AnalysisSessionRecord(
            jobId: 'new',
            at: _now.add(const Duration(days: 1)),
            surah: 2,
            ayahStart: 1,
            ayahEnd: 5,
          ),
        ],
      );
      final pruned = ErrorStatsLog.decode(log.encode());
      expect(
        pruned.records.length,
        lessThanOrEqualTo(ErrorStatsLog.maxRecords),
      );
      // الجلسة الأقدم ذهبت بملحوظاتها؛ لا مقام يتيم.
      expect(pruned.sessions.map((s) => s.jobId), ['new']);
      expect(pruned.records.every((r) => r.jobId == 'new'), isTrue);
    });

    test('سقف العلامات اليدوية لا يحذف جلسات بلا ملحوظات (المقام)', () {
      final log = ErrorStatsLog(
        records: [
          for (var i = 0; i < ErrorStatsLog.maxRecords + 5; i++)
            ErrorNoteRecord(
              id: 'm$i',
              code: 'waqf',
              surah: 2,
              ayah: 1,
              source: ErrorNoteSource.manual,
              at: _now.add(Duration(minutes: i)),
            ),
        ],
        sessions: [
          AnalysisSessionRecord(
            jobId: 'zero-1',
            at: _now,
            surah: 2,
            ayahStart: 1,
            ayahEnd: 10,
          ),
          AnalysisSessionRecord(
            jobId: 'zero-2',
            at: _now.add(const Duration(days: 1)),
            surah: 2,
            ayahStart: 1,
            ayahEnd: 10,
          ),
        ],
      );
      final pruned = ErrorStatsLog.decode(log.encode());
      expect(pruned.records, hasLength(ErrorStatsLog.maxRecords));
      expect(pruned.sessions.map((s) => s.jobId), ['zero-1', 'zero-2']);
      // الأقدم يدويًا هو المحذوف.
      expect(pruned.records.first.id, 'm5');
    });

    test('recordAnalysisJobToStore يحفظ فقط عند تسجيل فعلي', () async {
      final store = MemoryErrorStatsStore();
      final ignored = await recordAnalysisJobToStore(
        store,
        _job(isFake: true),
        now: _now,
      );
      expect(ignored.recorded, isFalse);
      expect(store.saveCount, 0);
      final recorded = await recordAnalysisJobToStore(store, _job(), now: _now);
      expect(recorded.recorded, isTrue);
      expect(store.saveCount, 1);
      expect((await store.load()).records, hasLength(1));
    });

    test('مخزن SharedPreferences بالمفتاح المسجل', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SharedPrefsErrorStatsStore();
      final log = ErrorStatsLog();
      log.addManual(
        type: TajweedErrorType.ghunnah,
        surah: 2,
        ayah: 1,
        now: _now,
      );
      await store.save(log);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('isghaa.error_stats.v1'), isTrue);
      expect((await store.load()).records, hasLength(1));
    });
  });

  group('التجميع: نوع وسورة وزمن واتجاه', () {
    ErrorStatsLog sample() {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(
        _job(
          jobId: 'a',
          surah: 2,
          ayahStart: 1,
          ayahEnd: 10,
          errors: [
            _error(type: 'nun_ikhfa', ayah: 1),
            _error(type: 'nun_ikhfa', ayah: 2, alignmentUncertain: true),
            _error(type: 'madd_tabii', ayah: 3),
          ],
        ),
        now: _now,
      );
      log.addManual(
        type: TajweedErrorType.nunIkhfa,
        surah: 36,
        ayah: 1,
        now: _now,
      );
      // خارج فترة ٣٠ يومًا.
      log.addManual(
        type: TajweedErrorType.waqf,
        surah: 36,
        ayah: 2,
        now: _now.subtract(const Duration(days: 100)),
      );
      return log;
    }

    test('توزيع النوع مرتب بالأكثر تكرارًا مع مصدره وغير المؤكد', () {
      final summary = buildErrorStatsSummary(
        sample(),
        now: _now,
        periodDays: 30,
      );
      expect(summary.totalNotes, 4);
      expect(summary.analysisNotes, 3);
      expect(summary.manualNotes, 1);
      expect(summary.uncertainNotes, 1);
      expect(summary.byType.first.code, 'nun_ikhfa');
      expect(summary.byType.first.total, 3);
      expect(summary.byType.first.analysis, 2);
      expect(summary.byType.first.manual, 1);
      expect(summary.byType.first.uncertain, 1);
      expect(summary.mostFrequent.first.lessonId, 'nun-iqlab-ikhfa');
      // كل الوقت يشمل القديمة.
      final all = buildErrorStatsSummary(sample(), now: _now);
      expect(all.totalNotes, 5);
    });

    test('توزيع السورة بمعدل لكل ١٠٠ آية أو بلا معدل مخترع', () {
      final summary = buildErrorStatsSummary(
        sample(),
        now: _now,
        periodDays: 30,
      );
      final baqarah = summary.bySurah.firstWhere((s) => s.surah == 2);
      expect(baqarah.notes, 3);
      expect(baqarah.sessions, 1);
      expect(baqarah.notesPer100Ayahs, 30);
      final yasin = summary.bySurah.firstWhere((s) => s.surah == 36);
      expect(yasin.notes, 1);
      expect(yasin.sessions, 0);
      expect(yasin.notesPer100Ayahs, isNull);
    });

    test('معدل السورة من ملحوظات التحليل فقط لا اليدوية', () {
      final log = sample();
      // علامة يدوية في سورة الجلسة نفسها: تظهر في العدد ولا
      // تنفخ معدلًا مقامه آيات مسمّعة.
      log.addManual(type: TajweedErrorType.waqf, surah: 2, ayah: 1, now: _now);
      final baqarah = buildErrorStatsSummary(
        log,
        now: _now,
        periodDays: 30,
      ).bySurah.firstWhere((s) => s.surah == 2);
      expect(baqarah.notes, 4);
      expect(baqarah.analysisNotes, 3);
      expect(baqarah.notesPer100Ayahs, 30);
    });

    test('مستقبل بعيد مستعاد لا يدخل فترة، واكتمال خادم مستقبلي يُثبَّت على الوصول', () {
      final log = ErrorStatsLog();
      log.addManual(
        type: TajweedErrorType.waqf,
        surah: 2,
        ayah: 1,
        now: _now.add(const Duration(days: 30)),
      );
      log.recordAnalysisJob(
        _job(
          jobId: 'future-job',
          finishedAt: _now.add(const Duration(days: 30)),
        ),
        now: _now,
      );
      // مستقبل قريب (اختلاف ساعة) يُحسب ضمن الأحدث.
      log.addManual(
        type: TajweedErrorType.ghunnah,
        surah: 2,
        ayah: 1,
        now: _now.add(const Duration(hours: 12)),
      );
      final period = buildErrorStatsSummary(log, now: _now, periodDays: 30);
      // اليدوية المستقبلية البعيدة خارج الفترة، وجلسة التحليل
      // التي وصلت الآن بساعة خادم مستقبلية مؤرخة بيوم الوصول.
      expect(period.totalNotes, 2);
      expect(period.sessions, 1);
      expect(period.weeks.last.totalNotes, 2);
      expect(period.trend.currentSessions, 1);
      // «كل الوقت» يُظهر الكل ليتمكن المستخدم من حذف الشاذ.
      expect(buildErrorStatsSummary(log, now: _now).totalNotes, 3);
    });

    test('آخر ٨ أسابيع وأحدث الملحوظات مرتبة', () {
      final summary = buildErrorStatsSummary(sample(), now: _now);
      expect(summary.weeks, hasLength(8));
      expect(summary.weeks.last.totalNotes, 4);
      expect(summary.weeks.last.sessions, 1);
      expect(
        summary.weeks.fold(0, (sum, w) => sum + w.totalNotes),
        4, // القديمة قبل ١٠٠ يوم خارج الأسابيع الثمانية.
      );
      expect(summary.recent.first.at, _now);
    });

    test('اتجاه: نقص بيانات لا يصدر حكمًا', () {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(errors: []), now: _now);
      final trend = buildErrorStatsSummary(log, now: _now).trend;
      expect(trend.direction, ErrorTrendDirection.notEnoughData);
      expect(trend.currentRate, isNull);
    });

    test('اتجاه: أقل وثابت وأكثر بمعدل لكل ١٠٠ آية', () {
      // السابق ٦/٣٠ آية = ٢٠ لكل ١٠٠.
      final fewer = buildErrorStatsSummary(
        _logWithTrend(previousNotes: 6, currentNotes: 3),
        now: _now,
      ).trend;
      expect(fewer.direction, ErrorTrendDirection.fewerNotes);
      expect(fewer.previousRate, 20);
      expect(fewer.currentRate, 10);

      final steady = buildErrorStatsSummary(
        _logWithTrend(previousNotes: 6, currentNotes: 6),
        now: _now,
      ).trend;
      expect(steady.direction, ErrorTrendDirection.steady);

      final more = buildErrorStatsSummary(
        _logWithTrend(previousNotes: 3, currentNotes: 6),
        now: _now,
      ).trend;
      expect(more.direction, ErrorTrendDirection.moreNotes);

      final fromZero = buildErrorStatsSummary(
        _logWithTrend(previousNotes: 0, currentNotes: 0),
        now: _now,
      ).trend;
      expect(fromZero.direction, ErrorTrendDirection.steady);
    });

    test('العلامات اليدوية لا تدخل معدل الاتجاه', () {
      final log = _logWithTrend(previousNotes: 6, currentNotes: 3);
      for (var i = 0; i < 20; i++) {
        log.addManual(
          type: TajweedErrorType.ghunnah,
          surah: 2,
          ayah: 1,
          now: _now,
        );
      }
      final trend = buildErrorStatsSummary(log, now: _now).trend;
      expect(trend.direction, ErrorTrendDirection.fewerNotes);
      expect(trend.currentRate, 10);
    });
  });

  group('الخصوصية: سجل ونسخة وحذف وسياسة', () {
    test('المفتاح مسجل شخصيًا ويدخل النسخة الاحتياطية', () {
      final item = localDataItemForKey('isghaa.error_stats.v1');
      expect(item, isNotNull);
      expect(item!.sensitivity, LocalDataSensitivity.personal);
      expect(item.inBackup, isTrue);
      expect(item.titleArabic, contains('ملحوظات التسميع'));
      expect(item.descriptionEnglish, contains('Never sent'));
    });

    test('يدخل النسخة المشفرة ويُستعاد، ويشمله الحذف الشامل', () async {
      final log = ErrorStatsLog();
      log.addManual(
        type: TajweedErrorType.ghunnah,
        surah: 2,
        ayah: 1,
        now: _now,
      );
      SharedPreferences.setMockInitialValues({
        'isghaa.error_stats.v1': log.encode(),
      });
      final service = LocalBackupService(clock: () => DateTime.utc(2026));
      final envelope = await service.exportJson(password: 'correct-horse-42');
      final parsed = await service.parseAsync(
        envelope,
        password: 'correct-horse-42',
      );
      expect(parsed.entries.keys, contains('isghaa.error_stats.v1'));
      expect(
        ErrorStatsLog.decode(parsed.entries['isghaa.error_stats.v1'] as String)
            .records,
        hasLength(1),
      );
      // الحذف الشامل يمسح كل مفاتيح prefs ومنها هذا.
      final report = await wipeAllLocalData(
        documentsDirectory: () async => throw StateError('no docs in test'),
        temporaryDirectory: () async => throw StateError('no temp in test'),
      );
      expect(report.prefsKeysRemoved, greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('isghaa.error_stats.v1'), isFalse);
    });

    test('سياسة الخصوصية تذكر السجل بالعربية والإنجليزية', () {
      final ar = kPrivacySections.map((s) => s.bodyAr).join('\n');
      final en = kPrivacySections.map((s) => s.bodyEn).join('\n');
      expect(ar, contains('سجلّ ملحوظات التسميع الشخصي'));
      expect(ar, contains('النتائج التجريبية لا تدخله'));
      expect(en, contains('personal recitation-note log'));
      expect(en, contains('experimental'));
    });
  });

  group('الواجهة', () {
    // مصحف وهمي للاختبار فقط: أسماء سور للعرض، لا نص قرآني.
    QuranData fakeQuran() => QuranData.parse(
      jsonEncode({
        'surahs': [
          for (var i = 1; i <= 2; i++)
            {
              'n': i,
              'name': 'سورة اختبار $i',
              'tname': 'Test $i',
              'ename': 'Test Surah $i',
              'type': 'Meccan',
              'order': i,
              'verses': ['أ ب ج', 'د هـ و', 'ز ح ط'],
            },
        ],
        'juzStarts': [
          [1, 1],
        ],
        'pageStarts': [
          [1, 1],
        ],
      }),
    );

    TajweedData fakeTajweed() => const TajweedData(
      attribution: 'إسناد اختبار اصطناعي',
      lessons: [
        TajweedLesson(
          id: 'nun-iqlab-ikhfa',
          level: TajweedLevel.beginner,
          title: 'درس الإقلاب والإخفاء',
          summary: 'ملخص اختبار',
          minutes: 5,
          errorTypes: [TajweedErrorType.nunIkhfa],
          sections: [],
          exercises: [],
        ),
      ],
    );

    Future<void> pumpPage(
      WidgetTester tester, {
      required ErrorStatsStore store,
      AppLanguage language = AppLanguage.ar,
      void Function(String)? onOpenLesson,
    }) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AppLanguageScope(
            language: language,
            child: ErrorStatsPage(
              store: store,
              quran: fakeQuran(),
              tajweed: fakeTajweed(),
              now: () => _now,
              onOpenLesson: onOpenLesson,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('فراغ صادق بلا بيانات وهمية وشرح كيف تصل الملحوظات', (
      tester,
    ) async {
      await pumpPage(tester, store: MemoryErrorStatsStore());
      expect(find.text('لا ملحوظات مسجلة بعد'), findsOneWidget);
      expect(find.textContaining('النتائج التجريبية لا تدخل'), findsOneWidget);
      expect(find.text('الأكثر تكرارًا'), findsNothing);
      expect(find.byKey(const ValueKey('errorStatsAddManual')), findsOneWidget);
    });

    testWidgets('توزيع واتجاه وزر درس يفتح الدرس المقابل', (tester) async {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(
        _job(
          errors: [
            _error(type: 'nun_ikhfa', ayah: 1),
            _error(type: 'nun_ikhfa', ayah: 2),
          ],
        ),
        now: _now,
      );
      String? opened;
      await pumpPage(
        tester,
        store: MemoryErrorStatsStore(log),
        onOpenLesson: (id) => opened = id,
      );
      expect(find.text('الأكثر تكرارًا'), findsOneWidget);
      expect(find.text('الإخفاء الحقيقي'), findsWidgets);
      expect(find.textContaining('لا بيانات كافية بعد'), findsOneWidget);
      expect(find.text('التوزيع حسب السورة'), findsOneWidget);
      expect(find.text('سورة اختبار 2'), findsWidgets);
      await tester.tap(find.text('درس: درس الإقلاب والإخفاء').first);
      expect(opened, 'nun-iqlab-ikhfa');
    });

    testWidgets('إنجليزية كاملة بلا عربي متبقٍ في العناوين', (tester) async {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      await pumpPage(
        tester,
        store: MemoryErrorStatsStore(log),
        language: AppLanguage.en,
      );
      expect(find.text('Recitation note statistics'), findsOneWidget);
      expect(find.text('Most frequent'), findsOneWidget);
      expect(find.text('Distribution by surah'), findsOneWidget);
      expect(find.text('Ikhfa haqiqi'), findsWidgets);
      expect(find.text('الأكثر تكرارًا'), findsNothing);
    });

    testWidgets('إضافة علامة يدوية وحذفها من الواجهة', (tester) async {
      final store = MemoryErrorStatsStore();
      await pumpPage(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('errorStatsAddManual')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('errorStatsManualAyah')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('errorStatsManualSave')));
      await tester.pumpAndSettle();
      expect((await store.load()).records, hasLength(1));
      expect(
        (await store.load()).records.single.source,
        ErrorNoteSource.manual,
      );
      expect(find.text('أحدث الملحوظات'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect((await store.load()).records, isEmpty);
    });

    testWidgets('آية خارج السورة تُرفض في الحوار', (tester) async {
      final store = MemoryErrorStatsStore();
      await pumpPage(tester, store: store);
      await tester.tap(find.byKey(const ValueKey('errorStatsAddManual')));
      await tester.pumpAndSettle();
      // المصحف الوهمي ٣ آيات في السورة الأولى.
      await tester.enterText(
        find.byKey(const ValueKey('errorStatsManualAyah')),
        '99',
      );
      await tester.tap(find.byKey(const ValueKey('errorStatsManualSave')));
      await tester.pumpAndSettle();
      expect(find.text('اختر سورة وآية صحيحتين داخل المصحف.'), findsOneWidget);
      expect((await store.load()).records, isEmpty);
    });

    testWidgets('فشل الحفظ يرجع للحالة المحفوظة ويقول ذلك', (tester) async {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      final store = _FailingSaveStore(log);
      await pumpPage(tester, store: store);
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.'),
        findsOneWidget,
      );
      // الملحوظة عادت للعرض لأن حذفها لم يصل القرص.
      expect(find.text('أحدث الملحوظات'), findsOneWidget);
      expect((await store.load()).records, hasLength(1));
    });

    testWidgets('فشل التحميل له زر إعادة محاولة يعمل', (tester) async {
      final store = _FlakyLoadStore();
      await pumpPage(tester, store: store);
      expect(find.text('تعذّر تحميل البيانات المحلية.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('errorStatsRetryLoad')));
      await tester.pumpAndSettle();
      expect(find.text('لا ملحوظات مسجلة بعد'), findsOneWidget);
    });

    testWidgets('حذف الكل بتأكيد يفرّغ السجل', (tester) async {
      final log = ErrorStatsLog();
      log.recordAnalysisJob(_job(), now: _now);
      final store = MemoryErrorStatsStore(log);
      await pumpPage(tester, store: store);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('errorStatsClearAll')),
        300,
      );
      await tester.tap(find.byKey(const ValueKey('errorStatsClearAll')));
      await tester.pumpAndSettle();
      expect(find.text('حذف كل ملحوظات الإحصاءات؟'), findsOneWidget);
      await tester.tap(find.text('حذف الكل'));
      await tester.pumpAndSettle();
      expect((await store.load()).isEmpty, isTrue);
      expect(find.text('لا ملحوظات مسجلة بعد'), findsOneWidget);
    });
  });
}

/// مخزن اختبار: الحفظ يفشل دائمًا، والتحميل يرجع الحالة الأصلية.
class _FailingSaveStore implements ErrorStatsStore {
  _FailingSaveStore(this._log);
  final ErrorStatsLog _log;

  @override
  Future<ErrorStatsLog> load() async => ErrorStatsLog.decode(_log.encode());

  @override
  Future<void> save(ErrorStatsLog log) async =>
      throw StateError('save failed in test');
}

/// مخزن اختبار: أول تحميل يفشل ثم ينجح فارغًا.
class _FlakyLoadStore implements ErrorStatsStore {
  var _attempts = 0;

  @override
  Future<ErrorStatsLog> load() async {
    if (_attempts++ == 0) throw StateError('load failed in test');
    return ErrorStatsLog();
  }

  @override
  Future<void> save(ErrorStatsLog log) async {}
}
