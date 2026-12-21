// UI internationalization for Isghaa: Arabic (default, RTL), English
// (LTR), and Indonesian (LTR). Interface strings only — religious content (Quran text, adhkar,
// hadith, tafsir) is never translated here and stays in its source
// language; wrap such content in an explicit RTL Directionality even when
// the UI language is English.
//
// Design notes:
// * AppStrings has one required field per string, so the compiler itself
//   guarantees all three languages are complete — adding a field breaks
//   the build until ar, en, and id all provide it.
// * The chosen language persists locally under its own SharedPreferences
//   key (separate from LocalState in local_store.dart, whose schema is
//   about reading position/bookmarks, not UI prefs).
// * No account, no network: language choice never leaves the device.

import 'trial_gate.dart';

import 'package:flutter/services.dart'
    show TextEditingValue, TextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

/// Arabic-Indic (٠-٩) and Eastern Arabic (۰-۹) digits in [input]
/// converted to Western digits (0-9); every other character is kept.
/// Numeric fields (parent PIN, ages, progress counts) run user input
/// through this first, so a parent typing on an Arabic keyboard is
/// never rejected for using the digits the UI itself displays.
String westernDigits(String input) =>
    input.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
      final rune = m.group(0)!.runes.single;
      return '${rune >= 0x6F0 ? rune - 0x6F0 : rune - 0x660}';
    });

/// [int.tryParse] that also accepts Arabic-Indic/Eastern digits.
int? parseLocalizedInt(String? input) =>
    input == null ? null : int.tryParse(westernDigits(input.trim()));

/// Input formatter for numeric fields that *rejects* an edit
/// containing a disallowed character instead of stripping it:
/// stripping silently rewrites a pasted value (`1e5` became `15`,
/// `2.5` in an integer field became `25`), so the field ends up
/// holding a number the user never typed. Rejecting keeps the
/// previous value and the paste visibly does not take.
class RejectDisallowedInputFormatter extends TextInputFormatter {
  RejectDisallowedInputFormatter(this.allowed);

  /// Single-character class of allowed characters, e.g.
  /// `RegExp(r'[0-9٠-٩]')`.
  final RegExp allowed;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    for (final rune in newValue.text.runes) {
      if (!allowed.hasMatch(String.fromCharCode(rune))) return oldValue;
    }
    return newValue;
  }
}

/// Supported UI languages. Arabic is the default.
enum AppLanguage {
  ar,
  en,
  id;

  /// BCP-47 code persisted on device ('ar' / 'en' / 'id').
  String get code => name;

  Locale get locale => Locale(code);

  bool get isRtl => this == AppLanguage.ar;

  TextDirection get textDirection =>
      isRtl ? TextDirection.rtl : TextDirection.ltr;

  /// Chevron pointing "forward" in reading order (left in RTL Arabic,
  /// right in LTR English/Indonesian); [backChevron] is its mirror.
  /// These glyphs carry matchTextDirection, so the framework flips
  /// them again in RTL: the RTL value must name the opposite glyph
  /// for the rendered chevron to point left (evaluation 2026-12-21).
  IconData get forwardChevron => Icons.chevron_right;

  IconData get backChevron => Icons.chevron_left;

  /// Arrow pointing "back" in reading order and its mirror; same
  /// matchTextDirection flip as the chevrons above.
  IconData get backArrow => Icons.arrow_back;
  IconData get forwardArrow => Icons.arrow_forward;

  /// List separator: Arabic comma for Arabic, Latin comma otherwise.
  String get listSeparator => isRtl ? '، ' : ', ';

  /// Name in the language itself — always shown this way in pickers so a
  /// user can find their language whatever the current UI language is.
  String get nativeName => switch (this) {
    AppLanguage.ar => 'العربية',
    AppLanguage.en => 'English',
    AppLanguage.id => 'Bahasa Indonesia',
  };

  AppStrings get strings => AppStrings.of(this);

  /// Numbers in the UI language's digits: Arabic-Indic (٠١٢٣) for
  /// Arabic, Western (0123) for English and Indonesian (the digits
  /// Indonesian convention uses, with '.' as thousands separator and
  /// ',' as decimal separator in prose).
  String digits(Object value) {
    // Normalize any Arabic-Indic (٠-٩) / Eastern Arabic (۰-۹) digits
    // in the input to Western first, so the result is always in this
    // language's digits whatever the caller passed, and render the
    // decimal separator per language: ',' Indonesian, '٫' Arabic,
    // '.' English (docs/terminology.md §6/§9). A '.' or '٫' between
    // digits is the decimal marker (e.g. toStringAsFixed output);
    // thousands grouping is deliberately not added — this converts
    // digit script, it is not a number formatter (years, page and
    // ayah numbers must stay ungrouped).
    var text = '$value'.replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (m) {
      final rune = m.group(0)!.runes.single;
      return '${rune >= 0x6F0 ? rune - 0x6F0 : rune - 0x660}';
    });
    final separator = switch (this) {
      AppLanguage.ar => '٫',
      AppLanguage.en => '.',
      AppLanguage.id => ',',
    };
    text = text.replaceAllMapped(
      RegExp(r'(\d)[.٫](\d)'),
      (m) => '${m.group(1)}$separator${m.group(2)}',
    );
    if (this != AppLanguage.ar) return text;
    const arabic = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    return text.replaceAllMapped(
      RegExp(r'[0-9]'),
      (m) => arabic[int.parse(m.group(0)!)],
    );
  }

  /// Parses a persisted code; anything unknown falls back to Arabic so a
  /// corrupt/legacy value can never break startup.
  static AppLanguage fromCode(String? code) {
    // Tolerate region tags and case ('id-ID', 'EN') and the legacy
    // ISO code 'in' for Indonesian that older Android/Java locales
    // still emit; anything else unknown falls back to Arabic.
    final primary = code?.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    return switch (primary) {
      'en' => AppLanguage.en,
      'id' || 'in' => AppLanguage.id,
      _ => AppLanguage.ar,
    };
  }

  /// Surah display name in this language: Arabic source name for
  /// Arabic, the data's English meaning-name for English (existing
  /// behavior), and the standard Indonesian transliterated name
  /// (Kemenag spelling conventions: sy/kh, e.g. Asy-Syams, Al-Kahf)
  /// for Indonesian, where surahs are known by transliteration,
  /// not by translated meaning. [number] is 1-based.
  String surahName(int number, String arabicName, String englishName) =>
      switch (this) {
        AppLanguage.ar => arabicName,
        AppLanguage.en => englishName,
        AppLanguage.id =>
          (number >= 1 && number <= 114)
              ? kIndonesianSurahNames[number - 1]
              // Out-of-range number: keep the Arabic source name
              // rather than leaking the English meaning-name into
              // the Indonesian UI.
              : arabicName,
      };
}

/// Standard Indonesian surah names (transliteration), index 0 =
/// Al-Fatihah. UI labels only; ayah text stays Arabic source.
const List<String> kIndonesianSurahNames = [
  'Al-Fatihah',
  'Al-Baqarah',
  'Ali \'Imran',
  'An-Nisa\'',
  'Al-Ma\'idah',
  'Al-An\'am',
  'Al-A\'raf',
  'Al-Anfal',
  'At-Taubah',
  'Yunus',
  'Hud',
  'Yusuf',
  'Ar-Ra\'d',
  'Ibrahim',
  'Al-Hijr',
  'An-Nahl',
  'Al-Isra\'',
  'Al-Kahf',
  'Maryam',
  'Taha',
  'Al-Anbiya\'',
  'Al-Hajj',
  'Al-Mu\'minun',
  'An-Nur',
  'Al-Furqan',
  'Asy-Syu\'ara\'',
  'An-Naml',
  'Al-Qasas',
  'Al-\'Ankabut',
  'Ar-Rum',
  'Luqman',
  'As-Sajdah',
  'Al-Ahzab',
  'Saba\'',
  'Fatir',
  'Yasin',
  'As-Saffat',
  'Sad',
  'Az-Zumar',
  'Gafir',
  'Fussilat',
  'Asy-Syura',
  'Az-Zukhruf',
  'Ad-Dukhan',
  'Al-Jasiyah',
  'Al-Ahqaf',
  'Muhammad',
  'Al-Fath',
  'Al-Hujurat',
  'Qaf',
  'Az-Zariyat',
  'At-Tur',
  'An-Najm',
  'Al-Qamar',
  'Ar-Rahman',
  'Al-Waqi\'ah',
  'Al-Hadid',
  'Al-Mujadalah',
  'Al-Hasyr',
  'Al-Mumtahanah',
  'As-Saff',
  'Al-Jumu\'ah',
  'Al-Munafiqun',
  'At-Tagabun',
  'At-Talaq',
  'At-Tahrim',
  'Al-Mulk',
  'Al-Qalam',
  'Al-Haqqah',
  'Al-Ma\'arij',
  'Nuh',
  'Al-Jinn',
  'Al-Muzzammil',
  'Al-Muddassir',
  'Al-Qiyamah',
  'Al-Insan',
  'Al-Mursalat',
  'An-Naba\'',
  'An-Nazi\'at',
  '\'Abasa',
  'At-Takwir',
  'Al-Infitar',
  'Al-Mutaffifin',
  'Al-Insyiqaq',
  'Al-Buruj',
  'At-Tariq',
  'Al-A\'la',
  'Al-Gasyiyah',
  'Al-Fajr',
  'Al-Balad',
  'Asy-Syams',
  'Al-Lail',
  'Ad-Duha',
  'Asy-Syarh',
  'At-Tin',
  'Al-\'Alaq',
  'Al-Qadr',
  'Al-Bayyinah',
  'Az-Zalzalah',
  'Al-\'Adiyat',
  'Al-Qari\'ah',
  'At-Takasur',
  'Al-\'Asr',
  'Al-Humazah',
  'Al-Fil',
  'Quraisy',
  'Al-Ma\'un',
  'Al-Kausar',
  'Al-Kafirun',
  'An-Nasr',
  'Al-Lahab',
  'Al-Ikhlas',
  'Al-Falaq',
  'An-Nas',
];

/// All interface strings for one language: the five main screens (home,
/// mushaf, tasmee, progress, worship), drawer titles/subtitles, and common
/// buttons/states. Parameterized strings are *Template fields with
/// {placeholder} slots plus a typed formatter method below.

class AppStrings {
  const AppStrings({
    required this.appLanguage,
    required this.appName,
    required this.appSlogan,
    required this.navHome,
    required this.navMushaf,
    required this.navTasmee,
    required this.navProgress,
    required this.navWorship,
    required this.drawerTitle,
    required this.drawerSubtitle,
    required this.language,
    required this.languageArabic,
    required this.languageEnglish,
    required this.languageIndonesian,
    required this.languageSystemDefault,
    required this.commonSave,
    required this.commonCancel,
    required this.commonBack,
    required this.commonClose,
    required this.commonSearch,
    required this.commonRetry,
    required this.commonDelete,
    required this.commonConfirm,
    required this.commonYes,
    required this.commonNo,
    required this.commonLoading,
    required this.commonError,
    required this.commonSettings,
    required this.commonDone,
    required this.commonNext,
    required this.commonPrevious,
    required this.commonStart,
    required this.commonStop,
    required this.commonOpen,
    required this.commonShare,
    required this.commonCopy,
    required this.commonEdit,
    required this.commonAdd,
    required this.commonRemove,
    required this.commonOk,
    required this.commonComingSoon,
    required this.commonOptional,
    required this.commonToday,
    required this.commonYesterday,
    required this.commonFree,
    required this.commonOffline,
    required this.homeTitle,
    required this.homeSubtitle,
    required this.homeIntentionTitle,
    required this.homeIntentionBody,
    required this.homeStartTasmee,
    required this.homeContinueTitle,
    required this.homeContinueStart,
    required this.homeTodayWird,
    required this.homeTodayWirdValue,
    required this.homeHifzProgress,
    required this.homeReadinessTitle,
    required this.homeReadinessBody,
    required this.mushafTitle,
    required this.mushafSubtitle,
    required this.mushafLoading,
    required this.mushafLoadError,
    required this.mushafSearchHint,
    required this.mushafAyahResultsTemplate,
    required this.mushafNoResults,
    required this.mushafTabSurahs,
    required this.mushafTabJuz,
    required this.mushafTabBookmarks,
    required this.mushafTabPages,
    required this.mushafContinuePageTemplate,
    required this.mushafStartFirstPage,
    required this.mushafIndex,
    required this.mushafNoBookmarks,
    required this.mushafBookmarkTooltip,
    required this.mushafMemorizedTooltip,
    required this.mushafSourceNote,
    required this.surahLabelTemplate,
    required this.ayahLabelTemplate,
    required this.juzLabelTemplate,
    required this.pageLabelTemplate,
    required this.ayahCountTemplate,
    required this.surahAyahTemplate,
    required this.tasmeeTitle,
    required this.tasmeeSubtitle,
    required this.tasmeeHideAyahs,
    required this.tasmeeShowAyahs,
    required this.tasmeeHiddenHint,
    required this.tasmeeStartHint,
    required this.tasmeeListeningHint,
    required this.tasmeeRecording,
    required this.tasmeeAnalyze,
    required this.tasmeeRiwaya,
    required this.riwayaHafs,
    required this.riwayaWarsh,
    required this.riwayaQalun,
    required this.riwayaDuri,
    required this.tasmeeAiHafsOnly,
    required this.tasmeeRiwayaUnavailable,
    required this.tasmeeDisclaimer,
    required this.tasmeeScore,
    required this.tasmeeMistakes,
    required this.tasmeeNoMistakes,
    required this.tasmeeTryAgain,
    required this.tasmeeMicPermission,
    required this.progressTitle,
    required this.progressSubtitle,
    required this.progressMemorizedTemplate,
    required this.progressFocusTitle,
    required this.progressFocusBody,
    required this.progressHifzPlan,
    required this.progressSabaq,
    required this.progressSabqi,
    required this.progressManzil,
    required this.progressSpacedReview,
    required this.progressMutashabihat,
    required this.progressMutashabihatHint,
    required this.progressShowMutashabihat,
    required this.progressSearching,
    required this.progressStreak,
    required this.progressBookmarks,
    required this.worshipTitle,
    required this.worshipSubtitle,
    required this.worshipAdhkar,
    required this.worshipPrayerTimes,
    required this.worshipQibla,
    required this.worshipSunan,
    required this.worshipLiveTeacher,
    required this.worshipTajweedLessons,
    required this.worshipWird,
    required this.worshipHijri,
    required this.worshipNotifications,
    required this.worshipLocation,
    required this.themeTitle,
    required this.themeDawn,
    required this.themeNight,
    required this.themePaper,
    required this.themeContrast,
    required this.themeContrastDark,
    required this.settingsThemeSubtitle,
    required this.homeHifzProgressValue,
    required this.mushafMeccan,
    required this.mushafMedinan,
    required this.mushafJuzStartsTemplate,
    required this.mushafSurahMetaTemplate,
    required this.mushafReaderMetaTemplate,
    required this.mushafRefMetaTemplate,
    required this.progressPercentTemplate,
    required this.progressMutashabihatForTemplate,
    required this.settingsLoadError,
    required this.settingsLanguageSubtitle,
    required this.settingsFontTitle,
    required this.settingsFontSubtitle,
    required this.settingsFontSize,
    required this.settingsLineHeight,
    required this.settingsAyahSpacing,
    required this.settingsPreviewLabel,
    required this.settingsResetDefaults,
    required this.settingsPrayerTitle,
    required this.settingsPrayerSubtitle,
    required this.settingsCalcMethod,
    required this.settingsAsrMadhab,
    required this.settingsLocationSubtitle,
    required this.settingsCacheTitle,
    required this.settingsCacheSubtitle,
    required this.settingsCacheNotWired,
    required this.settingsCacheUsedTemplate,
    required this.settingsCacheCapTemplate,
    required this.settingsCacheCapLabel,
    required this.settingsCacheClearUnpinned,
    required this.settingsCacheClearTitle,
    required this.settingsCacheClearBodyTemplate,
    required this.settingsCacheClearConfirm,
    required this.settingsCacheClearedTemplate,
    required this.settingsCacheClearSkippedSuffixTemplate,
    required this.settingsCacheClearError,
    required this.settingsCacheCapAppliedTemplate,
    required this.settingsCachePinnedTemplate,
    required this.settingsCacheUnpinnedTemplate,
    required this.settingsCacheDownloadingTemplate,
    required this.settingsCacheOverCap,
    required this.settingsCacheDownloadsDisabled,
    required this.settingsDownloadedSurahsTemplate,
    required this.settingsBackupTitle,
    required this.settingsBackupSubtitle,
    required this.settingsBackupCreate,
    required this.settingsBackupYourCopy,
    required this.settingsBackupWarning,
    required this.settingsBackupSaveFile,
    required this.settingsBackupCopied,
    required this.settingsBackupSavedTemplate,
    required this.settingsBackupSaveError,
    required this.settingsBackupCreateError,
    required this.settingsBackupImportLabel,
    required this.settingsBackupPaste,
    required this.settingsBackupVerifyRestore,
    required this.settingsBackupRestoreTitle,
    required this.settingsBackupRestore,
    required this.settingsBackupRestoredTemplate,
    required this.settingsBackupRestoreSkippedSuffix,
    required this.settingsBackupRestoreError,
    required this.settingsPrivacyTitle,
    required this.settingsPrivacySubtitle,
    required this.settingsPrivacySummaryTemplate,
    required this.settingsPrivacyDetails,
    required this.settingsPrivacyNotSavedTemplate,
    required this.settingsPrivacySecretSavedTemplate,
    required this.settingsPrivacySavedSizeTemplate,
    required this.settingsPrivacyNotInBackup,
    required this.settingsPrivacyUnknownKeysTemplate,
    required this.settingsPrivacyDeviceIdentityTitle,
    required this.settingsPrivacyDeviceIdentitySaved,
    required this.settingsPrivacyDeviceIdentityNotSaved,
    required this.settingsDeleteAll,
    required this.settingsDeleteAllTitle,
    required this.settingsDeleteDownloadsSegment,
    required this.settingsDeleteAllBodyTemplate,
    required this.settingsDeleteContinue,
    required this.settingsDeleteDone,
    required this.settingsDeletePartial,
    required this.settingsDeleteFinalTitle,
    required this.settingsDeleteTypePromptTemplate,
    required this.settingsDeleteTypeWord,
    required this.settingsDeleteEverything,
    required this.adhkarCompletedTemplate,
    required this.adhkarLoadError,
    required this.adhkarProgressTemplate,
    required this.adhkarRemainingSemanticsTemplate,
    required this.adhkarResetTooltip,
    required this.adhkarTapHint,
    required this.adhkarTapRemainingTemplate,
    required this.commonOpenPage,
    required this.hijriCardNote,
    required this.hijriNextOccasionTemplate,
    required this.hijriTodayTemplate,
    required this.locationCardTitle,
    required this.locationCurrentTemplate,
    required this.locationLatitudeLabel,
    required this.locationLocating,
    required this.locationLongitudeLabel,
    required this.locationOpenSettings,
    required this.locationOptionalNote,
    required this.locationOrManual,
    required this.locationOrPickCity,
    required this.locationPickCityHint,
    required this.locationSaveManual,
    required this.locationSearchCity,
    required this.locationUseMine,
    required this.mushafAyahTapHint,
    required this.mushafPageBoundaryNote,
    required this.mushafPageJumpErrorTemplate,
    required this.mushafPageJumpHintTemplate,
    required this.mushafPageMetaTemplate,
    required this.mushafPageOfTemplate,
    required this.mushafPageTileHint,
    required this.mushafPageTileLabelTemplate,
    required this.mushafPagesIntroTemplate,
    required this.mutashabihatEmpty,
    required this.mutashabihatHereTemplate,
    required this.mutashabihatIdentical,
    required this.mutashabihatThereTemplate,
    required this.notifCardTitle,
    required this.notifPickWirdTime,
    required this.notifPrayerTitleTemplate,
    required this.notifSunriseTitle,
    required this.notifWirdDailyTemplate,
    required this.notifWirdTitle,
    required this.notifSmartTitle,
    required this.notifSmartSubtitle,
    required this.notifSmartReview,
    required this.notifSmartWirdBehind,
    required this.notifSmartTimeTemplate,
    required this.notifSmartPickTime,
    required this.notifSmartQuietTemplate,
    required this.notifSmartPickQuietStart,
    required this.notifSmartPickQuietEnd,
    required this.prayerNextTemplate,
    required this.prayerRemainingTemplate,
    required this.prayerTitleWithLocationTemplate,
    required this.prayerTomorrowSuffix,
    required this.commonDecrease,
    required this.commonIncrease,
    required this.hifzAdaptiveIncreased,
    required this.hifzAdaptiveIntro,
    required this.hifzAdaptiveLightened,
    required this.hifzAdaptiveLoadTemplate,
    required this.hifzAdaptiveOffNote,
    required this.hifzAdaptiveTitle,
    required this.hifzAdaptiveLightenedMixed,
    required this.hifzAdaptiveLightenedAi,
    required this.hifzAdaptiveIncreasedMixed,
    required this.hifzAdaptiveIncreasedAi,
    required this.hifzRestCancelButton,
    required this.hifzRestDayBody,
    required this.hifzRestDayButton,
    required this.hifzRestDayTitle,
    required this.hifzAbsorbButton,
    required this.hifzAbsorbNoteTemplate,
    required this.hifzByAyahs,
    required this.hifzByPages,
    required this.hifzCompleteNote,
    required this.hifzDailyAmount,
    required this.hifzDecreaseAmount,
    required this.hifzIncreaseAmount,
    required this.hifzIntervalSuffixTemplate,
    required this.hifzManzilCycleLabel,
    required this.hifzManzilEmpty,
    required this.hifzManzilSubtitleTemplate,
    required this.hifzManzilTitle,
    required this.hifzMemorizedTemplate,
    required this.hifzNewPlan,
    required this.hifzOutcomeMastered,
    required this.hifzOutcomePassed,
    required this.hifzOutcomeStruggled,
    required this.hifzOverdueSuffix,
    required this.hifzDeferredTemplate,
    required this.hifzPresetFatiha,
    required this.hifzPresetJuzAmma,
    required this.hifzPresetNasBackward,
    required this.hifzRangeMetaTemplate,
    required this.hifzRangePageTemplate,
    required this.hifzRangePagesTemplate,
    required this.hifzRangeTapHint,
    required this.hifzRemainingTemplate,
    required this.hifzSabaqDoneTemplate,
    required this.hifzSabaqEmpty,
    required this.hifzSabaqSubtitle,
    required this.hifzSabaqTitle,
    required this.hifzSabqiDaysLabel,
    required this.hifzSabqiEmpty,
    required this.hifzSabqiSubtitleTemplate,
    required this.hifzSabqiTitle,
    required this.hifzSetupIntro,
    required this.hifzStartPlan,
    required this.hifzStartPoint,
    required this.hifzStreakSuffixTemplate,
    required this.hifzTasksTodayTemplate,
    required this.hifzUnitAyahs,
    required this.hifzUnitPages,
    required this.hifzWrapNote,
    required this.wirdBehindTemplate,
    required this.wirdComplete,
    required this.wirdDayPagesTemplate,
    required this.wirdDayTitleTemplate,
    required this.wirdDaysDoneTemplate,
    required this.wirdDecreaseAmount,
    required this.wirdDoneToday,
    required this.wirdRead,
    required this.wirdExtend,
    required this.wirdIncreaseAmount,
    required this.wirdModeAyahs,
    required this.wirdModeDuration,
    required this.wirdModePages,
    required this.wirdNewPlan,
    required this.wirdNext,
    required this.wirdPagesTemplate,
    required this.wirdPrevious,
    required this.wirdProgressTemplate,
    required this.wirdRangeTemplate,
    required this.wirdRedistribute,
    required this.wirdStart,
    required this.wirdTodayTemplate,
    required this.wirdUnitAyahs,
    required this.wirdUnitDuration,
    required this.wirdUndoLast,
    required this.wirdUnitPages,
    required this.tasmeeAiHafsOnlyNote,
    required this.tasmeeAnalyzeMine,
    required this.tasmeeAnalyzeMineDev,
    required this.tasmeeAudioDeleted,
    required this.tasmeeAiPlanUncertain,
    required this.tasmeeAiPlanRecorded,
    required this.tasmeeAiPlanNotRecorded,
    required this.tasmeeAiPlanExperimental,
    required this.tasmeeAyahHidden,
    required this.tasmeeAyahHiddenHint,
    required this.tasmeeDeleteRecording,
    required this.tasmeeDevTunnelSuffix,
    required this.tasmeeExpectedHeardTemplate,
    required this.tasmeeExpectedLengthTemplate,
    required this.tasmeeExperimentalSuffix,
    required this.tasmeeFinishSession,
    required this.tasmeeFromAyah,
    required this.tasmeeHideAll,
    required this.tasmeeHideLevelChipTemplate,
    required this.tasmeeHideModeAyahs,
    required this.tasmeeHideModeFirstLetters,
    required this.tasmeeHideModeFirstWord,
    required this.tasmeeHideModeNote,
    required this.tasmeeHideModeTitle,
    required this.tasmeeHideModeWords,
    required this.tasmeeHiddenWordsTemplate,
    required this.tasmeeHiddenWordLabel,
    required this.tasmeeHintedWordTemplate,
    required this.tasmeePartialHideHint,
    required this.tasmeeRevealNextWord,
    required this.tasmeeRevealedWordTemplate,
    required this.tasmeeRiwayaLoading,
    required this.tasmeeRiwayaLoadError,
    required this.tasmeeHidingSaveFailed,
    required this.tasmeeHidingLoadFailed,
    required this.tasmeeHideThis,
    required this.tasmeeHideTooltip,
    required this.tasmeeLastRecordingTemplate,
    required this.tasmeeManualSuffix,
    required this.tasmeeMarkCompleted,
    required this.tasmeeMarkStumbled,
    required this.tasmeeMicDenied,
    required this.tasmeeMicDeniedForever,
    required this.tasmeeNewSessionButton,
    required this.tasmeeNewSessionTitle,
    required this.tasmeeNextAyah,
    required this.tasmeeNoRecording,
    required this.tasmeeNotGraded,
    required this.tasmeePauseTimer,
    required this.tasmeePlayRecording,
    required this.tasmeePreviousAyah,
    required this.tasmeeProgressLineTemplate,
    required this.tasmeeRangeAyahs,
    required this.tasmeeRangeSummaryTemplate,
    required this.tasmeeRecordRecitation,
    required this.tasmeeRecorderNotWired,
    required this.tasmeeRecordingFailedTemplate,
    required this.tasmeeRecordingFileTemplate,
    required this.tasmeeRecordingNow,
    required this.tasmeeRecordingSavedTemplate,
    required this.tasmeeResumeTimer,
    required this.tasmeeRevealNext,
    required this.tasmeeRevealThis,
    required this.tasmeeRevealTooltip,
    required this.tasmeeRiwayaLineTemplate,
    required this.tasmeeRiwayaUnavailableForTemplate,
    required this.tasmeeSelectHint,
    required this.tasmeeShowAll,
    required this.tasmeeStartRecording,
    required this.tasmeeStartSession,
    required this.tasmeeStopRecording,
    required this.tasmeeStopRecordingTemplate,
    required this.tasmeeSummaryCompleted,
    required this.tasmeeSummaryDuration,
    required this.tasmeeSummaryLineTemplate,
    required this.tasmeeSummaryPending,
    required this.tasmeeSummaryRange,
    required this.tasmeeSummaryStumbled,
    required this.tasmeeSummaryStumbledAyahs,
    required this.tasmeeSummaryTitle,
    required this.tasmeeSurah,
    required this.tasmeeSurahOptionTemplate,
    required this.tasmeeToAyah,
    required this.drawerGroupLearn,
    required this.drawerGroupPractice,
    required this.drawerGroupFamily,
    required this.drawerGroupApp,
    required this.drawerUnifiedSearchTitle,
    required this.drawerUnifiedSearchSubtitle,
    required this.drawerHadithTitle,
    required this.drawerHadithSubtitle,
    required this.drawerFatwaTitle,
    required this.drawerFatwaSubtitle,
    required this.drawerTajweedTitle,
    required this.drawerTajweedSubtitle,
    required this.drawerLiveTeacherTitle,
    required this.drawerLiveTeacherSubtitle,
    required this.drawerVolunteersTitle,
    required this.drawerVolunteersSubtitle,
    required this.drawerRecitersTitle,
    required this.drawerRecitersSubtitle,
    required this.drawerLocalPlayerTitle,
    required this.drawerLocalPlayerSubtitle,
    required this.drawerCompetitionsTitle,
    required this.drawerCompetitionsSubtitle,
    required this.drawerExamsTitle,
    required this.drawerExamsSubtitle,
    required this.drawerTafsirTitle,
    required this.drawerTafsirSubtitle,
    required this.drawerKidsTitle,
    required this.drawerKidsSubtitle,
    required this.drawerFamilyTitle,
    required this.drawerFamilySubtitle,
    required this.drawerKnowledgeTitle,
    required this.drawerKnowledgeSubtitle,
    required this.drawerHijriTitle,
    required this.drawerHijriSubtitle,
    required this.drawerZakatTitle,
    required this.drawerZakatSubtitle,
    required this.drawerBackupTitle,
    required this.drawerBackupSubtitle,
    required this.drawerSettingsTitle,
    required this.drawerSettingsSubtitle,
    required this.drawerDevSettingsTitle,
    required this.drawerDevSettingsSubtitle,
    required this.drawerAboutTitle,
    required this.drawerAboutSubtitle,
    required this.drawerRiwayatTitle,
    required this.drawerRiwayatSubtitle,
    required this.drawerTranslationTitle,
    required this.drawerTranslationSubtitle,
    required this.drawerCirclesTitle,
    required this.drawerCirclesSubtitle,
    required this.drawerStatsTitle,
    required this.drawerStatsSubtitle,
    required this.drawerContentPacksTitle,
    required this.drawerContentPacksSubtitle,
    required this.onboardingTitle,
    required this.onboardingFreeGuest,
    required this.onboardingHow,
    required this.onboardingHafsOnly,
    required this.onboardingAudio,
    required this.onboardingStart,
    required this.onboardingSkip,
    required this.onboardingSetup,
    required this.onboardingSetupIntro,
    required this.onboardingStepTemplate,
    required this.onboardingGoalTitle,
    required this.onboardingGoalNone,
    required this.onboardingLevelTitle,
    required this.onboardingLevelBeginner,
    required this.onboardingLevelIntermediate,
    required this.onboardingLevelAdvanced,
    required this.onboardingLevelAmountTemplate,
    required this.onboardingRiwayaNote,
    required this.onboardingWirdTitle,
    required this.onboardingWirdNone,
    required this.onboardingWirdPagesTemplate,
    required this.onboardingFinish,
    required this.onboardingSkipSetup,
    required this.onboardingExistingPlanNote,
    required this.onboardingDoneTitle,
    required this.onboardingDoneBody,
    required this.onboardingDoneSavedTitle,
    required this.onboardingApplyFailedNote,
    required this.onboardingSaveFailedNote,
  });

  /// Which language this instance renders; lets the typed
  /// formatters below localize their numbers (digit script and
  /// decimal separator) instead of leaking Western digits into the
  /// Arabic UI or a decimal point into the Indonesian UI. Not a UI
  /// string, so it is not part of [asMap]/[keyCount].
  final AppLanguage appLanguage;

  final String appName;
  final String appSlogan;
  final String navHome;
  final String navMushaf;
  final String navTasmee;
  final String navProgress;
  final String navWorship;
  final String drawerTitle;
  final String drawerSubtitle;
  final String language;
  final String languageArabic;
  final String languageEnglish;
  final String languageIndonesian;
  final String languageSystemDefault;
  final String commonSave;
  final String commonCancel;
  final String commonBack;
  final String commonClose;
  final String commonSearch;
  final String commonRetry;
  final String commonDelete;
  final String commonConfirm;
  final String commonYes;
  final String commonNo;
  final String commonLoading;
  final String commonError;
  final String commonSettings;
  final String commonDone;
  final String commonNext;
  final String commonPrevious;
  final String commonStart;
  final String commonStop;
  final String commonOpen;
  final String commonShare;
  final String commonCopy;
  final String commonEdit;
  final String commonAdd;
  final String commonRemove;
  final String commonOk;
  final String commonComingSoon;
  final String commonOptional;
  final String commonToday;
  final String commonYesterday;
  final String commonFree;
  final String commonOffline;
  final String homeTitle;
  final String homeSubtitle;
  final String homeIntentionTitle;
  final String homeIntentionBody;
  final String homeStartTasmee;
  final String homeContinueTitle;
  final String homeContinueStart;
  final String homeTodayWird;
  final String homeTodayWirdValue;
  final String homeHifzProgress;
  final String homeReadinessTitle;
  final String homeReadinessBody;
  final String mushafTitle;
  final String mushafSubtitle;
  final String mushafLoading;
  final String mushafLoadError;
  final String mushafSearchHint;
  final String mushafAyahResultsTemplate;
  final String mushafNoResults;
  final String mushafTabSurahs;
  final String mushafTabJuz;
  final String mushafTabBookmarks;
  final String mushafTabPages;
  final String mushafContinuePageTemplate;
  final String mushafStartFirstPage;
  final String mushafIndex;
  final String mushafNoBookmarks;
  final String mushafBookmarkTooltip;
  final String mushafMemorizedTooltip;
  final String mushafSourceNote;
  final String surahLabelTemplate;
  final String ayahLabelTemplate;
  final String juzLabelTemplate;
  final String pageLabelTemplate;
  final String ayahCountTemplate;
  final String surahAyahTemplate;
  final String tasmeeTitle;
  final String tasmeeSubtitle;
  final String tasmeeHideAyahs;
  final String tasmeeShowAyahs;
  final String tasmeeHiddenHint;
  final String tasmeeStartHint;
  final String tasmeeListeningHint;
  final String tasmeeRecording;
  final String tasmeeAnalyze;
  final String tasmeeRiwaya;
  final String riwayaHafs;
  final String riwayaWarsh;
  final String riwayaQalun;
  final String riwayaDuri;
  final String tasmeeAiHafsOnly;
  final String tasmeeRiwayaUnavailable;
  final String tasmeeDisclaimer;
  final String tasmeeScore;
  final String tasmeeMistakes;
  final String tasmeeNoMistakes;
  final String tasmeeTryAgain;
  final String tasmeeMicPermission;
  final String progressTitle;
  final String progressSubtitle;
  final String progressMemorizedTemplate;
  final String progressFocusTitle;
  final String progressFocusBody;
  final String progressHifzPlan;
  final String progressSabaq;
  final String progressSabqi;
  final String progressManzil;
  final String progressSpacedReview;
  final String progressMutashabihat;
  final String progressMutashabihatHint;
  final String progressShowMutashabihat;
  final String progressSearching;
  final String progressStreak;
  final String progressBookmarks;
  final String worshipTitle;
  final String worshipSubtitle;
  final String worshipAdhkar;
  final String worshipPrayerTimes;
  final String worshipQibla;
  final String worshipSunan;
  final String worshipLiveTeacher;
  final String worshipTajweedLessons;
  final String worshipWird;
  final String worshipHijri;
  final String worshipNotifications;
  final String worshipLocation;
  final String themeTitle;
  final String themeDawn;
  final String themeNight;
  final String themePaper;
  final String themeContrast;
  final String themeContrastDark;
  final String settingsThemeSubtitle;
  final String homeHifzProgressValue;
  final String mushafMeccan;
  final String mushafMedinan;
  final String mushafJuzStartsTemplate;
  final String mushafSurahMetaTemplate;
  final String mushafReaderMetaTemplate;
  final String mushafRefMetaTemplate;
  final String progressPercentTemplate;
  final String progressMutashabihatForTemplate;
  final String settingsLoadError;
  final String settingsLanguageSubtitle;
  final String settingsFontTitle;
  final String settingsFontSubtitle;
  final String settingsFontSize;
  final String settingsLineHeight;
  final String settingsAyahSpacing;
  final String settingsPreviewLabel;
  final String settingsResetDefaults;
  final String settingsPrayerTitle;
  final String settingsPrayerSubtitle;
  final String settingsCalcMethod;
  final String settingsAsrMadhab;
  final String settingsLocationSubtitle;
  final String settingsCacheTitle;
  final String settingsCacheSubtitle;
  final String settingsCacheNotWired;
  final String settingsCacheUsedTemplate;
  final String settingsCacheCapTemplate;
  final String settingsCacheCapLabel;
  final String settingsCacheClearUnpinned;
  final String settingsCacheClearTitle;
  final String settingsCacheClearBodyTemplate;
  final String settingsCacheClearConfirm;
  final String settingsCacheClearedTemplate;
  final String settingsCacheClearSkippedSuffixTemplate;
  final String settingsCacheClearError;
  final String settingsCacheCapAppliedTemplate;
  final String settingsCachePinnedTemplate;
  final String settingsCacheUnpinnedTemplate;
  final String settingsCacheDownloadingTemplate;
  final String settingsCacheOverCap;
  final String settingsCacheDownloadsDisabled;
  final String settingsDownloadedSurahsTemplate;
  final String settingsBackupTitle;
  final String settingsBackupSubtitle;
  final String settingsBackupCreate;
  final String settingsBackupYourCopy;
  final String settingsBackupWarning;
  final String settingsBackupSaveFile;
  final String settingsBackupCopied;
  final String settingsBackupSavedTemplate;
  final String settingsBackupSaveError;
  final String settingsBackupCreateError;
  final String settingsBackupImportLabel;
  final String settingsBackupPaste;
  final String settingsBackupVerifyRestore;
  final String settingsBackupRestoreTitle;
  final String settingsBackupRestore;
  final String settingsBackupRestoredTemplate;
  final String settingsBackupRestoreSkippedSuffix;
  final String settingsBackupRestoreError;
  final String settingsPrivacyTitle;
  final String settingsPrivacySubtitle;
  final String settingsPrivacySummaryTemplate;
  final String settingsPrivacyDetails;
  final String settingsPrivacyNotSavedTemplate;
  final String settingsPrivacySecretSavedTemplate;
  final String settingsPrivacySavedSizeTemplate;
  final String settingsPrivacyNotInBackup;
  final String settingsPrivacyUnknownKeysTemplate;
  final String settingsPrivacyDeviceIdentityTitle;
  final String settingsPrivacyDeviceIdentitySaved;
  final String settingsPrivacyDeviceIdentityNotSaved;
  final String settingsDeleteAll;
  final String settingsDeleteAllTitle;
  final String settingsDeleteDownloadsSegment;
  final String settingsDeleteAllBodyTemplate;
  final String settingsDeleteContinue;
  final String settingsDeleteDone;
  final String settingsDeletePartial;
  final String settingsDeleteFinalTitle;
  final String settingsDeleteTypePromptTemplate;
  final String settingsDeleteTypeWord;
  final String settingsDeleteEverything;
  final String adhkarCompletedTemplate;
  final String adhkarLoadError;
  final String adhkarProgressTemplate;
  final String adhkarRemainingSemanticsTemplate;
  final String adhkarResetTooltip;
  final String adhkarTapHint;
  final String adhkarTapRemainingTemplate;
  final String commonOpenPage;
  final String hijriCardNote;
  final String hijriNextOccasionTemplate;
  final String hijriTodayTemplate;
  final String locationCardTitle;
  final String locationCurrentTemplate;
  final String locationLatitudeLabel;
  final String locationLocating;
  final String locationLongitudeLabel;
  final String locationOpenSettings;
  final String locationOptionalNote;
  final String locationOrManual;
  final String locationOrPickCity;
  final String locationPickCityHint;
  final String locationSaveManual;
  final String locationSearchCity;
  final String locationUseMine;
  final String mushafAyahTapHint;
  final String mushafPageBoundaryNote;
  final String mushafPageJumpErrorTemplate;
  final String mushafPageJumpHintTemplate;
  final String mushafPageMetaTemplate;
  final String mushafPageOfTemplate;
  final String mushafPageTileHint;
  final String mushafPageTileLabelTemplate;
  final String mushafPagesIntroTemplate;
  final String mutashabihatEmpty;
  final String mutashabihatHereTemplate;
  final String mutashabihatIdentical;
  final String mutashabihatThereTemplate;
  final String notifCardTitle;
  final String notifPickWirdTime;
  final String notifPrayerTitleTemplate;
  final String notifSunriseTitle;
  final String notifWirdDailyTemplate;
  final String notifWirdTitle;
  final String notifSmartTitle;
  final String notifSmartSubtitle;
  final String notifSmartReview;
  final String notifSmartWirdBehind;
  final String notifSmartTimeTemplate;
  final String notifSmartPickTime;
  final String notifSmartQuietTemplate;
  final String notifSmartPickQuietStart;
  final String notifSmartPickQuietEnd;
  final String prayerNextTemplate;
  final String prayerRemainingTemplate;
  final String prayerTitleWithLocationTemplate;
  final String prayerTomorrowSuffix;
  final String commonDecrease;
  final String commonIncrease;
  final String hifzAdaptiveIncreased;
  final String hifzAdaptiveIntro;
  final String hifzAdaptiveLightened;
  final String hifzAdaptiveLoadTemplate;
  final String hifzAdaptiveOffNote;
  final String hifzAdaptiveTitle;
  final String hifzAdaptiveLightenedMixed;
  final String hifzAdaptiveLightenedAi;
  final String hifzAdaptiveIncreasedMixed;
  final String hifzAdaptiveIncreasedAi;
  final String hifzRestCancelButton;
  final String hifzRestDayBody;
  final String hifzRestDayButton;
  final String hifzRestDayTitle;
  final String hifzAbsorbButton;
  final String hifzAbsorbNoteTemplate;
  final String hifzByAyahs;
  final String hifzByPages;
  final String hifzCompleteNote;
  final String hifzDailyAmount;
  final String hifzDecreaseAmount;
  final String hifzIncreaseAmount;
  final String hifzIntervalSuffixTemplate;
  final String hifzManzilCycleLabel;
  final String hifzManzilEmpty;
  final String hifzManzilSubtitleTemplate;
  final String hifzManzilTitle;
  final String hifzMemorizedTemplate;
  final String hifzNewPlan;
  final String hifzOutcomeMastered;
  final String hifzOutcomePassed;
  final String hifzOutcomeStruggled;
  final String hifzOverdueSuffix;
  final String hifzDeferredTemplate;
  final String hifzPresetFatiha;
  final String hifzPresetJuzAmma;
  final String hifzPresetNasBackward;
  final String hifzRangeMetaTemplate;
  final String hifzRangePageTemplate;
  final String hifzRangePagesTemplate;
  final String hifzRangeTapHint;
  final String hifzRemainingTemplate;
  final String hifzSabaqDoneTemplate;
  final String hifzSabaqEmpty;
  final String hifzSabaqSubtitle;
  final String hifzSabaqTitle;
  final String hifzSabqiDaysLabel;
  final String hifzSabqiEmpty;
  final String hifzSabqiSubtitleTemplate;
  final String hifzSabqiTitle;
  final String hifzSetupIntro;
  final String hifzStartPlan;
  final String hifzStartPoint;
  final String hifzStreakSuffixTemplate;
  final String hifzTasksTodayTemplate;
  final String hifzUnitAyahs;
  final String hifzUnitPages;
  final String hifzWrapNote;
  final String wirdBehindTemplate;
  final String wirdComplete;
  final String wirdDayPagesTemplate;
  final String wirdDayTitleTemplate;
  final String wirdDaysDoneTemplate;
  final String wirdDecreaseAmount;
  final String wirdDoneToday;
  final String wirdRead;
  final String wirdExtend;
  final String wirdIncreaseAmount;
  final String wirdModeAyahs;
  final String wirdModeDuration;
  final String wirdModePages;
  final String wirdNewPlan;
  final String wirdNext;
  final String wirdPagesTemplate;
  final String wirdPrevious;
  final String wirdProgressTemplate;
  final String wirdRangeTemplate;
  final String wirdRedistribute;
  final String wirdStart;
  final String wirdTodayTemplate;
  final String wirdUnitAyahs;
  final String wirdUnitDuration;
  final String wirdUndoLast;
  final String wirdUnitPages;
  final String tasmeeAiHafsOnlyNote;
  final String tasmeeAnalyzeMine;
  final String tasmeeAnalyzeMineDev;
  final String tasmeeAudioDeleted;
  final String tasmeeAiPlanUncertain;
  final String tasmeeAiPlanRecorded;
  final String tasmeeAiPlanNotRecorded;
  final String tasmeeAiPlanExperimental;
  final String tasmeeAyahHidden;
  final String tasmeeAyahHiddenHint;
  final String tasmeeDeleteRecording;
  final String tasmeeDevTunnelSuffix;
  final String tasmeeExpectedHeardTemplate;
  final String tasmeeExpectedLengthTemplate;
  final String tasmeeExperimentalSuffix;
  final String tasmeeFinishSession;
  final String tasmeeFromAyah;
  final String tasmeeHideAll;
  final String tasmeeHideLevelChipTemplate;
  final String tasmeeHideModeAyahs;
  final String tasmeeHideModeFirstLetters;
  final String tasmeeHideModeFirstWord;
  final String tasmeeHideModeNote;
  final String tasmeeHideModeTitle;
  final String tasmeeHideModeWords;
  final String tasmeeHiddenWordsTemplate;

  /// تسمية دلالية لقارئ الشاشة مكان رمز إخفاء الكلمة (•••).
  final String tasmeeHiddenWordLabel;

  /// تسمية دلالية للكلمة المُلمَّحة بأول حرف: «تبدأ بـ{letter}».
  final String tasmeeHintedWordTemplate;
  final String tasmeePartialHideHint;
  final String tasmeeRevealNextWord;
  final String tasmeeRevealedWordTemplate;
  final String tasmeeRiwayaLoading;
  final String tasmeeRiwayaLoadError;
  final String tasmeeHidingSaveFailed;
  final String tasmeeHidingLoadFailed;
  final String tasmeeHideThis;
  final String tasmeeHideTooltip;
  final String tasmeeLastRecordingTemplate;
  final String tasmeeManualSuffix;
  final String tasmeeMarkCompleted;
  final String tasmeeMarkStumbled;
  final String tasmeeMicDenied;
  final String tasmeeMicDeniedForever;
  final String tasmeeNewSessionButton;
  final String tasmeeNewSessionTitle;
  final String tasmeeNextAyah;
  final String tasmeeNoRecording;
  final String tasmeeNotGraded;
  final String tasmeePauseTimer;
  final String tasmeePlayRecording;
  final String tasmeePreviousAyah;
  final String tasmeeProgressLineTemplate;
  final String tasmeeRangeAyahs;
  final String tasmeeRangeSummaryTemplate;
  final String tasmeeRecordRecitation;
  final String tasmeeRecorderNotWired;
  final String tasmeeRecordingFailedTemplate;
  final String tasmeeRecordingFileTemplate;
  final String tasmeeRecordingNow;
  final String tasmeeRecordingSavedTemplate;
  final String tasmeeResumeTimer;
  final String tasmeeRevealNext;
  final String tasmeeRevealThis;
  final String tasmeeRevealTooltip;
  final String tasmeeRiwayaLineTemplate;
  final String tasmeeRiwayaUnavailableForTemplate;
  final String tasmeeSelectHint;
  final String tasmeeShowAll;
  final String tasmeeStartRecording;
  final String tasmeeStartSession;
  final String tasmeeStopRecording;
  final String tasmeeStopRecordingTemplate;
  final String tasmeeSummaryCompleted;
  final String tasmeeSummaryDuration;
  final String tasmeeSummaryLineTemplate;
  final String tasmeeSummaryPending;
  final String tasmeeSummaryRange;
  final String tasmeeSummaryStumbled;
  final String tasmeeSummaryStumbledAyahs;
  final String tasmeeSummaryTitle;
  final String tasmeeSurah;
  final String tasmeeSurahOptionTemplate;
  final String tasmeeToAyah;
  final String drawerGroupLearn;
  final String drawerGroupPractice;
  final String drawerGroupFamily;
  final String drawerGroupApp;
  final String drawerUnifiedSearchTitle;
  final String drawerUnifiedSearchSubtitle;
  final String drawerHadithTitle;
  final String drawerHadithSubtitle;
  final String drawerFatwaTitle;
  final String drawerFatwaSubtitle;
  final String drawerTajweedTitle;
  final String drawerTajweedSubtitle;
  final String drawerLiveTeacherTitle;
  final String drawerLiveTeacherSubtitle;
  final String drawerVolunteersTitle;
  final String drawerVolunteersSubtitle;
  final String drawerRecitersTitle;
  final String drawerRecitersSubtitle;
  final String drawerLocalPlayerTitle;
  final String drawerLocalPlayerSubtitle;
  final String drawerCompetitionsTitle;
  final String drawerCompetitionsSubtitle;
  final String drawerExamsTitle;
  final String drawerExamsSubtitle;
  final String drawerTafsirTitle;
  final String drawerTafsirSubtitle;
  final String drawerKidsTitle;
  final String drawerKidsSubtitle;
  final String drawerFamilyTitle;
  final String drawerFamilySubtitle;
  final String drawerKnowledgeTitle;
  final String drawerKnowledgeSubtitle;
  final String drawerHijriTitle;
  final String drawerHijriSubtitle;
  final String drawerZakatTitle;
  final String drawerZakatSubtitle;
  final String drawerBackupTitle;
  final String drawerBackupSubtitle;
  final String drawerSettingsTitle;
  final String drawerSettingsSubtitle;
  final String drawerDevSettingsTitle;
  final String drawerDevSettingsSubtitle;
  final String drawerAboutTitle;
  final String drawerAboutSubtitle;
  final String drawerRiwayatTitle;
  final String drawerRiwayatSubtitle;
  final String drawerTranslationTitle;
  final String drawerTranslationSubtitle;
  final String drawerCirclesTitle;
  final String drawerCirclesSubtitle;
  final String drawerStatsTitle;
  final String drawerStatsSubtitle;
  final String drawerContentPacksTitle;
  final String drawerContentPacksSubtitle;
  final String onboardingTitle;
  final String onboardingFreeGuest;
  final String onboardingHow;
  final String onboardingHafsOnly;
  final String onboardingAudio;
  final String onboardingStart;
  final String onboardingSkip;
  final String onboardingSetup;
  final String onboardingSetupIntro;
  final String onboardingStepTemplate;
  final String onboardingGoalTitle;
  final String onboardingGoalNone;
  final String onboardingLevelTitle;
  final String onboardingLevelBeginner;
  final String onboardingLevelIntermediate;
  final String onboardingLevelAdvanced;
  final String onboardingLevelAmountTemplate;
  final String onboardingRiwayaNote;
  final String onboardingWirdTitle;
  final String onboardingWirdNone;
  final String onboardingWirdPagesTemplate;
  final String onboardingFinish;
  final String onboardingSkipSetup;
  final String onboardingExistingPlanNote;
  final String onboardingDoneTitle;
  final String onboardingDoneBody;
  final String onboardingDoneSavedTitle;
  final String onboardingApplyFailedNote;
  final String onboardingSaveFailedNote;

  /// Every string by key — used by tests to prove all languages are
  /// complete and non-empty, and handy for debugging/future tooling.
  Map<String, String> get asMap => {
    'appName': appName,
    'appSlogan': appSlogan,
    'navHome': navHome,
    'navMushaf': navMushaf,
    'navTasmee': navTasmee,
    'navProgress': navProgress,
    'navWorship': navWorship,
    'drawerTitle': drawerTitle,
    'drawerSubtitle': drawerSubtitle,
    'language': language,
    'languageArabic': languageArabic,
    'languageEnglish': languageEnglish,
    'languageIndonesian': languageIndonesian,
    'languageSystemDefault': languageSystemDefault,
    'commonSave': commonSave,
    'commonCancel': commonCancel,
    'commonBack': commonBack,
    'commonClose': commonClose,
    'commonSearch': commonSearch,
    'commonRetry': commonRetry,
    'commonDelete': commonDelete,
    'commonConfirm': commonConfirm,
    'commonYes': commonYes,
    'commonNo': commonNo,
    'commonLoading': commonLoading,
    'commonError': commonError,
    'commonSettings': commonSettings,
    'commonDone': commonDone,
    'commonNext': commonNext,
    'commonPrevious': commonPrevious,
    'commonStart': commonStart,
    'commonStop': commonStop,
    'commonOpen': commonOpen,
    'commonShare': commonShare,
    'commonCopy': commonCopy,
    'commonEdit': commonEdit,
    'commonAdd': commonAdd,
    'commonRemove': commonRemove,
    'commonOk': commonOk,
    'commonComingSoon': commonComingSoon,
    'commonOptional': commonOptional,
    'commonToday': commonToday,
    'commonYesterday': commonYesterday,
    'commonFree': commonFree,
    'commonOffline': commonOffline,
    'homeTitle': homeTitle,
    'homeSubtitle': homeSubtitle,
    'homeIntentionTitle': homeIntentionTitle,
    'homeIntentionBody': homeIntentionBody,
    'homeStartTasmee': homeStartTasmee,
    'homeContinueTitle': homeContinueTitle,
    'homeContinueStart': homeContinueStart,
    'homeTodayWird': homeTodayWird,
    'homeTodayWirdValue': homeTodayWirdValue,
    'homeHifzProgress': homeHifzProgress,
    'homeReadinessTitle': homeReadinessTitle,
    'homeReadinessBody': homeReadinessBody,
    'mushafTitle': mushafTitle,
    'mushafSubtitle': mushafSubtitle,
    'mushafLoading': mushafLoading,
    'mushafLoadError': mushafLoadError,
    'mushafSearchHint': mushafSearchHint,
    'mushafAyahResultsTemplate': mushafAyahResultsTemplate,
    'mushafNoResults': mushafNoResults,
    'mushafTabSurahs': mushafTabSurahs,
    'mushafTabBookmarks': mushafTabBookmarks,
    'mushafTabJuz': mushafTabJuz,
    'mushafTabPages': mushafTabPages,
    'mushafContinuePageTemplate': mushafContinuePageTemplate,
    'mushafStartFirstPage': mushafStartFirstPage,
    'mushafIndex': mushafIndex,
    'mushafNoBookmarks': mushafNoBookmarks,
    'mushafBookmarkTooltip': mushafBookmarkTooltip,
    'mushafMemorizedTooltip': mushafMemorizedTooltip,
    'mushafSourceNote': mushafSourceNote,
    'surahLabelTemplate': surahLabelTemplate,
    'ayahLabelTemplate': ayahLabelTemplate,
    'juzLabelTemplate': juzLabelTemplate,
    'pageLabelTemplate': pageLabelTemplate,
    'ayahCountTemplate': ayahCountTemplate,
    'surahAyahTemplate': surahAyahTemplate,
    'tasmeeTitle': tasmeeTitle,
    'tasmeeSubtitle': tasmeeSubtitle,
    'tasmeeHideAyahs': tasmeeHideAyahs,
    'tasmeeShowAyahs': tasmeeShowAyahs,
    'tasmeeHiddenHint': tasmeeHiddenHint,
    'tasmeeStartHint': tasmeeStartHint,
    'tasmeeListeningHint': tasmeeListeningHint,
    'tasmeeRecording': tasmeeRecording,
    'tasmeeAnalyze': tasmeeAnalyze,
    'tasmeeRiwaya': tasmeeRiwaya,
    'riwayaHafs': riwayaHafs,
    'riwayaWarsh': riwayaWarsh,
    'riwayaQalun': riwayaQalun,
    'riwayaDuri': riwayaDuri,
    'tasmeeAiHafsOnly': tasmeeAiHafsOnly,
    'tasmeeRiwayaUnavailable': tasmeeRiwayaUnavailable,
    'tasmeeDisclaimer': tasmeeDisclaimer,
    'tasmeeScore': tasmeeScore,
    'tasmeeMistakes': tasmeeMistakes,
    'tasmeeNoMistakes': tasmeeNoMistakes,
    'tasmeeTryAgain': tasmeeTryAgain,
    'tasmeeMicPermission': tasmeeMicPermission,
    'progressTitle': progressTitle,
    'progressSubtitle': progressSubtitle,
    'progressMemorizedTemplate': progressMemorizedTemplate,
    'progressFocusTitle': progressFocusTitle,
    'progressFocusBody': progressFocusBody,
    'progressHifzPlan': progressHifzPlan,
    'progressSabaq': progressSabaq,
    'progressSabqi': progressSabqi,
    'progressManzil': progressManzil,
    'progressSpacedReview': progressSpacedReview,
    'progressMutashabihat': progressMutashabihat,
    'progressMutashabihatHint': progressMutashabihatHint,
    'progressShowMutashabihat': progressShowMutashabihat,
    'progressSearching': progressSearching,
    'progressStreak': progressStreak,
    'progressBookmarks': progressBookmarks,
    'worshipTitle': worshipTitle,
    'worshipSubtitle': worshipSubtitle,
    'worshipAdhkar': worshipAdhkar,
    'worshipPrayerTimes': worshipPrayerTimes,
    'worshipQibla': worshipQibla,
    'worshipSunan': worshipSunan,
    'worshipLiveTeacher': worshipLiveTeacher,
    'worshipTajweedLessons': worshipTajweedLessons,
    'worshipWird': worshipWird,
    'worshipHijri': worshipHijri,
    'worshipNotifications': worshipNotifications,
    'worshipLocation': worshipLocation,
    'themeTitle': themeTitle,
    'themeDawn': themeDawn,
    'themeNight': themeNight,
    'themePaper': themePaper,
    'themeContrast': themeContrast,
    'themeContrastDark': themeContrastDark,
    'settingsThemeSubtitle': settingsThemeSubtitle,
    'homeHifzProgressValue': homeHifzProgressValue,
    'mushafMeccan': mushafMeccan,
    'mushafMedinan': mushafMedinan,
    'mushafJuzStartsTemplate': mushafJuzStartsTemplate,
    'mushafSurahMetaTemplate': mushafSurahMetaTemplate,
    'mushafReaderMetaTemplate': mushafReaderMetaTemplate,
    'mushafRefMetaTemplate': mushafRefMetaTemplate,
    'progressPercentTemplate': progressPercentTemplate,
    'progressMutashabihatForTemplate': progressMutashabihatForTemplate,
    'settingsLoadError': settingsLoadError,
    'settingsLanguageSubtitle': settingsLanguageSubtitle,
    'settingsFontTitle': settingsFontTitle,
    'settingsFontSubtitle': settingsFontSubtitle,
    'settingsFontSize': settingsFontSize,
    'settingsLineHeight': settingsLineHeight,
    'settingsAyahSpacing': settingsAyahSpacing,
    'settingsPreviewLabel': settingsPreviewLabel,
    'settingsResetDefaults': settingsResetDefaults,
    'settingsPrayerTitle': settingsPrayerTitle,
    'settingsPrayerSubtitle': settingsPrayerSubtitle,
    'settingsCalcMethod': settingsCalcMethod,
    'settingsAsrMadhab': settingsAsrMadhab,
    'settingsLocationSubtitle': settingsLocationSubtitle,
    'settingsCacheTitle': settingsCacheTitle,
    'settingsCacheSubtitle': settingsCacheSubtitle,
    'settingsCacheNotWired': settingsCacheNotWired,
    'settingsCacheUsedTemplate': settingsCacheUsedTemplate,
    'settingsCacheCapTemplate': settingsCacheCapTemplate,
    'settingsCacheCapLabel': settingsCacheCapLabel,
    'settingsCacheClearUnpinned': settingsCacheClearUnpinned,
    'settingsCacheClearTitle': settingsCacheClearTitle,
    'settingsCacheClearBodyTemplate': settingsCacheClearBodyTemplate,
    'settingsCacheClearConfirm': settingsCacheClearConfirm,
    'settingsCacheClearedTemplate': settingsCacheClearedTemplate,
    'settingsCacheClearSkippedSuffixTemplate':
        settingsCacheClearSkippedSuffixTemplate,
    'settingsCacheClearError': settingsCacheClearError,
    'settingsCacheCapAppliedTemplate': settingsCacheCapAppliedTemplate,
    'settingsCachePinnedTemplate': settingsCachePinnedTemplate,
    'settingsCacheUnpinnedTemplate': settingsCacheUnpinnedTemplate,
    'settingsCacheDownloadingTemplate': settingsCacheDownloadingTemplate,
    'settingsCacheOverCap': settingsCacheOverCap,
    'settingsCacheDownloadsDisabled': settingsCacheDownloadsDisabled,
    'settingsDownloadedSurahsTemplate': settingsDownloadedSurahsTemplate,
    'settingsBackupTitle': settingsBackupTitle,
    'settingsBackupSubtitle': settingsBackupSubtitle,
    'settingsBackupCreate': settingsBackupCreate,
    'settingsBackupYourCopy': settingsBackupYourCopy,
    'settingsBackupWarning': settingsBackupWarning,
    'settingsBackupSaveFile': settingsBackupSaveFile,
    'settingsBackupCopied': settingsBackupCopied,
    'settingsBackupSavedTemplate': settingsBackupSavedTemplate,
    'settingsBackupSaveError': settingsBackupSaveError,
    'settingsBackupCreateError': settingsBackupCreateError,
    'settingsBackupImportLabel': settingsBackupImportLabel,
    'settingsBackupPaste': settingsBackupPaste,
    'settingsBackupVerifyRestore': settingsBackupVerifyRestore,
    'settingsBackupRestoreTitle': settingsBackupRestoreTitle,
    'settingsBackupRestore': settingsBackupRestore,
    'settingsBackupRestoredTemplate': settingsBackupRestoredTemplate,
    'settingsBackupRestoreSkippedSuffix': settingsBackupRestoreSkippedSuffix,
    'settingsBackupRestoreError': settingsBackupRestoreError,
    'settingsPrivacyTitle': settingsPrivacyTitle,
    'settingsPrivacySubtitle': settingsPrivacySubtitle,
    'settingsPrivacySummaryTemplate': settingsPrivacySummaryTemplate,
    'settingsPrivacyDetails': settingsPrivacyDetails,
    'settingsPrivacyNotSavedTemplate': settingsPrivacyNotSavedTemplate,
    'settingsPrivacySecretSavedTemplate': settingsPrivacySecretSavedTemplate,
    'settingsPrivacySavedSizeTemplate': settingsPrivacySavedSizeTemplate,
    'settingsPrivacyNotInBackup': settingsPrivacyNotInBackup,
    'settingsPrivacyUnknownKeysTemplate': settingsPrivacyUnknownKeysTemplate,
    'settingsPrivacyDeviceIdentityTitle': settingsPrivacyDeviceIdentityTitle,
    'settingsPrivacyDeviceIdentitySaved': settingsPrivacyDeviceIdentitySaved,
    'settingsPrivacyDeviceIdentityNotSaved':
        settingsPrivacyDeviceIdentityNotSaved,
    'settingsDeleteAll': settingsDeleteAll,
    'settingsDeleteAllTitle': settingsDeleteAllTitle,
    'settingsDeleteDownloadsSegment': settingsDeleteDownloadsSegment,
    'settingsDeleteAllBodyTemplate': settingsDeleteAllBodyTemplate,
    'settingsDeleteContinue': settingsDeleteContinue,
    'settingsDeleteDone': settingsDeleteDone,
    'settingsDeletePartial': settingsDeletePartial,
    'settingsDeleteFinalTitle': settingsDeleteFinalTitle,
    'settingsDeleteTypePromptTemplate': settingsDeleteTypePromptTemplate,
    'settingsDeleteTypeWord': settingsDeleteTypeWord,
    'settingsDeleteEverything': settingsDeleteEverything,
    'adhkarCompletedTemplate': adhkarCompletedTemplate,
    'adhkarLoadError': adhkarLoadError,
    'adhkarProgressTemplate': adhkarProgressTemplate,
    'adhkarRemainingSemanticsTemplate': adhkarRemainingSemanticsTemplate,
    'adhkarResetTooltip': adhkarResetTooltip,
    'adhkarTapHint': adhkarTapHint,
    'adhkarTapRemainingTemplate': adhkarTapRemainingTemplate,
    'commonOpenPage': commonOpenPage,
    'hijriCardNote': hijriCardNote,
    'hijriNextOccasionTemplate': hijriNextOccasionTemplate,
    'hijriTodayTemplate': hijriTodayTemplate,
    'locationCardTitle': locationCardTitle,
    'locationCurrentTemplate': locationCurrentTemplate,
    'locationLatitudeLabel': locationLatitudeLabel,
    'locationLocating': locationLocating,
    'locationLongitudeLabel': locationLongitudeLabel,
    'locationOpenSettings': locationOpenSettings,
    'locationOptionalNote': locationOptionalNote,
    'locationOrManual': locationOrManual,
    'locationOrPickCity': locationOrPickCity,
    'locationPickCityHint': locationPickCityHint,
    'locationSaveManual': locationSaveManual,
    'locationSearchCity': locationSearchCity,
    'locationUseMine': locationUseMine,
    'mushafAyahTapHint': mushafAyahTapHint,
    'mushafPageBoundaryNote': mushafPageBoundaryNote,
    'mushafPageJumpErrorTemplate': mushafPageJumpErrorTemplate,
    'mushafPageJumpHintTemplate': mushafPageJumpHintTemplate,
    'mushafPageMetaTemplate': mushafPageMetaTemplate,
    'mushafPageOfTemplate': mushafPageOfTemplate,
    'mushafPageTileHint': mushafPageTileHint,
    'mushafPageTileLabelTemplate': mushafPageTileLabelTemplate,
    'mushafPagesIntroTemplate': mushafPagesIntroTemplate,
    'mutashabihatEmpty': mutashabihatEmpty,
    'mutashabihatHereTemplate': mutashabihatHereTemplate,
    'mutashabihatIdentical': mutashabihatIdentical,
    'mutashabihatThereTemplate': mutashabihatThereTemplate,
    'notifCardTitle': notifCardTitle,
    'notifPickWirdTime': notifPickWirdTime,
    'notifPrayerTitleTemplate': notifPrayerTitleTemplate,
    'notifSunriseTitle': notifSunriseTitle,
    'notifWirdDailyTemplate': notifWirdDailyTemplate,
    'notifWirdTitle': notifWirdTitle,
    'notifSmartTitle': notifSmartTitle,
    'notifSmartSubtitle': notifSmartSubtitle,
    'notifSmartReview': notifSmartReview,
    'notifSmartWirdBehind': notifSmartWirdBehind,
    'notifSmartTimeTemplate': notifSmartTimeTemplate,
    'notifSmartPickTime': notifSmartPickTime,
    'notifSmartQuietTemplate': notifSmartQuietTemplate,
    'notifSmartPickQuietStart': notifSmartPickQuietStart,
    'notifSmartPickQuietEnd': notifSmartPickQuietEnd,
    'prayerNextTemplate': prayerNextTemplate,
    'prayerRemainingTemplate': prayerRemainingTemplate,
    'prayerTitleWithLocationTemplate': prayerTitleWithLocationTemplate,
    'prayerTomorrowSuffix': prayerTomorrowSuffix,
    'commonDecrease': commonDecrease,
    'commonIncrease': commonIncrease,
    'hifzAdaptiveIncreased': hifzAdaptiveIncreased,
    'hifzAdaptiveIntro': hifzAdaptiveIntro,
    'hifzAdaptiveLightened': hifzAdaptiveLightened,
    'hifzAdaptiveLoadTemplate': hifzAdaptiveLoadTemplate,
    'hifzAdaptiveOffNote': hifzAdaptiveOffNote,
    'hifzAdaptiveTitle': hifzAdaptiveTitle,
    'hifzAdaptiveLightenedMixed': hifzAdaptiveLightenedMixed,
    'hifzAdaptiveLightenedAi': hifzAdaptiveLightenedAi,
    'hifzAdaptiveIncreasedMixed': hifzAdaptiveIncreasedMixed,
    'hifzAdaptiveIncreasedAi': hifzAdaptiveIncreasedAi,
    'hifzRestCancelButton': hifzRestCancelButton,
    'hifzRestDayBody': hifzRestDayBody,
    'hifzRestDayButton': hifzRestDayButton,
    'hifzRestDayTitle': hifzRestDayTitle,
    'hifzAbsorbButton': hifzAbsorbButton,
    'hifzAbsorbNoteTemplate': hifzAbsorbNoteTemplate,
    'hifzByAyahs': hifzByAyahs,
    'hifzByPages': hifzByPages,
    'hifzCompleteNote': hifzCompleteNote,
    'hifzDailyAmount': hifzDailyAmount,
    'hifzDecreaseAmount': hifzDecreaseAmount,
    'hifzIncreaseAmount': hifzIncreaseAmount,
    'hifzIntervalSuffixTemplate': hifzIntervalSuffixTemplate,
    'hifzManzilCycleLabel': hifzManzilCycleLabel,
    'hifzManzilEmpty': hifzManzilEmpty,
    'hifzManzilSubtitleTemplate': hifzManzilSubtitleTemplate,
    'hifzManzilTitle': hifzManzilTitle,
    'hifzMemorizedTemplate': hifzMemorizedTemplate,
    'hifzNewPlan': hifzNewPlan,
    'hifzOutcomeMastered': hifzOutcomeMastered,
    'hifzOutcomePassed': hifzOutcomePassed,
    'hifzOutcomeStruggled': hifzOutcomeStruggled,
    'hifzOverdueSuffix': hifzOverdueSuffix,
    'hifzDeferredTemplate': hifzDeferredTemplate,
    'hifzPresetFatiha': hifzPresetFatiha,
    'hifzPresetJuzAmma': hifzPresetJuzAmma,
    'hifzPresetNasBackward': hifzPresetNasBackward,
    'hifzRangeMetaTemplate': hifzRangeMetaTemplate,
    'hifzRangePageTemplate': hifzRangePageTemplate,
    'hifzRangePagesTemplate': hifzRangePagesTemplate,
    'hifzRangeTapHint': hifzRangeTapHint,
    'hifzRemainingTemplate': hifzRemainingTemplate,
    'hifzSabaqDoneTemplate': hifzSabaqDoneTemplate,
    'hifzSabaqEmpty': hifzSabaqEmpty,
    'hifzSabaqSubtitle': hifzSabaqSubtitle,
    'hifzSabaqTitle': hifzSabaqTitle,
    'hifzSabqiDaysLabel': hifzSabqiDaysLabel,
    'hifzSabqiEmpty': hifzSabqiEmpty,
    'hifzSabqiSubtitleTemplate': hifzSabqiSubtitleTemplate,
    'hifzSabqiTitle': hifzSabqiTitle,
    'hifzSetupIntro': hifzSetupIntro,
    'hifzStartPlan': hifzStartPlan,
    'hifzStartPoint': hifzStartPoint,
    'hifzStreakSuffixTemplate': hifzStreakSuffixTemplate,
    'hifzTasksTodayTemplate': hifzTasksTodayTemplate,
    'hifzUnitAyahs': hifzUnitAyahs,
    'hifzUnitPages': hifzUnitPages,
    'hifzWrapNote': hifzWrapNote,
    'wirdBehindTemplate': wirdBehindTemplate,
    'wirdComplete': wirdComplete,
    'wirdDayPagesTemplate': wirdDayPagesTemplate,
    'wirdDayTitleTemplate': wirdDayTitleTemplate,
    'wirdDaysDoneTemplate': wirdDaysDoneTemplate,
    'wirdDecreaseAmount': wirdDecreaseAmount,
    'wirdDoneToday': wirdDoneToday,
    'wirdRead': wirdRead,
    'wirdExtend': wirdExtend,
    'wirdIncreaseAmount': wirdIncreaseAmount,
    'wirdModeAyahs': wirdModeAyahs,
    'wirdModeDuration': wirdModeDuration,
    'wirdModePages': wirdModePages,
    'wirdNewPlan': wirdNewPlan,
    'wirdNext': wirdNext,
    'wirdPagesTemplate': wirdPagesTemplate,
    'wirdPrevious': wirdPrevious,
    'wirdProgressTemplate': wirdProgressTemplate,
    'wirdRangeTemplate': wirdRangeTemplate,
    'wirdRedistribute': wirdRedistribute,
    'wirdStart': wirdStart,
    'wirdTodayTemplate': wirdTodayTemplate,
    'wirdUnitAyahs': wirdUnitAyahs,
    'wirdUnitDuration': wirdUnitDuration,
    'wirdUndoLast': wirdUndoLast,
    'wirdUnitPages': wirdUnitPages,
    'tasmeeAiHafsOnlyNote': tasmeeAiHafsOnlyNote,
    'tasmeeAnalyzeMine': tasmeeAnalyzeMine,
    'tasmeeAnalyzeMineDev': tasmeeAnalyzeMineDev,
    'tasmeeAudioDeleted': tasmeeAudioDeleted,
    'tasmeeAiPlanUncertain': tasmeeAiPlanUncertain,
    'tasmeeAiPlanRecorded': tasmeeAiPlanRecorded,
    'tasmeeAiPlanNotRecorded': tasmeeAiPlanNotRecorded,
    'tasmeeAiPlanExperimental': tasmeeAiPlanExperimental,
    'tasmeeAyahHidden': tasmeeAyahHidden,
    'tasmeeAyahHiddenHint': tasmeeAyahHiddenHint,
    'tasmeeDeleteRecording': tasmeeDeleteRecording,
    'tasmeeDevTunnelSuffix': tasmeeDevTunnelSuffix,
    'tasmeeExpectedHeardTemplate': tasmeeExpectedHeardTemplate,
    'tasmeeExpectedLengthTemplate': tasmeeExpectedLengthTemplate,
    'tasmeeExperimentalSuffix': tasmeeExperimentalSuffix,
    'tasmeeFinishSession': tasmeeFinishSession,
    'tasmeeFromAyah': tasmeeFromAyah,
    'tasmeeHideAll': tasmeeHideAll,
    'tasmeeHideLevelChipTemplate': tasmeeHideLevelChipTemplate,
    'tasmeeHideModeAyahs': tasmeeHideModeAyahs,
    'tasmeeHideModeFirstLetters': tasmeeHideModeFirstLetters,
    'tasmeeHideModeFirstWord': tasmeeHideModeFirstWord,
    'tasmeeHideModeNote': tasmeeHideModeNote,
    'tasmeeHideModeTitle': tasmeeHideModeTitle,
    'tasmeeHideModeWords': tasmeeHideModeWords,
    'tasmeeHiddenWordsTemplate': tasmeeHiddenWordsTemplate,
    'tasmeeHiddenWordLabel': tasmeeHiddenWordLabel,
    'tasmeeHintedWordTemplate': tasmeeHintedWordTemplate,
    'tasmeePartialHideHint': tasmeePartialHideHint,
    'tasmeeRevealNextWord': tasmeeRevealNextWord,
    'tasmeeRevealedWordTemplate': tasmeeRevealedWordTemplate,
    'tasmeeRiwayaLoading': tasmeeRiwayaLoading,
    'tasmeeRiwayaLoadError': tasmeeRiwayaLoadError,
    'tasmeeHidingSaveFailed': tasmeeHidingSaveFailed,
    'tasmeeHidingLoadFailed': tasmeeHidingLoadFailed,
    'tasmeeHideThis': tasmeeHideThis,
    'tasmeeHideTooltip': tasmeeHideTooltip,
    'tasmeeLastRecordingTemplate': tasmeeLastRecordingTemplate,
    'tasmeeManualSuffix': tasmeeManualSuffix,
    'tasmeeMarkCompleted': tasmeeMarkCompleted,
    'tasmeeMarkStumbled': tasmeeMarkStumbled,
    'tasmeeMicDenied': tasmeeMicDenied,
    'tasmeeMicDeniedForever': tasmeeMicDeniedForever,
    'tasmeeNewSessionButton': tasmeeNewSessionButton,
    'tasmeeNewSessionTitle': tasmeeNewSessionTitle,
    'tasmeeNextAyah': tasmeeNextAyah,
    'tasmeeNoRecording': tasmeeNoRecording,
    'tasmeeNotGraded': tasmeeNotGraded,
    'tasmeePauseTimer': tasmeePauseTimer,
    'tasmeePlayRecording': tasmeePlayRecording,
    'tasmeePreviousAyah': tasmeePreviousAyah,
    'tasmeeProgressLineTemplate': tasmeeProgressLineTemplate,
    'tasmeeRangeAyahs': tasmeeRangeAyahs,
    'tasmeeRangeSummaryTemplate': tasmeeRangeSummaryTemplate,
    'tasmeeRecordRecitation': tasmeeRecordRecitation,
    'tasmeeRecorderNotWired': tasmeeRecorderNotWired,
    'tasmeeRecordingFailedTemplate': tasmeeRecordingFailedTemplate,
    'tasmeeRecordingFileTemplate': tasmeeRecordingFileTemplate,
    'tasmeeRecordingNow': tasmeeRecordingNow,
    'tasmeeRecordingSavedTemplate': tasmeeRecordingSavedTemplate,
    'tasmeeResumeTimer': tasmeeResumeTimer,
    'tasmeeRevealNext': tasmeeRevealNext,
    'tasmeeRevealThis': tasmeeRevealThis,
    'tasmeeRevealTooltip': tasmeeRevealTooltip,
    'tasmeeRiwayaLineTemplate': tasmeeRiwayaLineTemplate,
    'tasmeeRiwayaUnavailableForTemplate': tasmeeRiwayaUnavailableForTemplate,
    'tasmeeSelectHint': tasmeeSelectHint,
    'tasmeeShowAll': tasmeeShowAll,
    'tasmeeStartRecording': tasmeeStartRecording,
    'tasmeeStartSession': tasmeeStartSession,
    'tasmeeStopRecording': tasmeeStopRecording,
    'tasmeeStopRecordingTemplate': tasmeeStopRecordingTemplate,
    'tasmeeSummaryCompleted': tasmeeSummaryCompleted,
    'tasmeeSummaryDuration': tasmeeSummaryDuration,
    'tasmeeSummaryLineTemplate': tasmeeSummaryLineTemplate,
    'tasmeeSummaryPending': tasmeeSummaryPending,
    'tasmeeSummaryRange': tasmeeSummaryRange,
    'tasmeeSummaryStumbled': tasmeeSummaryStumbled,
    'tasmeeSummaryStumbledAyahs': tasmeeSummaryStumbledAyahs,
    'tasmeeSummaryTitle': tasmeeSummaryTitle,
    'tasmeeSurah': tasmeeSurah,
    'tasmeeSurahOptionTemplate': tasmeeSurahOptionTemplate,
    'tasmeeToAyah': tasmeeToAyah,
    'drawerGroupLearn': drawerGroupLearn,
    'drawerGroupPractice': drawerGroupPractice,
    'drawerGroupFamily': drawerGroupFamily,
    'drawerGroupApp': drawerGroupApp,
    'drawerUnifiedSearchTitle': drawerUnifiedSearchTitle,
    'drawerUnifiedSearchSubtitle': drawerUnifiedSearchSubtitle,
    'drawerHadithTitle': drawerHadithTitle,
    'drawerHadithSubtitle': drawerHadithSubtitle,
    'drawerFatwaTitle': drawerFatwaTitle,
    'drawerFatwaSubtitle': drawerFatwaSubtitle,
    'drawerTajweedTitle': drawerTajweedTitle,
    'drawerTajweedSubtitle': drawerTajweedSubtitle,
    'drawerLiveTeacherTitle': drawerLiveTeacherTitle,
    'drawerLiveTeacherSubtitle': drawerLiveTeacherSubtitle,
    'drawerVolunteersTitle': drawerVolunteersTitle,
    'drawerVolunteersSubtitle': drawerVolunteersSubtitle,
    'drawerRecitersTitle': drawerRecitersTitle,
    'drawerRecitersSubtitle': drawerRecitersSubtitle,
    'drawerLocalPlayerTitle': drawerLocalPlayerTitle,
    'drawerLocalPlayerSubtitle': drawerLocalPlayerSubtitle,
    'drawerCompetitionsTitle': drawerCompetitionsTitle,
    'drawerCompetitionsSubtitle': drawerCompetitionsSubtitle,
    'drawerExamsTitle': drawerExamsTitle,
    'drawerExamsSubtitle': drawerExamsSubtitle,
    'drawerTafsirTitle': drawerTafsirTitle,
    'drawerTafsirSubtitle': drawerTafsirSubtitle,
    'drawerKidsTitle': drawerKidsTitle,
    'drawerKidsSubtitle': drawerKidsSubtitle,
    'drawerFamilyTitle': drawerFamilyTitle,
    'drawerFamilySubtitle': drawerFamilySubtitle,
    'drawerKnowledgeTitle': drawerKnowledgeTitle,
    'drawerKnowledgeSubtitle': drawerKnowledgeSubtitle,
    'drawerHijriTitle': drawerHijriTitle,
    'drawerHijriSubtitle': drawerHijriSubtitle,
    'drawerZakatTitle': drawerZakatTitle,
    'drawerZakatSubtitle': drawerZakatSubtitle,
    'drawerBackupTitle': drawerBackupTitle,
    'drawerBackupSubtitle': drawerBackupSubtitle,
    'drawerSettingsTitle': drawerSettingsTitle,
    'drawerSettingsSubtitle': drawerSettingsSubtitle,
    'drawerDevSettingsTitle': drawerDevSettingsTitle,
    'drawerDevSettingsSubtitle': drawerDevSettingsSubtitle,
    'drawerAboutTitle': drawerAboutTitle,
    'drawerAboutSubtitle': drawerAboutSubtitle,
    'drawerRiwayatTitle': drawerRiwayatTitle,
    'drawerRiwayatSubtitle': drawerRiwayatSubtitle,
    'drawerTranslationTitle': drawerTranslationTitle,
    'drawerTranslationSubtitle': drawerTranslationSubtitle,
    'drawerCirclesTitle': drawerCirclesTitle,
    'drawerCirclesSubtitle': drawerCirclesSubtitle,
    'onboardingTitle': onboardingTitle,
    'onboardingFreeGuest': onboardingFreeGuest,
    'onboardingHow': onboardingHow,
    'onboardingHafsOnly': onboardingHafsOnly,
    'onboardingAudio': onboardingAudio,
    'onboardingStart': onboardingStart,
    'onboardingSkip': onboardingSkip,
    'onboardingSetup': onboardingSetup,
    'onboardingSetupIntro': onboardingSetupIntro,
    'onboardingStepTemplate': onboardingStepTemplate,
    'onboardingGoalTitle': onboardingGoalTitle,
    'onboardingGoalNone': onboardingGoalNone,
    'onboardingLevelTitle': onboardingLevelTitle,
    'onboardingLevelBeginner': onboardingLevelBeginner,
    'onboardingLevelIntermediate': onboardingLevelIntermediate,
    'onboardingLevelAdvanced': onboardingLevelAdvanced,
    'onboardingLevelAmountTemplate': onboardingLevelAmountTemplate,
    'onboardingRiwayaNote': onboardingRiwayaNote,
    'onboardingWirdTitle': onboardingWirdTitle,
    'onboardingWirdNone': onboardingWirdNone,
    'onboardingWirdPagesTemplate': onboardingWirdPagesTemplate,
    'onboardingFinish': onboardingFinish,
    'onboardingSkipSetup': onboardingSkipSetup,
    'onboardingExistingPlanNote': onboardingExistingPlanNote,
    'onboardingDoneTitle': onboardingDoneTitle,
    'onboardingDoneBody': onboardingDoneBody,
    'onboardingDoneSavedTitle': onboardingDoneSavedTitle,
    'onboardingApplyFailedNote': onboardingApplyFailedNote,
    'onboardingSaveFailedNote': onboardingSaveFailedNote,
    'drawerStatsTitle': drawerStatsTitle,
    'drawerStatsSubtitle': drawerStatsSubtitle,
    'drawerContentPacksTitle': drawerContentPacksTitle,
    'drawerContentPacksSubtitle': drawerContentPacksSubtitle,
  };

  static const int keyCount = 530;

  static AppStrings of(AppLanguage language) => switch (language) {
    AppLanguage.ar => AppStrings.ar,
    AppLanguage.en => AppStrings.en,
    AppLanguage.id => AppStrings.id,
  };

  /// Substitutes {placeholder} slots in a *Template string. Public so
  /// screens can format the many settings templates without a typed
  /// wrapper per string; core screens use the typed formatters below.
  ///
  /// A numeric value is rendered in this language's digits
  /// (docs/terminology.md §6: Arabic-Indic in the Arabic UI, Western
  /// in English/Indonesian, decimal comma in Indonesian), so call
  /// sites pass raw counts instead of pre-wrapping every number in
  /// digits() — the raw form used to leak Western digits into the
  /// Arabic UI. String values (names, versions, coordinates, sizes
  /// already formatted by the caller) are inserted verbatim.
  String fmt(String template, Map<String, Object> values) {
    // Single pass: a substituted value that itself contains a
    // {placeholder}-looking substring (a name, a file path) must be
    // inserted verbatim, never re-substituted by a later key.
    return template.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
      final value = values[m.group(1)];
      if (value == null) return m.group(0)!;
      return value is num ? appLanguage.digits(value) : '$value';
    });
  }

  String _fmt(String template, Map<String, Object> values) =>
      fmt(template, values);

  String _digits(Object value) => appLanguage.digits(value);

  String ayahResults(int count) =>
      _fmt(mushafAyahResultsTemplate, {'count': _digits(count)});

  String surahLabel(String name) => _fmt(surahLabelTemplate, {'name': name});

  String ayahLabel(int ayah) =>
      _fmt(ayahLabelTemplate, {'ayah': _digits(ayah)});

  String juzLabel(int juz) => _fmt(juzLabelTemplate, {'juz': _digits(juz)});

  String pageLabel(int page) =>
      _fmt(pageLabelTemplate, {'page': _digits(page)});

  /// Ayah count with noun agreement: Arabic آية (1, 11+), آيتان (2),
  /// آيات (3–10); English ayah/ayahs; Indonesian ayat for every
  /// count. [ayahCountTemplate] stays the 11+ / generic form.
  String ayahCount(int count) => switch (appLanguage) {
    AppLanguage.ar => switch (count) {
      1 => 'آية واحدة',
      2 => 'آيتان',
      >= 3 && <= 10 => '${_digits(count)} آيات',
      _ => _fmt(ayahCountTemplate, {'count': count}),
    },
    AppLanguage.en =>
      count == 1 ? '1 ayah' : _fmt(ayahCountTemplate, {'count': count}),
    AppLanguage.id => _fmt(ayahCountTemplate, {'count': count}),
  };

  String surahAyah(String surah, int ayah) =>
      _fmt(surahAyahTemplate, {'surah': surah, 'ayah': _digits(ayah)});

  String juzStarts(String name, int ayah, int page) => _fmt(
    mushafJuzStartsTemplate,
    {'name': name, 'ayah': _digits(ayah), 'page': _digits(page)},
  );

  String surahMeta(String type, int juz, int page) => _fmt(
    mushafSurahMetaTemplate,
    {'type': type, 'juz': _digits(juz), 'page': _digits(page)},
  );

  String readerMeta(String type, int count, int juz, int page) =>
      _fmt(mushafReaderMetaTemplate, {
        'type': type,
        'count': _digits(count),
        'juz': _digits(juz),
        'page': _digits(page),
      });

  String refMeta(String name, int ayah, int juz, int page) =>
      _fmt(mushafRefMetaTemplate, {
        'name': name,
        'ayah': _digits(ayah),
        'juz': _digits(juz),
        'page': _digits(page),
      });

  String percentLabel(String value) =>
      _fmt(progressPercentTemplate, {'value': _digits(value)});

  String mutashabihatFor(int surah, int ayah) => _fmt(
    progressMutashabihatForTemplate,
    {'surah': _digits(surah), 'ayah': _digits(ayah)},
  );

  String memorizedOfTotal(int count, int total) => _fmt(
    progressMemorizedTemplate,
    {'count': _digits(count), 'total': _digits(total)},
  );

  /// Drawer sections in AppDrawer order, grouped under four clear
  /// headings ([group] is the localized heading), each with a stable
  /// [id] for routing. Route on the id, never on the translated
  /// title.
  ///
  /// UI simplification (evaluation 2026-12-21): duplicate and dead
  /// entries are NOT listed — competitions (= quizzes, same page),
  /// backup (= the settings page, now titled settings & backup),
  /// fatwa (deferred until an official agreement), reciters (audio
  /// disabled until licensing completes), and the teacher hub
  /// (mostly not-built pages; its one real part, volunteer
  /// sessions, stays listed, and the hub remains reachable from
  /// Worship). Their strings stay defined so the honest-wording
  /// guards keep covering them and re-adding an entry later is one
  /// line here.
  List<({String id, String group, String title, String subtitle})>
  get drawerSections => drawerSectionsFor();

  /// Drawer sections; the trial-server settings section exists only
  /// in debug or explicit trial builds (trial_gate.dart), so ordinary
  /// release users never see it. [includeDev] is a test seam
  /// simulating an ordinary release inside a debug test run;
  /// production code never passes it.
  List<({String id, String group, String title, String subtitle})>
  drawerSectionsFor({bool includeDev = kDevTunnelEnabled}) => [
    // اقرأ وتعلّم
    (
      id: 'unifiedSearch',
      group: drawerGroupLearn,
      title: drawerUnifiedSearchTitle,
      subtitle: drawerUnifiedSearchSubtitle,
    ),
    (
      id: 'tafsir',
      group: drawerGroupLearn,
      title: drawerTafsirTitle,
      subtitle: drawerTafsirSubtitle,
    ),
    (
      id: 'translation',
      group: drawerGroupLearn,
      title: drawerTranslationTitle,
      subtitle: drawerTranslationSubtitle,
    ),
    (
      id: 'riwayat',
      group: drawerGroupLearn,
      title: drawerRiwayatTitle,
      subtitle: drawerRiwayatSubtitle,
    ),
    (
      id: 'tajweed',
      group: drawerGroupLearn,
      title: drawerTajweedTitle,
      subtitle: drawerTajweedSubtitle,
    ),
    (
      id: 'hadith',
      group: drawerGroupLearn,
      title: drawerHadithTitle,
      subtitle: drawerHadithSubtitle,
    ),
    (
      id: 'knowledge',
      group: drawerGroupLearn,
      title: drawerKnowledgeTitle,
      subtitle: drawerKnowledgeSubtitle,
    ),
    // مارس وتابع
    (
      id: 'exams',
      group: drawerGroupPractice,
      title: drawerExamsTitle,
      subtitle: drawerExamsSubtitle,
    ),
    (
      id: 'localPlayer',
      group: drawerGroupPractice,
      title: drawerLocalPlayerTitle,
      subtitle: drawerLocalPlayerSubtitle,
    ),
    (
      id: 'hijri',
      group: drawerGroupPractice,
      title: drawerHijriTitle,
      subtitle: drawerHijriSubtitle,
    ),
    (
      id: 'zakat',
      group: drawerGroupPractice,
      title: drawerZakatTitle,
      subtitle: drawerZakatSubtitle,
    ),
    (
      id: 'stats',
      group: drawerGroupPractice,
      title: drawerStatsTitle,
      subtitle: drawerStatsSubtitle,
    ),
    // العائلة والمجتمع
    (
      id: 'kids',
      group: drawerGroupFamily,
      title: drawerKidsTitle,
      subtitle: drawerKidsSubtitle,
    ),
    (
      id: 'family',
      group: drawerGroupFamily,
      title: drawerFamilyTitle,
      subtitle: drawerFamilySubtitle,
    ),
    (
      id: 'circles',
      group: drawerGroupFamily,
      title: drawerCirclesTitle,
      subtitle: drawerCirclesSubtitle,
    ),
    (
      id: 'volunteers',
      group: drawerGroupFamily,
      title: drawerVolunteersTitle,
      subtitle: drawerVolunteersSubtitle,
    ),
    // التطبيق وجهازي
    (
      id: 'contentPacks',
      group: drawerGroupApp,
      title: drawerContentPacksTitle,
      subtitle: drawerContentPacksSubtitle,
    ),
    (
      id: 'settings',
      group: drawerGroupApp,
      title: drawerSettingsTitle,
      subtitle: drawerSettingsSubtitle,
    ),
    if (includeDev)
      (
        id: 'devSettings',
        group: drawerGroupApp,
        title: drawerDevSettingsTitle,
        subtitle: drawerDevSettingsSubtitle,
      ),
    (
      id: 'about',
      group: drawerGroupApp,
      title: drawerAboutTitle,
      subtitle: drawerAboutSubtitle,
    ),
  ];

  static const AppStrings ar = AppStrings(
    appLanguage: AppLanguage.ar,
    appName: 'إصغاء',
    appSlogan: 'نُصغي لتلاوتك',
    navHome: 'الرئيسية',
    navMushaf: 'المصحف',
    navTasmee: 'التسميع',
    navProgress: 'التقدم',
    navWorship: 'العبادة',
    drawerTitle: 'المجمع',
    drawerSubtitle: 'أقسام لا تحتاجها كل يوم، في مكان واحد هادئ.',
    language: 'اللغة',
    languageArabic: 'العربية',
    languageEnglish: 'الإنجليزية',
    languageIndonesian: 'الإندونيسية',
    languageSystemDefault: 'حسب لغة الجهاز',
    commonSave: 'حفظ',
    commonCancel: 'إلغاء',
    commonBack: 'رجوع',
    commonClose: 'إغلاق',
    commonSearch: 'بحث',
    commonRetry: 'إعادة المحاولة',
    commonDelete: 'حذف',
    commonConfirm: 'تأكيد',
    commonYes: 'نعم',
    commonNo: 'لا',
    commonLoading: 'جارٍ التحميل…',
    commonError: 'حدث خطأ',
    commonSettings: 'الإعدادات',
    commonDone: 'تم',
    commonNext: 'التالي',
    commonPrevious: 'السابق',
    commonStart: 'ابدأ',
    commonStop: 'إيقاف',
    commonOpen: 'فتح',
    commonShare: 'مشاركة',
    commonCopy: 'نسخ',
    commonEdit: 'تعديل',
    commonAdd: 'إضافة',
    commonRemove: 'إزالة',
    commonOk: 'حسنًا',
    commonComingSoon: 'قريبًا',
    commonOptional: 'اختياري',
    commonToday: 'اليوم',
    commonYesterday: 'أمس',
    commonFree: 'مجاني',
    commonOffline: 'بدون إنترنت',
    homeTitle: 'أهلًا بك',
    homeSubtitle: 'وردك اليوم بهدوء، من غير حساب ومن غير إعلانات.',
    homeIntentionTitle: 'نية اليوم',
    homeIntentionBody: 'تسميع وجه واحد ومراجعة ما سبق',
    homeStartTasmee: 'ابدأ التسميع',
    homeContinueTitle: 'أكمل من حيث وقفت',
    homeContinueStart: 'ابدأ من سورة الفاتحة، ويُحفظ موضعك على جهازك',
    homeTodayWird: 'ورد اليوم',
    homeTodayWirdValue: 'خطتك وورد اليوم',
    homeHifzProgress: 'تقدم الحفظ',
    homeReadinessTitle: 'خطوة اليوم',
    homeReadinessBody:
        'نطاق قصير تسمّعه بهدوء خير من حمل كبير. الراحة أيضًا تقدم.',
    mushafTitle: 'المصحف',
    mushafSubtitle: 'صفحات المصحف من ١ إلى ٦٠٤، برواية حفص.',
    mushafLoading: 'جارٍ تحميل المصحف من جهازك…',
    mushafLoadError: 'تعذّر تحميل بيانات المصحف المحلية.',
    mushafSearchHint: 'ابحث بسورة أو كلمات من آية، بدون تشكيل',
    mushafAyahResultsTemplate: 'نتائج الآيات ({count})',
    mushafNoResults: 'لا نتائج مطابقة.',
    mushafTabSurahs: 'السور',
    mushafTabJuz: 'الأجزاء',
    mushafTabBookmarks: 'الإشارات',
    mushafTabPages: 'الصفحات',
    mushafContinuePageTemplate: 'أكمل القراءة من صفحة {page}',
    mushafStartFirstPage: 'ابدأ القراءة من صفحة ١',
    mushafIndex: 'الفهرس',
    mushafNoBookmarks: 'لا إشارات مرجعية بعد. افتح أي سورة واضغط الإشارة المرجعية بجوار الآية.',
    mushafBookmarkTooltip: 'إشارة مرجعية',
    mushafMemorizedTooltip: 'حفظت هذه الآية',
    mushafSourceNote: 'نص المصحف من مشروع تنزيل (tanzil.net)، الرسم العثماني، برخصة المشاع الإبداعي CC BY 3.0.',
    surahLabelTemplate: 'سورة {name}',
    ayahLabelTemplate: 'الآية {ayah}',
    juzLabelTemplate: 'الجزء {juz}',
    pageLabelTemplate: 'صفحة {page}',
    ayahCountTemplate: '{count} آية',
    surahAyahTemplate: 'سورة {surah}، الآية {ayah}',
    tasmeeTitle: 'التسميع',
    tasmeeSubtitle: 'سمّع وسجّل وحلّل تلاوتك؛ التحليل الحالي تجريبي حتى يُربط النموذج الحقيقي.',
    tasmeeHideAyahs: 'إخفاء الآيات',
    tasmeeShowAyahs: 'إظهار الآيات',
    tasmeeHiddenHint: 'الآيات مخفية. ابدأ التلاوة من حفظك.',
    tasmeeStartHint: 'اضغط وابدأ التسميع',
    tasmeeListeningHint: 'جارٍ الاستماع… اضغط للإنهاء والتحليل',
    tasmeeRecording: 'جارٍ التسجيل…',
    tasmeeAnalyze: 'تحليل',
    tasmeeRiwaya: 'الرواية',
    riwayaHafs: 'حفص',
    riwayaWarsh: 'ورش',
    riwayaQalun: 'قالون',
    riwayaDuri: 'الدوري',
    tasmeeAiHafsOnly: 'التسميع بالذكاء الاصطناعي متاح لحفص فقط حاليًا',
    tasmeeRiwayaUnavailable: 'التصحيح الذكي غير متاح لهذه الرواية بعد. القراءة والاستماع والحفظ اليدوي من غير ذكاء اصطناعي، حتى لا يُحسب اختلاف الرواية الصحيح خطأ.',
    tasmeeDisclaimer: 'مساعد ذكاء اصطناعي قد يخطئ، وليس بديلًا عن معلم متقن مجاز. تُحذف نسخة الخادم بعد التحليل.',
    tasmeeScore: 'النتيجة',
    tasmeeMistakes: 'الأخطاء',
    tasmeeNoMistakes: 'لا أخطاء مكتشفة',
    tasmeeTryAgain: 'حاول مرة أخرى',
    tasmeeMicPermission: 'نحتاج إذن الميكروفون للتسجيل.',
    progressTitle: 'التقدم',
    progressSubtitle: 'رحلتك محفوظة على جهازك، بلا حساب وبلا ضغط.',
    progressMemorizedTemplate: 'من القرآن محفوظًا ({count} من {total} آية)',
    progressFocusTitle: 'أخطاء تحتاج تركيزًا',
    progressFocusBody: 'من ملحوظات تسميعك المحلية',
    progressHifzPlan: 'خطة الحفظ',
    progressSabaq: 'سبق',
    progressSabqi: 'سبقي',
    progressManzil: 'منزل',
    progressSpacedReview: 'مراجعة متباعدة',
    progressMutashabihat: 'المتشابهات',
    progressMutashabihatHint:
        'آيات تشبه آخر آية وقفت عندها، حتى لا تختلط عليك أثناء الحفظ.',
    progressShowMutashabihat: 'اعرض المتشابهات',
    progressSearching: 'جارٍ البحث…',
    progressStreak: 'أيام متتالية',
    progressBookmarks: 'الإشارات المرجعية',
    worshipTitle: 'العبادة',
    worshipSubtitle: 'ختمة وأذكار وصلاة وقبلة، في مكان واحد هادئ.',
    worshipAdhkar: 'الأذكار',
    worshipPrayerTimes: 'مواقيت الصلاة',
    worshipQibla: 'القبلة',
    worshipSunan: 'السنن',
    worshipLiveTeacher: 'المعلم والمتطوعون',
    worshipTajweedLessons: 'دروس التجويد',
    worshipWird: 'الورد والختمة',
    worshipHijri: 'التقويم الهجري',
    worshipNotifications: 'الإشعارات',
    worshipLocation: 'الموقع',
    themeTitle: 'المظهر',
    themeDawn: 'فجر',
    themeNight: 'ليل',
    themePaper: 'ورق',
    themeContrast: 'تباين عالٍ',
    themeContrastDark: 'تباين عالٍ داكن',
    settingsThemeSubtitle: 'يُحفظ اختيارك على هذا الجهاز ويُطبَّق فورًا.',
    homeHifzProgressValue: 'على جهازك',
    mushafMeccan: 'مكية',
    mushafMedinan: 'مدنية',
    mushafJuzStartsTemplate: 'يبدأ من سورة {name}، الآية {ayah}، صفحة {page}',
    mushafSurahMetaTemplate: '{type}، الجزء {juz}، صفحة {page}',
    mushafReaderMetaTemplate: '{type}، {count} آية، الجزء {juz}، صفحة {page}',
    mushafRefMetaTemplate:
        'سورة {name}، الآية {ayah}، الجزء {juz}، صفحة {page}',
    progressPercentTemplate: '{value}٪',
    progressMutashabihatForTemplate: 'متشابهات سورة {surah} آية {ayah}:',
    settingsLoadError: 'تعذّر تحميل الإعدادات المحفوظة. أعد المحاولة.',
    settingsLanguageSubtitle:
        'لغة الواجهة واتجاهها؛ نص القرآن والأذكار يبقى عربيًا كما هو.',
    settingsFontTitle: 'خط المصحف',
    settingsFontSubtitle: 'يُحفظ على الجهاز ويُطبَّق على نص الآيات.',
    settingsFontSize: 'حجم الخط',
    settingsLineHeight: 'تباعد الأسطر',
    settingsAyahSpacing: 'تباعد الآيات',
    settingsPreviewLabel: 'معاينة — الفاتحة',
    settingsResetDefaults: 'استعادة الافتراضي',
    settingsPrayerTitle: 'مواقيت الصلاة والإشعارات',
    settingsPrayerSubtitle: 'طريقة الحساب والمذهب والموقع تُحفظ على الجهاز.',
    settingsCalcMethod: 'طريقة حساب الفجر والعشاء',
    settingsAsrMadhab: 'مذهب حساب العصر',
    settingsLocationSubtitle: 'لمواقيت الصلاة والقبلة؛ لا يُطلب إذن إلا بضغطك.',
    settingsCacheTitle: 'التنزيلات والكاش',
    settingsCacheSubtitle:
        'السقف يسري على غير المثبّت؛ المثبّت لا يُحذف تلقائيًا أبدًا.',
    settingsCacheNotWired: 'إدارة التنزيلات غير مربوطة بهذه الشاشة بعد؛ السقف المختار أدناه محفوظ وسيُستخدم عند تفعيل مكتبة القراء.',
    settingsCacheUsedTemplate: 'المستخدم {size}',
    settingsCacheCapTemplate: 'السقف {size}',
    settingsCacheCapLabel: 'سقف الكاش',
    settingsCacheClearUnpinned: 'مسح الكاش غير المثبّت',
    settingsCacheClearTitle: 'مسح الكاش غير المثبّت؟',
    settingsCacheClearBodyTemplate: 'سيُمسح {clearable} من {count} سورة غير مثبّتة. المثبّت ({pinned}) يبقى كما هو، ويمكن إعادة تنزيل الممسوح عند الحاجة.',
    settingsCacheClearConfirm: 'مسح الكاش',
    settingsCacheClearedTemplate: 'مُسح {size} ({count} سورة){skipped}.',
    settingsCacheClearSkippedSuffixTemplate: '، وتُركت {count} جارٍ تنزيلها',
    settingsCacheClearError: 'تعذّر مسح الكاش كاملًا؛ حاول مجددًا.',
    settingsCacheCapAppliedTemplate: 'طُبّق السقف فورًا: أُخليت {count} سورة غير مثبّتة ({size}). المثبّت لم يُمس.',
    settingsCachePinnedTemplate:
        'مثبّت للاستخدام دون اتصال: {size} ({count} سورة) — لا يمسحه الكاش.',
    settingsCacheUnpinnedTemplate:
        'كاش غير مثبّت: {size} ({count} سورة)، قابل للمسح الآن {clearable}.',
    settingsCacheDownloadingTemplate:
        'جارٍ تنزيل {count} سورة؛ لا تُمسح أثناء التنزيل.',
    settingsCacheOverCap:
        'المستخدم فوق السقف لأن المثبّت وحده يتجاوزه باختيارك.',
    settingsCacheDownloadsDisabled: 'التنزيلات غير مفعّلة بعد حتى يكتمل التحقق من مصادر التسجيلات وتراخيصها.',
    settingsDownloadedSurahsTemplate: '{count} سورة منزّلة • {size}',
    settingsBackupTitle: 'النسخ الاحتياطي والاستعادة',
    settingsBackupSubtitle: 'كل حالتك المحلية في ملف واحد مشفّر بكلمة مرور (Argon2id + XChaCha20-Poly1305)، بلا حساب وبلا خادم. الاستعادة تتحقق من الإصدار والسلامة وترفض أي ملف تالف أو كلمة خاطئة؛ النسخ القديمة غير المشفّرة تُقبل للترحيل مع تحذير.',
    settingsBackupCreate: 'إنشاء نسخة احتياطية',
    settingsBackupYourCopy: 'نسختك الاحتياطية',
    settingsBackupWarning: 'هذه النسخة مشفّرة بكلمة مرورك وتحمل تقدمك وبيانات عائلتك وموقعك المختار وبصمة قفل وضع الأطفال؛ بدون كلمة المرور لا يمكن استعادتها أبدًا، فاحفظ الملف وكلمة المرور في مكانين آمنين منفصلين. لا تشمل مفتاح خادم التجربة ولا ملفات الصوت.',
    settingsBackupSaveFile: 'حفظ ملفًا',
    settingsBackupCopied: 'نُسخت النسخة الاحتياطية.',
    settingsBackupSavedTemplate: 'حُفظت النسخة في: {path}',
    settingsBackupSaveError: 'تعذّر حفظ الملف؛ انسخ النص بدلًا من ذلك.',
    settingsBackupCreateError: 'تعذّر إنشاء النسخة الاحتياطية.',
    settingsBackupImportLabel: 'الصق محتوى نسخة احتياطية للاستعادة',
    settingsBackupPaste: 'لصق من الحافظة',
    settingsBackupVerifyRestore: 'تحقق واستعادة',
    settingsBackupRestoreTitle: 'استعادة هذه النسخة؟',
    settingsBackupRestore: 'استعادة',
    settingsBackupRestoredTemplate: 'استُعيدت {count} عناصر{skipped}.',
    settingsBackupRestoreSkippedSuffix:
        '، وتُخطّيت بيانات التنزيلات لعدم ربط مديرها',
    settingsBackupRestoreError:
        'تعذّرت الاستعادة؛ بياناتك الحالية كما هي أو جزئيًا محدثة.',
    settingsPrivacyTitle: 'الخصوصية وبياناتك',
    settingsPrivacySubtitle: 'كل ما يلي محفوظ على جهازك فقط، بلا حساب إجباري. تسجيلات تلاوتك تبقى على الجهاز حتى تطلب تحليلها، وعندها تُرسل لخدمة التحليل المضبوطة لهذا الغرض.',
    settingsPrivacySummaryTemplate: 'المحفوظ الآن: {count} عنصرًا (نحو {size} إعدادات وتقدم، عدا ملفات الصوت والتسجيلات).',
    settingsPrivacyDetails: 'ما المحفوظ بالتفصيل؟',
    settingsPrivacyNotSavedTemplate: 'غير محفوظ حاليًا. {description}',
    settingsPrivacySecretSavedTemplate:
        '{description} (محفوظ؛ لا يُعرض حجمه ولا قيمته)',
    settingsPrivacySavedSizeTemplate: '{description} ({size})',
    settingsPrivacyNotInBackup: 'لا يدخل النسخة',
    settingsPrivacyUnknownKeysTemplate:
        'تنبيه للمطوّر: مفاتيح محلية غير مسجلة في جرد الخصوصية: {keys}',
    settingsPrivacyDeviceIdentityTitle: 'هوية الجهاز المجهولة (رمز التحليل)',
    settingsPrivacyDeviceIdentitySaved: 'محفوظة في مخزن جهازك الآمن منذ أول تحليل، للحصة اليومية وملكية مهام التحليل. سرّية: لا تُعرض قيمتها ولا تدخل النسخة الاحتياطية، وتُمسح مع «حذف كل البيانات».',
    settingsPrivacyDeviceIdentityNotSaved:
        'غير محفوظة حاليًا؛ تُسجَّل عند أول طلب تحليل فقط، لا عند فتح التطبيق.',
    settingsDeleteAll: 'حذف كل البيانات المحلية',
    settingsDeleteAllTitle: 'حذف كل البيانات المحلية؟',
    settingsDeleteDownloadsSegment: 'تنزيلات القراء، ',
    settingsDeleteAllBodyTemplate: 'سيُحذف نهائيًا من هذا الجهاز: تقدم القراءة والحفظ، الخطط، الإشارات المرجعية، العائلة ووضع الأطفال، نتائج الاختبارات، الموقع المختار، إعدادات الإشعارات والمواقيت، {downloads}تسجيلات التلاوة وملفات الصوت المستوردة والدروس المحلية وحزم المحتوى المنزلة، هوية الجهاز المجهولة (رمز التحليل) من المخزن الآمن، وملفات التصدير والنسخ الاحتياطية المحفوظة داخل التطبيق، وستُلغى الإشعارات المجدولة.\n\nلا يمكن التراجع. إن أردت الاحتفاظ بتقدمك أنشئ نسخة احتياطية واحفظها خارج التطبيق أولًا.',
    settingsDeleteContinue: 'متابعة الحذف',
    settingsDeleteDone: 'تم الحذف',
    settingsDeletePartial: 'حذف جزئي',
    settingsDeleteFinalTitle: 'تأكيد أخير',
    settingsDeleteTypePromptTemplate:
        'اكتب «{word}» لتأكيد حذف كل البيانات المحلية نهائيًا.',
    settingsDeleteTypeWord: 'حذف',
    settingsDeleteEverything: 'حذف كل شيء',
    adhkarCompletedTemplate: 'أتممت {title}',
    adhkarLoadError: 'تعذّر تحميل الأذكار',
    adhkarProgressTemplate: '{done} من {total}',
    adhkarRemainingSemanticsTemplate: '{text}، المتبقي {remaining} من {repeat}',
    adhkarResetTooltip: 'إعادة تعيين',
    adhkarTapHint: 'اضغط للتسبيح',
    adhkarTapRemainingTemplate: 'اضغط للتسبيح — المتبقي من {repeat}',
    commonOpenPage: 'افتح',
    hijriCardNote: 'تاريخ حسابي مدني محلي؛ قد يفرق يومًا عن أم القرى وعن رؤية بلدك، وبداية رمضان والعيد بالإعلان الرسمي.',
    hijriNextOccasionTemplate: 'المناسبة القادمة: {name} ({date}) {countdown}',
    hijriTodayTemplate: 'اليوم: {names}',
    locationCardTitle: 'الموقع لمواقيت الصلاة والقبلة',
    locationCurrentTemplate: 'الحالي: {label} ({lat}، {lng})',
    locationLatitudeLabel: 'خط العرض (-90 إلى 90)',
    locationLocating: 'جارٍ تحديد الموقع…',
    locationLongitudeLabel: 'خط الطول (-180 إلى 180)',
    locationOpenSettings: 'فتح الإعدادات',
    locationOptionalNote: 'الموقع اختياري: لا يُطلب إذن الموقع إلا إذا ضغطت الزر بالأسفل بنفسك، ويبقى اختيارك على جهازك ولا يُرسَل لأي خادم. وبدلًا منه يمكنك اختيار مدينة أو إدخال الإحداثيات يدويًا في أي وقت.',
    locationOrManual: 'أو أدخل الإحداثيات يدويًا:',
    locationOrPickCity: 'أو اختر مدينة (بلا إذن موقع):',
    locationPickCityHint: 'اختر مدينة',
    locationSaveManual: 'حفظ الإحداثيات اليدوية',
    locationSearchCity: 'ابحث عن مدينة أو دولة',
    locationUseMine: 'استخدام موقعي الحالي',
    mushafAyahTapHint:
        'اضغط لحفظها موضعًا أخيرًا للقراءة، واضغط مطولًا لعرض التفسير',
    mushafPageBoundaryNote: 'حدود الصفحة ببدايات الآيات من بيانات تنزيل: الآية التي تبدأ قرب نهاية صفحة قد تمتد في المصحف المطبوع إلى الصفحة التالية، وتُعرض هنا كاملة في صفحة بدايتها دون تقسيم. اضغط أي آية لحفظها موضعًا أخيرًا للقراءة.',
    mushafPageJumpErrorTemplate: 'أدخل رقم صفحة بين ١ و{count}.',
    mushafPageJumpHintTemplate: 'رقم الصفحة (١–{count})',
    mushafPageMetaTemplate: '{juz} • {names} • {count} آية',
    mushafPageOfTemplate: 'صفحة {page} من {count}',
    mushafPageTileHint: 'اضغط لفتح الصفحة',
    mushafPageTileLabelTemplate: 'صفحة {page}، سورة {name}، آية {ayah}',
    mushafPagesIntroTemplate:
        'صفحات مصحف المدينة: {count} صفحة. اضغط أي صفحة لقراءة آياتها كاملة.',
    mutashabihatEmpty: 'لا متشابهات قريبة لهذه الآية',
    mutashabihatHereTemplate: 'هنا: {words}',
    mutashabihatIdentical: 'مطابقة تمامًا لهذه الآية',
    mutashabihatThereTemplate: 'هناك: {words}',
    notifCardTitle: 'إشعارات الأذان والورد',
    notifPickWirdTime: 'اختيار وقت الورد',
    notifPrayerTitleTemplate: 'صلاة {name}',
    notifSunriseTitle: 'الشروق (نهاية وقت الفجر)',
    notifWirdDailyTemplate: 'كل يوم {time}',
    notifWirdTitle: 'تذكير الورد اليومي',
    notifSmartTitle: 'تذكيرات هادئة ذكية',
    notifSmartSubtitle: 'مراجعة مستحقة فقط أو ورد متأخر فقط، بحد أقصى إشعارين ذكيين في اليوم ودون تكرار للسبب نفسه.',
    notifSmartReview: 'تذكير المراجعة المستحقة',
    notifSmartWirdBehind: 'تذكير الورد عند التأخر',
    notifSmartTimeTemplate: 'وقت التذكير {time}',
    notifSmartPickTime: 'اختيار وقت التذكير',
    notifSmartQuietTemplate:
        'ساعات الهدوء {start} – {end}؛ ما يقع داخلها يصل عند نهايتها',
    notifSmartPickQuietStart: 'بداية الهدوء',
    notifSmartPickQuietEnd: 'نهاية الهدوء',
    prayerNextTemplate: 'القادمة: {name}{tomorrow} {time}',
    prayerRemainingTemplate: 'متبقي {countdown}',
    prayerTitleWithLocationTemplate: 'مواقيت الصلاة — {location}',
    prayerTomorrowSuffix: ' (غدًا)',
    commonDecrease: 'إنقاص',
    commonIncrease: 'زيادة',
    hifzAdaptiveIncreased: 'لاحظنا إتقانًا مستقرًا في تقييمك اليدوي الأخير، فزدنا مقدار السبق قليلًا. الزيادة محدودة بسقف، ويمكنك إيقاف التكييف متى شئت.',
    hifzAdaptiveIntro: 'تتكيف الخطة بهدوء مع تقييمك اليدوي ونتائج تسميع الذكاء الاصطناعي المؤكدة فقط: تخف عند التعثر المتكرر وتزيد قليلًا عند الإتقان المستقر، بلا ضغط وبلا مقارنة بأحد. النتيجة غير المؤكدة أو التجريبية لا تغيّر شيئًا.',
    hifzAdaptiveLightened: 'لاحظنا تعثرًا متكررًا في تقييمك اليدوي في الأيام الأخيرة، فخففنا مقدار السبق وزدنا وزن المراجعة لتثبيت المحفوظ. تقدمك كما هو، ولا شيء ضاع.',
    hifzAdaptiveLoadTemplate: 'الحمل الحالي {percent}٪ من المقدار الذي اخترته',
    hifzAdaptiveOffNote: 'التكييف متوقف باختيارك؛ الحمل كما حددته تمامًا.',
    hifzAdaptiveTitle: 'خطة متكيفة برفق',
    hifzAdaptiveIncreasedAi: 'لاحظنا إتقانًا مستقرًا في نتائج تسميعك بالذكاء الاصطناعي المؤكدة، فزدنا مقدار السبق قليلًا. الزيادة محدودة بسقف، ويمكنك إيقاف التكييف متى شئت.',
    hifzAdaptiveIncreasedMixed: 'لاحظنا إتقانًا مستقرًا في تقييمك اليدوي ونتائج تسميعك بالذكاء الاصطناعي المؤكدة معًا، فزدنا مقدار السبق قليلًا. الزيادة محدودة بسقف، ويمكنك إيقاف التكييف متى شئت.',
    hifzAdaptiveLightenedAi: 'لاحظنا تعثرًا متكررًا في نتائج تسميعك بالذكاء الاصطناعي المؤكدة في الأيام الأخيرة، فخففنا مقدار السبق وزدنا وزن المراجعة لتثبيت المحفوظ. تقدمك كما هو، ولا شيء ضاع.',
    hifzAdaptiveLightenedMixed: 'لاحظنا تعثرًا متكررًا في تقييمك اليدوي ونتائج تسميعك بالذكاء الاصطناعي المؤكدة معًا في الأيام الأخيرة، فخففنا مقدار السبق وزدنا وزن المراجعة لتثبيت المحفوظ. تقدمك كما هو، ولا شيء ضاع.',
    hifzRestCancelButton: 'إلغاء يوم الراحة',
    hifzRestDayBody: 'اليوم راحة بلا مهام وبلا لوم. محفوظك وتقدمك كما هما، ويستأنف السبق من موضعه غدًا بإذن الله.',
    hifzRestDayButton: 'اجعل اليوم يوم راحة',
    hifzRestDayTitle: 'يوم راحة',
    hifzAbsorbButton: 'ضمّ آيات علّمتها محفوظة إلى الخطة',
    hifzAbsorbNoteTemplate: 'سيُضمّ محفوظك الحالي ({count} آية) إلى المنزل، ويبدأ السبق من أول فجوة.',
    hifzByAyahs: 'بالآيات',
    hifzByPages: 'بالصفحات',
    hifzCompleteNote: 'أتممت حفظ المصحف كله، والمنزل والسبقي للمراجعة.',
    hifzDailyAmount: 'مقدار السبق اليومي',
    hifzDecreaseAmount: 'إنقاص المقدار',
    hifzIncreaseAmount: 'زيادة المقدار',
    hifzIntervalSuffixTemplate: ' • فاصله الحالي {days} يوم',
    hifzManzilCycleLabel: 'دورة المنزل بالأيام (مراجعة القديم كله)',
    hifzManzilEmpty: 'لا محفوظ قديم بعد؛ يدخل الدرس المنزل بعد السبقي.',
    hifzManzilSubtitleTemplate:
        'حصة اليوم من المحفوظ القديم (دورة {days} أيام)',
    hifzManzilTitle: 'المنزل',
    hifzMemorizedTemplate: 'حفظت {count} آية ({percent}٪ من المصحف)',
    hifzNewPlan: 'خطة حفظ جديدة',
    hifzOutcomeMastered: 'متقن',
    hifzOutcomePassed: 'ناجح',
    hifzOutcomeStruggled: 'متعثر',
    hifzOverdueSuffix: ' • مراجعة إضافية',
    hifzDeferredTemplate: 'وفيه {count} نطاق مراجعة تاني مستني دوره، هيظهر تدريجيًا في الأيام الجاية. مفيش حاجة ضاعت، وبلا استعجال.',
    hifzPresetFatiha: 'من الفاتحة',
    hifzPresetJuzAmma: 'من جزء عمّ',
    hifzPresetNasBackward: 'من الناس رجوعًا',
    hifzRangeMetaTemplate: '{ayahs} آية • {pages}{overdue}{interval}',
    hifzRangePageTemplate: 'صفحة {page}',
    hifzRangePagesTemplate: 'صفحات {start}–{end}',
    hifzRangeTapHint: 'اضغط لفتح هذا النطاق',
    hifzRemainingTemplate:
        'المتبقي {count} آية، نحو {days} يوم سبق بالمقدار الحالي{streak}',
    hifzSabaqDoneTemplate: 'أنجزت السبق: {label}',
    hifzSabaqEmpty: 'اكتمل حفظ المصحف، لا سبق جديد.',
    hifzSabaqSubtitle: 'الدرس الجديد اليوم',
    hifzSabaqTitle: 'السبق',
    hifzSabqiDaysLabel: 'أيام السبقي (مراجعة الدروس القريبة)',
    hifzSabqiEmpty: 'لا دروس قريبة بعد؛ يبدأ السبقي من غد أول سبق.',
    hifzSabqiSubtitleTemplate: 'مراجعة دروس آخر {days} أيام',
    hifzSabqiTitle: 'السبقي',
    hifzSetupIntro: 'سبق جديد كل يوم، وسبقي لمراجعة دروس الأيام القريبة، ومنزل لمراجعة المحفوظ القديم دوريًا.',
    hifzStartPlan: 'ابدأ الخطة',
    hifzStartPoint: 'نقطة البداية',
    hifzStreakSuffixTemplate: ' • سلسلة {days} يوم',
    hifzTasksTodayTemplate: 'مهام اليوم: أُنجز {done} من {total} ({ayahs} آية)',
    hifzUnitAyahs: 'آيات كل يوم',
    hifzUnitPages: 'صفحات كل يوم',
    hifzWrapNote:
        'عند بلوغ طرف المصحف تلتف الخطة لملء أي فجوات متبقية، فلا يضيع شيء.',
    wirdBehindTemplate: 'ورد {days} يومًا بانتظارك، على مهلك بلا ضغط',
    wirdComplete: 'أتممت الختمة، تقبّل الله منك',
    wirdDayPagesTemplate: 'من صفحة {start} إلى صفحة {end}',
    wirdDayTitleTemplate: '{title} (اليوم {day})',
    wirdDaysDoneTemplate:
        'أنجزت {done} من {total} يومًا، والمتبقي {remaining} يومًا',
    wirdDecreaseAmount: 'إنقاص الكمية',
    wirdDoneToday: 'أتممت القراءة',
    wirdRead: 'اقرأ الورد',
    wirdExtend: 'تمديد الخطة',
    wirdIncreaseAmount: 'زيادة الكمية',
    wirdModeAyahs: 'آيات يوميًا',
    wirdModeDuration: 'مدة بالأيام',
    wirdModePages: 'صفحات يوميًا',
    wirdNewPlan: 'خطة ختمة جديدة',
    wirdNext: 'الورد القادم',
    wirdPagesTemplate:
        'من صفحة {start} إلى صفحة {end} ({pages} صفحة، {ayahs} آية)',
    wirdPrevious: 'الورد السابق',
    wirdProgressTemplate: 'تقدم الختمة: {percent}٪',
    wirdRangeTemplate: 'من {startName} {startAyah} إلى {endName} {endAyah}',
    wirdRedistribute: 'توزيع المتبقي على الأيام المتبقية',
    wirdStart: 'ابدأ الختمة',
    wirdTodayTemplate: 'ورد اليوم (اليوم {day})',
    wirdUnitAyahs: 'آية كل يوم',
    wirdUnitDuration: 'يومًا للختمة',
    wirdUndoLast: 'التراجع عن آخر إنجاز',
    wirdUnitPages: 'صفحة كل يوم',
    tasmeeAiHafsOnlyNote: 'التحليل الذكي لحفص فقط حاليًا؛ تسجيلك محفوظ على جهازك والتسميع يدوي لهذه الرواية.',
    tasmeeAnalyzeMine: 'حلّل تلاوتي',
    tasmeeAnalyzeMineDev: 'حلّل تلاوتي (خادم تجربة مؤقت)',
    tasmeeAudioDeleted: 'حُذف صوتك من الخادم بعد التحليل.',
    tasmeeAiPlanExperimental: 'هذه نتيجة تجريبية، فلم تؤثر في خطة حفظك.',
    tasmeeAiPlanNotRecorded: 'لم تُسجَّل هذه النتيجة في خطة حفظك (لا خطة بعد، أو التكييف متوقف، أو اليوم راحة، أو سُجّلت إشارة اليوم). حملك كما هو.',
    tasmeeAiPlanRecorded: 'سُجّلت هذه النتيجة المؤكدة في خطة حفظك المتكيفة؛ لا يتغير الحمل إلا بتكرار النتائج، ومراجعتك لا تنقص أبدًا.',
    tasmeeAiPlanUncertain: 'هذه النتيجة غير مؤكدة بما يكفي أو تلاوتك جزئية، فلم تؤثر في خطة حفظك. حملك كما هو.',
    tasmeeAyahHidden: 'آية مخفية',
    tasmeeAyahHiddenHint: 'الآية مخفية. سمّعها من حفظك، ثم اكشفها للمراجعة.',
    tasmeeDeleteRecording: 'حذف التسجيل',
    tasmeeDevTunnelSuffix: ' — التحليل عبر خادم تجربة مؤقت',
    tasmeeExpectedHeardTemplate: 'المتوقع: {expected} — المسموع: {heard}',
    tasmeeExpectedLengthTemplate:
        'طول الصوت المتوقع {expected}، والمسموع {heard}.',
    tasmeeExperimentalSuffix: ' — التحليل الحالي تجريبي، والتقييم اليدوي متاح',
    tasmeeFinishSession: 'إنهاء الجلسة وعرض الملخص',
    tasmeeFromAyah: 'من آية',
    tasmeeHideAll: 'إخفاء الكل',
    tasmeeHideLevelChipTemplate: 'مستوى {level} — {percent}٪',
    tasmeeHideModeAyahs: 'إخفاء الآيات',
    tasmeeHideModeFirstLetters: 'أول حرف من كل كلمة',
    tasmeeHideModeFirstWord: 'أول كلمة تلميحًا',
    tasmeeHideModeNote:
        'الإخفاء للتدرب بهدوء؛ اكشف كلمة عند الحاجة، فالكشف لا ينقص شيئًا.',
    tasmeeHideModeTitle: 'طريقة الإخفاء',
    tasmeeHideModeWords: 'إخفاء كلمات متزايد',
    tasmeeHiddenWordsTemplate: '{hidden} من {total} كلمة لم تظهر كاملة بعد',
    tasmeeHiddenWordLabel: 'كلمة مخفية',
    tasmeeHintedWordTemplate: 'تبدأ بـ{letter}',
    tasmeePartialHideHint: 'سمّع من حفظك، واكشف الكلمة التالية عند الحاجة.',
    tasmeeRevealNextWord: 'اكشف الكلمة التالية',
    tasmeeRevealedWordTemplate: 'كُشفت كلمة: {word}',
    tasmeeRiwayaLoading: 'جارٍ تحميل نص الرواية من الجهاز…',
    tasmeeRiwayaLoadError: 'تعذّر تحميل نص هذه الرواية من الجهاز، فلا يبدأ التسميع بنص رواية أخرى. حاول مرة أخرى.',
    tasmeeHidingSaveFailed:
        'تعذّر حفظ طريقة الإخفاء على الجهاز؛ اختيارك يعمل في هذه الجلسة.',
    tasmeeHidingLoadFailed: 'تعذّر قراءة طريقة الإخفاء المحفوظة؛ نبدأ بإخفاء الآيات، ويمكنك تغييرها.',
    tasmeeHideThis: 'أخفِ هذه الآية',
    tasmeeHideTooltip: 'إخفاء',
    tasmeeLastRecordingTemplate: 'آخر تسجيل: {path}',
    tasmeeManualSuffix: ' — تسميع يدوي بلا تصحيح ذكي',
    tasmeeMarkCompleted: 'أتممتها',
    tasmeeMarkStumbled: 'تعثرت فيها',
    tasmeeMicDenied: 'إذن الميكروفون غير ممنوح، فلم يبدأ التسجيل.',
    tasmeeMicDeniedForever:
        'إذن الميكروفون مرفوض نهائيًا. فعّله من إعدادات الجهاز.',
    tasmeeNewSessionButton: 'جلسة جديدة',
    tasmeeNewSessionTitle: 'جلسة تسميع جديدة',
    tasmeeNextAyah: 'التالية',
    tasmeeNoRecording: 'لم يكن هناك تسجيل جارٍ.',
    tasmeeNotGraded: 'لم تُقيَّم بعد',
    tasmeePauseTimer: 'إيقاف المؤقت مؤقتًا',
    tasmeePlayRecording: 'سماع التسجيل',
    tasmeePreviousAyah: 'السابقة',
    tasmeeProgressLineTemplate:
        'الآية {current} من {total} • أتممت {done} • تعثرت في {stumbled}',
    tasmeeRangeAyahs: 'آيات النطاق',
    tasmeeRangeSummaryTemplate: '{name} {from}–{to}: {count} آية',
    tasmeeRecordRecitation: 'تسجيل التلاوة',
    tasmeeRecorderNotWired: 'التسجيل الصوتي غير مربوط بعد في هذه النسخة، فلا يُسجَّل صوتك الآن. التسميع اليدوي (إخفاء وكشف وتقييم) متاح كاملًا.',
    tasmeeRecordingFailedTemplate: 'تعذّر التسجيل: {error}',
    tasmeeRecordingFileTemplate: 'ملف التسجيل: {path}',
    tasmeeRecordingNow: 'جارٍ التسجيل…',
    tasmeeRecordingSavedTemplate: 'حُفظ التسجيل في: {path}',
    tasmeeResumeTimer: 'استئناف',
    tasmeeRevealNext: 'اكشف أول آية مخفية',
    tasmeeRevealThis: 'اكشف هذه الآية',
    tasmeeRevealTooltip: 'كشف',
    tasmeeRiwayaLineTemplate: 'رواية {riwaya}{suffix}',
    tasmeeRiwayaUnavailableForTemplate: 'التصحيح الذكي غير متاح لرواية {riwaya} بعد. التسميع هنا يدوي من غير ذكاء اصطناعي، حتى لا يُحسب اختلاف الرواية الصحيح خطأً.',
    tasmeeSelectHint:
        'اختر السورة ونطاق الآيات، وسمّع من حفظك مع إخفاء الآيات.',
    tasmeeShowAll: 'إظهار الكل',
    tasmeeStartRecording: 'بدء تسجيل التلاوة',
    tasmeeStartSession: 'ابدأ جلسة التسميع',
    tasmeeStopRecording: 'إيقاف التسجيل',
    tasmeeStopRecordingTemplate: 'إيقاف التسجيل ({duration})',
    tasmeeSummaryCompleted: 'أتممتها',
    tasmeeSummaryDuration: 'زمن الجلسة',
    tasmeeSummaryLineTemplate: '{name} {from}–{to} • رواية {riwaya}',
    tasmeeSummaryPending: 'لم تُقيَّم',
    tasmeeSummaryRange: 'آيات النطاق',
    tasmeeSummaryStumbled: 'تعثرت فيها',
    tasmeeSummaryStumbledAyahs: 'آيات التعثر',
    tasmeeSummaryTitle: 'ملخص الجلسة',
    tasmeeSurah: 'السورة',
    tasmeeSurahOptionTemplate: '{number}. {name} ({count} آية)',
    tasmeeToAyah: 'إلى آية',
    drawerGroupLearn: 'اقرأ وتعلّم',
    drawerGroupPractice: 'مارس وتابع',
    drawerGroupFamily: 'العائلة والمجتمع',
    drawerGroupApp: 'التطبيق وجهازي',
    drawerUnifiedSearchTitle: 'البحث الموحد',
    drawerUnifiedSearchSubtitle: 'مصحف وحديث وتفسير وأذكار ومعرفة',
    drawerHadithTitle: 'الأحاديث',
    drawerHadithSubtitle: 'كتب وتصنيفات وبحث في الحديث',
    drawerFatwaTitle: 'الفتاوى',
    drawerFatwaSubtitle: 'مؤجل حتى اكتمال التطبيق واتفاق وإذن رسمي',
    drawerTajweedTitle: 'دروس التجويد',
    drawerTajweedSubtitle: 'دروس قصيرة مرتبطة بأخطائك',
    drawerLiveTeacherTitle: 'المعلم والمتطوعون',
    drawerLiveTeacherSubtitle: 'قيد البناء: جلسات محلية فقط، لا بث مباشر بعد',
    drawerVolunteersTitle: 'جلسات المتطوعين',
    drawerVolunteersSubtitle: 'جدولة وحجز وغرفة انتظار محليًا',
    drawerRecitersTitle: 'مكتبة القراء',
    drawerRecitersSubtitle: 'أصوات القراء غير مفعّلة بعد لعدم اكتمال التراخيص',
    drawerLocalPlayerTitle: 'المشغل المحلي',
    drawerLocalPlayerSubtitle: 'تسجيلاتك ودروسك وملفات صوت من جهازك',
    drawerCompetitionsTitle: 'المسابقات',
    drawerCompetitionsSubtitle: 'تنافس شريف اختياري بلا إحراج',
    drawerExamsTitle: 'الاختبارات',
    drawerExamsSubtitle: 'أسئلة من المصحف والأذكار والأحاديث والتفسير',
    drawerTafsirTitle: 'التفسير',
    drawerTafsirSubtitle: 'التفسير الميسر محليًا، واضغط مطولًا على أي آية',
    drawerKidsTitle: 'وضع الأطفال',
    drawerKidsSubtitle: 'حفظ مبسط بأهداف لمس كبيرة',
    drawerFamilyTitle: 'الحساب والعائلة',
    drawerFamilySubtitle: 'مزامنة اختيارية ومتابعة أولادك',
    drawerKnowledgeTitle: 'المعرفة',
    drawerKnowledgeSubtitle: 'سيرة وقصص أنبياء وأسماء حسنى وأدعية',
    drawerHijriTitle: 'التقويم الهجري',
    drawerHijriSubtitle: 'تاريخ اليوم والمناسبات وعدّ رمضان',
    drawerZakatTitle: 'الزكاة والميراث',
    drawerZakatSubtitle: 'تقدير زكاة مال بسيط، والميراث موثّق بلا حاسبة',
    drawerBackupTitle: 'النسخة الاحتياطية',
    drawerBackupSubtitle: 'تصدير تقدمك مشفرًا',
    drawerSettingsTitle: 'الإعدادات والنسخة الاحتياطية',
    drawerSettingsSubtitle: 'نسخة احتياطية مشفرة، خط، وخصوصية',
    drawerDevSettingsTitle: 'إعدادات تجربة التحليل',
    drawerDevSettingsSubtitle: 'خادم Kaggle المؤقت لاختبار النموذج الحقيقي',
    drawerAboutTitle: 'عن المشروع',
    drawerAboutSubtitle: 'مجاني بالكامل بلا إعلانات بلا اشتراكات',
    drawerRiwayatTitle: 'الروايات',
    drawerRiwayatSubtitle:
        'ورش وقالون والدوري قراءة يدوية، والتصحيح الذكي لحفص فقط',
    drawerTranslationTitle: 'ترجمة المعاني',
    drawerTranslationSubtitle: 'معاني القرآن بلغات كثيرة، آيةً آية',
    drawerCirclesTitle: 'حلقات الحفظ',
    drawerCirclesSubtitle: 'حلقات جماعية محلية وورد مشترك على هذا الجهاز',
    drawerStatsTitle: 'الإحصاءات',
    drawerStatsSubtitle: 'تقارير تقدم أسبوعية وشهرية من بياناتك المحلية',
    drawerContentPacksTitle: 'حزم المحتوى',
    drawerContentPacksSubtitle: 'ترجمات وروايات اختيارية: أحجامها وإدارتها',
    onboardingTitle: 'أهلًا بك في إصغاء',
    onboardingFreeGuest:
        'مجاني بالكامل، بلا حساب ولا إعلانات. تقدّمك على جهازك.',
    onboardingHow: 'لأول تسميع: اختر السورة ونطاق الآيات، سمّع والآيات مخفية، ثم سجّل وحلّل إن أردت.',
    onboardingHafsOnly: 'التصحيح الذكي لحفص فقط حاليًا؛ باقي الروايات قراءة وحفظ يدوي حتى لا يُحسب اختلافها الصحيح خطأ.',
    onboardingAudio: 'عند طلب التحليل تُرفع نسخة من تسجيلك وتُحذف من الخادم بعد انتهاء المهمة؛ أما ملف جهازك فيبقى حتى تحذفه بنفسك.',
    onboardingStart: 'ابدأ أول تسميع',
    onboardingSkip: 'تخطي',
    onboardingSetup: 'جهّز خطتي (اختياري)',
    onboardingSetupIntro: 'اختيارات قصيرة تضبط خطة الحفظ والرواية الافتراضية والورد. كلها اختيارية، ويمكنك تخطيها أو تغيير الخطط لاحقًا من أقسامها.',
    onboardingStepTemplate: 'خطوة {step} من {total}',
    onboardingGoalTitle: 'هدف الحفظ',
    onboardingGoalNone: 'بلا خطة حفظ الآن',
    onboardingLevelTitle: 'مستواك ووقتك اليومي',
    onboardingLevelBeginner: 'مبتدئ',
    onboardingLevelIntermediate: 'متوسط',
    onboardingLevelAdvanced: 'متقدم',
    onboardingLevelAmountTemplate: '{count} آيات جديدة كل يوم',
    onboardingRiwayaNote: 'تُضبط روايتك الافتراضية في التسميع والقراءة اليدوية. التصحيح الذكي لحفص فقط؛ غيرها تسميع يدوي بلا ذكاء اصطناعي.',
    onboardingWirdTitle: 'الورد اليومي',
    onboardingWirdNone: 'بلا ورد الآن',
    onboardingWirdPagesTemplate: '{count} صفحة كل يوم',
    onboardingFinish: 'إنشاء خطتي',
    onboardingSkipSetup: 'تخطي الإعداد',
    onboardingExistingPlanNote: 'وجدنا خطة موجودة، فلم نستبدلها؛ اختياراتك محفوظة وتُستخدم عند إنشاء خطة جديدة.',
    onboardingDoneTitle: 'خطتك جاهزة',
    onboardingDoneBody: 'حُفظت اختياراتك على جهازك وطُبّقت على خططك. يمكنك تعديل كل خطة من قسمها في أي وقت.',
    onboardingDoneSavedTitle: 'حُفظت اختياراتك',
    onboardingApplyFailedNote: 'تعذّر إنشاء الخطط الآن؛ اختياراتك محفوظة وستُنشأ خططك عند فتح قسمي الحفظ والورد.',
    onboardingSaveFailedNote: 'تعذّر حفظ اختياراتك أو إنشاء خططك الآن؛ يمكنك إنشاء خططك من قسمي الحفظ والورد.',
  );

  static const AppStrings en = AppStrings(
    appLanguage: AppLanguage.en,
    appName: 'Isghaa',
    appSlogan: 'We listen to your recitation',
    navHome: 'Home',
    navMushaf: 'Mushaf',
    navTasmee: 'Tasmee',
    navProgress: 'Progress',
    navWorship: 'Worship',
    drawerTitle: 'The Complex',
    drawerSubtitle: 'Sections you don\'t need every day, in one calm place.',
    language: 'Language',
    languageArabic: 'Arabic',
    languageEnglish: 'English',
    languageIndonesian: 'Indonesian',
    languageSystemDefault: 'Follow device language',
    commonSave: 'Save',
    commonCancel: 'Cancel',
    commonBack: 'Back',
    commonClose: 'Close',
    commonSearch: 'Search',
    commonRetry: 'Try again',
    commonDelete: 'Delete',
    commonConfirm: 'Confirm',
    commonYes: 'Yes',
    commonNo: 'No',
    commonLoading: 'Loading…',
    commonError: 'Something went wrong',
    commonSettings: 'Settings',
    commonDone: 'Done',
    commonNext: 'Next',
    commonPrevious: 'Previous',
    commonStart: 'Start',
    commonStop: 'Stop',
    commonOpen: 'Open',
    commonShare: 'Share',
    commonCopy: 'Copy',
    commonEdit: 'Edit',
    commonAdd: 'Add',
    commonRemove: 'Remove',
    commonOk: 'OK',
    commonComingSoon: 'Coming soon',
    commonOptional: 'Optional',
    commonToday: 'Today',
    commonYesterday: 'Yesterday',
    commonFree: 'Free',
    commonOffline: 'Offline',
    homeTitle: 'Welcome',
    homeSubtitle: 'Your daily wird, calmly — no account, no ads.',
    homeIntentionTitle: 'Today\'s intention',
    homeIntentionBody:
        'Recite one page from memory and review what came before',
    homeStartTasmee: 'Start tasmee',
    homeContinueTitle: 'Continue where you left off',
    homeContinueStart:
        'Start from Surah Al-Fatiha; your place is saved on your device',
    homeTodayWird: 'Today\'s wird',
    homeTodayWirdValue: 'Your plan and daily wird',
    homeHifzProgress: 'Memorization progress',
    homeReadinessTitle: 'Today\'s step',
    homeReadinessBody: 'A short range recited calmly beats a heavy load. Rest is progress too.',
    mushafTitle: 'Mushaf',
    mushafSubtitle: 'Mushaf pages 1 to 604, Hafs riwaya.',
    mushafLoading: 'Loading the mushaf from your device…',
    mushafLoadError: 'Could not load the local mushaf data.',
    mushafSearchHint: 'Search by surah or ayah words, without diacritics',
    mushafAyahResultsTemplate: 'Ayah results ({count})',
    mushafNoResults: 'No matching results.',
    mushafTabSurahs: 'Surahs',
    mushafTabJuz: 'Juz',
    mushafTabBookmarks: 'Bookmarks',
    mushafTabPages: 'Pages',
    mushafContinuePageTemplate: 'Continue reading from page {page}',
    mushafStartFirstPage: 'Start reading from page 1',
    mushafIndex: 'Index',
    mushafNoBookmarks:
        'No bookmarks yet. Open any surah and tap the bookmark beside an ayah.',
    mushafBookmarkTooltip: 'Bookmark',
    mushafMemorizedTooltip: 'I memorized this ayah',
    mushafSourceNote: 'Mushaf text from the Tanzil project (tanzil.net), Uthmani script, CC BY 3.0.',
    surahLabelTemplate: 'Surah {name}',
    ayahLabelTemplate: 'Ayah {ayah}',
    juzLabelTemplate: 'Juz {juz}',
    pageLabelTemplate: 'Page {page}',
    ayahCountTemplate: '{count} ayahs',
    surahAyahTemplate: 'Surah {surah}, ayah {ayah}',
    tasmeeTitle: 'Tasmee',
    tasmeeSubtitle: 'Recite, record, and analyze your recitation; analysis is experimental until the real model is connected.',
    tasmeeHideAyahs: 'Hide ayahs',
    tasmeeShowAyahs: 'Show ayahs',
    tasmeeHiddenHint: 'The ayahs are hidden. Start reciting from memory.',
    tasmeeStartHint: 'Tap to start tasmee',
    tasmeeListeningHint: 'Listening… tap to finish and analyze',
    tasmeeRecording: 'Recording…',
    tasmeeAnalyze: 'Analyze',
    tasmeeRiwaya: 'Riwaya',
    riwayaHafs: 'Hafs',
    riwayaWarsh: 'Warsh',
    riwayaQalun: 'Qalun',
    riwayaDuri: 'Al-Duri',
    tasmeeAiHafsOnly: 'AI tasmee checking is currently available for Hafs only',
    tasmeeRiwayaUnavailable: 'AI correction is not available for this riwaya yet. Reading, listening, and manual memorization work without AI, so a correct riwaya difference is never marked wrong.',
    tasmeeDisclaimer: 'An AI aid that can make mistakes, not a substitute for a qualified, certified teacher. The server copy is deleted after analysis.',
    tasmeeScore: 'Score',
    tasmeeMistakes: 'Mistakes',
    tasmeeNoMistakes: 'No mistakes detected',
    tasmeeTryAgain: 'Try again',
    tasmeeMicPermission: 'Microphone permission is needed to record.',
    progressTitle: 'Progress',
    progressSubtitle:
        'Your journey is saved on your device — no account, no pressure.',
    progressMemorizedTemplate:
        'of the Quran memorized ({count} of {total} ayahs)',
    progressFocusTitle: 'Mistakes to focus on',
    progressFocusBody: 'From your local recitation notes',
    progressHifzPlan: 'Memorization plan',
    progressSabaq: 'Sabaq (new lesson)',
    progressSabqi: 'Sabqi (recent review)',
    progressManzil: 'Manzil (older review)',
    progressSpacedReview: 'Spaced review',
    progressMutashabihat: 'Similar ayahs (mutashabihat)',
    progressMutashabihatHint: 'Ayahs similar to the last one you stopped at, so they don\'t get mixed up while memorizing.',
    progressShowMutashabihat: 'Show similar ayahs',
    progressSearching: 'Searching…',
    progressStreak: 'Day streak',
    progressBookmarks: 'Bookmarks',
    worshipTitle: 'Worship',
    worshipSubtitle: 'Khatma, adhkar, prayer, and qibla in one calm place.',
    worshipAdhkar: 'Adhkar',
    worshipPrayerTimes: 'Prayer times',
    worshipQibla: 'Qibla',
    worshipSunan: 'Sunan',
    worshipLiveTeacher: 'Teacher and volunteers',
    worshipTajweedLessons: 'Tajweed lessons',
    worshipWird: 'Wird & khatma',
    worshipHijri: 'Hijri calendar',
    worshipNotifications: 'Notifications',
    worshipLocation: 'Location',
    themeTitle: 'Theme',
    themeDawn: 'Dawn',
    themeNight: 'Night',
    themePaper: 'Paper',
    themeContrast: 'High contrast',
    themeContrastDark: 'Dark high contrast',
    settingsThemeSubtitle:
        'Your choice is saved on this device and applied immediately.',
    homeHifzProgressValue: 'On your device',
    mushafMeccan: 'Makki',
    mushafMedinan: 'Madani',
    mushafJuzStartsTemplate: 'Starts at Surah {name}, ayah {ayah}, page {page}',
    mushafSurahMetaTemplate: '{type}, juz {juz}, page {page}',
    mushafReaderMetaTemplate: '{type}, {count} ayahs, juz {juz}, page {page}',
    mushafRefMetaTemplate: 'Surah {name}, ayah {ayah}, juz {juz}, page {page}',
    progressPercentTemplate: '{value}%',
    progressMutashabihatForTemplate:
        'Ayahs similar to Surah {surah}, ayah {ayah}:',
    settingsLoadError: 'Could not load your saved settings. Try again.',
    settingsLanguageSubtitle: 'Interface language and direction; Quran and adhkar text stays in Arabic as it is.',
    settingsFontTitle: 'Mushaf font',
    settingsFontSubtitle: 'Saved on this device and applied to the ayah text.',
    settingsFontSize: 'Font size',
    settingsLineHeight: 'Line spacing',
    settingsAyahSpacing: 'Ayah spacing',
    settingsPreviewLabel: 'Preview — Al-Fatiha',
    settingsResetDefaults: 'Restore defaults',
    settingsPrayerTitle: 'Prayer times & notifications',
    settingsPrayerSubtitle:
        'Calculation method, madhab, and location are saved on this device.',
    settingsCalcMethod: 'Fajr and Isha calculation method',
    settingsAsrMadhab: 'Asr calculation madhab',
    settingsLocationSubtitle: 'For prayer times and qibla; permission is only requested when you tap.',
    settingsCacheTitle: 'Downloads & cache',
    settingsCacheSubtitle: 'The cap applies to unpinned downloads; pinned ones are never deleted automatically.',
    settingsCacheNotWired: 'Download management is not connected to this screen yet; the cap you choose below is saved and will be used when the reciters library is enabled.',
    settingsCacheUsedTemplate: 'Used {size}',
    settingsCacheCapTemplate: 'Cap {size}',
    settingsCacheCapLabel: 'Cache cap',
    settingsCacheClearUnpinned: 'Clear unpinned cache',
    settingsCacheClearTitle: 'Clear the unpinned cache?',
    settingsCacheClearBodyTemplate: '{clearable} from {count} unpinned surahs will be cleared. Pinned downloads ({pinned}) stay as they are, and cleared ones can be downloaded again when needed.',
    settingsCacheClearConfirm: 'Clear cache',
    settingsCacheClearedTemplate: 'Cleared {size} ({count} surahs){skipped}.',
    settingsCacheClearSkippedSuffixTemplate:
        ', and {count} downloading were left alone',
    settingsCacheClearError: 'Could not clear the whole cache; try again.',
    settingsCacheCapAppliedTemplate: 'Cap applied immediately: {count} unpinned surahs were cleared ({size}). Pinned downloads were untouched.',
    settingsCachePinnedTemplate: 'Pinned for offline use: {size} ({count} surahs) — the cache never clears these.',
    settingsCacheUnpinnedTemplate:
        'Unpinned cache: {size} ({count} surahs), {clearable} clearable now.',
    settingsCacheDownloadingTemplate: '{count} surahs are downloading; they are not cleared while downloading.',
    settingsCacheOverCap: 'Usage is above the cap because pinned downloads alone exceed it, by your choice.',
    settingsCacheDownloadsDisabled: 'Downloads are not enabled yet, until recording sources and licenses are fully verified.',
    settingsDownloadedSurahsTemplate: '{count} surahs downloaded • {size}',
    settingsBackupTitle: 'Backup & restore',
    settingsBackupSubtitle: 'All your local state in one password-encrypted file (Argon2id + XChaCha20-Poly1305), with no account and no server. Restore checks the version and integrity and rejects any corrupt file or wrong password; old unencrypted backups are accepted for migration with a warning.',
    settingsBackupCreate: 'Create a backup',
    settingsBackupYourCopy: 'Your backup',
    settingsBackupWarning: 'This backup is encrypted with your password and contains your progress, family data, chosen location, and the kids-mode lock fingerprint; without the password it can never be restored, so keep the file and the password in separate safe places. It does not include the trial server key or audio files.',
    settingsBackupSaveFile: 'Save as file',
    settingsBackupCopied: 'Backup copied.',
    settingsBackupSavedTemplate: 'Backup saved to: {path}',
    settingsBackupSaveError: 'Could not save the file; copy the text instead.',
    settingsBackupCreateError: 'Could not create the backup.',
    settingsBackupImportLabel: 'Paste backup contents to restore',
    settingsBackupPaste: 'Paste from clipboard',
    settingsBackupVerifyRestore: 'Verify & restore',
    settingsBackupRestoreTitle: 'Restore this backup?',
    settingsBackupRestore: 'Restore',
    settingsBackupRestoredTemplate: 'Restored {count} items{skipped}.',
    settingsBackupRestoreSkippedSuffix:
        ', and download data was skipped because its manager is not connected',
    settingsBackupRestoreError: 'Restore failed; your current data is unchanged or only partly updated.',
    settingsPrivacyTitle: 'Privacy & your data',
    settingsPrivacySubtitle: 'Everything below is stored only on your device, with no required account. Your recitation recordings stay on the device until you ask for analysis, when they are sent to the analysis service configured for that purpose.',
    settingsPrivacySummaryTemplate: 'Currently stored: {count} items (about {size} of settings and progress, excluding audio and recording files).',
    settingsPrivacyDetails: 'What exactly is stored?',
    settingsPrivacyNotSavedTemplate: 'Not currently stored. {description}',
    settingsPrivacySecretSavedTemplate:
        '{description} (stored; neither its size nor its value is shown)',
    settingsPrivacySavedSizeTemplate: '{description} ({size})',
    settingsPrivacyNotInBackup: 'Not in backup',
    settingsPrivacyUnknownKeysTemplate: 'Developer note: local keys not registered in the privacy inventory: {keys}',
    settingsPrivacyDeviceIdentityTitle:
        'Anonymous device identity (analysis token)',
    settingsPrivacyDeviceIdentitySaved: 'Stored in your device secure storage since your first analysis, for the daily quota and analysis-job ownership. Secret: its value is never shown, it never enters backups, and it is cleared by "Delete all data".',
    settingsPrivacyDeviceIdentityNotSaved: 'Not currently stored; it is registered only at your first analysis request, not when you open the app.',
    settingsDeleteAll: 'Delete all local data',
    settingsDeleteAllTitle: 'Delete all local data?',
    settingsDeleteDownloadsSegment: 'reciter downloads, ',
    settingsDeleteAllBodyTemplate: 'This will permanently delete from this device: reading and memorization progress, plans, bookmarks, family and kids mode, quiz results, chosen location, notification and prayer-time settings, {downloads}recitation recordings, imported audio files, local lessons and downloaded content packs, the anonymous device identity (analysis token) from secure storage, and export/backup files stored inside the app, and scheduled notifications will be canceled.\n\nThis cannot be undone. If you want to keep your progress, create a backup and save it outside the app first.',
    settingsDeleteContinue: 'Continue deleting',
    settingsDeleteDone: 'Deletion complete',
    settingsDeletePartial: 'Partial deletion',
    settingsDeleteFinalTitle: 'Final confirmation',
    settingsDeleteTypePromptTemplate:
        'Type "{word}" to confirm permanently deleting all local data.',
    settingsDeleteTypeWord: 'DELETE',
    settingsDeleteEverything: 'Delete everything',
    adhkarCompletedTemplate: 'You completed {title}',
    adhkarLoadError: 'Could not load the adhkar',
    adhkarProgressTemplate: '{done} of {total}',
    adhkarRemainingSemanticsTemplate:
        '{text}, {remaining} of {repeat} remaining',
    adhkarResetTooltip: 'Reset',
    adhkarTapHint: 'Tap to count',
    adhkarTapRemainingTemplate: 'Tap to count — remaining of {repeat}',
    commonOpenPage: 'Open',
    hijriCardNote: 'A local civil calculated date; it may differ by a day from Umm al-Qura and your country\'s moon sighting. Ramadan and Eid start by official announcement.',
    hijriNextOccasionTemplate: 'Next occasion: {name} ({date}) {countdown}',
    hijriTodayTemplate: 'Today: {names}',
    locationCardTitle: 'Location for prayer times & qibla',
    locationCurrentTemplate: 'Current: {label} ({lat}, {lng})',
    locationLatitudeLabel: 'Latitude (-90 to 90)',
    locationLocating: 'Locating…',
    locationLongitudeLabel: 'Longitude (-180 to 180)',
    locationOpenSettings: 'Open settings',
    locationOptionalNote: 'Location is optional: permission is only requested if you tap the button below yourself, and your choice stays on your device and is never sent to a server. Instead, you can choose a city or enter coordinates manually at any time.',
    locationOrManual: 'Or enter coordinates manually:',
    locationOrPickCity: 'Or choose a city (no location permission):',
    locationPickCityHint: 'Choose a city',
    locationSaveManual: 'Save manual coordinates',
    locationSearchCity: 'Search for a city or country',
    locationUseMine: 'Use my current location',
    mushafAyahTapHint:
        'Tap to save it as your last reading position, long-press for tafsir',
    mushafPageBoundaryNote: 'Page boundaries follow ayah starts from Tanzil data: an ayah starting near the end of a page may extend into the next page in the printed mushaf; here it is shown in full on its starting page, unsplit. Tap any ayah to save it as your last reading position.',
    mushafPageJumpErrorTemplate: 'Enter a page number between 1 and {count}.',
    mushafPageJumpHintTemplate: 'Page number (1–{count})',
    mushafPageMetaTemplate: '{juz} • {names} • {count} ayahs',
    mushafPageOfTemplate: 'Page {page} of {count}',
    mushafPageTileHint: 'Tap to open the page',
    mushafPageTileLabelTemplate: 'Page {page}, Surah {name}, ayah {ayah}',
    mushafPagesIntroTemplate: 'Madinah mushaf pages: {count} pages. Tap any page to read its ayahs in full.',
    mutashabihatEmpty: 'No close similar ayahs for this ayah',
    mutashabihatHereTemplate: 'Here: {words}',
    mutashabihatIdentical: 'Identical to this ayah',
    mutashabihatThereTemplate: 'There: {words}',
    notifCardTitle: 'Adhan & wird notifications',
    notifPickWirdTime: 'Choose wird time',
    notifPrayerTitleTemplate: '{name} prayer',
    notifSunriseTitle: 'Sunrise (end of Fajr time)',
    notifWirdDailyTemplate: 'Every day at {time}',
    notifWirdTitle: 'Daily wird reminder',
    notifSmartTitle: 'Gentle smart reminders',
    notifSmartSubtitle: 'Only when a review is actually due or the wird is actually behind — at most two smart reminders a day, never repeating the same reason.',
    notifSmartReview: 'Due review reminder',
    notifSmartWirdBehind: 'Wird reminder when behind',
    notifSmartTimeTemplate: 'Reminder time {time}',
    notifSmartPickTime: 'Choose reminder time',
    notifSmartQuietTemplate:
        'Quiet hours {start} – {end}; anything inside arrives at the end',
    notifSmartPickQuietStart: 'Quiet start',
    notifSmartPickQuietEnd: 'Quiet end',
    prayerNextTemplate: 'Next: {name}{tomorrow} {time}',
    prayerRemainingTemplate: '{countdown} remaining',
    prayerTitleWithLocationTemplate: 'Prayer times — {location}',
    prayerTomorrowSuffix: ' (tomorrow)',
    commonDecrease: 'Decrease',
    commonIncrease: 'Increase',
    hifzAdaptiveIncreased: 'We noticed steady mastery in your recent manual grading, so the sabaq amount rose a little. The increase has a cap, and you can turn adaptation off whenever you wish.',
    hifzAdaptiveIntro: 'The plan adapts gently to your manual grading and confirmed AI tasmee results only: it lightens after repeated stumbling and rises a little with steady mastery, with no pressure and no comparison to anyone. An uncertain or experimental result changes nothing.',
    hifzAdaptiveLightened: 'We noticed repeated stumbling in your manual grading in recent days, so the sabaq amount is lighter and review carries more weight to firm up what you have memorized. Your progress is unchanged; nothing is lost.',
    hifzAdaptiveLoadTemplate:
        'Current load is {percent}% of the amount you chose',
    hifzAdaptiveOffNote:
        'Adaptation is off by your choice; the load is exactly as you set it.',
    hifzAdaptiveTitle: 'Gently adaptive plan',
    hifzAdaptiveIncreasedAi: 'We noticed steady mastery in your confirmed AI tasmee results, so the sabaq amount rose a little. The increase has a cap, and you can turn adaptation off whenever you wish.',
    hifzAdaptiveIncreasedMixed: 'We noticed steady mastery in your manual grading and confirmed AI tasmee results together, so the sabaq amount rose a little. The increase has a cap, and you can turn adaptation off whenever you wish.',
    hifzAdaptiveLightenedAi: 'We noticed repeated stumbling in your confirmed AI tasmee results in recent days, so the sabaq amount is lighter and review carries more weight to firm up what you have memorized. Your progress is unchanged; nothing is lost.',
    hifzAdaptiveLightenedMixed: 'We noticed repeated stumbling in your manual grading and confirmed AI tasmee results together in recent days, so the sabaq amount is lighter and review carries more weight to firm up what you have memorized. Your progress is unchanged; nothing is lost.',
    hifzRestCancelButton: 'Cancel rest day',
    hifzRestDayBody: 'Today is rest, with no tasks and no blame. Your memorization and progress are unchanged, and the sabaq resumes from the same place tomorrow, God willing.',
    hifzRestDayButton: 'Make today a rest day',
    hifzRestDayTitle: 'Rest day',
    hifzAbsorbButton: 'Add ayahs you marked memorized to the plan',
    hifzAbsorbNoteTemplate: 'Your current memorization ({count} ayahs) will join the manzil, and the sabaq starts at the first gap.',
    hifzByAyahs: 'By ayahs',
    hifzByPages: 'By pages',
    hifzCompleteNote:
        'You have memorized the whole mushaf; manzil and sabqi are for review.',
    hifzDailyAmount: 'Daily sabaq amount',
    hifzDecreaseAmount: 'Decrease amount',
    hifzIncreaseAmount: 'Increase amount',
    hifzIntervalSuffixTemplate: ' • current interval {days} days',
    hifzManzilCycleLabel: 'Manzil cycle in days (reviewing all the old)',
    hifzManzilEmpty:
        'No older memorization yet; a lesson enters the manzil after sabqi.',
    hifzManzilSubtitleTemplate:
        'Today\'s share of older memorization ({days}-day cycle)',
    hifzManzilTitle: 'Manzil',
    hifzMemorizedTemplate: 'Memorized {count} ayahs ({percent}% of the mushaf)',
    hifzNewPlan: 'New memorization plan',
    hifzOutcomeMastered: 'Mastered',
    hifzOutcomePassed: 'Passed',
    hifzOutcomeStruggled: 'Struggled',
    hifzOverdueSuffix: ' • extra review',
    hifzDeferredTemplate: 'Another {count} review passages are waiting their turn and will appear gradually over the coming days. Nothing is lost, and there is no rush.',
    hifzPresetFatiha: 'From Al-Fatiha',
    hifzPresetJuzAmma: 'From Juz Amma',
    hifzPresetNasBackward: 'From An-Nas backwards',
    hifzRangeMetaTemplate: '{ayahs} ayahs • {pages}{overdue}{interval}',
    hifzRangePageTemplate: 'page {page}',
    hifzRangePagesTemplate: 'pages {start}–{end}',
    hifzRangeTapHint: 'Tap to open this range',
    hifzRemainingTemplate: '{count} ayahs remaining, about {days} sabaq days at the current amount{streak}',
    hifzSabaqDoneTemplate: 'Sabaq done: {label}',
    hifzSabaqEmpty: 'Memorization is complete; no new sabaq.',
    hifzSabaqSubtitle: 'Today\'s new lesson',
    hifzSabaqTitle: 'Sabaq',
    hifzSabqiDaysLabel: 'Sabqi days (reviewing recent lessons)',
    hifzSabqiEmpty:
        'No recent lessons yet; sabqi starts the day after your first sabaq.',
    hifzSabqiSubtitleTemplate: 'Reviewing the last {days} days\' lessons',
    hifzSabqiTitle: 'Sabqi',
    hifzSetupIntro: 'A new sabaq every day, sabqi to review recent days\' lessons, and manzil to cycle through older memorization.',
    hifzStartPlan: 'Start the plan',
    hifzStartPoint: 'Starting point',
    hifzStreakSuffixTemplate: ' • {days}-day streak',
    hifzTasksTodayTemplate:
        'Today\'s tasks: {done} of {total} done ({ayahs} ayahs)',
    hifzUnitAyahs: 'ayahs every day',
    hifzUnitPages: 'pages every day',
    hifzWrapNote: 'When the plan reaches the end of the mushaf it wraps around to fill any remaining gaps, so nothing is lost.',
    wirdBehindTemplate:
        '{days} days of wird are waiting for you, at your own pace',
    wirdComplete: 'You completed the khatma; may Allah accept it from you',
    wirdDayPagesTemplate: 'From page {start} to page {end}',
    wirdDayTitleTemplate: '{title} (day {day})',
    wirdDaysDoneTemplate:
        'Completed {done} of {total} days, {remaining} days remaining',
    wirdDecreaseAmount: 'Decrease amount',
    wirdDoneToday: 'I finished reading',
    wirdRead: 'Read the wird',
    wirdExtend: 'Extend the plan',
    wirdIncreaseAmount: 'Increase amount',
    wirdModeAyahs: 'Ayahs per day',
    wirdModeDuration: 'Duration in days',
    wirdModePages: 'Pages per day',
    wirdNewPlan: 'New khatma plan',
    wirdNext: 'Next wird',
    wirdPagesTemplate:
        'From page {start} to page {end} ({pages} pages, {ayahs} ayahs)',
    wirdPrevious: 'Previous wird',
    wirdProgressTemplate: 'Khatma progress: {percent}%',
    wirdRangeTemplate: 'From {startName} {startAyah} to {endName} {endAyah}',
    wirdRedistribute: 'Spread the rest over the remaining days',
    wirdStart: 'Start the khatma',
    wirdTodayTemplate: 'Today\'s wird (day {day})',
    wirdUnitAyahs: 'ayahs every day',
    wirdUnitDuration: 'days for the khatma',
    wirdUndoLast: 'Undo last completion',
    wirdUnitPages: 'pages every day',
    tasmeeAiHafsOnlyNote: 'AI analysis is Hafs-only for now; your recording is saved on your device and tasmee is manual for this riwaya.',
    tasmeeAnalyzeMine: 'Analyze my recitation',
    tasmeeAnalyzeMineDev: 'Analyze my recitation (temporary trial server)',
    tasmeeAudioDeleted:
        'Your audio was deleted from the server after analysis.',
    tasmeeAiPlanExperimental:
        'This is an experimental result, so it did not affect your hifz plan.',
    tasmeeAiPlanNotRecorded: 'This result was not recorded in your hifz plan (no plan yet, adaptation off, a rest day, or today\'s signal already recorded). Your load is unchanged.',
    tasmeeAiPlanRecorded: 'This confirmed result was recorded in your adaptive hifz plan; the load only changes with repeated results, and your review never decreases.',
    tasmeeAiPlanUncertain: 'This result is not certain enough, or the recitation was partial, so it did not affect your hifz plan. Your load is unchanged.',
    tasmeeAyahHidden: 'Hidden ayah',
    tasmeeAyahHiddenHint:
        'The ayah is hidden. Recite it from memory, then reveal it to check.',
    tasmeeDeleteRecording: 'Delete the recording',
    tasmeeDevTunnelSuffix: ' — analysis via a temporary trial server',
    tasmeeExpectedHeardTemplate: 'Expected: {expected} — heard: {heard}',
    tasmeeExpectedLengthTemplate:
        'Expected audio length {expected}, heard {heard}.',
    tasmeeExperimentalSuffix:
        ' — current analysis is experimental; manual grading is available',
    tasmeeFinishSession: 'Finish the session and show the summary',
    tasmeeFromAyah: 'From ayah',
    tasmeeHideAll: 'Hide all',
    tasmeeHideLevelChipTemplate: 'Level {level} — {percent}%',
    tasmeeHideModeAyahs: 'Hide ayahs',
    tasmeeHideModeFirstLetters: 'First letter of each word',
    tasmeeHideModeFirstWord: 'First-word hint',
    tasmeeHideModeNote: 'Hiding is for calm practice; reveal a word whenever you need to — revealing takes nothing away.',
    tasmeeHideModeTitle: 'Hiding method',
    tasmeeHideModeWords: 'Gradual word hiding',
    tasmeeHiddenWordsTemplate: '{hidden} of {total} words not fully shown yet',
    tasmeeHiddenWordLabel: 'hidden word',
    tasmeeHintedWordTemplate: 'starts with {letter}',
    tasmeePartialHideHint:
        'Recite from memory, and reveal the next word whenever you need it.',
    tasmeeRevealNextWord: 'Reveal the next word',
    tasmeeRevealedWordTemplate: 'Revealed word: {word}',
    tasmeeRiwayaLoading: 'Loading the riwaya text from this device…',
    tasmeeRiwayaLoadError: 'Could not load this riwaya text from the device, so tasmee will not start with another riwaya text. Try again.',
    tasmeeHidingSaveFailed: 'Could not save the hiding method on this device; your choice works for this session.',
    tasmeeHidingLoadFailed: 'Could not read the saved hiding method; starting with hidden ayahs, and you can change it.',
    tasmeeHideThis: 'Hide this ayah',
    tasmeeHideTooltip: 'Hide',
    tasmeeLastRecordingTemplate: 'Last recording: {path}',
    tasmeeManualSuffix: ' — manual tasmee, no AI correction',
    tasmeeMarkCompleted: 'I completed it',
    tasmeeMarkStumbled: 'I stumbled on it',
    tasmeeMicDenied:
        'Microphone permission was not granted, so recording did not start.',
    tasmeeMicDeniedForever: 'Microphone permission is permanently denied. Enable it in device settings.',
    tasmeeNewSessionButton: 'New session',
    tasmeeNewSessionTitle: 'New tasmee session',
    tasmeeNextAyah: 'Next',
    tasmeeNoRecording: 'There was no recording in progress.',
    tasmeeNotGraded: 'Not graded yet',
    tasmeePauseTimer: 'Pause the timer',
    tasmeePlayRecording: 'Play the recording',
    tasmeePreviousAyah: 'Previous',
    tasmeeProgressLineTemplate:
        'Ayah {current} of {total} • completed {done} • stumbled on {stumbled}',
    tasmeeRangeAyahs: 'Range ayahs',
    tasmeeRangeSummaryTemplate: '{name} {from}–{to}: {count} ayahs',
    tasmeeRecordRecitation: 'Record recitation',
    tasmeeRecorderNotWired: 'Audio recording is not connected in this build yet, so your voice is not recorded now. Manual recitation (hide, reveal, grade) is fully available.',
    tasmeeRecordingFailedTemplate: 'Recording failed: {error}',
    tasmeeRecordingFileTemplate: 'Recording file: {path}',
    tasmeeRecordingNow: 'Recording…',
    tasmeeRecordingSavedTemplate: 'Recording saved to: {path}',
    tasmeeResumeTimer: 'Resume',
    tasmeeRevealNext: 'Reveal the first hidden ayah',
    tasmeeRevealThis: 'Reveal this ayah',
    tasmeeRevealTooltip: 'Reveal',
    tasmeeRiwayaLineTemplate: '{riwaya} riwaya{suffix}',
    tasmeeRiwayaUnavailableForTemplate: 'AI correction is not available for {riwaya} yet. Tasmee here is manual, without AI, so a correct riwaya difference is never marked wrong.',
    tasmeeSelectHint: 'Choose the surah and ayah range, and recite from memory with the ayahs hidden.',
    tasmeeShowAll: 'Show all',
    tasmeeStartRecording: 'Start recording recitation',
    tasmeeStartSession: 'Start the tasmee session',
    tasmeeStopRecording: 'Stop recording',
    tasmeeStopRecordingTemplate: 'Stop recording ({duration})',
    tasmeeSummaryCompleted: 'Completed',
    tasmeeSummaryDuration: 'Session time',
    tasmeeSummaryLineTemplate: '{name} {from}–{to} • {riwaya} riwaya',
    tasmeeSummaryPending: 'Not graded',
    tasmeeSummaryRange: 'Range ayahs',
    tasmeeSummaryStumbled: 'Stumbled',
    tasmeeSummaryStumbledAyahs: 'Stumbled ayahs',
    tasmeeSummaryTitle: 'Session summary',
    tasmeeSurah: 'Surah',
    tasmeeSurahOptionTemplate: '{number}. {name} ({count} ayahs)',
    tasmeeToAyah: 'To ayah',
    drawerGroupLearn: 'Read & learn',
    drawerGroupPractice: 'Practice & track',
    drawerGroupFamily: 'Family & community',
    drawerGroupApp: 'App & my device',
    drawerUnifiedSearchTitle: 'Unified search',
    drawerUnifiedSearchSubtitle:
        'Mushaf, hadith, tafsir, adhkar, and knowledge',
    drawerHadithTitle: 'Hadith',
    drawerHadithSubtitle: 'Books, categories, and hadith search',
    drawerFatwaTitle: 'Fatwas',
    drawerFatwaSubtitle: 'Deferred until the app is complete and an official agreement and permission are in place',
    drawerTajweedTitle: 'Tajweed lessons',
    drawerTajweedSubtitle: 'Short lessons linked to your mistakes',
    drawerLiveTeacherTitle: 'Teacher and volunteers',
    drawerLiveTeacherSubtitle:
        'In development: local sessions only, no live broadcast yet',
    drawerVolunteersTitle: 'Volunteer sessions',
    drawerVolunteersSubtitle: 'Scheduling, booking, and a local waiting room',
    drawerRecitersTitle: 'Reciters library',
    drawerRecitersSubtitle:
        'Reciter audio not enabled yet; licenses incomplete',
    drawerLocalPlayerTitle: 'Local player',
    drawerLocalPlayerSubtitle: 'Your recordings, lessons, and device audio',
    drawerCompetitionsTitle: 'Competitions',
    drawerCompetitionsSubtitle:
        'Optional, honourable competition with no embarrassment',
    drawerExamsTitle: 'Quizzes',
    drawerExamsSubtitle:
        'Questions from the local mushaf, adhkar, hadith, and tafsir',
    drawerTafsirTitle: 'Tafsir',
    drawerTafsirSubtitle: 'Tafsir al-Muyassar locally; long-press any ayah',
    drawerKidsTitle: 'Kids mode',
    drawerKidsSubtitle: 'Simple memorization with large touch targets',
    drawerFamilyTitle: 'Account & family',
    drawerFamilySubtitle:
        'Optional sync and following your children\'s progress',
    drawerKnowledgeTitle: 'Knowledge',
    drawerKnowledgeSubtitle:
        'Seerah, prophets\' stories, the 99 Names, and duas',
    drawerHijriTitle: 'Hijri calendar',
    drawerHijriSubtitle: 'Today\'s date, occasions, and the Ramadan countdown',
    drawerZakatTitle: 'Zakat & inheritance',
    drawerZakatSubtitle:
        'A simple zakat estimate; inheritance documented, no calculator',
    drawerBackupTitle: 'Backup',
    drawerBackupSubtitle: 'Export your progress encrypted',
    drawerSettingsTitle: 'Settings & backup',
    drawerSettingsSubtitle: 'Encrypted backup, font, and privacy',
    drawerDevSettingsTitle: 'Trial analysis settings',
    drawerDevSettingsSubtitle:
        'Temporary Kaggle server for testing the real model',
    drawerAboutTitle: 'About the project',
    drawerAboutSubtitle: 'Fully free, no ads, no subscriptions',
    drawerRiwayatTitle: 'Riwayat',
    drawerRiwayatSubtitle:
        'Warsh, Qalun and al-Duri for manual reading; AI correction '
        'is Hafs-only',
    drawerTranslationTitle: 'Translation of meanings',
    drawerTranslationSubtitle: 'Quran meanings in many languages, ayah by ayah',
    drawerCirclesTitle: 'Memorization circles',
    drawerCirclesSubtitle:
        'Local group circles and a shared wird on this device',
    drawerStatsTitle: 'Statistics',
    drawerStatsSubtitle:
        'Weekly and monthly progress reports from your local data',
    drawerContentPacksTitle: 'Content packs',
    drawerContentPacksSubtitle:
        'Optional translations and riwayat: sizes and management',
    onboardingTitle: 'Welcome to Isghaa',
    onboardingFreeGuest: 'Completely free, no account, no ads. Your progress stays on your device.',
    onboardingHow: 'For your first tasmee: choose a surah and ayah range, recite with the ayahs hidden, then record and analyze if you wish.',
    onboardingHafsOnly: 'AI correction is Hafs-only for now; other riwayat are for reading and manual memorization, so a correct riwaya difference is never marked wrong.',
    onboardingAudio: 'When you request analysis, a copy of your recording is uploaded and deleted from the server after the job ends; the file on your device stays until you delete it yourself.',
    onboardingStart: 'Start your first tasmee',
    onboardingSkip: 'Skip',
    onboardingSetup: 'Set up my plan (optional)',
    onboardingSetupIntro: 'A few short choices that set your memorization plan, default riwaya, and wird. All optional — skip them, or change the plans later in their sections.',
    onboardingStepTemplate: 'Step {step} of {total}',
    onboardingGoalTitle: 'Memorization goal',
    onboardingGoalNone: 'No memorization plan for now',
    onboardingLevelTitle: 'Your level and daily time',
    onboardingLevelBeginner: 'Beginner',
    onboardingLevelIntermediate: 'Intermediate',
    onboardingLevelAdvanced: 'Advanced',
    onboardingLevelAmountTemplate: '{count} new ayahs a day',
    onboardingRiwayaNote: 'Sets your default riwaya for tasmee and manual reading. AI correction is Hafs-only; the others are manual tasmee without AI.',
    onboardingWirdTitle: 'Daily wird',
    onboardingWirdNone: 'No wird for now',
    onboardingWirdPagesTemplate: '{count} pages a day',
    onboardingFinish: 'Create my plan',
    onboardingSkipSetup: 'Skip setup',
    onboardingExistingPlanNote: 'We found an existing plan and did not replace it; your choices are saved and will be used when a new plan is created.',
    onboardingDoneTitle: 'Your plan is ready',
    onboardingDoneBody: 'Your choices are saved on your device and applied to your plans. You can adjust each plan in its section at any time.',
    onboardingDoneSavedTitle: 'Your choices are saved',
    onboardingApplyFailedNote: 'Could not create the plans now; your choices are saved and your plans will be created when you open the memorization and wird sections.',
    onboardingSaveFailedNote: 'Could not save your choices or create your plans now; you can create your plans in the memorization and wird sections.',
  );

  /// Indonesian (Bahasa Indonesia) interface strings. Religious
  /// terminology follows established Indonesian usage (tajwid,
  /// wirid, setoran hafalan for tasmee, riwayat Hafs); this is a
  /// UI translation, not a scholarly approval of any content.
  static const AppStrings id = AppStrings(
    appLanguage: AppLanguage.id,
    appName: 'Isghaa',
    appSlogan: 'Kami menyimak bacaan Anda',
    navHome: 'Beranda',
    navMushaf: 'Mushaf',
    navTasmee: 'Setoran',
    navProgress: 'Kemajuan',
    navWorship: 'Ibadah',
    drawerTitle: 'Kompleks',
    drawerSubtitle: 'Bagian-bagian yang tidak Anda perlukan setiap hari, dalam satu tempat yang tenang.',
    language: 'Bahasa',
    languageArabic: 'Bahasa Arab',
    languageEnglish: 'Bahasa Inggris',
    languageIndonesian: 'Bahasa Indonesia',
    languageSystemDefault: 'Ikuti bahasa perangkat',
    commonSave: 'Simpan',
    commonCancel: 'Batal',
    commonBack: 'Kembali',
    commonClose: 'Tutup',
    commonSearch: 'Cari',
    commonRetry: 'Coba lagi',
    commonDelete: 'Hapus',
    commonConfirm: 'Konfirmasi',
    commonYes: 'Ya',
    commonNo: 'Tidak',
    commonLoading: 'Memuat…',
    commonError: 'Terjadi kesalahan',
    commonSettings: 'Pengaturan',
    commonDone: 'Selesai',
    commonNext: 'Berikutnya',
    commonPrevious: 'Sebelumnya',
    commonStart: 'Mulai',
    commonStop: 'Hentikan',
    commonOpen: 'Buka',
    commonShare: 'Bagikan',
    commonCopy: 'Salin',
    commonEdit: 'Ubah',
    commonAdd: 'Tambah',
    commonRemove: 'Singkirkan',
    commonOk: 'OK',
    commonComingSoon: 'Segera hadir',
    commonOptional: 'Opsional',
    commonToday: 'Hari ini',
    commonYesterday: 'Kemarin',
    commonFree: 'Gratis',
    commonOffline: 'Luring',
    homeTitle: 'Selamat datang',
    homeSubtitle: 'Wirid harian Anda dengan tenang — tanpa akun, tanpa iklan.',
    homeIntentionTitle: 'Niat hari ini',
    homeIntentionBody:
        'Setorkan satu halaman dari hafalan dan ulangi yang telah lalu',
    homeStartTasmee: 'Mulai setoran',
    homeContinueTitle: 'Lanjutkan dari tempat terakhir',
    homeContinueStart:
        'Mulai dari Surah Al-Fatihah; posisi Anda tersimpan di perangkat',
    homeTodayWird: 'Wirid hari ini',
    homeTodayWirdValue: 'Rencana dan wirid harian Anda',
    homeHifzProgress: 'Kemajuan hafalan',
    homeReadinessTitle: 'Langkah hari ini',
    homeReadinessBody: 'Rentang pendek yang disetorkan dengan tenang lebih baik daripada beban yang berat. Istirahat juga kemajuan.',
    mushafTitle: 'Mushaf',
    mushafSubtitle: 'Halaman mushaf 1 sampai 604, riwayat Hafs.',
    mushafLoading: 'Memuat mushaf dari perangkat Anda…',
    mushafLoadError: 'Data mushaf lokal tidak dapat dimuat.',
    mushafSearchHint:
        'Cari berdasarkan surah atau kata-kata ayat, tanpa harakat',
    mushafAyahResultsTemplate: 'Hasil ayat ({count})',
    mushafNoResults: 'Tidak ada hasil yang cocok.',
    mushafTabSurahs: 'Surah',
    mushafTabJuz: 'Juz',
    mushafTabBookmarks: 'Penanda',
    mushafTabPages: 'Halaman',
    mushafContinuePageTemplate: 'Lanjutkan membaca dari halaman {page}',
    mushafStartFirstPage: 'Mulai membaca dari halaman 1',
    mushafIndex: 'Daftar isi',
    mushafNoBookmarks: 'Belum ada penanda. Buka surah mana pun dan ketuk penanda di samping ayat.',
    mushafBookmarkTooltip: 'Penanda',
    mushafMemorizedTooltip: 'Saya sudah menghafal ayat ini',
    mushafSourceNote:
        'Teks mushaf dari proyek Tanzil (tanzil.net), rasm Utsmani, CC BY 3.0.',
    surahLabelTemplate: 'Surah {name}',
    ayahLabelTemplate: 'Ayat {ayah}',
    juzLabelTemplate: 'Juz {juz}',
    pageLabelTemplate: 'Halaman {page}',
    ayahCountTemplate: '{count} ayat',
    surahAyahTemplate: 'Surah {surah}, ayat {ayah}',
    tasmeeTitle: 'Setoran Hafalan',
    tasmeeSubtitle: 'Baca, rekam, dan analisis bacaan Anda; analisis saat ini masih percobaan hingga model sebenarnya terhubung.',
    tasmeeHideAyahs: 'Sembunyikan ayat',
    tasmeeShowAyahs: 'Tampilkan ayat',
    tasmeeHiddenHint: 'Ayat disembunyikan. Mulailah membaca dari hafalan Anda.',
    tasmeeStartHint: 'Ketuk untuk memulai setoran',
    tasmeeListeningHint: 'Menyimak… ketuk untuk selesai dan menganalisis',
    tasmeeRecording: 'Merekam…',
    tasmeeAnalyze: 'Analisis',
    tasmeeRiwaya: 'Riwayat',
    riwayaHafs: 'Hafs',
    riwayaWarsh: 'Warsy',
    riwayaQalun: 'Qalun',
    riwayaDuri: 'ad-Duri',
    tasmeeAiHafsOnly: 'Pemeriksaan setoran dengan AI saat ini hanya tersedia untuk riwayat Hafs',
    tasmeeRiwayaUnavailable: 'Koreksi AI belum tersedia untuk riwayat ini. Membaca, mendengarkan, dan menghafal manual tetap bisa tanpa AI, agar perbedaan riwayat yang benar tidak pernah dianggap salah.',
    tasmeeDisclaimer: 'Alat bantu AI yang bisa keliru, bukan pengganti guru yang ahli dan bersanad. Salinan di server dihapus setelah analisis.',
    tasmeeScore: 'Nilai',
    tasmeeMistakes: 'Kesalahan',
    tasmeeNoMistakes: 'Tidak ditemukan kesalahan',
    tasmeeTryAgain: 'Coba lagi',
    tasmeeMicPermission: 'Izin mikrofon diperlukan untuk merekam.',
    progressTitle: 'Kemajuan',
    progressSubtitle:
        'Perjalanan Anda tersimpan di perangkat — tanpa akun, tanpa tekanan.',
    progressMemorizedTemplate:
        'Al-Qur\'an yang telah dihafal: {count} dari {total} ayat',
    progressFocusTitle: 'Kesalahan yang perlu difokuskan',
    progressFocusBody: 'Dari catatan bacaan lokal Anda',
    progressHifzPlan: 'Rencana hafalan',
    progressSabaq: 'Sabaq (hafalan baru)',
    progressSabqi: 'Sabqi (ulangan terdekat)',
    progressManzil: 'Manzil (ulangan lama)',
    progressSpacedReview: 'Ulangan berkala',
    progressMutashabihat: 'Ayat-ayat serupa (mutasyabihat)',
    progressMutashabihatHint: 'Ayat-ayat yang mirip dengan ayat terakhir tempat Anda berhenti, agar tidak tertukar saat menghafal.',
    progressShowMutashabihat: 'Tampilkan ayat serupa',
    progressSearching: 'Mencari…',
    progressStreak: 'Hari berturut-turut',
    progressBookmarks: 'Penanda',
    worshipTitle: 'Ibadah',
    worshipSubtitle:
        'Khataman, zikir, salat, dan kiblat dalam satu tempat yang tenang.',
    worshipAdhkar: 'Zikir',
    worshipPrayerTimes: 'Waktu salat',
    worshipQibla: 'Kiblat',
    worshipSunan: 'Sunah',
    worshipLiveTeacher: 'Guru dan sukarelawan',
    worshipTajweedLessons: 'Pelajaran tajwid',
    worshipWird: 'Wirid & khataman',
    worshipHijri: 'Kalender Hijriah',
    worshipNotifications: 'Notifikasi',
    worshipLocation: 'Lokasi',
    themeTitle: 'Tema',
    themeDawn: 'Fajar',
    themeNight: 'Malam',
    themePaper: 'Kertas',
    themeContrast: 'Kontras tinggi',
    themeContrastDark: 'Kontras tinggi gelap',
    settingsThemeSubtitle:
        'Pilihan Anda tersimpan di perangkat ini dan langsung diterapkan.',
    homeHifzProgressValue: 'Di perangkat Anda',
    mushafMeccan: 'Makkiyah',
    mushafMedinan: 'Madaniyah',
    mushafJuzStartsTemplate:
        'Dimulai dari Surah {name}, ayat {ayah}, halaman {page}',
    mushafSurahMetaTemplate: '{type}, juz {juz}, halaman {page}',
    mushafReaderMetaTemplate: '{type}, {count} ayat, juz {juz}, halaman {page}',
    mushafRefMetaTemplate:
        'Surah {name}, ayat {ayah}, juz {juz}, halaman {page}',
    progressPercentTemplate: '{value}%',
    progressMutashabihatForTemplate:
        'Ayat-ayat yang mirip dengan Surah {surah}, ayat {ayah}:',
    settingsLoadError:
        'Pengaturan tersimpan Anda tidak dapat dimuat. Coba lagi.',
    settingsLanguageSubtitle: 'Bahasa dan arah antarmuka; teks Al-Qur\'an dan zikir tetap dalam bahasa Arab sebagaimana adanya.',
    settingsFontTitle: 'Huruf mushaf',
    settingsFontSubtitle:
        'Tersimpan di perangkat ini dan diterapkan pada teks ayat.',
    settingsFontSize: 'Ukuran huruf',
    settingsLineHeight: 'Jarak baris',
    settingsAyahSpacing: 'Jarak antarayat',
    settingsPreviewLabel: 'Pratinjau — Al-Fatihah',
    settingsResetDefaults: 'Pulihkan bawaan',
    settingsPrayerTitle: 'Waktu salat & notifikasi',
    settingsPrayerSubtitle:
        'Metode perhitungan, mazhab, dan lokasi tersimpan di perangkat ini.',
    settingsCalcMethod: 'Metode perhitungan Subuh dan Isya',
    settingsAsrMadhab: 'Mazhab perhitungan Asar',
    settingsLocationSubtitle:
        'Untuk waktu salat dan kiblat; izin hanya diminta saat Anda mengetuk.',
    settingsCacheTitle: 'Unduhan & tembolok',
    settingsCacheSubtitle: 'Batas berlaku untuk unduhan yang tidak disematkan; yang disematkan tidak pernah dihapus otomatis.',
    settingsCacheNotWired: 'Pengelolaan unduhan belum terhubung ke layar ini; batas yang Anda pilih di bawah tersimpan dan akan digunakan saat pustaka qari diaktifkan.',
    settingsCacheUsedTemplate: 'Terpakai {size}',
    settingsCacheCapTemplate: 'Batas {size}',
    settingsCacheCapLabel: 'Batas tembolok',
    settingsCacheClearUnpinned: 'Bersihkan tembolok tak tersemat',
    settingsCacheClearTitle: 'Bersihkan tembolok yang tidak disematkan?',
    settingsCacheClearBodyTemplate: '{clearable} dari {count} surah tak tersemat akan dibersihkan. Unduhan tersemat ({pinned}) tetap sebagaimana adanya, dan yang dibersihkan dapat diunduh lagi bila perlu.',
    settingsCacheClearConfirm: 'Bersihkan tembolok',
    settingsCacheClearedTemplate:
        'Dibersihkan {size} ({count} surah){skipped}.',
    settingsCacheClearSkippedSuffixTemplate:
        ', dan {count} yang sedang diunduh dibiarkan',
    settingsCacheClearError:
        'Tembolok tidak dapat dibersihkan seluruhnya; coba lagi.',
    settingsCacheCapAppliedTemplate: 'Batas langsung diterapkan: {count} surah tak tersemat dibersihkan ({size}). Unduhan tersemat tidak disentuh.',
    settingsCachePinnedTemplate: 'Disematkan untuk luring: {size} ({count} surah) — tembolok tidak pernah membersihkannya.',
    settingsCacheUnpinnedTemplate: 'Tembolok tak tersemat: {size} ({count} surah), {clearable} dapat dibersihkan sekarang.',
    settingsCacheDownloadingTemplate:
        '{count} surah sedang diunduh; tidak dibersihkan selama pengunduhan.',
    settingsCacheOverCap: 'Penggunaan melebihi batas karena unduhan tersemat saja sudah melampauinya, atas pilihan Anda.',
    settingsCacheDownloadsDisabled: 'Unduhan belum diaktifkan, sampai sumber rekaman dan lisensinya terverifikasi sepenuhnya.',
    settingsDownloadedSurahsTemplate: '{count} surah terunduh • {size}',
    settingsBackupTitle: 'Cadangan & pemulihan',
    settingsBackupSubtitle: 'Seluruh keadaan lokal Anda dalam satu berkas terenkripsi kata sandi (Argon2id + XChaCha20-Poly1305), tanpa akun dan tanpa server. Pemulihan memeriksa versi dan integritas serta menolak berkas rusak atau kata sandi salah; cadangan lama tanpa enkripsi diterima untuk migrasi dengan peringatan.',
    settingsBackupCreate: 'Buat cadangan',
    settingsBackupYourCopy: 'Cadangan Anda',
    settingsBackupWarning: 'Cadangan ini terenkripsi dengan kata sandi Anda dan berisi kemajuan, data keluarga, lokasi pilihan, dan sidik jari kunci mode anak; tanpa kata sandi ia tidak akan pernah dapat dipulihkan, jadi simpan berkas dan kata sandi di tempat aman yang terpisah. Cadangan ini tidak mencakup kunci server uji coba atau berkas audio.',
    settingsBackupSaveFile: 'Simpan sebagai berkas',
    settingsBackupCopied: 'Cadangan disalin.',
    settingsBackupSavedTemplate: 'Cadangan tersimpan di: {path}',
    settingsBackupSaveError: 'Berkas tidak dapat disimpan; salin teksnya saja.',
    settingsBackupCreateError: 'Cadangan tidak dapat dibuat.',
    settingsBackupImportLabel: 'Tempel isi cadangan untuk memulihkan',
    settingsBackupPaste: 'Tempel dari papan klip',
    settingsBackupVerifyRestore: 'Verifikasi & pulihkan',
    settingsBackupRestoreTitle: 'Pulihkan cadangan ini?',
    settingsBackupRestore: 'Pulihkan',
    settingsBackupRestoredTemplate: '{count} item dipulihkan{skipped}.',
    settingsBackupRestoreSkippedSuffix:
        ', dan data unduhan dilewati karena pengelolanya belum terhubung',
    settingsBackupRestoreError: 'Pemulihan gagal; data Anda saat ini tidak berubah atau hanya sebagian yang diperbarui.',
    settingsPrivacyTitle: 'Privasi & data Anda',
    settingsPrivacySubtitle: 'Semua di bawah ini hanya tersimpan di perangkat Anda, tanpa akun yang diwajibkan. Rekaman bacaan Anda tetap di perangkat sampai Anda meminta analisis, saat rekaman dikirim ke layanan analisis yang dikonfigurasi untuk tujuan itu.',
    settingsPrivacySummaryTemplate: 'Saat ini tersimpan: {count} item (sekitar {size} pengaturan dan kemajuan, di luar berkas audio dan rekaman).',
    settingsPrivacyDetails: 'Apa saja yang tersimpan persisnya?',
    settingsPrivacyNotSavedTemplate: 'Saat ini tidak tersimpan. {description}',
    settingsPrivacySecretSavedTemplate:
        '{description} (tersimpan; ukuran maupun nilainya tidak ditampilkan)',
    settingsPrivacySavedSizeTemplate: '{description} ({size})',
    settingsPrivacyNotInBackup: 'Tidak ada dalam cadangan',
    settingsPrivacyUnknownKeysTemplate: 'Catatan pengembang: kunci lokal yang tidak terdaftar dalam inventaris privasi: {keys}',
    settingsPrivacyDeviceIdentityTitle:
        'Identitas perangkat anonim (token analisis)',
    settingsPrivacyDeviceIdentitySaved: 'Tersimpan di penyimpanan aman perangkat Anda sejak analisis pertama, untuk kuota harian dan kepemilikan pekerjaan analisis. Rahasia: nilainya tidak pernah ditampilkan, tidak pernah masuk cadangan, dan dihapus oleh "Hapus semua data".',
    settingsPrivacyDeviceIdentityNotSaved: 'Saat ini tidak tersimpan; ia hanya didaftarkan pada permintaan analisis pertama Anda, bukan saat Anda membuka aplikasi.',
    settingsDeleteAll: 'Hapus semua data lokal',
    settingsDeleteAllTitle: 'Hapus semua data lokal?',
    settingsDeleteDownloadsSegment: 'unduhan qari, ',
    settingsDeleteAllBodyTemplate: 'Ini akan menghapus permanen dari perangkat ini: kemajuan membaca dan hafalan, rencana, penanda, mode keluarga dan anak, hasil kuis, lokasi pilihan, pengaturan notifikasi dan waktu salat, {downloads}rekaman bacaan, berkas audio yang diimpor, pelajaran lokal dan paket konten yang diunduh, identitas perangkat anonim (token analisis) dari penyimpanan aman, serta berkas ekspor/cadangan yang tersimpan di dalam aplikasi, dan notifikasi terjadwal akan dibatalkan.\n\nIni tidak dapat dibatalkan. Jika Anda ingin menyimpan kemajuan, buat cadangan dan simpan di luar aplikasi terlebih dahulu.',
    settingsDeleteContinue: 'Lanjutkan menghapus',
    settingsDeleteDone: 'Penghapusan selesai',
    settingsDeletePartial: 'Penghapusan sebagian',
    settingsDeleteFinalTitle: 'Konfirmasi terakhir',
    settingsDeleteTypePromptTemplate: 'Ketik "{word}" untuk mengonfirmasi penghapusan permanen semua data lokal.',
    settingsDeleteTypeWord: 'HAPUS',
    settingsDeleteEverything: 'Hapus semuanya',
    adhkarCompletedTemplate: 'Anda menyelesaikan {title}',
    adhkarLoadError: 'Zikir tidak dapat dimuat',
    adhkarProgressTemplate: '{done} dari {total}',
    adhkarRemainingSemanticsTemplate:
        '{text}, tersisa {remaining} dari {repeat}',
    adhkarResetTooltip: 'Atur ulang',
    adhkarTapHint: 'Ketuk untuk menghitung',
    adhkarTapRemainingTemplate:
        'Ketuk untuk menghitung — tersisa dari {repeat}',
    commonOpenPage: 'Buka',
    hijriCardNote: 'Tanggal sipil hasil perhitungan lokal; dapat berbeda sehari dari Ummul Qura dan rukyat di negara Anda. Ramadan dan Idulfitri/Iduladha dimulai menurut pengumuman resmi.',
    hijriNextOccasionTemplate: 'Momen berikutnya: {name} ({date}) {countdown}',
    hijriTodayTemplate: 'Hari ini: {names}',
    locationCardTitle: 'Lokasi untuk waktu salat & kiblat',
    locationCurrentTemplate: 'Saat ini: {label} ({lat}, {lng})',
    locationLatitudeLabel: 'Lintang (-90 sampai 90)',
    locationLocating: 'Menentukan lokasi…',
    locationLongitudeLabel: 'Bujur (-180 sampai 180)',
    locationOpenSettings: 'Buka pengaturan',
    locationOptionalNote: 'Lokasi bersifat opsional: izin hanya diminta jika Anda sendiri mengetuk tombol di bawah, dan pilihan Anda tetap di perangkat serta tidak pernah dikirim ke server. Sebagai gantinya, Anda dapat memilih kota atau memasukkan koordinat manual kapan saja.',
    locationOrManual: 'Atau masukkan koordinat manual:',
    locationOrPickCity: 'Atau pilih kota (tanpa izin lokasi):',
    locationPickCityHint: 'Pilih kota',
    locationSaveManual: 'Simpan koordinat manual',
    locationSearchCity: 'Cari kota atau negara',
    locationUseMine: 'Gunakan lokasi saya saat ini',
    mushafAyahTapHint: 'Ketuk untuk menyimpannya sebagai posisi membaca terakhir Anda, tekan lama untuk tafsir',
    mushafPageBoundaryNote: 'Batas halaman mengikuti awal ayat dari data Tanzil: ayat yang dimulai dekat akhir halaman dapat berlanjut ke halaman berikutnya dalam mushaf cetak; di sini ia ditampilkan utuh pada halaman awalnya, tanpa terpotong. Ketuk ayat mana pun untuk menyimpannya sebagai posisi membaca terakhir Anda.',
    mushafPageJumpErrorTemplate: 'Masukkan nomor halaman antara 1 dan {count}.',
    mushafPageJumpHintTemplate: 'Nomor halaman (1–{count})',
    mushafPageMetaTemplate: '{juz} • {names} • {count} ayat',
    mushafPageOfTemplate: 'Halaman {page} dari {count}',
    mushafPageTileHint: 'Ketuk untuk membuka halaman',
    mushafPageTileLabelTemplate: 'Halaman {page}, Surah {name}, ayat {ayah}',
    mushafPagesIntroTemplate: 'Halaman mushaf Madinah: {count} halaman. Ketuk halaman mana pun untuk membaca ayat-ayatnya secara utuh.',
    mutashabihatEmpty: 'Tidak ada ayat serupa yang dekat untuk ayat ini',
    mutashabihatHereTemplate: 'Di sini: {words}',
    mutashabihatIdentical: 'Sama persis dengan ayat ini',
    mutashabihatThereTemplate: 'Di sana: {words}',
    notifCardTitle: 'Notifikasi azan & wirid',
    notifPickWirdTime: 'Pilih waktu wirid',
    notifPrayerTitleTemplate: 'Salat {name}',
    notifSunriseTitle: 'Terbit matahari (akhir waktu Subuh)',
    notifWirdDailyTemplate: 'Setiap hari pukul {time}',
    notifWirdTitle: 'Pengingat wirid harian',
    notifSmartTitle: 'Pengingat cerdas yang lembut',
    notifSmartSubtitle: 'Hanya saat ulangan benar-benar jatuh tempo atau wirid benar-benar tertinggal — paling banyak dua pengingat cerdas sehari, tidak pernah mengulang alasan yang sama.',
    notifSmartReview: 'Pengingat ulangan jatuh tempo',
    notifSmartWirdBehind: 'Pengingat wirid saat tertinggal',
    notifSmartTimeTemplate: 'Waktu pengingat {time}',
    notifSmartPickTime: 'Pilih waktu pengingat',
    notifSmartQuietTemplate: 'Jam tenang {start} – {end}; apa pun di dalamnya tiba di akhir jam tenang',
    notifSmartPickQuietStart: 'Awal jam tenang',
    notifSmartPickQuietEnd: 'Akhir jam tenang',
    prayerNextTemplate: 'Berikutnya: {name}{tomorrow} {time}',
    prayerRemainingTemplate: 'tersisa {countdown}',
    prayerTitleWithLocationTemplate: 'Waktu salat — {location}',
    prayerTomorrowSuffix: ' (besok)',
    commonDecrease: 'Kurangi',
    commonIncrease: 'Tambah',
    hifzAdaptiveIncreased: 'Kami melihat penguasaan yang stabil dalam penilaian manual terakhir Anda, jadi jumlah sabaq naik sedikit. Kenaikan ini ada batasnya, dan Anda dapat mematikan adaptasi kapan pun Anda mau.',
    hifzAdaptiveIntro: 'Rencana beradaptasi dengan lembut hanya terhadap penilaian manual Anda dan hasil setoran AI yang terkonfirmasi: ia meringan setelah tersendat berulang dan naik sedikit dengan penguasaan yang stabil, tanpa tekanan dan tanpa perbandingan dengan siapa pun. Hasil yang tidak pasti atau percobaan tidak mengubah apa pun.',
    hifzAdaptiveLightened: 'Kami melihat tersendat berulang dalam penilaian manual Anda beberapa hari terakhir, jadi jumlah sabaq lebih ringan dan ulangan memikul bobot lebih besar untuk memantapkan yang telah Anda hafal. Kemajuan Anda tidak berubah; tidak ada yang hilang.',
    hifzAdaptiveLoadTemplate:
        'Beban saat ini {percent}% dari jumlah yang Anda pilih',
    hifzAdaptiveOffNote: 'Adaptasi mati atas pilihan Anda; bebannya persis seperti yang Anda atur.',
    hifzAdaptiveTitle: 'Rencana adaptif yang lembut',
    hifzAdaptiveIncreasedAi: 'Kami melihat penguasaan yang stabil dalam hasil setoran AI terkonfirmasi Anda, jadi jumlah sabaq naik sedikit. Kenaikan ini ada batasnya, dan Anda dapat mematikan adaptasi kapan pun Anda mau.',
    hifzAdaptiveIncreasedMixed: 'Kami melihat penguasaan yang stabil dalam penilaian manual dan hasil setoran AI terkonfirmasi Anda bersama-sama, jadi jumlah sabaq naik sedikit. Kenaikan ini ada batasnya, dan Anda dapat mematikan adaptasi kapan pun Anda mau.',
    hifzAdaptiveLightenedAi: 'Kami melihat tersendat berulang dalam hasil setoran AI terkonfirmasi Anda beberapa hari terakhir, jadi jumlah sabaq lebih ringan dan ulangan memikul bobot lebih besar untuk memantapkan yang telah Anda hafal. Kemajuan Anda tidak berubah; tidak ada yang hilang.',
    hifzAdaptiveLightenedMixed: 'Kami melihat tersendat berulang dalam penilaian manual dan hasil setoran AI terkonfirmasi Anda bersama-sama beberapa hari terakhir, jadi jumlah sabaq lebih ringan dan ulangan memikul bobot lebih besar untuk memantapkan yang telah Anda hafal. Kemajuan Anda tidak berubah; tidak ada yang hilang.',
    hifzRestCancelButton: 'Batalkan hari istirahat',
    hifzRestDayBody: 'Hari ini istirahat, tanpa tugas dan tanpa celaan. Hafalan dan kemajuan Anda tidak berubah, dan sabaq berlanjut dari tempat yang sama besok, insyaallah.',
    hifzRestDayButton: 'Jadikan hari ini hari istirahat',
    hifzRestDayTitle: 'Hari istirahat',
    hifzAbsorbButton: 'Tambahkan ayat yang Anda tandai sudah hafal ke rencana',
    hifzAbsorbNoteTemplate: 'Hafalan Anda saat ini ({count} ayat) akan bergabung ke manzil, dan sabaq dimulai pada celah pertama.',
    hifzByAyahs: 'Per ayat',
    hifzByPages: 'Per halaman',
    hifzCompleteNote:
        'Anda telah menghafal seluruh mushaf; manzil dan sabqi untuk ulangan.',
    hifzDailyAmount: 'Jumlah sabaq harian',
    hifzDecreaseAmount: 'Kurangi jumlah',
    hifzIncreaseAmount: 'Tambah jumlah',
    hifzIntervalSuffixTemplate: ' • interval saat ini {days} hari',
    hifzManzilCycleLabel:
        'Siklus manzil dalam hari (mengulangi semua yang lama)',
    hifzManzilEmpty:
        'Belum ada hafalan lama; pelajaran masuk manzil setelah sabqi.',
    hifzManzilSubtitleTemplate:
        'Bagian hari ini dari hafalan lama (siklus {days} hari)',
    hifzManzilTitle: 'Manzil',
    hifzMemorizedTemplate:
        'Sudah dihafal {count} ayat ({percent}% dari mushaf)',
    hifzNewPlan: 'Rencana hafalan baru',
    hifzOutcomeMastered: 'Dikuasai',
    hifzOutcomePassed: 'Lulus',
    hifzOutcomeStruggled: 'Tersendat',
    hifzOverdueSuffix: ' • ulangan tambahan',
    hifzDeferredTemplate: 'Ada {count} bagian ulangan lain yang menunggu gilirannya dan akan muncul bertahap dalam beberapa hari ke depan. Tidak ada yang hilang, dan tidak perlu terburu-buru.',
    hifzPresetFatiha: 'Dari Al-Fatihah',
    hifzPresetJuzAmma: 'Dari Juz Amma',
    hifzPresetNasBackward: 'Dari An-Nas mundur',
    hifzRangeMetaTemplate: '{ayahs} ayat • {pages}{overdue}{interval}',
    hifzRangePageTemplate: 'halaman {page}',
    hifzRangePagesTemplate: 'halaman {start}–{end}',
    hifzRangeTapHint: 'Ketuk untuk membuka rentang ini',
    hifzRemainingTemplate: 'tersisa {count} ayat, sekitar {days} hari sabaq pada jumlah saat ini{streak}',
    hifzSabaqDoneTemplate: 'Sabaq selesai: {label}',
    hifzSabaqEmpty: 'Hafalan selesai; tidak ada sabaq baru.',
    hifzSabaqSubtitle: 'Pelajaran baru hari ini',
    hifzSabaqTitle: 'Sabaq',
    hifzSabqiDaysLabel: 'Hari sabqi (mengulangi pelajaran terdekat)',
    hifzSabqiEmpty: 'Belum ada pelajaran terdekat; sabqi dimulai sehari setelah sabaq pertama Anda.',
    hifzSabqiSubtitleTemplate: 'Mengulangi pelajaran {days} hari terakhir',
    hifzSabqiTitle: 'Sabqi',
    hifzSetupIntro: 'Sabaq baru setiap hari, sabqi untuk mengulangi pelajaran hari-hari terdekat, dan manzil untuk berputar pada hafalan lama.',
    hifzStartPlan: 'Mulai rencana',
    hifzStartPoint: 'Titik awal',
    hifzStreakSuffixTemplate: ' • {days} hari berturut-turut',
    hifzTasksTodayTemplate:
        'Tugas hari ini: {done} dari {total} selesai ({ayahs} ayat)',
    hifzUnitAyahs: 'ayat setiap hari',
    hifzUnitPages: 'halaman setiap hari',
    hifzWrapNote: 'Saat rencana mencapai akhir mushaf, ia berputar kembali untuk mengisi celah yang tersisa, agar tidak ada yang hilang.',
    wirdBehindTemplate:
        'Wirid {days} hari menunggu Anda, santai saja tanpa tekanan',
    wirdComplete: 'Anda menyelesaikan khataman; semoga Allah menerimanya',
    wirdDayPagesTemplate: 'Dari halaman {start} sampai halaman {end}',
    wirdDayTitleTemplate: '{title} (hari {day})',
    wirdDaysDoneTemplate:
        'Selesai {done} dari {total} hari, tersisa {remaining} hari',
    wirdDecreaseAmount: 'Kurangi jumlah',
    wirdDoneToday: 'Saya selesai membaca',
    wirdRead: 'Baca wirid',
    wirdExtend: 'Perpanjang rencana',
    wirdIncreaseAmount: 'Tambah jumlah',
    wirdModeAyahs: 'Ayat per hari',
    wirdModeDuration: 'Durasi dalam hari',
    wirdModePages: 'Halaman per hari',
    wirdNewPlan: 'Rencana khataman baru',
    wirdNext: 'Wirid berikutnya',
    wirdPagesTemplate: 'Dari halaman {start} sampai halaman {end} ({pages} halaman, {ayahs} ayat)',
    wirdPrevious: 'Wirid sebelumnya',
    wirdProgressTemplate: 'Kemajuan khataman: {percent}%',
    wirdRangeTemplate:
        'Dari {startName} {startAyah} sampai {endName} {endAyah}',
    wirdRedistribute: 'Sebarkan sisanya ke hari-hari yang tersisa',
    wirdStart: 'Mulai khataman',
    wirdTodayTemplate: 'Wirid hari ini (hari {day})',
    wirdUnitAyahs: 'ayat setiap hari',
    wirdUnitDuration: 'hari untuk khataman',
    wirdUndoLast: 'Batalkan penyelesaian terakhir',
    wirdUnitPages: 'halaman setiap hari',
    tasmeeAiHafsOnlyNote: 'Analisis AI untuk saat ini hanya untuk riwayat Hafs; rekaman Anda tersimpan di perangkat dan setoran untuk riwayat ini manual.',
    tasmeeAnalyzeMine: 'Analisis bacaan saya',
    tasmeeAnalyzeMineDev: 'Analisis bacaan saya (server uji sementara)',
    tasmeeAudioDeleted: 'Audio Anda dihapus dari server setelah analisis.',
    tasmeeAiPlanExperimental:
        'Ini hasil percobaan, jadi tidak memengaruhi rencana hafalan Anda.',
    tasmeeAiPlanNotRecorded: 'Hasil ini tidak dicatat dalam rencana hafalan Anda (belum ada rencana, adaptasi mati, hari istirahat, atau sinyal hari ini sudah dicatat). Beban Anda tidak berubah.',
    tasmeeAiPlanRecorded: 'Hasil terkonfirmasi ini dicatat dalam rencana hafalan adaptif Anda; beban hanya berubah dengan hasil yang berulang, dan ulangan Anda tidak pernah berkurang.',
    tasmeeAiPlanUncertain: 'Hasil ini belum cukup pasti, atau bacaannya sebagian, jadi tidak memengaruhi rencana hafalan Anda. Beban Anda tidak berubah.',
    tasmeeAyahHidden: 'Ayat tersembunyi',
    tasmeeAyahHiddenHint: 'Ayat disembunyikan. Bacalah dari hafalan, lalu tampilkan untuk memeriksa.',
    tasmeeDeleteRecording: 'Hapus rekaman',
    tasmeeDevTunnelSuffix: ' — analisis melalui server uji sementara',
    tasmeeExpectedHeardTemplate: 'Diharapkan: {expected} — terdengar: {heard}',
    tasmeeExpectedLengthTemplate:
        'Panjang audio yang diharapkan {expected}, terdengar {heard}.',
    tasmeeExperimentalSuffix:
        ' — analisis saat ini masih percobaan; penilaian manual tersedia',
    tasmeeFinishSession: 'Selesaikan sesi dan tampilkan ringkasan',
    tasmeeFromAyah: 'Dari ayat',
    tasmeeHideAll: 'Sembunyikan semua',
    tasmeeHideLevelChipTemplate: 'Tingkat {level} — {percent}%',
    tasmeeHideModeAyahs: 'Sembunyikan ayat',
    tasmeeHideModeFirstLetters: 'Huruf pertama setiap kata',
    tasmeeHideModeFirstWord: 'Petunjuk kata pertama',
    tasmeeHideModeNote: 'Menyembunyikan adalah untuk latihan yang tenang; tampilkan kata kapan pun Anda perlu — menampilkan tidak mengurangi apa pun.',
    tasmeeHideModeTitle: 'Metode menyembunyikan',
    tasmeeHideModeWords: 'Penyembunyian kata bertahap',
    tasmeeHiddenWordsTemplate:
        '{hidden} dari {total} kata belum ditampilkan sepenuhnya',
    tasmeeHiddenWordLabel: 'kata tersembunyi',
    tasmeeHintedWordTemplate: 'diawali {letter}',
    tasmeePartialHideHint: 'Bacalah dari hafalan, dan tampilkan kata berikutnya kapan pun Anda memerlukannya.',
    tasmeeRevealNextWord: 'Tampilkan kata berikutnya',
    tasmeeRevealedWordTemplate: 'Kata ditampilkan: {word}',
    tasmeeRiwayaLoading: 'Memuat teks riwayat dari perangkat ini…',
    tasmeeRiwayaLoadError: 'Tidak dapat memuat teks riwayat ini dari perangkat, jadi tasmee tidak akan dimulai dengan teks riwayat lain. Coba lagi.',
    tasmeeHidingSaveFailed: 'Tidak dapat menyimpan metode penyembunyian di perangkat ini; pilihan Anda berlaku untuk sesi ini.',
    tasmeeHidingLoadFailed: 'Tidak dapat membaca metode penyembunyian tersimpan; mulai dengan ayat tersembunyi, dan Anda dapat mengubahnya.',
    tasmeeHideThis: 'Sembunyikan ayat ini',
    tasmeeHideTooltip: 'Sembunyikan',
    tasmeeLastRecordingTemplate: 'Rekaman terakhir: {path}',
    tasmeeManualSuffix: ' — setoran manual, tanpa koreksi AI',
    tasmeeMarkCompleted: 'Saya menyelesaikannya',
    tasmeeMarkStumbled: 'Saya tersendat pada ayat ini',
    tasmeeMicDenied:
        'Izin mikrofon tidak diberikan, jadi perekaman tidak dimulai.',
    tasmeeMicDeniedForever:
        'Izin mikrofon ditolak permanen. Aktifkan di pengaturan perangkat.',
    tasmeeNewSessionButton: 'Sesi baru',
    tasmeeNewSessionTitle: 'Sesi setoran baru',
    tasmeeNextAyah: 'Berikutnya',
    tasmeeNoRecording: 'Tidak ada perekaman yang sedang berjalan.',
    tasmeeNotGraded: 'Belum dinilai',
    tasmeePauseTimer: 'Jeda penghitung waktu',
    tasmeePlayRecording: 'Putar rekaman',
    tasmeePreviousAyah: 'Sebelumnya',
    tasmeeProgressLineTemplate: 'Ayat {current} dari {total} • selesai {done} • tersendat pada {stumbled}',
    tasmeeRangeAyahs: 'Ayat dalam rentang',
    tasmeeRangeSummaryTemplate: '{name} {from}–{to}: {count} ayat',
    tasmeeRecordRecitation: 'Rekam bacaan',
    tasmeeRecorderNotWired: 'Perekaman audio belum terhubung dalam versi ini, jadi suara Anda tidak direkam sekarang. Bacaan manual (sembunyikan, tampilkan, nilai) tersedia sepenuhnya.',
    tasmeeRecordingFailedTemplate: 'Perekaman gagal: {error}',
    tasmeeRecordingFileTemplate: 'Berkas rekaman: {path}',
    tasmeeRecordingNow: 'Merekam…',
    tasmeeRecordingSavedTemplate: 'Rekaman tersimpan di: {path}',
    tasmeeResumeTimer: 'Lanjutkan',
    tasmeeRevealNext: 'Tampilkan ayat tersembunyi pertama',
    tasmeeRevealThis: 'Tampilkan ayat ini',
    tasmeeRevealTooltip: 'Tampilkan',
    tasmeeRiwayaLineTemplate: 'Riwayat {riwaya}{suffix}',
    tasmeeRiwayaUnavailableForTemplate: 'Koreksi AI belum tersedia untuk {riwaya}. Setoran di sini manual, tanpa AI, agar perbedaan riwayat yang benar tidak pernah dianggap salah.',
    tasmeeSelectHint: 'Pilih surah dan rentang ayat, lalu bacalah dari hafalan dengan ayat disembunyikan.',
    tasmeeShowAll: 'Tampilkan semua',
    tasmeeStartRecording: 'Mulai merekam bacaan',
    tasmeeStartSession: 'Mulai sesi setoran',
    tasmeeStopRecording: 'Berhenti merekam',
    tasmeeStopRecordingTemplate: 'Berhenti merekam ({duration})',
    tasmeeSummaryCompleted: 'Selesai',
    tasmeeSummaryDuration: 'Waktu sesi',
    tasmeeSummaryLineTemplate: '{name} {from}–{to} • riwayat {riwaya}',
    tasmeeSummaryPending: 'Belum dinilai',
    tasmeeSummaryRange: 'Ayat dalam rentang',
    tasmeeSummaryStumbled: 'Tersendat',
    tasmeeSummaryStumbledAyahs: 'Ayat yang tersendat',
    tasmeeSummaryTitle: 'Ringkasan sesi',
    tasmeeSurah: 'Surah',
    tasmeeSurahOptionTemplate: '{number}. {name} ({count} ayat)',
    tasmeeToAyah: 'Sampai ayat',
    drawerGroupLearn: 'Baca & belajar',
    drawerGroupPractice: 'Berlatih & pantau',
    drawerGroupFamily: 'Keluarga & komunitas',
    drawerGroupApp: 'Aplikasi & perangkat saya',
    drawerUnifiedSearchTitle: 'Pencarian terpadu',
    drawerUnifiedSearchSubtitle:
        'Mushaf, hadis, tafsir, zikir, dan pengetahuan',
    drawerHadithTitle: 'Hadis',
    drawerHadithSubtitle: 'Kitab, kategori, dan pencarian hadis',
    drawerFatwaTitle: 'Fatwa',
    drawerFatwaSubtitle:
        'Ditunda sampai aplikasi selesai dan ada perjanjian serta izin resmi',
    drawerTajweedTitle: 'Pelajaran tajwid',
    drawerTajweedSubtitle:
        'Pelajaran singkat yang terhubung dengan kesalahan Anda',
    drawerLiveTeacherTitle: 'Guru dan sukarelawan',
    drawerLiveTeacherSubtitle:
        'Dalam pengembangan: sesi lokal saja, belum ada siaran langsung',
    drawerVolunteersTitle: 'Sesi sukarelawan',
    drawerVolunteersSubtitle: 'Penjadwalan, pemesanan, dan ruang tunggu lokal',
    drawerRecitersTitle: 'Pustaka qari',
    drawerRecitersSubtitle:
        'Audio qari belum diaktifkan; lisensi belum lengkap',
    drawerLocalPlayerTitle: 'Pemutar lokal',
    drawerLocalPlayerSubtitle: 'Rekaman, pelajaran, dan audio perangkat Anda',
    drawerCompetitionsTitle: 'Kompetisi',
    drawerCompetitionsSubtitle:
        'Kompetisi opsional yang terhormat tanpa rasa malu',
    drawerExamsTitle: 'Kuis',
    drawerExamsSubtitle: 'Soal dari mushaf, zikir, hadis, dan tafsir lokal',
    drawerTafsirTitle: 'Tafsir',
    drawerTafsirSubtitle:
        'Tafsir al-Muyassar secara lokal; tekan lama ayat mana pun',
    drawerKidsTitle: 'Mode anak',
    drawerKidsSubtitle: 'Hafalan sederhana dengan target sentuh besar',
    drawerFamilyTitle: 'Akun & keluarga',
    drawerFamilySubtitle:
        'Sinkronisasi opsional dan mengikuti kemajuan anak-anak Anda',
    drawerKnowledgeTitle: 'Pengetahuan',
    drawerKnowledgeSubtitle: 'Sirah, kisah para nabi, Asmaulhusna, dan doa',
    drawerHijriTitle: 'Kalender Hijriah',
    drawerHijriSubtitle:
        'Tanggal hari ini, momen-momen, dan hitung mundur Ramadan',
    drawerZakatTitle: 'Zakat & waris',
    drawerZakatSubtitle:
        'Perkiraan zakat sederhana; waris terdokumentasi, tanpa kalkulator',
    drawerBackupTitle: 'Cadangan',
    drawerBackupSubtitle: 'Ekspor kemajuan Anda terenkripsi',
    drawerSettingsTitle: 'Pengaturan & cadangan',
    drawerSettingsSubtitle: 'Cadangan terenkripsi, huruf, dan privasi',
    drawerDevSettingsTitle: 'Pengaturan analisis uji',
    drawerDevSettingsSubtitle:
        'Server Kaggle sementara untuk menguji model sebenarnya',
    drawerAboutTitle: 'Tentang proyek',
    drawerAboutSubtitle: 'Sepenuhnya gratis, tanpa iklan, tanpa langganan',
    drawerRiwayatTitle: 'Riwayat',
    drawerRiwayatSubtitle:
        'Warsy, Qalun, dan ad-Duri untuk membaca manual; koreksi AI hanya Hafs',
    drawerTranslationTitle: 'Terjemahan makna',
    drawerTranslationSubtitle:
        'Makna Al-Qur\'an dalam banyak bahasa, ayat demi ayat',
    drawerCirclesTitle: 'Halaqah hafalan',
    drawerCirclesSubtitle:
        'Halaqah kelompok lokal dan wirid bersama di perangkat ini',
    drawerStatsTitle: 'Statistik',
    drawerStatsSubtitle:
        'Laporan kemajuan mingguan dan bulanan dari data lokal Anda',
    drawerContentPacksTitle: 'Paket konten',
    drawerContentPacksSubtitle:
        'Terjemahan dan riwayat opsional: ukuran dan pengelolaan',
    onboardingTitle: 'Selamat datang di Isghaa',
    onboardingFreeGuest: 'Sepenuhnya gratis, tanpa akun dan tanpa iklan. Kemajuan Anda tetap di perangkat.',
    onboardingHow: 'Untuk setoran pertama Anda: pilih surah dan rentang ayat, bacalah dengan ayat disembunyikan, lalu rekam dan analisis jika Anda mau.',
    onboardingHafsOnly: 'Koreksi AI untuk saat ini hanya untuk riwayat Hafs; riwayat lain untuk membaca dan menghafal manual, agar perbedaan riwayat yang benar tidak pernah dianggap salah.',
    onboardingAudio: 'Saat Anda meminta analisis, salinan rekaman Anda diunggah dan dihapus dari server setelah pekerjaan berakhir; berkas di perangkat Anda tetap ada sampai Anda menghapusnya sendiri.',
    onboardingStart: 'Mulai setoran pertama Anda',
    onboardingSkip: 'Lewati',
    onboardingSetup: 'Atur rencana saya (opsional)',
    onboardingSetupIntro: 'Beberapa pilihan singkat yang mengatur rencana hafalan, riwayat bawaan, dan wirid Anda. Semuanya opsional — lewati, atau ubah rencana nanti di bagiannya masing-masing.',
    onboardingStepTemplate: 'Langkah {step} dari {total}',
    onboardingGoalTitle: 'Target hafalan',
    onboardingGoalNone: 'Belum ada rencana hafalan untuk saat ini',
    onboardingLevelTitle: 'Tingkat dan waktu harian Anda',
    onboardingLevelBeginner: 'Pemula',
    onboardingLevelIntermediate: 'Menengah',
    onboardingLevelAdvanced: 'Lanjutan',
    onboardingLevelAmountTemplate: '{count} ayat baru sehari',
    onboardingRiwayaNote: 'Mengatur riwayat bawaan Anda untuk setoran dan membaca manual. Koreksi AI hanya Hafs; yang lain setoran manual tanpa AI.',
    onboardingWirdTitle: 'Wirid harian',
    onboardingWirdNone: 'Belum ada wirid untuk saat ini',
    onboardingWirdPagesTemplate: '{count} halaman sehari',
    onboardingFinish: 'Buat rencana saya',
    onboardingSkipSetup: 'Lewati pengaturan',
    onboardingExistingPlanNote: 'Kami menemukan rencana yang sudah ada dan tidak menggantinya; pilihan Anda tersimpan dan akan digunakan saat rencana baru dibuat.',
    onboardingDoneTitle: 'Rencana Anda siap',
    onboardingDoneBody: 'Pilihan Anda tersimpan di perangkat dan diterapkan pada rencana Anda. Anda dapat menyesuaikan setiap rencana di bagiannya kapan saja.',
    onboardingDoneSavedTitle: 'Pilihan Anda tersimpan',
    onboardingApplyFailedNote: 'Rencana tidak dapat dibuat sekarang; pilihan Anda tersimpan dan rencana akan dibuat saat Anda membuka bagian hafalan dan wirid.',
    onboardingSaveFailedNote: 'Pilihan Anda tidak dapat disimpan atau rencana tidak dapat dibuat sekarang; Anda dapat membuat rencana di bagian hafalan dan wirid.',
  );
}

/// Persistence for the UI language choice. Kept behind an interface like
/// LocalStore so tests/previews can swap in memory.
abstract interface class LanguageStore {
  Future<AppLanguage> load();
  Future<void> save(AppLanguage language);
}

/// SharedPreferences-backed store under a dedicated key, separate from
/// LocalState ('isghaa.local_state.v1') so UI prefs and reading state can
/// evolve independently. NOTE for the coordinator: register this key in
/// the settings.dart local-data inventory when integrating.
class SharedPrefsLanguageStore implements LanguageStore {
  const SharedPrefsLanguageStore();

  static const String key = 'isghaa.language.v1';

  @override
  Future<AppLanguage> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppLanguage.fromCode(safePrefsString(prefs, key));
  }

  @override
  Future<void> save(AppLanguage language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, language.code);
  }
}

/// In-memory store for tests and previews.
class MemoryLanguageStore implements LanguageStore {
  MemoryLanguageStore([this._language = AppLanguage.ar]);

  AppLanguage _language;
  int saveCount = 0;

  @override
  Future<AppLanguage> load() async => _language;

  @override
  Future<void> save(AppLanguage language) async {
    saveCount++;
    _language = language;
  }
}

/// App-wide language holder: loads once (Arabic until loaded), persists on
/// every change, notifies listeners so the whole UI rebuilds in the new
/// language/direction.
class LanguageController extends ChangeNotifier {
  LanguageController(this._store);

  final LanguageStore _store;
  AppLanguage _language = AppLanguage.ar;
  bool _loaded = false;
  bool _disposed = false;

  /// Saves run in call order: a slow save of an earlier choice must
  /// never land after (and overwrite) a newer choice when the user
  /// taps through the switcher quickly. Null when no save is in
  /// flight; the first save starts directly (no .then hop, which
  /// would deadlock a caller awaiting setLanguage in a fake-async
  /// zone where microtasks only flush on pump).
  Future<void>? _saveChain;

  static final LanguageController instance = LanguageController(
    const SharedPrefsLanguageStore(),
  );

  AppLanguage get language => _language;
  AppStrings get strings => _language.strings;
  TextDirection get textDirection => _language.textDirection;
  bool get loaded => _loaded;

  Future<AppLanguage> load() async {
    if (!_loaded) {
      AppLanguage? stored;
      try {
        stored = await _store.load();
      } catch (_) {
        // Storage failure must never break first open: keep the
        // current (default Arabic) language for this session.
      }
      // A setLanguage() that landed while loading wins over the stored
      // value; never overwrite a choice the user just made.
      if (!_loaded) {
        if (stored != null) _language = stored;
        _loaded = true;
        if (!_disposed) notifyListeners();
      }
    }
    return _language;
  }

  Future<void> setLanguage(AppLanguage language) async {
    if (language == _language && _loaded) return;
    _language = language;
    _loaded = true;
    if (!_disposed) notifyListeners();
    // Persistence is best-effort: the in-memory choice still applies
    // for this session, and callers (switcher taps) must not surface
    // an unhandled async error for a storage failure. A save that
    // starts while another is in flight is chained behind it so
    // saves land in tap order (see [_saveChain]).
    Future<void> persist() async {
      try {
        await _store.save(language);
      } catch (_) {
        // Best-effort, as above; a failed save must not break the
        // chain for the next choice.
      }
    }

    final inFlight = _saveChain;
    final save = inFlight == null ? persist() : inFlight.then((_) => persist());
    _saveChain = save;
    try {
      await save;
    } finally {
      if (identical(_saveChain, save)) _saveChain = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Cycles ar -> en -> id -> ar (the switcher offers all three
  /// directly; this is only a convenience for a single tap target).
  Future<void> toggle() => setLanguage(
    AppLanguage.values[(_language.index + 1) % AppLanguage.values.length],
  );
}

/// Exposes the current language/strings to the subtree. Rebuilds dependents
/// when the language changes (via ListenableBuilder in [wrap] or by
/// listening to the controller above this widget).
class AppLanguageScope extends InheritedWidget {
  const AppLanguageScope({
    super.key,
    required this.language,
    required super.child,
  });

  final AppLanguage language;

  AppStrings get strings => language.strings;

  static AppLanguageScope of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AppLanguageScope>();
    assert(scope != null, 'No AppLanguageScope found in context');
    return scope!;
  }

  static AppLanguageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLanguageScope>();

  @override
  bool updateShouldNotify(AppLanguageScope oldWidget) =>
      oldWidget.language != language;
}

extension AppStringsContext on BuildContext {
  /// Current UI strings. Falls back to Arabic when no scope is present so
  /// isolated widgets/tests render instead of crashing.
  AppStrings get strings =>
      AppLanguageScope.maybeOf(this)?.strings ?? AppStrings.ar;

  AppLanguage get language =>
      AppLanguageScope.maybeOf(this)?.language ?? AppLanguage.ar;

  String digits(Object value) => language.digits(value);
}

/// Applies the UI direction for [language]: RTL for Arabic, LTR for
/// English and Indonesian. Religious content (ayah text etc.) should still be wrapped in
/// its own explicit RTL Directionality inside this.
class LocalizedDirectionality extends StatelessWidget {
  const LocalizedDirectionality({
    super.key,
    required this.language,
    required this.child,
  });

  final AppLanguage language;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Directionality(textDirection: language.textDirection, child: child);
}

// ---------------------------------------------------------------------------
// Source-text localization for the drawer subpages, the Hijri calendar, and
// recording/analysis messages.
//
// The five main screens use the typed [AppStrings] fields above. The many
// drawer subpages instead keep their Arabic source string at the call site
// (Arabic is the source language and stays readable in code) and look the
// English rendering up in [kEnglishUi] by that exact source text — the
// gettext model. Parameterized strings use {0}, {1}, … slots via [trf].
//
// Rules:
// * Interface text only. Religious content (Quran text, adhkar, hadith,
//   tafsir, lesson bodies, surah/reciter names) is never put in this map
//   and stays in its source language, wrapped in explicit RTL where the
//   surrounding UI is English.
// * A missing English entry falls back to the Arabic source, so a new
//   string can never crash or blank the UI; test/i18n_subpages_test.dart
//   scans the subpage sources and fails if any wrapped string lacks an
//   English entry, so the fallback is a safety net, not a hiding place.
// * Server-provided Arabic (e.g. message_ar) is unknown text: it passes
//   through unchanged in English rather than being guessed at.

/// English renderings keyed by exact Arabic source text (with {0} slots
/// for parameterized strings). Filled in below; see rules above.
const Map<String, String> kEnglishUi = {
  'بحث في أقسام المجمع': 'Search the Complex sections',
  'المفضلة': 'Favorites',
  'لا أقسام مطابقة لبحثك': 'No sections match your search',
  'الصلاة القادمة': 'Next prayer',
  'أذكار اليوم': "Today's adhkar",
  'اختر السورة': 'Choose the surah',
  'الآية {0} من {1}': 'Ayah {0} of {1}',
  'جارٍ تحميل الأحاديث': 'Loading hadith',
  'جارٍ تحميل التفسير': 'Loading tafsir',
  'التفسير': 'Tafsir',
  'تصغير خط المصحف': 'Decrease mushaf font size',
  'تكبير خط المصحف': 'Increase mushaf font size',
  'يمكنك الإملاء بزر الميكروفون في لوحة مفاتيح جهازك إن وُجد؛ التطبيق نفسه لا يسجّل صوتك ولا يتعرّف عليه، لكن إملاء لوحة المفاتيح خدمة جهازك وقد يعالج الصوت خارج الجهاز بحسب إعداداتها.': 'You can dictate with the microphone button on your device keyboard if it has one; the app itself does not record or recognize your voice, but keyboard dictation is a service of your device and may process audio off-device depending on its settings.',
  'جارٍ تحميل دروس التجويد': 'Loading tajweed lessons',
  'جارٍ تحميل المسابقة': 'Loading the quiz',
  'الإجابة الصحيحة': 'The correct answer',
  'إجابتك': 'Your answer',
  'إجابتك — الإجابة الصحيحة': 'Your answer — the correct answer',
  'موضع الحكم: {0}': 'Point of the rule: {0}',
  'تقدم دروس التجويد': 'Tajweed lessons progress',
  'تقدم التمارين': 'Exercises progress',
  'تقدم المسابقة': 'Quiz progress',
  'الوقت المتبقي: {0} ثانية': 'Time left: {0} seconds',
  'مكتمل': 'Completed',
  'تظهر أول {0} نتيجة فقط؛ أضف كلمات لتضييق البحث.':
      'Showing only the first {0} results; add words to narrow the search.',
  'إزالة العلامة المرجعية': 'Remove bookmark',
  'المتطوعون والجلسات المحلية': 'Volunteers and local sessions',
  'وقت الجلسة الآن — بلا بث': 'Session time is now — no broadcast',
  'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.': 'Could not save on this device; the change shows now but may not remain after closing the app.',
  'تعذّر تحميل بيانات المتطوعين المحلية. لم تُحذف بياناتك؛ أعد المحاولة.': 'Could not load local volunteer data. Your data was not deleted; try again.',
  'العمر (إلزامي — أقل من ١٨ يعني قاصرًا)':
      'Age (required — under 18 means a minor)',
  'عمر ولي الأمر (إلزامي — يجب أن يكون بالغًا)':
      'Guardian age (required — must be an adult)',
  'موافقة التسجيل مكتملة ووقت الجلسة الآن (لا تسجيل فعلي ولا بث في هذه الطبقة).': 'Recording consent is complete and it is session time (no actual recording or broadcast in this layer).',
  ' ووقت الجلسة لم يبدأ أو انتهى':
      ' and session time has not started or has ended',
  'جدولة وحجز جلسات محلية': 'Schedule and book local sessions',
  'مواعيد وحجوزات وغرف انتظار على هذا الجهاز — لا بث بعد':
      'Times, bookings and waiting rooms on this device — no broadcast yet',
  'المايك — غير مفعّل بعد': 'Mic — not enabled yet',
  'الكاميرا — غير مفعّلة بعد': 'Camera — not enabled yet',
  'رفع اليد — غير مفعّل بعد': 'Raise hand — not enabled yet',
  'قائمة تحضيرية محلية فقط: التعليم ذاتي ولا يُحفظ ولا يعني تحققًا، ولا يُرسل طلب ولا اعتماد فعلي بعد. لا لقب بلا إثبات.': 'Local preparation checklist only: ticking is self-reported, is not saved and does not mean verification; no application is sent and there is no actual accreditation yet. No title without proof.',
  'العودة إلى ما قبل التراجع': 'Return to before the undo',
  'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة، وتُخطيت بيانات تنزيلات وصفية لعدد {2} سورة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.': 'Restore complete: {0} items restored, {1} items absent from the backup deleted, and download metadata for {2} surahs skipped. A safety copy of your pre-restore state is kept on the device for undo if needed.',
  'ملحوظة: استرجاع نسخة ما قبل الترقية الآن لا يوقف الترقية التلقائية عند فتح التطبيق التالي؛ ستُرقّى البيانات المسترجعة من جديد مع نسخة احتياطية قبلها.': 'Note: restoring the pre-upgrade copy now does not stop the automatic upgrade at the next app open; the restored data will be upgraded again, with a copy kept before it.',
  'وقت غير معروف': 'unknown time',
  'اختر ملف النسخة الاحتياطية': 'Choose the backup file',
  'سيُستبدل {0} عنصرًا، ويُضاف {1}، ويُحذف من الجهاز {2} عنصرًا غائبًا من النسخة، ويبقى {3} بلا تغيير.': '{0} items will be replaced, {1} added, {2} items absent from the backup deleted from the device, and {3} left unchanged.',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة. الأسرار والمفاتيح غير المعروفة لا تُمس.': 'Before replacing anything, a safety copy of your current data is kept on this device, and you can undo to it after the restore from this page. Secrets and unknown keys are never touched.',
  'ستعود بياناتك إلى ما كانت عليه قبل آخر استرجاع. حالتك الحالية تُحفظ نسخة أمان جديدة أولًا، فيمكنك التراجع عن هذا التراجع أيضًا.': 'Your data will return to what it was before the last restore. Your current state is first kept as a new safety copy, so you can undo this undo too.',
  'هذه نسخة تلقائية من بياناتك قبل ترقية شكلها عند تحديث التطبيق. قبل الاستبدال تُحفظ نسخة أمان من حالتك الحالية، ورقم إصدار البيانات نفسه لا يتغير.': 'This is an automatic copy of your data from before its layout was upgraded when the app updated. Before replacing anything, a safety copy of your current state is kept, and the data version number itself does not change.',
  'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب وستبقى النسخة محفوظة كما هي.': 'It contains {0} items this app version does not know; they will not be written and the copy stays saved as it is.',
  'ستُحذف نسخة الأمان المحفوظة على الجهاز نهائيًا، ولن يمكنك التراجع عن آخر استرجاع بعدها. بياناتك الحالية لا تتغير.': 'The safety copy on this device will be permanently deleted, and you will no longer be able to undo the last restore. Your current data does not change.',
  'ستُحذف النسخة التلقائية المحفوظة قبل ترقية بياناتك نهائيًا، ولن يمكنك استرجاعها بعدها. بياناتك الحالية لا تتغير.': 'The automatic copy kept before your data upgrade will be permanently deleted, and you will no longer be able to restore it. Your current data does not change.',
  'الاسترجاع اليدوي': 'Manual restore',
  'استرجع نسختك الاحتياطية أو نسخة ما قبل ترقية البيانات بمعاينة كاملة قبل أي استبدال. قبل كل استرجاع تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز وحده، فلا يضيع تقدمك إن فشل شيء أو غيّرت رأيك.': 'Restore your backup or the pre-upgrade data copy with a full preview before anything is replaced. Before every restore, a safety copy of your current data is kept on this device only, so your progress is not lost if something fails or you change your mind.',
  'اختر ملف نسخة': 'Choose a backup file',
  'النسخة المحفوظة داخل التطبيق': 'Backup saved inside the app',
  'أو الصق محتوى النسخة هنا': 'Or paste the backup contents here',
  'لصق من الحافظة': 'Paste from clipboard',
  'تحقق ومعاينة': 'Verify & preview',
  'التحقق لا يكتب أي شيء: ملف تالف أو كلمة مرور خاطئة أو نسخة من إصدار أحدث تُرفض كليًا وتبقى بياناتك كما هي.': 'Verification writes nothing: a corrupt file, a wrong password, or a backup from a newer version is rejected entirely and your data stays as it is.',
  'نسخة بتاريخ {0}.': 'Backup dated {0}.',
  'نسخة مشفّرة بكلمة مرور، تحققنا من سلامتها وفككناها بنجاح.': 'A password-encrypted backup; its integrity checked out and it was decrypted successfully.',
  'تحذير: هذه نسخة قديمة غير مشفّرة؛ أي شخص وصل إليه الملف كان يستطيع قراءته. بعد الاسترجاع أنشئ نسخة مشفّرة جديدة واحذف الملف القديم.': 'Warning: this is an old unencrypted backup; anyone who had the file could read it. After restoring, create a new encrypted backup and delete the old file.',
  'فيها بيانات وصفية لتنزيلات {0} سورة (بلا ملفات صوت) ستُستعاد معها.': 'It contains download metadata for {0} surahs (no audio files), which will be restored with it.',
  'فيها بيانات وصفية لتنزيلات {0} سورة، لكن مدير التنزيلات غير مربوط بهذه الشاشة فستُتخطى وحدها.': 'It contains download metadata for {0} surahs, but the download manager is not connected to this screen, so only that metadata will be skipped.',
  'تنبيه: بيانات هذا الجهاز من إصدار أحدث من التطبيق. الاسترجاع سيستبدلها ببيانات النسخة، ونسخة الأمان قبل الاسترجاع تحفظ الحالية للتراجع.': 'Note: this device\'s data is from a newer app version. Restoring will replace it with the backup data, and the pre-restore safety copy keeps the current data for undo.',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة.': 'Before replacing anything, a safety copy of your current data is kept on this device, and you can undo to it after the restore from this page.',
  'استرجاع هذه النسخة': 'Restore this backup',
  'إلغاء المعاينة': 'Cancel preview',
  'حُفظت قبل استرجاع يدوي': 'Kept before a manual restore',
  'حُفظت قبل استرجاع نسخة ما قبل الترقية':
      'Kept before restoring the pre-upgrade copy',
  'حُفظت قبل تراجع يدوي': 'Kept before a manual undo',
  'توجد نسخة أمان على الجهاز لكنها تالفة ولا يمكن التراجع إليها. الاسترجاع التالي سيستبدلها بنسخة أمان جديدة سليمة قبل أي استبدال.': 'There is a safety copy on this device but it is corrupt and cannot be undone to. The next restore will replace it with a new, valid safety copy before anything is replaced.',
  'لا توجد نسخة أمان بعد؛ تُحفظ تلقائيًا قبل أول استرجاع يدوي.': 'No safety copy yet; one is kept automatically before the first manual restore.',
  'نسخة أمان بتاريخ {0} فيها {1} عنصرًا. {2}.':
      'Safety copy dated {0} with {1} items. {2}.',
  'التراجع عن آخر استرجاع': 'Undo the last restore',
  'حذف نسخة الأمان': 'Delete the safety copy',
  'بياناتك على أحدث شكل يدعمه هذا التطبيق (إصدار البيانات {0}).':
      'Your data is in the newest layout this app supports (data version {0}).',
  'بياناتك على شكل أقدم (إصدار البيانات {0} من {1}) وستُرقّى تلقائيًا عند فتح التطبيق التالي، مع نسخة احتياطية قبل الترقية.': 'Your data is in an older layout (data version {0} of {1}) and will be upgraded automatically at the next app open, with a copy kept before the upgrade.',
  'لا بيانات محلية سابقة على هذا الجهاز بعد.':
      'No previous local data on this device yet.',
  'بيانات هذا الجهاز من إصدار أحدث من التطبيق (إصدار البيانات {0}، وهذا التطبيق يدعم {1}). حدّث التطبيق؛ لن نلمس بياناتك الأحدث.': 'This device\'s data is from a newer app version (data version {0}; this app supports {1}). Update the app; we will not touch your newer data.',
  'علامة إصدار البيانات على الجهاز تالفة؛ لن نلمس بياناتك حتى لا تضيع، واسترجاع نسخة ما قبل الترقية محظور.': 'The data-version marker on this device is corrupt; we will not touch your data so it is not lost, and restoring the pre-upgrade copy is blocked.',
  'توجد نسخة ما قبل ترقية على الجهاز لكنها تالفة ولا يمكن استرجاعها. بياناتك الحالية لا تتأثر بها.': 'There is a pre-upgrade copy on this device but it is corrupt and cannot be restored. Your current data is unaffected by it.',
  'لا توجد نسخة ما قبل ترقية محفوظة؛ تُحفظ تلقائيًا قبل ترقية شكل بياناتك عند تحديث التطبيق.': 'No pre-upgrade copy is saved; one is kept automatically before your data layout is upgraded when the app updates.',
  'نسخة ما قبل ترقية بتاريخ {0}، من إصدار بيانات {1} إلى {2}، فيها {3} عناصر معروفة لهذا التطبيق.': 'Pre-upgrade copy dated {0}, from data version {1} to {2}, with {3} items known to this app.',
  'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب عند الاسترجاع وستبقى النسخة محفوظة كما هي.': 'It contains {0} items this app version does not know; they will not be written on restore and the copy stays saved as it is.',
  'استرجاع نسخة ما قبل الترقية': 'Restore the pre-upgrade copy',
  'حذف نسخة ما قبل الترقية': 'Delete the pre-upgrade copy',
  'سيُستبدل': 'Will be replaced',
  'سيُضاف': 'Will be added',
  'سيُحذف من الجهاز لأنه غائب من النسخة':
      'Will be deleted from the device because it is absent from the backup',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها من صفحة الاسترجاع اليدوي.': 'Before replacing anything, a safety copy of your current data is kept on this device, and you can undo to it from the manual restore page.',
  'الاسترجاع اليدوي ونسخ الأمان والترقيات':
      'Manual restore, safety copies & upgrades',
  'تعذّرت قراءة حالة البيانات المحلية على هذا الجهاز.':
      'Could not read the local data status on this device.',
  'تعذّر التحقق من النسخة؛ لم يُغيَّر أي شيء من بياناتك.':
      'The backup could not be verified; nothing in your data was changed.',
  'الملف أكبر من أن يكون نسخة إصغاء صالحة؛ لم يُغيَّر أي شيء.':
      'The file is too large to be a valid Isghaa backup; nothing was changed.',
  'بياناتك أكبر من أن تدخل نسخة احتياطية واحدة قابلة للاسترجاع؛ لم يُنتج ملف.': 'Your data is too large to fit in a single restorable backup; no file was produced.',
  'تعذّرت قراءة الملف المختار؛ تأكد أنه ملف نسخة إصغاء نصي. لم يُغيَّر أي شيء.': 'The chosen file could not be read; make sure it is a text Isghaa backup file. Nothing was changed.',
  'لا توجد نسخة محفوظة داخل التطبيق بعد؛ أنشئ نسخة من الإعدادات واحفظها ملفًا، أو اختر ملفًا من جهازك.': 'No backup is saved inside the app yet; create one in Settings and save it as a file, or choose a file from your device.',
  'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.': 'Restore complete: {0} items restored and {1} items absent from the backup deleted. A safety copy of your pre-restore state is kept on the device for undo if needed.',
  'تعذّر الاسترجاع؛ راجع نسخة الأمان أدناه للتراجع إن لزم.': 'The restore could not be completed; check the safety copy below to undo if needed.',
  'تم التراجع: عادت {0} عناصر إلى حالتها قبل آخر استرجاع.': 'Undo complete: {0} items returned to their state before the last restore.',
  'تعذّر التراجع؛ بياناتك الحالية لم تتغير.':
      'The undo could not be completed; your current data did not change.',
  'تم استرجاع نسخة ما قبل الترقية: استُعيد {0} عنصرًا. نسخة أمان من حالتك قبل الاسترجاع محفوظة للتراجع عند الحاجة.': 'Pre-upgrade copy restored: {0} items restored. A safety copy of your pre-restore state is kept for undo if needed.',
  'حُذفت نسخة الأمان من الجهاز.':
      'The safety copy was deleted from the device.',
  'تعذّر حذف نسخة الأمان؛ ما تزال محفوظة على الجهاز.':
      'The safety copy could not be deleted; it is still on the device.',
  'حُذفت نسخة ما قبل الترقية من الجهاز.':
      'The pre-upgrade copy was deleted from the device.',
  'تعذّر حذف نسخة ما قبل الترقية؛ ما تزال محفوظة على الجهاز.':
      'The pre-upgrade copy could not be deleted; it is still on the device.',
  'تأكيد الاسترجاع': 'Confirm the restore',
  'استرجاع الآن': 'Restore now',
  'التراجع عن آخر استرجاع؟': 'Undo the last restore?',
  'تراجع الآن': 'Undo now',
  'استرجاع نسخة ما قبل الترقية؟': 'Restore the pre-upgrade copy?',
  'حذف نسخة الأمان؟': 'Delete the safety copy?',
  'حذف نسخة ما قبل الترقية؟': 'Delete the pre-upgrade copy?',
  'حذف النسخة': 'Delete the copy',
  'استرجاع من نسخة احتياطية': 'Restore from a backup',
  'معاينة قبل الاستبدال': 'Preview before replacing',
  'نسخة الأمان والتراجع': 'Safety copy & undo',
  'ترقيات البيانات ونسخة ما قبل الترقية':
      'Data upgrades & the pre-upgrade copy',
  'سيُستبدل ({0})': 'Will be replaced ({0})',
  'سيُضاف ({0})': 'Will be added ({0})',
  'سيُحذف من الجهاز لأنه غائب من النسخة ({0})': 'Will be deleted from the device because it is absent from the backup ({0})',
  'بلا تغيير ({0})': 'Unchanged ({0})',
  'تعذّر حساب المواقيت: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.': 'Prayer times could not be calculated: the coordinates are invalid. Pick a city or correct the latitude and longitude.',
  'الشمس لا تشرق أو لا تغرب اليوم في هذا المكان (نهار/ليل قطبي)، فالمواقيت المعروضة تقديرية محسوبة عند خط عرض 48°. راجع جدول أو مسجدًا محليًا لما يُعمل به عندكم.': 'The sun does not rise or does not set today at this place (polar day/night), so the times shown are estimates calculated at latitude 48°. Check a local timetable or mosque for what is followed there.',
  'بعض المواقيت تقديرية اليوم لأن الشمس لا تبلغ زاوية الفجر/العشاء أو ارتفاع العصر في خط العرض هذا (حُسبت بنسبة من الليل/منتصف النهار). راجع جدولًا محليًا عند الحاجة.': 'Some times today are estimates because the sun does not reach the Fajr/Isha angle or the Asr altitude at this latitude (calculated as a portion of the night / midday). Check a local timetable if needed.',
  'تعذّر حساب القبلة: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.': 'The qibla could not be calculated: the coordinates are invalid. Pick a city or correct the latitude and longitude.',
  'أنت عند الكعبة أو نقطة مقابلتها أو أحد القطبين، فلا اتجاه واحدًا ذا معنى هنا.': 'You are at the Kaaba, its antipode, or one of the poles, so no single direction is meaningful here.',
  'لا اتجاه قبلة واحدًا يُحسب من هذا الموضع تحديدًا؛ ابتعد قليلًا عن النقطة نفسها وسيظهر الاتجاه.': 'No single qibla direction can be calculated from this exact spot; move a little away from the point itself and the direction will appear.',
  '\nالتسجيل مطلوب — بموافقة الجميع فقط':
      '\nRecording requested — only with everyone\'s consent',
  ' (الختمة {0}{1})': ' (khatma {0}{1})',
  ' · قائمة الانتظار {0}': ' · waitlist {0}',
  ' إلى {0}': ' to {0}',
  ' والجلسة ليست جارية': ' and the session is not live',
  ' ورُقّي {0}': ' and {0} promoted',
  ' ورُقّي {0} من الانتظار': ' and {0} promoted from the waitlist',
  ' — التكرار ×{0}': ' — repetition ×{0}',
  ' — مرجع المصدر: كتاب {0}': ' — source reference: Book {0}',
  ' • أفضل نتيجة {0}/{1}': ' • best score {0}/{1}',
  ' • محفوظ {0}': ' • stored {0}',
  ' • مكتمل': ' • completed',
  '(٣٥٤ يومًا)': '(354 days)',
  '٣ ختمات': '3 khatmas',
  '{0}\n\nحروف الحكم: {1}': '{0}\n\nLetters of the rule: {1}',
  '{0}\n{1} دقائق تقريبًا • {2} تمارين{3}{4}':
      '{0}\nAbout {1} minutes • {2} exercises{3}{4}',
  '{0} ({1} نقاط للسؤال)': '{0} ({1} points per question)',
  '{0} {1} بلا ملحوظات، و': '{0} {1} with no notes, and',
  '{0} آيات': '{0} ayahs',
  '{0} آية': '{0} ayahs',
  '{0} آية — {1}': '{0} ayahs — {1}',
  '{0} أيام': '{0} days',
  '{0} إجابة صحيحة من {1} ({2}٪) — المستوى {3}':
      '{0} correct answers of {1} ({2}%) — {3} level',
  '{0} ثانية': '{0} seconds',
  '{0} ثانية في المستوى {1}، والمؤقت لتنظيم وقتك فقط؛ النقاط على الصواب لا على السرعة': '{0} seconds at the {1} level; the timer only paces you — points are for correctness, not speed',
  '{0} جلسة — {1} مراجعة': '{0} sessions — {1} reviews',
  '{0} دقيقة': '{0} minutes',
  '{0} سورة {1}': '{0} Surah {1}',
  '{0} صفحة': '{0} pages',
  '{0} عضو — ورد جماعي: {1}\nتقدم اليوم: {2} من {3} آية':
      '{0} members — group wird: {1}\nToday\'s progress: {2} of {3} ayahs',
  '{0} كلمة بلا ملحوظات': '{0} words with no notes',
  '{0} مداخل': '{0} entries',
  '{0} مدخلًا': '{0} entries',
  '{0} ملحوظة للمراجعة': '{0} notes to review',
  '{0} من {1} آية': '{0} of {1} ayahs',
  '{0} من {1} آية ({2}٪) — أتمّ الورد {3} من {4} تسجيلًا متوقعًا': '{0} of {1} ayahs ({2}%) — completed the wird {3} of {4} expected check-ins',
  '{0} من {1} آية — أتمّ الورد {2} يومًا':
      '{0} of {1} ayahs — completed the wird {2} days',
  '{0} من {1} يومًا': '{0} of {1} days',
  '{0} نتيجة، مرتبة بالصلة': '{0} results, sorted by relevance',
  '{0} نقطة': '{0} points',
  '{0} نقطة — {1} من {2} ({3})': '{0} points — {1} of {2} ({3})',
  '{0} يومًا': '{0} days',
  '{0} — {1}\n{2} · {3}\nالمقاعد المؤكدة {4}/{5}{6}{7}':
      '{0} — {1}\n{2} · {3}\nConfirmed seats {4}/{5}{6}{7}',
  '{0} — {1} حسابيًا — {2}': '{0} — {1} by calculation — {2}',
  '{0} — {1} حسابيًا{2}': '{0} — {1} by calculation{2}',
  '{0} — الحديث {1}': '{0} — Hadith {1}',
  '{0} — اليوم: {1} من {2} آية': '{0} — today: {1} of {2} ayahs',
  '{0} — حديث رقم {1}': '{0} — Hadith number {1}',
  '{0} • {1} دقائق تقريبًا{2}': '{0} • about {1} minutes{2}',
  '{0} • {1} • حزمة المصحف ~{2} تقديريًا (Opus ‏24kbps)':
      '{0} • {1} • mushaf package ~{2} estimated (Opus ‏24kbps)',
  '{0} • {1} • حجم حزمة مصحف كامل تقديري عند التفعيل':
      '{0} • {1} • Estimated full-mushaf pack size when enabled',
  '{0} • ~{1} تقديريًا{2}': '{0} • ~{1} estimated{2}',
  '{0}. {1} ({2} آية)': '{0}. {1} ({2} ayahs)',
  '{0}/{1}: {2} حفظ ومراجعة، {3} ورد':
      '{0}/{1}: {2} memorization and review, {3} wird',
  '{0}: {1} نقطة': '{0}: {1} points',
  '{0}، عليها ملحوظة: {1}': '{0}, with a note: {1}',
  '{0}٪ من أيام الخطة منجزة': '{0}% of plan days completed',
  '{0}٪ من المصحف — {1} إشارة مرجعية': '{0}% of the mushaf — {1} bookmarks',
  'آخر ٣٠ يومًا': 'Last 30 days',
  'آخر ٧ أيام': 'Last 7 days',
  'آيات': 'Ayahs',
  'آيات أنجزها من ورد اليوم ({0})': 'Ayahs completed from today\'s wird ({0})',
  'آيات الفترة (حفظ + ورد + مراجعة)':
      'Period ayahs (memorization + wird + review)',
  'آيات الورد لكل عضو في اليوم': 'Wird ayahs per member per day',
  'آيات محفوظة': 'Memorized ayahs',
  'آيات محفوظة (٠–٦٢٣٦)': 'Memorized ayahs (0–6236)',
  'آية من أي سورة؟': 'Which surah is this ayah from?',
  'أ': 'A',
  'أبناء': 'Children',
  'أتممت {0} من {1} دروس': 'You completed {0} of {1} lessons',
  'أتممت التسميع. لم يرصد هذا التحليل التجريبي ملحوظات — والحكم الحقيقي على التلاوة يكون بالعرض على شيخ متقن.': 'You completed the tasmee. This experimental analysis detected no notes — and the real judgment of recitation comes from presenting it to a qualified sheikh.',
  'أتممت التسميع، بارك الله فيك. {0}{1} {2} للمراجعة بهدوء في: {3}. كل ملحوظة خطوة نحو إتقان أجمل.': 'You completed the tasmee, may Allah bless you. {0}{1} {2} to review calmly in: {3}. Every note is a step toward more beautiful mastery.',
  'أتمّ {0} ورد اليوم.': '{0} completed today\'s wird.',
  'أحسنت! تقدّم واضح، والمراجعة القصيرة تثبّته.':
      'Well done! Clear progress, and short review consolidates it.',
  'أحسنت! قراءة جميلة': 'Well done! Beautiful reading',
  'أحسنت! نجمة جديدة لك': 'Well done! A new star for you',
  'أحسنت، أتممت التسميع ولم يرصد التحليل ملحوظات على هذه الآيات. واصل المراجعة، والعرض على شيخ متقن يزيدك إتقانًا.': 'Well done, you completed the tasmee and the analysis detected no notes on these ayahs. Keep reviewing; presenting to a qualified sheikh increases your mastery.',
  'أحكام التجويد على رواية حفص، شرح مختصر بأمثلة من المصحف وتمارين فورية. لا يغني عن التلقي على معلم متقن.': 'Tajweed rules for the Hafs riwaya: a concise explanation with mushaf examples and instant exercises. It does not replace learning from a qualified teacher.',
  'أحكام النون الساكنة': 'Rules of noon sakinah',
  'أخرى': 'Other',
  'أخفِ بعض الكلمات': 'Hide some words',
  'أدخل اسم الحلقة (حتى ٦٠ حرفًا) واسم المشرف (حتى ٤٠ حرفًا).': 'Enter the circle name (up to 60 characters) and supervisor name (up to 40 characters).',
  'أدخل اسم عضو صحيحًا (حتى ٤٠ حرفًا).':
      'Enter a valid member name (up to 40 characters).',
  'أدخل سعر جرام الذهب اليوم بعملتك بنفسك؛ التطبيق لا يجلب أسعارًا.': 'Enter today\'s gold gram price in your currency yourself; the app does not fetch prices.',
  'أدخل عدد آيات صحيحًا (٠–٦٢٣٦).': 'Enter a valid ayah count (0–6236).',
  'أدخل عدد جرامات النصاب أكبر من صفر، أو اتركه كما هو.':
      'Enter the nisab grams greater than zero, or leave it as is.',
  'أدخل عنوان النفق أولًا.': 'Enter the tunnel URL first.',
  'أدخل مبلغ المال المدّخر رقمًا صحيحًا.':
      'Enter the saved money amount as a valid number.',
  'أدخل مبلغ النصاب بعملة مالك، أكبر من صفر.':
      'Enter the nisab amount in your money\'s currency, greater than zero.',
  'أدخل مفتاح النفق (X-API-Key) أولًا.':
      'Enter the tunnel key (X-API-Key) first.',
  'أدخل مقدار آيات صحيحًا (١–٦٢٣٦) واختر يومًا واحدًا على الأقل.':
      'Enter a valid ayah amount (1–6236) and choose at least one day.',
  'أدر الهاتف {0} بمقدار {1}° حتى تتجه نحو القبلة (حسب {2}).':
      'Turn the phone {0} by {1}° until you face the qibla (per {2}).',
  'أدوات الكتم والإخراج والحظر هنا إشراف محلي للتجربة؛ الخادم لاحقًا هو من يفرض الصلاحيات فعليًا. لا مراسلة خاصة بين الشيخ والمشاركين.': 'The mute, remove, and block tools here are local supervision for the experience; the server will enforce permissions for real later. No private messaging between the sheikh and participants.',
  'إرسال الطلب غير مفعّل بعد': 'Sending applications is not enabled yet',
  'أسبوعي': 'Weekly',
  'أصبح {0} {1}ًا في الحلقة.': '{0} is now a {1} in the circle.',
  'أظهر الكلمات': 'Show the words',
  'أعد الرقم السري': 'Repeat the PIN',
  'أعلى من الفترة السابقة بـ{0}٪': 'Higher than the previous period by {0}%',
  'أفراد العائلة': 'Family members',
  'أفضل نتيجة جديدة لك على هذا الجهاز!':
      'A new best result for you on this device!',
  'أفضل نتيجة: {0} نقطة ({1} من {2} — المستوى {3})':
      'Best result: {0} points ({1} of {2} — {3} level)',
  'أقل من الفترة السابقة بـ{0}٪': 'Lower than the previous period by {0}%',
  'أكمل الآية': 'Complete the ayah',
  'أنت في رمضان {0} هـ: اليوم {1}، والمتبقي {2} حسابيًا':
      'You are in Ramadan {0} AH: day {1}, with {2} remaining by calculation',
  'أنت متجه نحو القبلة تقريبًا (حسب {0}).':
      'You are facing roughly toward the qibla (per {0}).',
  'أنجز الورد كاملًا': 'Completed the full wird',
  'أهلًا {0}': 'Hello {0}',
  'أهلًا بك': 'Welcome',
  'أوافق على تسجيل الجلسة': 'I consent to recording the session',
  'أولياء الأمور': 'Parents/guardians',
  'أيام النشاط': 'Active days',
  'أيام الورد:': 'Wird days:',
  'أُخرج من الجلسة': 'Removed from session',
  'أُخرجت من هذه الجلسة ولا يمكن إعادة الحجز فيها.':
      'You were removed from this session and cannot book it again.',
  'أُزيل «{0}» من القائمة (الملف باقٍ على جهازك).':
      'Removed “{0}” from the list (the file stays on your device).',
  'أُضيف {0} {1} من جهازك ونُسخ إلى مجلد التطبيق.':
      'Added {0} {1} from your device and copied to the app folder.',
  'أُضيف «{0}» إلى الحلقة.': 'Added “{0}” to the circle.',
  'أُضيف الملف الشخصي للشيخ «غير موثق بعد». الاعتماد تسجله اللجنة، ولا يستطيع الجدولة قبل توثيق الهوية على الأقل.': 'Sheikh profile added as “not verified yet”. Accreditation is recorded by the committee, and he cannot schedule before at least identity verification.',
  'أُغلق البلاغ محليًا بملاحظة مراجعة.':
      'The report was closed locally with a review note.',
  'أُلغيت الجلسة محليًا وأُلغي {0} حجز نشط.':
      'The session was canceled locally and {0} active bookings were canceled.',
  'أُنشئت حلقة «{0}» على هذا الجهاز.': 'Circle “{0}” created on this device.',
  'أُوقف التشغيل.': 'Playback stopped.',
  'إبدال': 'Substitution',
  'خطة الاعتماد: هوية وإجازة واختبار حي — التقديم غير مفعّل بعد': 'Planned accreditation: identity, ijaza, and a live test — applications not enabled yet',
  'إجابة صحيحة. ': 'Correct answer. ',
  'إجابة صحيحة، أحسنت! +{0} نقطة': 'Correct answer, well done! +{0} points',
  'إجابة غير صحيحة. ': 'Incorrect answer. ',
  'إجازة موثقة': 'Verified ijaza',
  'يشترط إجازة موثقة واختبارًا حيًا ناجحًا':
      'Requires a verified ijaza and a passed live test',
  'إجازة موثقة — بلا اختبار حي': 'Verified ijaza — no live test',
  'إجراءات المشارك': 'Participant actions',
  'إخراج': 'Remove',
  'إخراج من الجلسة': 'Removal from session',
  'إخفاء المفتاح': 'Hide key',
  'إدغام المتجانسين': 'Idgham of same-articulation letters',
  'إدغام المتقاربين': 'Idgham of near-articulation letters',
  'إدغام المثلين': 'Idgham of identical letters',
  'إذن الميكروفون غير ممنوح، فلم يبدأ التسجيل.':
      'Microphone permission was not granted, so recording did not start.',
  'إذن الميكروفون مرفوض نهائيًا. فعّله من إعدادات الجهاز ثم حاول مجددًا.': 'Microphone permission is permanently denied. Enable it from device settings, then try again.',
  'إزالة من القائمة (لا يحذف الملف)':
      'Remove from list (does not delete the file)',
  'إصدار التطبيق': 'App version',
  'إصدار مرقّم لمجموعة القواعد وسجل تغييرات، حتى يُعرف بأي نسخة حُسب أي ناتج.': 'A numbered version of the rules set and a changelog, so it is known by which version any result was calculated.',
  'إصدار ملف التصدير أو طريقة تشفيره غير مدعومة في هذه النسخة من التطبيق.': 'The export file version or its encryption method is not supported in this version of the app.',
  'إصغاء — نُصغي لتلاوتك': 'Isghaa — We listen to your recitation',
  'إضافة': 'Add',
  'إضافة عضو': 'Add member',
  'إضافة فرد': 'Add person',
  'إضافة ملف شخصي': 'Add profile',
  'إظهار المفتاح': 'Show key',
  'إعادة التمارين': 'Redo exercises',
  'إعادة المحاولة': 'Try again',
  'إعداد ولي الأمر': 'Parent setup',
  'إعدادات ولي الأمر': 'Parent settings',
  'إغلاق': 'Close',
  'خيارات متقدمة': 'Advanced options',
  'إغلاق البلاغ': 'Close report',
  'إغلاق البلاغ يحتاج ملاحظة مراجعة.': 'Closing a report needs a review note.',
  'إكمال آية': 'Complete the ayah',
  'إكمال ذكر': 'Complete the dhikr',
  'إكمال حديث': 'Complete the hadith',
  'الحديث من أي مجموعة؟': 'Which collection is this hadith from?',
  'معنى الآية': 'Meaning of the ayah',
  'أحاديث': 'Hadith',
  'معاني الآيات': 'Ayah meanings',
  'أكمل الحديث:': 'Complete the hadith:',
  'هذا الحديث من أي مجموعة؟': 'Which collection is this hadith from?',
  'ما معنى هذه الآية؟': 'What does this ayah mean?',
  'الحديث رقم {0} من «{1}»: «{2}»': 'Hadith {0} from “{1}”: “{2}”',
  'هذا الحديث رقم {0} من «{1}».': 'This is hadith {0} from “{1}”.',
  'معنى الآية {0} من سورة {1} في التفسير الميسر: «{2}»':
      'The meaning of ayah {0} of Surah {1} in Tafsir al-Muyassar: “{2}”',
  '{0}، الحديث {1} — {2}': '{0}, hadith {1} — {2}',
  'سورة {0}، الآية {1} — {2}': 'Surah {0}, ayah {1} — {2}',
  'تعذّر تحميل محتوى الاختبارات المحلي':
      'Could not load the local quiz content',
  'اختبر حفظك بأسئلة مولّدة من المصحف والأذكار والأحاديث والتفسير المحلية فقط، مع شرح فوري ومصدر كل سؤال.': 'Test your memorization with questions generated only from the local mushaf, adhkar, hadith, and tafsir, with instant explanation and a source for every question.',
  'إلغاء': 'Cancel',
  'إلغاء الجلسة': 'Cancel session',
  'إلغاء الحجز': 'Cancel booking',
  'إلغاء الكتم': 'Unmute',
  'إن بدأ الشهر في بلدك بعد هذا الحساب بيوم اختر «-١»، وإن بدأ قبله بيوم اختر «+١»، فينضبط العرض والعدّ معًا.': 'If the month began in your country a day after this calculation, choose “-1”; if it began a day before, choose “+1”, and both the display and countdown adjust together.',
  'إنجاز {0} اليوم': '{0}\'s progress today',
  'إنجاز الورد': 'Wird completion',
  'إنشاء الحساب غير مفعّل في هذه الشاشة التجريبية بعد':
      'Account creation is not enabled on this trial screen yet',
  'إيقاف': 'Stop',
  'إيقاف مؤقت': 'Pause',
  'ابحث في {0}…': 'Search in {0}…',
  'ابحث في السيرة والقصص والأسماء والأدعية…':
      'Search seerah, stories, names, and duas…',
  'ابحث في كل المصادر': 'Search all sources',
  'ابحث في نص الحديث…': 'Search the hadith text…',
  'ابدأ التمارين ({0})': 'Start exercises ({0})',
  'ابدأ المسابقة': 'Start competition',
  'ابدأ وضع الأطفال': 'Start kids mode',
  'ابن ١': 'Son 1',
  'ابن/ابنة': 'Son/daughter',
  'ابنة ١': 'Daughter 1',
  'اتجاه أعلى الهاتف يدويًا (إن عرفته من بوصلة أخرى): {0}°': 'Phone top direction manually (if you know it from another compass): {0}°',
  'اتجاه القبلة: {0}° ({1})': 'Qibla direction: {0}° ({1})',
  'اتخاذ إجراء': 'Take action',
  'اتُّخذ إجراء': 'Action taken',
  'احجز محليًا': 'Book locally',
  'احسب التقدير (٢٫٥٪)': 'Calculate estimate (2.5%)',
  'اختبار الاتصال': 'Test connection',
  'اختبار تلاوة حي ناجح': 'Passed live recitation test',
  'اختبار حي': 'Live test',
  'اختبارات حدود ومدخلات ناقصة/متناقضة ترفض الحساب بدل تخمين نتيجة.': 'Boundary and missing/contradictory input tests that refuse calculation instead of guessing a result.',
  'اختبر حفظك بأسئلة مولّدة من المصحف والأذكار المحلية فقط، مع شرح فوري ومصدر كل سؤال.': 'Test your memorization with questions generated only from the local mushaf and adhkar, with instant explanation and a source for every question.',
  'اختر سورة قصيرة': 'Choose a short surah',
  'اختر ملفات صوت من جهازك': 'Choose audio files from your device',
  'اختر ملفًا للتشغيل': 'Choose a file to play',
  'اختيار الوقت': 'Choose time',
  'ارفع يدك': 'Raise your hand',
  'استئناف': 'Resume',
  'استماع بالبث — بعد التحقق': 'Streaming — after verification',
  'استمع بالبث دون أن يمتلئ هاتفك، أو نزّل مصحف شيخ كاملًا (~{0} تقديريًا) للاستخدام دون اتصال، سورةً سورة قابلة للاستئناف والحذف والتثبيت.': 'Stream without filling your phone, or download a sheikh\'s full mushaf (~{0} estimated) for offline use, surah by surah, resumable, deletable, and pinnable.',
  'استيراد': 'Import',
  'استيراد العائلة': 'Import family',
  'استيراد ملف عائلة': 'Import family file',
  'اسم الحلقة': 'Circle name',
  'اسم العضو': 'Member name',
  'اسم العضو غير صالح.': 'Invalid member name.',
  'اسم المشارك': 'Participant name',
  'اسم المشرف': 'Supervisor name',
  'اسم شيخ متطوع جديد': 'New volunteer sheikh name',
  'اسم مستعار (اختياري)': 'Nickname (optional)',
  'اسم ولي الأمر الحاضر': 'Present parent\'s name',
  'اعتماد مرجعية شرعية واضحة: مذهب أو قول معتمد، أو عرض الخلاف بصدق عند وجوده.': 'Adopting a clear scholarly reference: a school or adopted opinion, or honestly presenting disagreement where it exists.',
  'اعتماد مسحوب': 'Accreditation withdrawn',
  'اعتماد هذا الشيخ مسحوب.': 'This sheikh\'s accreditation is withdrawn.',
  'افتح الكاميرا': 'Open camera',
  'افتح المايك': 'Open mic',
  'اكتمل التحليل': 'Analysis complete',
  'اكتمل التحليل.': 'Analysis complete.',
  'اكتمل التسجيل.': 'Recording complete.',
  'تعذّر إيقاف التسجيل: {0}. ما زال الميكروفون يسجّل؛ حاول الإيقاف مجددًا أو ألغِ التسجيل.': 'Could not stop recording: {0}. The microphone is still recording; try stopping again or cancel the recording.',
  'تعذّر إيقاف التسجيل مؤقتًا: {0}. ما زال الميكروفون يسجّل؛ يمكنك إيقافه وحفظه أو إلغاءه.': 'Could not pause the recording: {0}. The microphone is still recording; you can stop and save it or cancel it.',
  'تعذّر إلغاء التسجيل: {0}. ما زال التسجيل قائمًا؛ حاول الإلغاء مجددًا أو أوقفه لحفظه.': 'Could not cancel the recording: {0}. The recording is still active; try canceling again or stop it to save it.',
  'اكتمل التسجيل وحُفظ على جهازك، لكنه أطول من حد التحليل (٣ دقائق)؛ قسّم التسميع لمقاطع أقصر عند الوقفات لتحليله.': 'Recording complete and saved on your device, but it is longer than the analysis limit (3 minutes); split the recitation into shorter clips at pauses to analyze it.',
  'أُوقف التسجيل مؤقتًا. اضغط استئناف للمتابعة من حيث توقفت.':
      'Recording paused. Tap Resume to continue from where you stopped.',
  'استُؤنف التسجيل…': 'Recording resumed…',
  'أُلغي التسجيل وحُذف ما سُجّل منه.':
      'Recording canceled and what was recorded was deleted.',
  'أُلغي التسجيل، لكن تعذّر حذف ملفه من الجهاز؛ احذفه من زر حذف الملف المتبقي.': 'Recording canceled, but its file could not be deleted from the device; delete it with the leftover-file delete button.',
  'حذف الملف المتبقي': 'Delete leftover file',
  'إلغاء التسجيل': 'Cancel recording',
  'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق). ما سُجّل قبلها محفوظ على جهازك؛ يمكنك تشغيله أو تحليله أو تسجيل جديد.': 'Recording stopped because of an interruption (a call or leaving the app). What was recorded before it is saved on your device; you can play it, analyze it, or record again.',
  'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق)، ولم يكتمل حفظه. سجّل مجددًا.': 'Recording stopped because of an interruption (a call or leaving the app), and it could not be saved completely. Please record again.',
  'توقّف التسجيل بسبب مقاطعة، وما سُجّل قبلها قصير جدًا أو تالف فلا يصلح للتحليل. سجّل مجددًا.': 'Recording stopped because of an interruption, and what was recorded before it is too short or damaged, so it cannot be analyzed. Please record again.',
  'توقّف تشغيل تسجيلك بسبب مقاطعة. التسجيل نفسه محفوظ على جهازك.': 'Playback of your recording stopped because of an interruption. The recording itself is saved on your device.',
  'تعذّر إيقاف التسجيل مؤقتًا: {0}': 'Could not pause the recording: {0}',
  'تعذّر استئناف التسجيل: {0}. ما سُجّل قبل الإيقاف ما زال محفوظًا؛ أوقف التسجيل لحفظه أو ألغِه.': 'Could not resume the recording: {0}. What was recorded before the pause is still saved; stop the recording to keep it, or cancel it.',
  'تعذّر إلغاء التسجيل: {0}': 'Could not cancel the recording: {0}',
  'ملف الصوت فارغ فلا يوجد ما يُحلَّل. سجّل مجددًا.': 'The audio file is empty, so there is nothing to analyze. Please record again.',
  'ملف الصوت تالف أو غير مكتمل فلا يصلح للتحليل. سجّل مجددًا؛ إعادة المحاولة بالملف نفسه لن تنجح.': 'The audio file is damaged or incomplete, so it cannot be analyzed. Please record again; retrying with the same file will not work.',
  'ملف الصوت قصير جدًا (أقل من ثانية) فلا يصلح للتحليل. سجّل مجددًا واقرأ بهدوء.': 'The audio file is too short (less than one second), so it cannot be analyzed. Please record again and read calmly.',
  'الآية {0}': 'Ayah {0}',
  'الآية {0} — كلمة «{1}»': 'Ayah {0} — word “{1}”',
  'السورة {0}، الآية {1}': 'Surah {0}, ayah {1}',
  'السورة {0}، الآية {1} — كلمة «{2}»': 'Surah {0}, ayah {1} — word “{2}”',
  'الآية التالية': 'Next ayah',
  'الآية السابقة': 'Previous ayah',
  'الأبناء': 'Children',
  'الأحاديث': 'Hadith',
  'الأحد': 'Sunday',
  'الأذكار': 'Adhkar',
  'الأذكار من مجموعة «حصن المسلم» لسعيد بن علي بن وهف القحطاني، عبر مجموعة بيانات OpenDua إصدار v0.0.5 من Ihsan Labs في Human Development Fund، نُزّلت من الـAPI الرسمي.\nالموقع: https://opendua.org\nصفحة المطوّرين والـAPI: https://opendua.org/developers\nالترخيص: CC BY 4.0 على النص التحريري والبيانات الوصفية وبنية مجموعة البيانات (https://opendua.org/licence/data وhttps://creativecommons.org/licenses/by/4.0/). وOpenDua لا تدّعي ملكية النصوص الدينية نفسها (قرآن/حديث/دعاء)، وتطلب نسبة المجموعة إلى حصن المسلم وإيراد نص الإسناد التالي مع أي إعادة استخدام. لم تُستخدم التسجيلات الصوتية ولا الترجمة الإنجليزية ولا النقحرة من المصدر.': 'Adhkar from the “Hisnul Muslim” collection by Sa\'id ibn Ali ibn Wahf al-Qahtani, via the OpenDua dataset version v0.0.5 from Ihsan Labs at the Human Development Fund, downloaded from the official API.\nWebsite: https://opendua.org\nDevelopers and API page: https://opendua.org/developers\nLicense: CC BY 4.0 on the editorial text, metadata, and dataset structure (https://opendua.org/licence/data and https://creativecommons.org/licenses/by/4.0/). OpenDua does not claim ownership of the religious texts themselves (Quran/hadith/dua), and asks that the collection be attributed to Hisnul Muslim and the following attribution text be included with any reuse. The audio recordings, English translation, and transliteration from the source were not used.',
  'الأربعاء': 'Wednesday',
  'الأربعون النووية والأربعون القدسية من مشروع fawazahmed0/hadith-api بترخيص The Unlicense (ملكية عامة)، منقولتان حرفيًا بإسنادهما كما نشرهما المصدر، والإسناد محفوظ أمانة علمية. المصدر: https://github.com/fawazahmed0/hadith-api (الفرع 1، طبعتا ara-nawawi وara-qudsi). يلزم مراجعة شرعية قبل الإطلاق.': 'The Forty Nawawi and Forty Qudsi hadiths from the fawazahmed0/hadith-api project under The Unlicense (public domain), reproduced verbatim with their chains of narration as published by the source; the isnad is preserved as a scholarly trust. Source: https://github.com/fawazahmed0/hadith-api (branch 1, editions ara-nawawi and ara-qudsi). A scholarly review is required before launch.',
  'الأرقام المدخلة خارج النطاق القابل للحساب؛ راجعها.':
      'The entered numbers are outside the computable range; check them.',
  'عند التفعيل: الأطفال والنساء للموثقين كاملًا فقط، وأي تزوير أو مخالفة يعني سحب الاعتماد والتحقيق.': 'When enabled: children and women only for the fully verified, and any forgery or violation means withdrawal of accreditation and investigation.',
  'الأعضاء وإنجاز اليوم': 'Members and today\'s progress',
  'الإجازة والسند': 'Ijaza and sanad',
  'الإحصاءات والتقارير': 'Statistics and reports',
  'الإخفاء الحقيقي': 'Ikhfa haqiqi',
  'الإخفاء الشفوي': 'Ikhfa shafawi',
  'الإدخال اليدوي': 'Manual input',
  'الإدغام الشفوي': 'Idgham shafawi',
  'الإدغام بغنة': 'Idgham with ghunnah',
  'الإدغام بغير غنة': 'Idgham without ghunnah',
  'الإشراف لشيخ الجلسة أو المشرف فقط.':
      'Supervision is for the session sheikh or supervisor only.',
  'الإظهار الحلقي': 'Izhar halqi',
  'الإظهار الشفوي': 'Izhar shafawi',
  'الإظهار المطلق': 'Izhar mutlaq',
  'الإقلاب': 'Iqlab',
  'الإنجليزية: English Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع مكتب الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.22. الإندونيسية: Indonesian Translation - Ministry of Religious Affairs، صادرة عن وزارة الشؤون الدينية الإندونيسية ومطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.0.1. التركية: Turkish Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.4. الأردية: Urdu Translation - Muhammad Junagarhi، ترجمة محمد إبراهيم جوناگڑھی مطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.1.3. البنغالية: Bengali Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.1.4. الفرنسية: French Translation - Rachid Maach، ترجمة Rashid Ma’ash كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.3. الإسبانية: Spanish Translation - Isa Garcia، ترجمة Muhammad Isa Garcia كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.2. الصينية: Chinese Translation - Muhammad Suleiman، ترجمة Muhammad Makeen بمراجعة Muhammad Sulaiman وخبراء لغة آخرين كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.8. اليابانية: Japanese Translation - Saeed Sato، ترجمة Saeed Sato مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.13. الروسية: Russian Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.1. البرتغالية: Portuguese Translation - Helmi Nasr، ترجمة Dr. Helmi Nasr مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.4.1. كلها منقولة حرفيًا بحواشيها بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، وتُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. نصوص الترجمات تبقى بشروط مصدرها ولا تنتقل إلى AGPL.': 'English: English Translation - Rowwad Translation Center, translated by the Rowwad Translation Center team in cooperation with the Rabwah Dawah Office, the Islamic Content in Languages Service Association, and IslamHouse.com, via QuranEnc.com version 1.0.22. Indonesian: Indonesian Translation - Ministry of Religious Affairs, issued by the Indonesian Ministry of Religious Affairs and developed under the supervision of the Rowwad Translation Center, via QuranEnc.com version 1.0.1. Turkish: Turkish Translation - Rowwad Translation Center, translated by the Rowwad Translation Center team in cooperation with the Rabwah Dawah Association, the Islamic Content Service Association in Languages, and IslamHouse.com, via QuranEnc.com version 1.0.4. Urdu: Urdu Translation - Muhammad Junagarhi, translated by Muhammad Ibrahim Junagarhi and developed under the supervision of the Rowwad Translation Center, via QuranEnc.com version 1.1.3. Bengali: Bengali Translation - Rowwad Translation Center, translated by the Rowwad Translation Center team in cooperation with the Dawah Association in Rabwah, the Islamic Content Service Association in Languages, and IslamHouse.com, via QuranEnc.com version 1.1.4. French: French Translation - Rachid Maach, translated by Rashid Ma’ash as in the source page description, via QuranEnc.com version 1.0.3. Spanish: Spanish Translation - Isa Garcia, translated by Muhammad Isa Garcia as in the source page description, via QuranEnc.com version 1.0.2. Chinese: Chinese Translation - Muhammad Suleiman, translated by Muhammad Makeen and reviewed by Muhammad Sulaiman and other language experts as in the source page description, via QuranEnc.com version 1.0.8. Japanese: Japanese Translation - Saeed Sato, translated by Saeed Sato and developed under the supervision of the Rowwad Translation Center as in the source page description, via QuranEnc.com version 1.0.13. Russian: Russian Translation - Rowwad Translation Center, translated by the Rowwad Translation Center team in cooperation with the Rabwah Dawah Association, the Islamic Content Service Association in Languages, and IslamHouse.com as in the source page description, via QuranEnc.com version 1.0.1. Portuguese: Portuguese Translation - Helmi Nasr, translated by Dr. Helmi Nasr and developed under the supervision of the Rowwad Translation Center as in the source page description, via QuranEnc.com version 1.4.1. All are reproduced verbatim with their footnotes, without modification, with attribution of the publisher and source and mention of the version, per QuranEnc\'s terms, and updated to the latest version before each app release. The translation texts remain under their source\'s terms and do not transfer to AGPL.',
  'الابتداء': 'Ibtida (starting)',
  'الاثنين': 'Monday',
  'الاختبارات': 'Quizzes',
  'الاسم': 'Name',
  'الافتراضي {0} جرامًا وهو الشائع، ولك تغييره أو مراجعة عالم.': 'The default is {0} grams, which is the common view, and you may change it or consult a scholar.',
  'الافتراضي الرفض، ورفض واحد يمنع التسجيل كله.':
      'The default is refusal, and one refusal prevents all recording.',
  'الانتظار {0}': 'Waitlist {0}',
  'روابط البث والتنزيل غير مفعّلة بعد: تُفعَّل فقط بعد التحقق من مصادر تسجيلات القراء وتراخيص البث والتنزيل. الأحجام المعروضة تقديرية لما بعد التفعيل (Opus ‏24kbps).': 'Streaming and download links are not enabled yet: they will be enabled only after verifying the reciter recording sources and streaming/download licenses. The sizes shown are estimates for after activation (Opus 24kbps).',
  'البحث الموحّد': 'Unified search',
  'البدء: {0}': 'Start: {0}',
  'البلاغ الآن قيد المراجعة محليًا.': 'The report is now under review locally.',
  'البلاغ غير موجود.': 'Report not found.',
  'البلاغ يُحفظ على هذا الجهاز فقط ولا يصل أي جهة بعد.': 'The report is stored on this device only and does not reach any party yet.',
  'البلاغات محفوظة على هذا الجهاز فقط ولا تصل أي جهة بعد؛ حالات المراجعة هنا لتنظيمها حتى يصل الخادم.': 'Reports are stored on this device only and do not reach any party yet; the review states here organize them until the server arrives.',
  'التالي': 'Next',
  'التالي: جدول الورد': 'Next: wird schedule',
  'التجويد': 'Tajweed',
  'التسجيل غير مؤهل: {0} مشارك مؤكد لم يوافق بعد{1}.': 'Recording is not eligible: {0} confirmed participants have not consented yet{1}.',
  'التسجيل غير مطلوب لهذه الجلسة.':
      'Recording was not requested for this session.',
  'التسجيل لا يبدأ إلا بموافقة واضحة. للمشرف كتم أو إخراج أو حظر أي مسيء، والقاصرون بحضور ولي الأمر فقط.': 'Recording only starts with clear consent. The supervisor can mute, remove, or block any abuser, and minors attend only with a parent present.',
  'التسجيل مؤهل: موافقة الجميع موجودة والجلسة جارية (لا تسجيل فعلي في هذه الطبقة).': 'Recording is eligible: everyone\'s consent is present and the session is live (no actual recording in this layer).',
  'التصحيح بالذكاء الاصطناعي متاح حاليًا لرواية حفص فقط، حتى لا يُحسب اختلاف رواية صحيح خطأً.': 'AI correction is currently available for the Hafs riwaya only, so a correct riwaya difference is never counted as an error.',
  'التطبيق مجاني بالكامل للمستخدم، بلا إعلانات وبلا اشتراكات. خط المصحف والتسجيلات والنموذج لكلٍّ منها شروط مصدرها وتُوثَّق منفصلة في صفحة المصادر. والشعار الحالي مؤقت وقابل للاستبدال.': 'The app is completely free for the user, with no ads and no subscriptions. The mushaf font, recordings, and model each have their own source terms, documented separately on the Sources page. The current logo is temporary and replaceable.',
  'التفخيم والترقيق': 'Tafkhim and tarqiq',
  'التفسير الميسر': 'Tafsir al-Muyassar',
  'التفسير الميسر — الجزء {0} — ': 'Tafsir al-Muyassar — Juz {0} — ',
  'التفسير الميسر — سورة {0} آية {1}':
      'Tafsir al-Muyassar — Surah {0}, ayah {1}',
  'التفسير الميسر، الناشر مجمع الملك فهد لطباعة المصحف الشريف، عبر QuranEnc.com إصدار 1.0.1، منقول حرفيًا بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، ويُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. المصدر: https://quranenc.com/ar/browse/arabic_moyassar (المفتاح arabic_moyassar). نص التفسير يبقى بشروط مصدره ولا ينتقل إلى AGPL.': 'Tafsir al-Muyassar, published by the King Fahd Glorious Quran Printing Complex, via QuranEnc.com version 1.0.1, reproduced verbatim without modification, with attribution of the publisher and source and mention of the version, per QuranEnc\'s terms, and updated to the latest version before each app release. Source: https://quranenc.com/ar/browse/arabic_moyassar (key arabic_moyassar). The tafsir text remains under its source\'s terms and does not transfer to AGPL.',
  'التقويم الهجري': 'Hijri calendar',
  'التمرين التالي': 'Next exercise',
  'الثلاثاء': 'Tuesday',
  'الجدول': 'Schedule',
  'الجزء {0} — ': 'Juz {0} — ',
  'الجلسات وغرف الانتظار': 'Sessions and waiting rooms',
  'الجلسة غير موجودة.': 'Session not found.',
  'الجمعة': 'Friday',
  'الجمهور': 'Audience',
  'الحجب: وجود وارث قد يحجب غيره كليًا أو ينقص نصيبه، ويتغير الحكم بتغير التركيبة كلها.': 'Blocking: the presence of an heir may fully block another or reduce their share, and the ruling changes with the whole composition.',
  'الحجز غير موجود.': 'Booking not found.',
  'الحديث': 'Hadith',
  'الحروف: {0}': 'Letters: {0}',
  'الحساب اختياري للمزامنة، والتطبيق كامل من غيره.':
      'An account is optional for sync, and the app is complete without it.',
  'الحساب محلي على الجهاز باتجاه الدائرة العظمى إلى الكعبة، والدرجة من الشمال الحقيقي باتجاه عقارب الساعة. حساسات الهواتف تقيس الشمال المغناطيسي وقد تتأثر بالمعدن والمغناطيس القريب، فابعد الهاتف عنهما وعايِر البوصلة عند الحاجة.': 'Calculation is local on the device using the great-circle direction to the Kaaba, with degrees clockwise from true north. Phone sensors measure magnetic north and can be affected by nearby metal and magnets, so keep the phone away from them and calibrate the compass when needed.',
  'الحساب والعائلة': 'Account & family',
  'الحلقات محلية على هذا الجهاز فقط حاليًا: بلا حسابات ولا دعوات ولا مزامنة بين الأجهزة، والمشرف يسجّل إنجاز كل عضو يدويًا هنا.': 'Circles are local to this device only for now: no accounts, invitations, or sync between devices, and the supervisor records each member\'s progress manually here.',
  'الحلقة ممتلئة.': 'The circle is full.',
  'بلغت الحد الأقصى للحلقات على هذا الجهاز؛ احذف حلقة لا تحتاجها ثم أعد المحاولة.': 'You have reached the maximum number of circles on this device; delete a circle you no longer need and try again.',
  'الخروج برقم ولي الأمر': 'Exit with parent PIN',
  'الخروج من وضع الأطفال': 'Exit kids mode',
  'الخميس': 'Thursday',
  'الدخول للبث — ينتظر خادم WebRTC': 'Join stream — awaiting WebRTC server',
  'الدرجة': 'Grade',
  'الدرجة ({0})': 'Grade ({0})',
  'الدرس المناسب: {0}': 'Suitable lesson: {0}',
  'الدور': 'Role',
  'الرقم السري لولي الأمر': 'Parent PIN',
  'الرقم السري من ٤ إلى ٨ أرقام.': 'The PIN is 4 to 8 digits.',
  'الرقم غير صحيح، حاول مجددًا.': 'Wrong PIN, try again.',
  'الرقمان غير متطابقين.': 'The two PINs do not match.',
  'الروايات — قراءة يدوية': 'Riwayat — manual reading',
  'الزكاة التقديرية (٢٫٥٪ من {0}{1}): {2}{3}':
      'Estimated zakat (2.5% of {0}{1}): {2}{3}',
  'الزكاة والميراث': 'Zakat & inheritance',
  'السؤال التالي': 'Next question',
  'السابق': 'Previous',
  'السبت': 'Saturday',
  'السرعة': 'Speed',
  'موضع التشغيل': 'Playback position',
  'اتجاه أعلى الهاتف يدويًا': 'Manual phone heading',
  'السعة القصوى للمقاعد': 'Maximum seat capacity',
  'السور (غير مفعّلة بعد)': 'Surahs (not enabled yet)',
  'السورة التالية': 'Next surah',
  'السورة السابقة': 'Previous surah',
  'الشيخ': 'Sheikh',
  'مكان الشيخ (قيد البناء)': 'Sheikh\'s place (in development)',
  'الشيخ غير موجود.': 'Sheikh not found.',
  'غرفة تجريبية محلية: لا بث مباشر ولا شيخ متصل بعد؛ وعند التفعيل تكون المشاركة بإذن وإشراف.': 'Local trial room: no live broadcast and no sheikh connected yet; when enabled, participation will be by permission and supervision.',
  'الشيوخ وشارات الاعتماد': 'Sheikhs and accreditation badges',
  'الصق نص ملف التصدير وأدخل كلمة مروره. يُتحقق من سلامة الملف أولًا؛ كلمة خاطئة أو ملف معدَّل يُرفض كليًا.': 'Paste the export file text and enter its password. The file\'s integrity is checked first; a wrong password or a modified file is rejected entirely.',
  'الصوت والخصوصية': 'Audio and privacy',
  'العائلة': 'Family',
  'العلق': 'Al-\'Alaq',
  'العمر (اختياري — أقل من ١٨ يعني قاصرًا)':
      'Age (optional — under 18 means a minor)',
  'العمر (اختياري)': 'Age (optional)',
  'العمر التقريبي (اختياري)': 'Approximate age (optional)',
  'العمر من ٣ إلى ١٧ أو فارغ.': 'Age from 3 to 17, or empty.',
  'العمر يجب أن يكون رقمًا.': 'Age must be a number.',
  'العملة (اختياري، للعرض فقط)': 'Currency (optional, for display only)',
  'العنوان بلا مضيف صالح.': 'The URL has no valid host.',
  'العنوان يجب أن يبدأ بـ https:// حتى لا يسافر صوتك ومفتاحك بنص صريح.': 'The URL must start with https:// so your audio and key do not travel in plain text.',
  'العنوان يجب أن يكون عنوان النفق الأساسي فقط، بلا إضافات بعد ؟ أو #.': 'The URL must be only the base tunnel URL, with no additions after ? or #.',
  'العنوان يحتوي شرطة مائلة عكسية؛ انسخه كما هو من جلسة Kaggle.':
      'The URL contains a backslash; copy it as-is from the Kaggle session.',
  'العنوان يحتوي مسافات؛ انسخه كما هو من جلسة Kaggle.':
      'The URL contains spaces; copy it as-is from the Kaggle session.',
  'العول والردّ: قد تزيد السهام عن التركة أو تنقص عنها، ولكل حالة معالجة مقررة.': 'Awl and radd: shares may exceed the estate or fall short of it, and each case has its prescribed treatment.',
  'الغنة': 'Ghunnah',
  'الفاتحة': 'Al-Fatiha',
  'القاصر يحتاج ولي أمر حاضرًا وموافقًا باسمه.':
      'A minor needs a parent present and consenting by name.',
  'القاهرة (افتراضيًا حتى يُربط الموقع)':
      'Cairo (default until location is linked)',
  'القبلة': 'Qibla',
  'القرآن الكريم': 'The Noble Quran',
  'القسم': 'Section',
  'الكاميرا مفتوحة': 'Camera is open',
  'الكل': 'All',
  'الكل ({0})': 'All ({0})',
  'الكلمات المسطّرة بخط مموّج عليها ملحوظة للمراجعة في القائمة أسفل.': 'Words underlined with a wavy line have a note to review in the list below.',
  'المال النقدي المدّخر': 'Saved cash money',
  'المال لا يكون سالبًا؛ راجع المبلغ المدخل.':
      'Money cannot be negative; check the entered amount.',
  'المال: {0}{1} — النصاب المضبوط: {2}{3}': 'Money: {0}{1} — set nisab: {2}{3}',
  'المايك مفتوح': 'Mic is open',
  'المتطوعون واللايف': 'Volunteers and live',
  'المجموعة': 'Collection',
  'المحفوظ إجمالًا': 'Total memorized',
  'المحفوظ على الجهاز الآن: {0} — سقف الكاش {1} يسري على غير المثبّت فقط، والمثبّت لا يُحذف تلقائيًا.': 'Stored on the device now: {0} — the cache cap {1} applies only to unpinned items, and pinned items are never deleted automatically.',
  'المد الطبيعي': 'Natural madd',
  'المد العارض للسكون': 'Madd \'arid lil-sukun',
  'المد اللازم': 'Madd lazim',
  'المد المتصل': 'Madd muttasil',
  'المد المنفصل': 'Madd munfasil',
  'المدة بالدقائق (١٠–١٨٠)': 'Duration in minutes (10–180)',
  'المدثر': 'Al-Muddaththir',
  'المرجع': 'Reference',
  'المسابقات': 'Competitions',
  'المسابقات والاختبارات': 'Competitions & quizzes',
  'المسافة التقريبية إلى الكعبة: {0} كم':
      'Approximate distance to the Kaaba: {0} km',
  'المستوى': 'Level',
  'المشارك قاصر': 'Participant is a minor',
  'المشاركون المؤكدون': 'Confirmed participants',
  'المشرف الوحيد لا يُحذف؛ احذف الحلقة كلها بدلًا من ذلك.':
      'The sole supervisor cannot be deleted; delete the whole circle instead.',
  'المشغل المحلي': 'Local player',
  'المصحف منزّل كاملًا': 'Full mushaf downloaded',
  'المصدر: {0}': 'Source: {0}',
  'المعرفة': 'Knowledge',
  'المعلم والمتطوعون': 'Teacher & volunteers',
  'المعنى كما ورد في المصدر': 'Meaning as given in the source',
  'المقاعد {0}/{1}': 'Seats {0}/{1}',
  'المقاعد ممتلئة: {0} في قائمة الانتظار رقم {1}.':
      'Seats are full: {0} is waitlist number {1}.',
  'الملفات المختارة موجودة في القائمة أصلًا.':
      'The selected files are already in the list.',
  'المناسبة القادمة: {0}': 'Next occasion: {0}',
  'الموضوعات': 'Topics',
  'الميراث علم دقيق متشابك: أصحاب فروض مقدّرة، وعصبات يأخذون الباقي، وترتيب بينهم.': 'Inheritance is a precise, intertwined science: fixed-share heirs, residuaries who take the remainder, and an ordering among them.',
  'الميراث: لماذا لا توجد حاسبة؟': 'Inheritance: why is there no calculator?',
  'النتيجة': 'Score',
  'النصاب: كيف تريد ضبطه؟': 'Nisab: how do you want to set it?',
  'النفق حي: النموذج {0} على {1} ({2}). هذا نفق مؤقت يموت بانتهاء جلسة Kaggle. تنبيه: اختبار الصحة لا يتحقق من المفتاح؛ خطأ المفتاح يظهر عند أول تحليل (401).': 'Tunnel is live: model {0} on {1} ({2}). This is a temporary tunnel that dies when the Kaggle session ends. Note: the health check does not verify the key; a wrong key shows up at the first analysis (401).',
  'النقاط': 'Points',
  'النقد المدّخر فقط؛ لا تضف بضائع تجارة أو ديونًا هنا.':
      'Saved cash only; do not add trade goods or debts here.',
  'النوع': 'Type',
  'الهوية الرسمية': 'Official identity',
  'الوقف': 'Waqf (stopping)',
  'اليوم {0} من {1} في {2}، والسنة {3} هـ {4} حسابيًا':
      'Day {0} of {1} in {2}, and the year {3} AH {4} by calculation',
  'اليوم {0}: من صفحة {1} إلى {2}{3}': 'Day {0}: from page {1} to {2}{3}',
  'اليوم ليس من أيام الورد المجدولة لهذه الحلقة.':
      'Today is not one of this circle\'s scheduled wird days.',
  'انتحال صفة شيخ': 'Impersonating a sheikh',
  'انتقال حالة البلاغ غير مسموح.':
      'This report state transition is not allowed.',
  'انتهت هذه الجلسة.': 'This session has ended.',
  'انتهى التشغيل': 'Playback finished',
  'انتهى الوقت. الصواب: {0}': 'Time is up. Correct: {0}',
  'انتهى تشغيل «{0}».': 'Finished playing “{0}”.',
  'ب': 'B',
  'بالغون': 'Adults',
  'غرفة البث (قيد البناء)': 'Broadcast room (in development)',
  'بث وتنزيل تلاوات القراء غير مفعّلين بعد: يُفعَّلان بعد التحقق من مصادر التسجيلات وتراخيصها قبل الإطلاق.': 'Streaming and downloading reciter recitations are not enabled yet: they will be enabled after verifying the recording sources and licenses before launch.',
  'بحث': 'Search',
  'بحث واحد محلي في {0} مدخلًا، بلا شبكة. التشكيل وصور الألف والياء والتاء المربوطة لا تهم، ويفهم صيغ الكلمة (تعريف وجمع وضمائر)، وإن أخطأت حرفًا اقترح الأقرب موسومًا تقريبيًا.': 'One local search across {0} entries, with no network. Diacritics and the forms of alif, ya, and ta marbuta do not matter; it understands word forms (definite article, plurals, pronouns), and if you mistype a letter it suggests the closest match, marked approximate.',
  'بدء المراجعة': 'Start review',
  'بداية طيبة! راجع ما فاتك وستتحسن النتيجة سريعًا.': 'A good start! Review what you missed and the result will improve quickly.',
  'بداية كلمة': 'Word start',
  'بسعر الذهب': 'By gold price',
  'بلا تصحيح': 'No correction',
  'بلاغ إساءة': 'Abuse report',
  'بلاغ عن {0}': 'Report about {0}',
  'بلاغات الإساءة المحلية': 'Local abuse reports',
  'بلغ مالك النصاب الذي ضبطتَه في هذا التقدير البسيط وحده؛ وهذا ليس حكمًا بوجوب الزكاة عليك.': 'Your money reached the nisab you set in this simple estimate alone; this is not a ruling that zakat is due from you.',
  'بلغت حد التحليل المسموح مؤقتًا. حاول لاحقًا.':
      'You have temporarily reached the allowed analysis limit. Try later.',
  'به تخرج من وضع الأطفال وتعدّل الإعدادات.':
      'With it you exit kids mode and edit settings.',
  'بيان حدود الوصية والديون وترتيب الحقوق قبل القسمة داخل الواجهة نفسها.': 'Stating the limits of the will and debts and the ordering of rights before division inside the interface itself.',
  'بيانات تجريبية للمعاينة': 'Experimental preview data',
  'بيانات تجريبية للمعاينة فقط — ليست تصحيحًا لتلاوتك، وسيظهر تقريرك الحقيقي هنا بعد التحليل.': 'Experimental preview data only — not a correction of your recitation; your real report will appear here after analysis.',
  'بيانات غير صالحة، راجع المدخلات.': 'Invalid data; check the inputs.',
  'تأخير ١٠ ثوانٍ': 'Back 10 seconds',
  'تأكيد': 'Confirm',
  'تأكيد كلمة المرور': 'Confirm password',
  'تثبيت ضد الحذف التلقائي': 'Pin against automatic deletion',
  'تجاوزت حصتك اليومية، فدخل طلبك طابورًا متدرجًا بأولوية أقل بدل رفضه؛ سيُحلَّل عند توفر سعة.': 'You exceeded your daily quota, so your request entered a graduated queue at lower priority instead of being rejected; it will be analyzed when capacity is available.',
  'تجريبي': 'Experimental',
  'تجويد · مثال مخطط غير متاح بعد':
      'Tajweed · planned example, not available yet',

  'تحتاج انتباهًا': 'Needs attention',
  'تحديث': 'Refresh',
  'تحديث التقدم': 'Update progress',
  'تحرش أو إساءة لفظية': 'Harassment or verbal abuse',
  'تحقق من الاسم (١–٤٠ حرفًا) والعمر (١–١٢٠).':
      'Check the name (1–40 characters) and age (1–120).',
  'تحقق هوية، خصوصًا لتعليم الأطفال والنساء':
      'Identity verification, especially for teaching children and women',
  'تذكير: تقدير مساعد لا فتوى؛ تحقق من حولان الحول وأنواع مالك الأخرى، وراجع عالمًا موثوقًا.': 'Reminder: an assisting estimate, not a fatwa; verify the passing of the hawl and your other asset types, and consult a trusted scholar.',
  'تراجع': 'Back',
  'تقدم الأعضاء آخر ٧ أيام': 'Member progress, last 7 days',
  'ترتيب السورة': 'Surah order',
  'ترجمة المعاني — {0}': 'Meaning translation — {0}',
  'تسجيل إنجاز جزئي': 'Record partial progress',
  'تسجيل تلاوة': 'Recitation recording',
  'تسجيلي': 'My recording',
  'تشغيل': 'Play',
  'تشكيل': 'Diacritics',
  'تصحيح التلاوة بنموذج Quran Muaalem الكبير على الخادم. الذكاء الاصطناعي مساعد قد يخطئ، وليس بديلًا عن شيخ أو معلم متقن مجاز؛ فاعرض تلاوتك على معلم مجاز للإجازة والضبط النهائي.': 'Recitation correction uses the large Quran Muaalem model on the server. AI is an aid that can make mistakes, not a substitute for a qualified, certified sheikh or teacher; present your recitation to a certified teacher for ijaza and final precision.',
  'تصحيح الرؤية المحلية': 'Local sighting correction',
  'تصدير': 'Export',
  'تصدير العائلة': 'Export family',
  'تصدير تقرير PDF للعائلة أو المعلم':
      'Export a PDF report for family or teacher',
  'تصدير تقرير تقدم PDF': 'Export progress report PDF',
  'سيُنشأ ملف PDF عربي على جهازك فقط من بياناتك المحلية (المحفوظ والورد والمراجعة في {0})، ولن يُرفع إلى أي خادم. بعد قراءة تنبيه الخصوصية اختر بنفسك: حفظه عبر نظام التشغيل، أو فتح ورقة مشاركة النظام لإرساله للعائلة أو المعلم. لا يُرسل شيء قبل أن تختار وجهة في ورقة المشاركة.': 'An Arabic PDF will be created on your device only from your local data (memorization, wird and review for {0}), and nothing will be uploaded to a server. After reading the privacy notice, choose yourself: save it through the operating system, or open the system share sheet to send it to family or teacher. Nothing is sent before you pick a destination in the share sheet.',
  'تنبيه خصوصية: ملف PDF غير مشفَّر، ومن يصله يستطيع قراءة كل ما فيه. راجع محتواه وتأكد من المستلم قبل إرساله، خصوصًا إن تضمن بيانات طفل.': 'Privacy notice: the PDF file is not encrypted, and anyone who receives it can read everything in it. Review its contents and confirm the recipient before sending it, especially if it includes a child\'s data.',
  'لا أبناء مسجلين في قسم العائلة، فلن يتضمن التقرير أسماء أو بيانات عائلة.': 'No children are registered in the family section, so the report will not include family names or data.',
  'تضمين أسماء الأبناء وتقدمهم من قسم العائلة':
      'Include children\'s names and progress from the family section',
  'مغلق افتراضيًا. عند فتحه يظهر اسم كل ابن ومحفوظه وورده ونقاطه كما أُدخلت، بلا عمره.': 'Off by default. When on, each child\'s name, memorized ayahs, wird and points appear as entered, without their age.',
  'إنشاء وحفظ PDF': 'Create and save PDF',
  'أُلغي الحفظ، ولم يُحفظ أي ملف.': 'Saving was canceled; no file was saved.',
  'حُفظ تقرير PDF في: {0}': 'PDF report saved to: {0}',
  'تعذّر إنشاء ملف PDF أو حفظه. لم يُرسل شيء إلى أي مكان.':
      'The PDF could not be created or saved. Nothing was sent anywhere.',
  'إنشاء ومشاركة PDF': 'Create and share PDF',
  'تقرير تقدم الحفظ والمراجعة — إصغاء':
      'Memorization and review progress report — Isghaa',
  'اخترت وجهة مشاركة لتقرير PDF. تأكد من إتمام الإرسال في التطبيق الذي اخترته.': 'You picked a share destination for the PDF report. Make sure sending completes in the app you chose.',
  'فُتحت ورقة المشاركة، لكن النظام لم يؤكد ما اخترته. إن اخترت وجهة فتأكد من إتمام الإرسال في تطبيقها.': 'The share sheet opened, but the system did not confirm your choice. If you picked a destination, make sure sending completes in its app.',
  'أُلغيت المشاركة، ولم يُرسل التقرير إلى أي مكان. يمكنك المحاولة مجددًا أو حفظ PDF بدلًا من ذلك.': 'Sharing was canceled and the report was not sent anywhere. You can try again or save the PDF instead.',
  'تعذّر إنشاء ملف PDF. لم يُرسل شيء إلى أي مكان.':
      'The PDF could not be created. Nothing was sent anywhere.',
  'تعذّرت مشاركة ملف PDF من التطبيق. يمكنك حفظه بدلًا من ذلك وإرساله بنفسك.': 'The PDF could not be shared from the app. You can save it instead and send it yourself.',
  'تصدير محمي بكلمة مرور': 'Password-protected export',
  'تطبيق مجاني بالكامل لحفظ القرآن وتصحيح التلاوة بالذكاء الاصطناعي، بلا إعلانات وبلا اشتراكات وبلا حسابات إجبارية. التقدم يُخزَّن على جهاز المستخدم.': 'A fully free app for memorizing the Quran and AI recitation correction, with no ads, no subscriptions, and no mandatory accounts. Progress is stored on the user\'s device.',
  'تعديل الفرد': 'Edit person',
  'تعديل جدول الورد': 'Edit wird schedule',
  'تعديل فرد': 'Edit person',
  'تعذّر إيقاف التسجيل: {0}': 'Could not stop recording: {0}',
  'تعذّر الإيقاف المؤقت. ({0})': 'Could not pause. ({0})',
  'تعذّر الاتصال بخادم التحليل. تحقق من اتصالك بالإنترنت وحاول مجددًا؛ تسجيلك محفوظ على جهازك ولم يُرفع.': 'Could not connect to the analysis server. Check your internet connection and try again; your recording is saved on your device and was not uploaded.',
  'تعذّر الاستئناف. ({0})': 'Could not resume. ({0})',
  'تعذّر التشغيل': 'Could not play',
  'تعذّر التقديم/التأخير. ({0})': 'Could not seek. ({0})',
  'تعذّر بدء التسجيل: {0}': 'Could not start recording: {0}',
  'تعذّر تشغيل «{0}». قد يكون الملف تالفًا أو بترميز لا يدعمه جهازك. ({1})': 'Could not play “{0}”. The file may be corrupted or in a codec your device does not support. ({1})',
  'تعذّر تشغيل التسجيل: {0}': 'Could not play the recording: {0}',
  'تعذّر تغيير سرعة التشغيل. ({0})': 'Could not change playback speed. ({0})',
  'تعذّر حذف التسجيل: {0}': 'Could not delete the recording: {0}',
  'تعذّر عرض نص الآية من بيانات المصحف المحلية.':
      'Could not display the ayah text from the local mushaf data.',
  'تعذّر فتح منتقي الملفات. ({0})': 'Could not open the file picker. ({0})',
  'تعذّر قراءة مجلدات الصوت المحلية. ({0})':
      'Could not read the local audio folders. ({0})',
  'تعذّر نسخ {0} {1} فتُرك.': 'Could not copy {0} {1}, so it was skipped.',
  'تعذّر إنشاء الحلقة: راجع الأسماء والمقدار.':
      'Could not create the circle: check the names and amount.',
  'تعذّر اختبار الاتصال بالنفق؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.': 'Could not test the tunnel connection; check the URL and that the Kaggle session is still running.',
  'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.':
      'Could not save on this device; try again.',
  'تعذّر بناء عميل النفق من العنوان المدخل.':
      'Could not build the tunnel client from the entered URL.',
  'تعذّر تحميل الترجمة من الجهاز.':
      'Could not load the translation from the device.',
  'تعذّر تحميل التفسير': 'Could not load tafsir',
  'تعذّر تحميل المصحف والأذكار المحلية':
      'Could not load the local mushaf and adhkar',
  'تعذّر تحميل بيانات الأحاديث المحلية.':
      'Could not load the local hadith data.',
  'تعذّر تحميل بيانات المعرفة المحلية.':
      'Could not load the local knowledge data.',
  'تعذّر تحميل دروس التجويد': 'Could not load tajweed lessons',
  'تعذّر تحميل مصادر البحث المحلية': 'Could not load local search sources',
  'تعذّر تحميل نص الرواية من الجهاز.':
      'Could not load the riwaya text from the device.',
  'تعذّر تحميل: {0} — البحث يعمل ببقية المصادر':
      'Could not load: {0} — search works with the remaining sources',
  'تعذّر توليد أسئلة الآن، حاول مرة أخرى':
      'Could not generate questions now; try again',
  'تعذّر حفظ ملف التصدير على الجهاز.':
      'Could not save the export file on the device.',
  'تعذّر طلب إذن الإشعارات: {0}':
      'Could not request notification permission: {0}',
  'تعذّر مسح الإعدادات من هذا الجهاز؛ حاول مجددًا.':
      'Could not clear the settings from this device; try again.',
  'تعذّرت إعادة جدولة الإشعارات: {0}':
      'Could not reschedule notifications: {0}',
  'تعذّرت جدولة الإشعارات بالإعدادات الجديدة: {0}':
      'Could not schedule notifications with the new settings: {0}',
  'تعذّرت قراءة الإعدادات المحفوظة على هذا الجهاز؛ أدخلها من جديد.':
      'Could not read the settings saved on this device; enter them again.',
  'تعقيده الشرعي باختصار:': 'Its legal complexity in brief:',
  'تغطية معتمدة للحجب والعول والردّ وذوي الأرحام والجد مع الإخوة والحالات الخاصة.': 'Approved coverage of blocking, awl, radd, distant kindred, the grandfather with siblings, and special cases.',
  'تغيير الإعدادات': 'Change settings',
  'تفاصيل البلاغ (١٠ أحرف على الأقل)':
      'Report details (at least 10 characters)',
  'تفسير الآية {0} من السورة {1}': 'Tafsir of ayah {0} of surah {1}',
  'تفسير سورة {0} — الآية {1}': 'Tafsir of Surah {0} — ayah {1}',
  'تفسير سورة رقم {0} — الآية {1}': 'Tafsir of surah number {0} — ayah {1}',
  'تفصيل الفترات الجزئية': 'Sub-period breakdown',
  'تقدم {0}': '{0}\'s progress',
  'تقدم الحلقة آخر ٧ أيام': 'Circle progress, last 7 days',
  'تقدم الحلقة اليوم': 'Circle progress today',
  'تقدمك محفوظ على جهازك. أنشئ حسابًا فقط إن أردت مزامنة بين أجهزتك ومتابعة عائلتك.': 'Your progress is saved on your device. Create an account only if you want sync between your devices and family follow-up.',
  'تقديم متطوع': 'Volunteer application',
  'تقديم ١٠ ثوانٍ': 'Forward 10 seconds',
  'تقرير {0}': '{0} report',
  'تلاوة وتسميع وتصحيح أمام لجنة':
      'Recitation, tasmee, and correction before a committee',
  'تم الاستيراد واستبدال البيانات الحالية.':
      'Imported and replaced the current data.',
  'تم الاستيراد والدمج: أُضيف {0}، وحُدّث {1}.':
      'Imported and merged: {0} added, {1} updated.',
  'الدمج يتجاوز حد أفراد العائلة على هذا الجهاز، فلم يُستورد شيء. احذف أفرادًا لا تحتاجهم أو استبدل البيانات بدل الدمج.': 'Merging would exceed the family-member limit on this device, so nothing was imported. Remove members you do not need, or replace instead of merging.',
  'تم التحقق من المصدر والإذن (انظر قائمة تحقق التراخيص)':
      'Source and permission verified (see the license checklist)',
  'تم الحفظ في: {0}': 'Saved to: {0}',
  'تم تحديث تقدم «{0}».': 'Updated “{0}”\'s progress.',
  'تم حذف «{0}».': 'Deleted “{0}”.',
  'تم حفظ التعديل.': 'Edit saved.',
  'تمارين الدرس': 'Lesson exercises',
  'تمت إضافة الفرد.': 'Person added.',
  'تمرين {0} من {1}': 'Exercise {0} of {1}',
  'تنبيه الذكاء الاصطناعي': 'AI notice',
  'تنبيه صريح أن الناتج إرشادي وأن قسمة تركة حقيقية تُعرض على عالم/جهة مختصة.': 'An explicit notice that the output is guidance and that division of a real estate should be presented to a scholar/competent authority.',
  'تنبيه قبل الحساب': 'Notice before calculating',
  'تنبيه: التصحيح بالذكاء الاصطناعي مساعد للمراجعة والتدرب، وليس بديلًا عن شيخ متقن تُعرض عليه التلاوة ويُتلقى عنه القرآن. قد يخطئ النموذج، فلا تعتمد عليه وحده في الحكم على قراءتك.': 'Note: AI correction is an aid for review and practice, not a substitute for a qualified sheikh to whom recitation is presented and from whom the Quran is received. The model can err, so do not rely on it alone to judge your reading.',
  'تنبيه: هذا تقويم حسابي مدني يعمل على الجهاز بلا إنترنت، للتنظيم والتخطيط. قد يفرق يومًا عن تقويم أم القرى وعن رؤية الهلال في بلدك، وبدايات رمضان وشوال وذي الحجة تثبت بالرؤية وإعلان الجهة المختصة، لا بهذا الحساب. واليوم الهجري شرعًا يبدأ بالمغرب، بينما يبدّل هذا العرض المدني التاريخ عند منتصف الليل.': 'Note: this is a civil calculated calendar that works on the device without internet, for organization and planning. It may differ by a day from the Umm al-Qura calendar and from the crescent sighting in your country, and the starts of Ramadan, Shawwal, and Dhu al-Hijjah are established by sighting and the competent authority\'s announcement, not by this calculation. The Hijri day legally begins at Maghrib, while this civil display changes the date at midnight.',
  'تنزيل الآن': 'Download now',
  'تنزيل السورة': 'Download surah',
  'تنزيل المصحف كاملًا (~{0})': 'Download full mushaf (~{0})',
  'تنزيل المصحف كاملًا يثبّت سوره فلا يحذفها سقف الكاش تلقائيًا. التنزيل المنفرد غير مثبّت حتى تثبّته بنفسك.': 'Downloading the full mushaf pins its surahs so the cache cap does not delete them automatically. An individual download is unpinned until you pin it yourself.',
  'تنزيل كبير — يُفضّل Wi-Fi': 'Large download — Wi-Fi preferred',
  'تنفيذ': 'Execute',
  'توثيق مصدر كل قاعدة (آية/حديث/إجماع/قول فقهي) وربطها بحالتها في المحرك.': 'Documenting the source of every rule (ayah/hadith/consensus/juristic opinion) and linking it to its case in the engine.',
  'توزيع مقترح على أيام رمضان من صفحات المصحف المدني (٦٠٤ صفحات)؛ اختر ٢٩ احتياطًا إن ثبت الشهر تسعة وعشرين بالرؤية.': 'A suggested distribution over the days of Ramadan from the Madinah mushaf pages (604 pages); choose 29 as a precaution in case the month is confirmed as twenty-nine days by sighting.',
  'توزيع مقترح على ما تبقى من رمضان شاملًا اليوم ({0} حسابيًا) من صفحات المصحف المدني (٦٠٤ صفحات).': 'A suggested distribution over what remains of Ramadan including today ({0} by calculation), from the Madinah mushaf pages (604 pages).',
  'ثبت: {0}': 'Verified: {0}',
  'ج': 'C',
  'جارية الآن': 'Live now',
  'جارٍ التسجيل…': 'Recording…',
  'جارٍ التشغيل': 'Playing',
  'جارٍ التنزيل': 'Downloading',
  'جارٍ التنزيل… منزّلة {0} من ١١٤ سورة':
      'Downloading… downloaded {0} of 114 surahs',
  'جارٍ تجهيز «{0}»…': 'Preparing “{0}”…',
  'جارٍ تجهيز الملف…': 'Preparing the file…',
  'جارٍ تجهيز فهرس البحث…': 'Preparing the search index…',
  'يُبنى مرة واحدة على جهازك من المصادر المحلية، ويمكنك كتابة ما تبحث عنه الآن وستظهر النتائج فور جهوزيته.': 'It is built once on your device from the local sources. You can type what you are looking for now and results will appear as soon as it is ready.',
  'جارٍ تحليل تلاوتك': 'Analyzing your recitation',
  'جارٍ تحليل تلاوتك…': 'Analyzing your recitation…',
  'جارٍ تحميل بيانات المعرفة': 'Loading knowledge data',
  'جارٍ تشغيل «{0}».': 'Playing “{0}”.',
  'جارٍ تشغيل تسجيلك…': 'Playing your recording…',
  'جارٍ رفع تسجيلك للتحليل…': 'Uploading your recording for analysis…',
  'جدول الأيام ({0})': 'Day schedule ({0})',
  'جدول الورد الجماعي': 'Group wird schedule',
  'جدول الورد الجماعي: {0}': 'Group wird schedule: {0}',
  'جدولة جلسة': 'Schedule a session',
  'جدولة محليًا': 'Schedule locally',
  'جدولة وحجز وإشراف على هذا الجهاز فقط. لا بث صوت أو فيديو بعد — الدخول الفعلي ينتظر خادم بث WebRTC، والبلاغات والحظر محليان ولا يُرسلان لأي جهة بعد.': 'Scheduling, booking, and supervision on this device only. No audio or video streaming yet — actual entry awaits a WebRTC streaming server, and reports and blocks are local and not sent to any party yet.',
  'جديد': 'New',
  'جرامات النصاب (قابلة للضبط)': 'Nisab grams (adjustable)',
  'جزء بداية السورة': 'Juz where the surah starts',
  'جعله عضوًا': 'Make member',
  'جعله مشرفًا': 'Make supervisor',
  'جلسات القاصرين والنساء للموثقين بالكامل فقط.':
      'Sessions for minors and women are for the fully verified only.',
  'جلسات محدودة مشرفة قبل الاعتماد الكامل':
      'Limited supervised sessions before full accreditation',
  'جلسات ومراجعات الفترة': 'Period sessions and reviews',
  'اختبار': 'Quiz',
  'اختبارات الفترة': 'Period quizzes',
  '{0} اختبارًا — {1} من {2} سؤالًا صحيحًا':
      '{0} quizzes — {1} of {2} questions correct',
  'أذكار الفترة': 'Period adhkar',
  '{0} تكرارًا — {1} فئة مكتملة': '{0} repetitions — {1} completed categories',
  'جلسة تسميع': 'Tasmee session',
  'جلسة جديدة بنفس الإعدادات': 'New session with same settings',
  'جنوب': 'South',
  'جنوب شرق': 'Southeast',
  'جنوب غرب': 'Southwest',
  'جهات أو شيوخ معروفون يعرفونك': 'Known bodies or sheikhs who know you',
  'جُدولت «{0}» محليًا. لا بث فعلي حتى يصل خادم WebRTC.': 'Scheduled “{0}” locally. No actual streaming until the WebRTC server arrives.',
  'حاسبة زكاة المال (تقدير بسيط)': 'Cash zakat calculator (simple estimate)',
  'حافظ': 'Hafiz',
  'حالات خاصة وخلافية: الجد مع الإخوة، وذوو الأرحام، والحمل، والمفقود، وغيرها مما اختلف فيه الفقهاء.': 'Special and disputed cases: the grandfather with siblings, distant kindred, the fetus, the missing person, and others jurists differed over.',
  'حالة غير معروفة': 'Unknown status',
  'حاول مرة أخرى': 'Try again',
  'حجز مقعد': 'Book a seat',
  'حجز ملغي': 'Canceled booking',
  'حجم التسجيل خارج الحد المسموح للرفع.':
      'The recording size is outside the allowed upload limit.',
  'حدث خطأ غير متوقع.': 'An unexpected error occurred.',
  'حدث خطأ في خادم التحليل ({0}).':
      'An error occurred in the analysis server ({0}).',
  'حدود البيانات: الآيات المحفوظة إجمالًا بلا تواريخ في الحفظ المحلي، فالسلسلة الزمنية تأتي من خطة الحفظ وسجل النشاط وسجل نتائج الاختبارات. المحفوظ السابق لإنشاء خطة الحفظ يظهر كله في يوم إنشائها، وجلسات التسميع والأذكار تُحسب من أول تسجيل لها على هذا الجهاز. كل شيء يُحسب على جهازك فقط.': 'Data limits: total memorized ayahs have no dates in local storage, so the time series comes from the memorization plan, activity log, and quiz results history. Memorization from before the plan was created all appears on its creation day, and tasmee sessions and adhkar count from their first recording on this device. Everything is calculated on your device only.',
  'حدود هذه الحاسبة': 'Limits of this calculator',
  'حديث رقم {0} {1} {2}': 'Hadith number {0} {1} {2}',
  'حذف': 'Delete',
  'حذف الحلقة': 'Delete circle',
  'حذف الحلقة؟': 'Delete circle?',
  'حذف العضو': 'Delete member',
  'حذف العضو؟': 'Delete member?',
  'حذف الفرد': 'Delete person',
  'حذف الكل': 'Delete all',
  'حذف الملف الشخصي': 'Delete profile',
  'حذف فرد؟': 'Delete person?',
  'حذف كل المنزّل؟': 'Delete all downloads?',
  'حذف من الجهاز': 'Delete from device',
  'حرف أو كلمة': 'Letter or word',
  'حساب بالكسور الدقيقة (أعداد نسبية) لا بالأعداد العشرية، حتى لا تضيع فروق صغيرة.': 'Calculation with exact fractions (rational numbers), not decimals, so small differences are not lost.',
  'حسابات الأطفال يديرها ولي الأمر، بلا محادثات مفتوحة وبلا إعلانات، ومع حذف كامل للبيانات بطلب ولي الأمر.': 'Children\'s accounts are managed by the parent, with no open chats and no ads, and full data deletion at the parent\'s request.',
  'حساس البوصلة': 'Compass sensor',
  'حظر محلي': 'Local block',
  'حفص عن عاصم': 'Hafs from Asim',
  'حفظ': 'Save',
  'حفظ {0} — ورد {1} — مراجعة {2} آية ({3} مرة) — {4} جلسة — {5} اختبارًا — {6} تكرار ذكر': 'Memorization {0} — wird {1} — review {2} ayahs ({3} times) — {4} sessions — {5} quizzes — {6} dhikr repetitions',
  'حفظ البلاغ محليًا': 'Save report locally',
  'حفظ جديد': 'New memorization',
  'حفظ جديد + مراجعة (آيات)': 'New memorization + review (ayahs)',
  'حفظ جديد في الفترة': 'New memorization in period',
  'حفظ جماعي وتشجيع متبادل': 'Group memorization and mutual encouragement',
  'حفظ على هذا الجهاز': 'Save on this device',
  'حفظ ومراجعة · مثال مخطط غير متاح بعد':
      'Memorization and review · planned example, not available yet',
  'مثال مخطط — لا بيانات حقيقية بعد': 'Planned example — no real data yet',

  'حكم تجويد': 'Tajweed rule',
  'حلقات الحفظ': 'Memorization circles',
  'غرفة تسميع (قيد البناء)': 'Tasmee room (in development)',
  'حلقة جديدة': 'New circle',
  'حلقة حفظ جديدة': 'New memorization circle',
  'حول / المصادر': 'About / Sources',
  'حُجز مقعد مؤكد لـ{0} محليًا.':
      'A confirmed seat was booked for {0} locally.',
  'حُدّث جدول الورد الجماعي.': 'Group wird schedule updated.',
  'حُذف {0} من الحلقة.': 'Deleted {0} from the circle.',
  'حُذفت الحلقة.': 'Circle deleted.',
  'أُلغي حجز {0}{1}.': 'Booking for {0} canceled{1}.',
  'حُذف التسجيل.': 'Recording deleted.',
  'حُفظ البلاغ محليًا بحالة «جديد».':
      'The report was saved locally with “New” status.',
  'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن النفق حي.': 'The URL and key were saved on this device only. Test the connection to make sure the tunnel is live.',
  'ختمة واحدة': 'One khatma',
  'ختمتان': 'Two khatmas',
  'خدمة التحليل غير مضبوطة في هذه النسخة بعد. تسجيلك محفوظ على جهازك ولم يُرفع لأي مكان.': 'The analysis service is not configured in this version yet. Your recording is saved on your device and was not uploaded anywhere.',
  'خطأ واحد في سهم وارث يظلم بقية الورثة؛ لذلك لا نقدّم حاسبة ميراث غير مراجعة.': 'One error in an heir\'s share wrongs the rest of the heirs; therefore we do not present an unreviewed inheritance calculator.',
  'خطة الورد (الختمة)': 'Wird plan (khatma)',
  'خيار للمطوّر لاختبار النموذج الحقيقي قبل وجود خادم إنتاجي، وليس جزءًا من الاستخدام العادي للتطبيق المجاني. الصق العنوان والمفتاح من جلسة Kaggle الحالية؛ يُحفظان على هذا الجهاز فقط (بلا تشفير إضافي)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا النفق. التحليل لحفص فقط.': 'A developer option to test the real model before a production server exists; it is not part of normal use of the free app. Paste the URL and key from the current Kaggle session; they are saved on this device only (without extra encryption), sent only to this URL, and die when the session ends. After saving, the “Analyze my recitation” button in tasmee uses this tunnel. Analysis is for Hafs only.',
  'خيارات العضو': 'Member options',
  'د': 'D',
  'درس {0} — قسم {1} — ': 'Lesson {0} — section {1} — ',
  'درس تجويد — مستوى {0} — ': 'Tajweed lesson — {0} level — ',
  'درس محلي': 'Local lesson',
  'درس: {0}': 'Lesson: {0}',
  'دروس التجويد': 'Tajweed lessons',
  'قيد البناء: لا دروس منشورة بعد': 'In development: no lessons published yet',
  'دروس مسجلة': 'Recorded lessons',
  'دمج مع الحالي (بدل الاستبدال)': 'Merge with current (instead of replacing)',
  'راجع الاسم أو العمر (العمر من ٣ إلى ١٧).':
      'Check the name or age (age from 3 to 17).',
  'راجع الحقول المظللة قبل الحفظ.':
      'Check the highlighted fields before saving.',
  'راجع خاصة: {0}': 'Review especially: {0}',
  'راجع هذا الموضع بهدوء، واستمع إلى قراءة متقنة ثم أعد التسميع.': 'Review this spot calmly, listen to a precise recitation, then redo the tasmee.',
  'راجعها واحدة واحدة بهدوء؛ هذه ملحوظات مساعدة من التحليل قد تصيب وقد تخطئ، وليست حكمًا نهائيًا على تلاوتك.': 'Review them one by one, calmly; these are assisting notes from the analysis that may be right or wrong, not a final judgment on your recitation.',
  'رجوع للسور': 'Back to surahs',
  'رد النفق لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.': 'The tunnel responded but is not ready yet. Wait for the model to finish loading in the Kaggle session, then test again.',
  'رد خادم التحليل أكبر من الحد المسموح.':
      'The analysis server response is larger than the allowed limit.',
  'رد غير مفهوم من خادم التحليل.':
      'Unparseable response from the analysis server.',
  'رسم أعمدة النشاط. {0}': 'Activity bar chart. {0}',
  'رفض النفق المفتاح (401). تأكد أنك نسخت مفتاح جلسة Kaggle الحالية نفسها؛ كل جلسة جديدة لها عنوان ومفتاح جديدان.': 'The tunnel rejected the key (401). Make sure you copied the key of the current Kaggle session itself; every new session has a new URL and key.',
  'رفض بعد المراجعة': 'Dismiss after review',
  'رقم الحديث': 'Hadith number',
  'رقم السورة بين ١ و١١٤': 'Surah number between 1 and 114',
  'رقم سري جديد (اتركه فارغًا للإبقاء)': 'New PIN (leave empty to keep)',
  'رقم سري لولي الأمر (٤–٨ أرقام)': 'Parent PIN (4–8 digits)',
  'رمضان {0} هـ {1} ({2} حسابيًا)':
      'Ramadan {0} AH is {1} ({2} by calculation)',
  'زيادة': 'Addition',
  'سؤال {0} من {1}': 'Question {0} of {1}',
  'سؤال تجريبي · {0}': 'Sample question · {0}',
  'سبب الإجراء (يُسجل محليًا)': 'Reason for action (recorded locally)',
  'ستنزّل نحو {0} لتلاوة {1}. يُفضّل الاتصال بـWi-Fi حتى لا تُستهلك باقة البيانات. يمكنك الإيقاف والاستئناف في أي وقت، والسور المنزّلة تبقى محفوظة.': 'You will download about {0} for {1}\'s recitation. Wi-Fi is preferred so your data plan is not consumed. You can pause and resume anytime, and downloaded surahs stay saved.',
  'ستُحذف «{0}» وأعضاؤها وتسجيلاتها من هذا الجهاز.':
      '“{0}”, its members, and its records will be deleted from this device.',
  'تسجيل الدروس للشيوخ المعتمدين — غير مفعّل بعد':
      'Lesson recording for accredited sheikhs — not enabled yet',
  'سعر الجرام أو الجرامات خارج النطاق القابل للحساب؛ راجعهما.':
      'The gram price or grams are outside the computable range; check them.',
  'سعر الذهب والنصاب تدخلهما أنت محليًا؛ التطبيق لا يجلب أسعارًا ولا يخزّن مدخلاتك.': 'You enter the gold price and nisab locally yourself; the app does not fetch prices and does not store your inputs.',
  'سعر اليوم من مصدر تثق به': 'Today\'s price from a source you trust',
  'سعر جرام الذهب بعملتك (تدخله أنت)':
      'Gold gram price in your currency (you enter it)',
  'سلامة قاصر': 'Minor safety',
  'سلسلة حالية: {0} يومًا متتاليًا': 'Current streak: {0} days in a row',
  'يشترط سندًا موثقًا وخبرة إقراء مثبتة':
      'Requires a verified sanad and proven iqra experience',
  'سهل': 'Easy',
  'سور': 'Surahs',
  'سورة {0}': 'Surah {0}',
  'سورة {0} ({1} آية)': 'Surah {0} ({1} ayahs)',
  'سورة {0} — {1} — ': 'Surah {0} — {1} — ',
  'سورة {0} — الآية {1}': 'Surah {0} — ayah {1}',
  'سورة رقم {0} — {1} — ': 'Surah number {0} — {1} — ',
  'سيرة': 'Seerah',
  'سيُحذف {0} وتسجيلات إنجازه من الحلقة.':
      '{0} and their progress records will be deleted from the circle.',
  'سيُحذف «{0}» وتقدمه من هذا الجهاز نهائيًا.':
      '“{0}” and their progress will be permanently deleted from this device.',
  'سيُحذف ما نُزّل من تلاوة {0} من الجهاز ({1})، بما فيه المثبّت. يمكنك التنزيل مجددًا لاحقًا.': 'What was downloaded of {0}\'s recitation will be deleted from the device ({1}), including pinned items. You can download again later.',
  'سُجّل إنجاز {0}: {1} آية اليوم.':
      'Recorded {0}\'s progress: {1} ayahs today.',
  'سُحب الاعتماد{0}': 'Accreditation withdrawn{0}',
  'مستويات مخططة وشروطها: لا اعتماد فعلي ولا شارات ممنوحة بعد.': 'Planned levels and their conditions: no actual accreditation and no badges granted yet.',
  'شرح تعليمي مختصر من إعداد التطبيق مستند إلى المقدمة الجزرية لابن الجزري وتحفة الأطفال للجمزوري، وهما متنان من الملك العام، وأمثلة الآيات من نص المصحف المحلي. الشرح والتمارين من عمل التطبيق بترخيص AGPL، وأمثلة الآيات من نص Tanzil العثماني بترخيص CC BY 3.0 مع الإسناد. لا يغني عن التلقي على معلم.': 'A concise educational explanation prepared by the app, based on Ibn al-Jazari\'s Muqaddimah al-Jazariyyah and al-Jamzuri\'s Tuhfat al-Atfal, both public-domain poems, with ayah examples from the local mushaf text. The explanation and exercises are the app\'s own work under AGPL, and the ayah examples come from the Tanzil Uthmani text under CC BY 3.0 with attribution. It does not replace learning from a teacher.',
  'شرح قابل للتتبع لكل سهم: لماذا أخذ هذا الوارث هذا النصيب، وبأي قاعدة.': 'A traceable explanation for every share: why this heir took this portion, and by which rule.',
  'شرق': 'East',
  'شمال': 'North',
  'شمال شرق': 'Northeast',
  'شمال غرب': 'Northwest',
  'شهري': 'Monthly',
  'شيخ غير معروف': 'Unknown sheikh',
  'شيخ مقرئ': 'Reciting sheikh',
  'شيخ موثق بالكامل': 'Fully verified sheikh',
  'قيد البناء: لا بث مباشر ولا شيخ متصل بعد':
      'In development: no live broadcast and no sheikh connected yet',
  'صحّح العنوان أولًا ثم اختبر الاتصال.':
      'Fix the URL first, then test the connection.',
  'صعب': 'Hard',
  'صفات الحروف': 'Letter characteristics',
  'صفحة المصحف {0}': 'Mushaf page {0}',
  'طال انتظار نتيجة التحليل (آخر حالة: {0}). يمكنك إعادة المتابعة لاحقًا بنفس رقم الطلب.': 'Waiting for the analysis result took too long (last status: {0}). You can resume later with the same job ID.',
  'طلب تحليل غير صالح.': 'Invalid analysis request.',
  'طلب تسجيل الجلسة': 'Request session recording',
  'طلبك في طابور التحليل…': 'Your request is in the analysis queue…',
  'عدد آيات السورة': 'Number of ayahs in the surah',
  'عدد الأسئلة': 'Number of questions',
  'عدد تكرار الذكر': 'Dhikr repetition count',
  'عرض {0} من {1} نتيجة، مرتبة بالصلة':
      'Showing {0} of {1} results, sorted by relevance',
  'عرض المزيد': 'Show more',
  'عرض النتيجة': 'Show result',
  'عضو': 'Member',
  'عضو جديد': 'New member',
  'عمر ولي الأمر (يجب أن يكون بالغًا)': 'Parent\'s age (must be an adult)',
  'عند الشك أو اختلاط أنواع المال، راجع عالمًا قبل إخراج الزكاة.': 'When in doubt or when asset types are mixed, consult a scholar before paying zakat.',
  'عند طلب التحليل يُرفع تسجيلك لخدمة التحليل، والباك إند الحالي يحذف نسخته المؤقتة بعد انتهاء المهمة؛ أما الملف على جهازك فيبقى حتى تحذفه بنفسك. التفاصيل والحدود الحالية في مسودة سياسة الخصوصية أعلاه.': 'When you request analysis, your recording is uploaded to the analysis service, and the current backend deletes its temporary copy after the job ends; the file on your device stays until you delete it yourself. Details and current limits are in the draft privacy policy above.',
  'عنوان الجلسة': 'Session title',
  'عنوان النفق (https)': 'Tunnel URL (https)',
  'عنوان غير مفهوم. الصقه كاملًا كما ظهر في جلسة Kaggle.':
      'Unparseable URL. Paste it in full as it appeared in the Kaggle session.',
  'عودة لقائمة الدروس': 'Back to lesson list',
  'عودة للدروس': 'Back to lessons',
  'غرب': 'West',
  'غرفة الانتظار': 'Waiting room',
  'غرفة الانتظار مفتوحة': 'Waiting room open',
  'غرفة الانتظار والحجز': 'Waiting room and booking',
  'غير منزّلة': 'Not downloaded',
  'غير متاحة بعد — لا بث ولا تنزيل قبل اكتمال التراخيص': 'Not available yet — no streaming or downloading before licenses are complete',
  'غير موثق بعد': 'Not verified yet',
  'غير مُتحقق بعد: لا بث ولا تنزيل قبل التحقق من مصدر التسجيل وإذن البث والتنزيل': 'Not verified yet: no streaming or downloading before verifying the recording source and streaming/download permission',
  'فئة أذكار — {0} ذكرًا': 'Adhkar category — {0} adhkar',
  'أذكار': 'Adhkar',
  'فتح في موضعه': 'Open in place',
  'فترة تجربة': 'Trial period',
  'فترة تجربة مشرفة مكتملة': 'Completed supervised trial period',
  'فريق العائلة': 'Family team',
  'فشل التحليل': 'Analysis failed',
  'فشل التحليل على الخادم. تسجيلك على جهازك، ويمكنك إعادة المحاولة.': 'Analysis failed on the server. Your recording is on your device, and you can try again.',
  'فشل التنزيل — أعد المحاولة': 'Download failed — try again',
  'فقه': 'Fiqh',
  'فك التثبيت': 'Unpin',
  'في طابور التحليل': 'In the analysis queue',
  'في فترة التجربة السعة محدودة وتحت إشراف.':
      'During the trial period, capacity is limited and supervised.',
  'قائمة الانتظار': 'Waitlist',
  'قائمة الانتظار رقم {0}': 'Waitlist number {0}',
  'قائمة الانتظار ممتلئة.': 'The waitlist is full.',
  'بلغت البيانات المحلية حدها الأقصى على هذا الجهاز؛ احذف بيانات قديمة أو انتظر الخادم.': 'Local data has reached its limit on this device; delete old data or wait for the server.',
  'سحب موافقة التسجيل': 'Withdraw recording consent',
  'سُحبت موافقة تسجيل {0}.': 'Recording consent withdrawn for {0}.',
  ' (قاصر — وليه {0})': ' (minor — guardian {0})',
  ' — مكتوم': ' — muted',
  'قابل للضبط بالكامل؛ التطبيق لا يفرض مبلغًا.':
      'Fully adjustable; the app does not impose an amount.',
  'قادمة': 'Upcoming',
  'قاصرون مع أولياء أمورهم': 'Minors with their parents',
  'قبل القسمة حقوق مرتبة: تجهيز الميت، ثم الديون، ثم الوصية في حدودها، ثم الميراث.': 'Before division there are ordered rights: preparing the deceased, then debts, then the will within its limits, then inheritance.',
  'قرآن': 'Quran',
  'قراءة يدوية بالرواية المختارة (ورش، قالون، الدوري). التصحيح بالذكاء الاصطناعي متاح لرواية حفص فقط حاليًا، حتى لا تُخطَّأ قراءة صحيحة برواية أخرى.': 'Manual reading in the chosen riwaya (Warsh, Qalun, al-Duri). AI correction is currently available for the Hafs riwaya only, so a correct reading in another riwaya is never marked wrong.',
  'قريب! حاول مرة أخرى': 'Close! Try again',
  'قسم الفتاوى مؤجل حتى اكتمال بناء التطبيق، ثم بحث تكامل رسمي مع إسلام ويب وأخذ إذن قبل أي استخدام لمحتواهم. لا محتوى منسوخ هنا.': 'The fatwa section is postponed until the app is built, then an official integration with IslamWeb will be explored and permission obtained before any use of their content. No copied content here.',
  'قسم معرفة — {0} مدخلًا': 'Knowledge section — {0} entries',
  'قيد المراجعة': 'Under review',
  'قيد المراجعة — لم يتوفر مصدر مرخّص موثق بعد':
      'Under review — no verified licensed source available yet',
  'قيم غير صالحة: المحفوظ والورد ٠–٦٢٣٦، والنقاط ٠–١٠٠٠٠٠٠٠.':
      'Invalid values: memorized and wird 0–6236, points 0–10000000.',
  'كبيسة (٣٥٥ يومًا)': 'leap (355 days)',
  'كتاب {0}، حديث {1}': 'Book {0}, Hadith {1}',
  'كتم': 'Mute',
  'كل الحلقات': 'All circles',
  'كل القيم يجب أن تكون أرقامًا.': 'All values must be numbers.',
  'كل المدخلات محلية على جهازك: لا تُحفظ ولا تُرسل، ولا يوجد سعر ذهب جاهز في التطبيق.': 'All inputs are local on your device: not saved and not sent, and there is no ready gold price in the app.',
  'قيد البناء: لا دروس منشورة بعد؛ العناوين أدناه أمثلة مخططة، وأي درس مستقبلي يُراجع قبل النشر.': 'In development: no lessons published yet; the titles below are planned examples, and any future lesson will be reviewed before publishing.',
  'كل محاولة خطوة في الحفظ. راجع الآيات والأذكار ثم حاول مرة أخرى.': 'Every attempt is a step in memorization. Review the ayahs and adhkar, then try again.',
  'كل يوم': 'Every day',
  'كلمات': 'words',
  'كلمة': 'word',
  'كلمة أو عبارة، بلا تشكيل إن شئت':
      'A word or phrase, without diacritics if you like',
  'كلمة المرور (٨ أحرف على الأقل)': 'Password (at least 8 characters)',
  'كلمة المرور غير صحيحة أو الملف تالف/معدَّل. لم يتم استيراد شيء.': 'Wrong password, or the file is corrupted/modified. Nothing was imported.',
  'كلمة المرور قصيرة: ٨ أحرف على الأقل.':
      'Password too short: at least 8 characters.',
  'كلمة مرور الملف': 'File password',
  'كلمتا المرور غير متطابقتين.': 'The two passwords do not match.',
  'اختر كلمة مرور لتشفير النسخة (Argon2id + XChaCha20-Poly1305). بدونها لا يمكن استعادة النسخة أبدًا، ولا توجد طريقة استرجاع؛ احفظها في مكان آمن منفصل عن الملف.': 'Choose a password to encrypt the backup (Argon2id + XChaCha20-Poly1305). Without it the backup can never be restored and there is no recovery; keep it somewhere safe, separate from the file.',
  'أدخل كلمة مرور هذه النسخة المشفّرة لاستعادتها. كلمة خاطئة أو ملف معدَّل يُرفض كليًا دون مساس ببياناتك.': 'Enter this encrypted backup\'s password to restore it. A wrong password or a modified file is rejected entirely without touching your data.',
  'إنشاء النسخة المشفّرة': 'Create encrypted backup',
  'فك التشفير والتحقق': 'Decrypt & verify',
  'كلمة مرور النسخة الاحتياطية': 'Backup password',
  'أدخل كلمة مرور النسخة.': 'Enter the backup password.',
  'كلمتان': 'words',
  'كما يفتيك عالم تثق به': 'As a scholar you trust advises you',
  'كيف تثبت الحفظ': 'How to consolidate memorization',
  'لا أقسام معرفة متاحة بعد. ستظهر هنا عند توفر مصادر موثقة الترخيص.': 'No knowledge sections available yet. They will appear here when license-verified sources are available.',
  'لا بلاغات بعد.': 'No reports yet.',
  'لا بيانات في الفترة السابقة للمقارنة':
      'No data in the previous period for comparison',
  'لا ترجمة لهذا المرجع.': 'No translation for this reference.',
  'لا تضع بيانات اعتماد داخل العنوان؛ المفتاح في خانته.':
      'Do not put credentials inside the URL; the key goes in its field.',
  'لا توجد أحاديث محمّلة بعد.': 'No hadiths loaded yet.',
  'لا توجد حاسبة ميراث في التطبيق حتى الآن، وهذا قرار مقصود: لن نقدّم حسابًا شرعيًا غير مراجع قد يظلم وارثًا. هذا القسم توثيق وشفافية فقط، بلا مدخلات ولا نتائج، وقسمة أي تركة حقيقية تُعرض على عالم أو جهة مختصة.': 'There is no inheritance calculator in the app yet, and that is a deliberate decision: we will not present an unreviewed legal calculation that could wrong an heir. This section is documentation and transparency only, with no inputs and no results, and division of any real estate should be presented to a scholar or competent authority.',
  'لا جلسات خاصة مع قاصر إطلاقًا.': 'No private sessions with a minor, ever.',
  'لا جلسات مجدولة بعد.': 'No scheduled sessions yet.',
  'لا حلقات بعد. أنشئ أول حلقة بزر «حلقة جديدة».':
      'No circles yet. Create the first circle with the “New circle” button.',
  'لا سعر جاهز ولا اتصال بالإنترنت؛ الرقم منك محليًا.': 'No ready price and no internet connection; the number comes from you, locally.',
  'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل من اللجنة.': 'No sheikh eligible for scheduling yet: at least identity verification by the committee is required.',
  'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل، وجلسات القاصرين والنساء للموثقين بالكامل فقط.': 'No sheikh eligible for scheduling yet: at least identity verification is required, and sessions for minors and women are for the fully verified only.',
  'قائمة تحضيرية محلية فقط: لا يُرسل طلب ولا اعتماد فعلي بعد. لا لقب بلا إثبات.': 'Local preparation checklist only: no application is sent and there is no actual accreditation yet. No title without proof.',
  'لا لقب بلا إثبات، ولا جلسة بلا إشراف.':
      'No title without proof, and no session without supervision.',
  'لا مدخلات بعد': 'No entries yet',
  'لا مدخلات في هذا القسم بعد.': 'No entries in this section yet.',
  'لا مشاركين بعد.': 'No participants yet.',
  'لا ملحوظات في هذا التقرير. أحسنت، وواصل التسميع والمراجعة؛ فالإتقان يثبت بالتكرار والعرض على شيخ متقن.': 'No notes in this report. Well done — keep up the tasmee and review; mastery is consolidated by repetition and presenting to a qualified sheikh.',
  'لا ملفات شخصية للشيوخ بعد.': 'No sheikh profiles yet.',
  'لا ملفات صوت محلية بعد. سجّل تلاوتك من قسم التسميع فتظهر هنا، أو اختر ملفات صوت من جهازك بالزر أعلاه.': 'No local audio files yet. Record your recitation from the tasmee section and it will appear here, or choose audio files from your device with the button above.',
  'لا نتائج مطابقة لبحثك في {0}. جرّب كلمات أقل؛ البحث يتجاهل التشكيل.': 'No results match your search in {0}. Try fewer words; search ignores diacritics.',
  'لا نتائج مطابقة لبحثك.': 'No results match your search.',
  'لا نتائج مطابقة لبحثك. جرّب كلمات أقل أو صياغة أخرى؛ البحث يتجاهل التشكيل.': 'No results match your search. Try fewer words or different wording; search ignores diacritics.',
  'لا مطابقة حرفية؛ هذه نتائج تقريبية لما يشبه نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.': 'No literal match; these are approximate results for what sounds like what you typed or dictated, so verify the text before relying on it.',
  'لا مطابقة حرفية هنا؛ هذه نتائج بصيغة أخرى للكلمة نفسها (تعريف أو جمع أو ضمير).': 'No literal match here; these results use another form of the same word (definite article, plural, or pronoun).',
  'لا مطابقة حرفية ولا بصيغة الكلمة؛ هذه نتائج تقريبية لما يشبه كتابة أو نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.': 'No literal or word-form match; these are approximate results for what resembles the spelling or sound of what you typed or dictated, so verify the text before relying on it.',
  'لا نتائج مطابقة — جرّب كلمات أقل أو مصدرًا آخر':
      'No matching results — try fewer words or another source',
  'لا نشاط مؤرخًا بعد: ابدأ خطة حفظ أو سجّل جلسات، وستظهر هنا تقارير أسبوعية وشهرية من بياناتك المحلية.': 'No dated activity yet: start a memorization plan or record sessions, and weekly and monthly reports from your local data will appear here.',
  'لا نص لهذا المدخل في المصدر المتاح.':
      'No text for this entry in the available source.',
  'لا يبدأ أي تسجيل إلا بموافقة كل مشارك مؤكد (ولي القاصر عنه)، ولا تسجيل فعلي في هذه الطبقة.': 'No recording starts except with the consent of every confirmed participant (the minor\'s parent on their behalf), and there is no actual recording in this layer.',
  'لا يتحقق من حولان الحول (مرور سنة قمرية على المال)، وهو شرط له تفاصيله.': 'It does not verify the passing of the hawl (a lunar year over the money), a condition with its own details.',
  'لا يتوفر حساس بوصلة حاليًا، فالبوصلة ثابتة وشمالها لأعلى. وجّه أعلى الهاتف نحو الشمال ثم أدره {0}° باتجاه عقارب الساعة ({1})، أو أدخل اتجاه الهاتف يدويًا بالأسفل.': 'No compass sensor is available now, so the compass is fixed with north up. Point the top of the phone north, then turn it {0}° clockwise ({1}), or enter the phone direction manually below.',
  'لا يستطيع شيخ غير موثق الهوية جدولة جلسة.':
      'A sheikh without verified identity cannot schedule a session.',
  'لا يشمل الديون: ما لك عند الناس وما عليك، فلزكاتها وخصمها أحكام وخلاف.': 'It does not include debts: what people owe you and what you owe, whose zakat and deduction have rulings and disagreement.',
  'لا يشمل الذهب والفضة والحلي والأسهم والرواتب والعقار المؤجر ونحوها، ولكلٍّ أحكامه.': 'It does not include gold, silver, jewelry, stocks, salaries, rented property, and the like; each has its rulings.',
  'لا يشمل عروض التجارة وبضائعها، فلها تقويم وأحكام خاصة.': 'It does not include trade goods and merchandise, which have their own valuation and rulings.',
  'لا يمكن إشراف شيخ الجلسة نفسه.': 'The session sheikh cannot be supervised.',
  'لا يمكن الإبلاغ عن نفسك.': 'You cannot report yourself.',
  'لا يمكن ترك الحلقة بلا مشرف.':
      'The circle cannot be left without a supervisor.',
  'لا يمكن جدولة جلسة في الماضي.': 'A session cannot be scheduled in the past.',
  'لا يوجد أبناء بعد — أضف فردًا بدور «ابن/ابنة» لتتبّع تقدمه.': 'No children yet — add a person with the “Son/daughter” role to track their progress.',
  'لا يوجد تفسير متاح لهذه الآية': 'No tafsir available for this ayah',
  'لا يوجد تقرير تحليل بعد. سمّع وسجّل، وسيظهر تقرير الملحوظات هنا بعد اكتمال التحليل.': 'No analysis report yet. Recite and record, and the notes report will appear here after analysis completes.',
  'لا يوجد ولي أمر بعد — أضف فردًا بدور «ولي أمر».':
      'No parent/guardian yet — add a person with the “Parent/guardian” role.',
  'مستويات الاعتماد المخططة وشروطها — لا اعتماد فعلي بعد': 'Planned accreditation levels and their conditions — no actual accreditation yet',
  'لديك حجز نشط في هذه الجلسة.': 'You have an active booking in this session.',
  'للشيخ جلسة أخرى في وقت متداخل.':
      'The sheikh has another session at an overlapping time.',
  'لم يتوفر مصدر مرخّص موثق لهذا القسم بعد، ولن نعرض محتوى غير موثق المصدر.': 'No verified licensed source is available for this section yet, and we will not show content from an unverified source.',
  'لم يثبت بعد: {0}': 'Not yet verified: {0}',
  'لم يحدد التحليل كلمة بعينها هنا، فراجع الآية كلها بهدوء واستمع لقراءة متقنة.': 'The analysis did not pinpoint a specific word here, so review the whole ayah calmly and listen to a precise recitation.',
  'لم يكن هناك تسجيل جارٍ.': 'There was no recording in progress.',
  'لم ينشر المصدر درجة منفصلة لهذا الحديث.':
      'The source did not publish a separate grade for this hadith.',
  'لم يُعثر على ملف التسجيل على الجهاز. سجّل مجددًا.':
      'The recording file was not found on the device. Record again.',
  'لم يُعثر على ملف التسجيل.': 'The recording file was not found.',
  'لوحة ولي الأمر': 'Parent dashboard',
  'ليست الإجابة الصحيحة. الصواب: {0}': 'Not the correct answer. Correct: {0}',
  'مؤقت لكل سؤال': 'Timer per question',
  'ما الذي حدث؟ (إلزامي للإغلاق)': 'What happened? (required to close)',
  'ما شاء الله، أداء ممتاز! واصل التثبيت والمراجعة.':
      'Masha Allah, excellent performance! Keep consolidating and reviewing.',
  'ما يلزم قبل بناء حاسبة ميراث':
      'What is required before building an inheritance calculator',
  'مالك دون النصاب في هذا التقدير البسيط، فلا زكاة فيه بهذا الحساب وحده.': 'Your money is below the nisab in this simple estimate, so no zakat is due on it by this calculation alone.',
  'مبتدئ': 'Beginner',
  'مبلغ النصاب بعملتك': 'Nisab amount in your currency',
  'مبلغ مباشر': 'Direct amount',
  'متابعة وإشراف': 'Follow-up and supervision',
  'متقدم': 'Advanced',
  'متوسط': 'Intermediate',
  'متوقف مؤقتًا': 'Paused',
  'متوقف مؤقتًا عند {0}.': 'Paused at {0}.',
  'متوقف مؤقتًا.': 'Paused.',
  'متوقفة — قابلة للاستئناف': 'Paused — resumable',
  'مثال تجريبي لعرض شكل التقرير فقط — ليست ملحوظة على تلاوتك. في التقرير الحقيقي يظهر هنا شرح النموذج لموضع «{0}».': 'An experimental example to show the report shape only — not a note on your recitation. In the real report, the model\'s explanation for “{0}” appears here.',
  'مثال: 100000': 'Example: 100000',
  'مثال: جنيه': 'Example: pounds',
  'مثل الفترة السابقة تمامًا': 'Exactly like the previous period',
  'قريب جدًا من الفترة السابقة (تغير أقل من ١٪)':
      'Very close to the previous period (change under 1%)',
  '{0}/{1} إلى {2}/{3}: {4} حفظ ومراجعة، {5} ورد':
      '{0}/{1} to {2}/{3}: {4} memorized and review, {5} wird',
  'مجاز باختبار حي — اعتماد غير مكتمل':
      'Certified with live test — accreditation incomplete',
  'لا شيخ معتمد متصل بعد': 'No accredited sheikh connected yet',
  'مجاني للجميع': 'Free for everyone',
  'مجموعة حالات اختبار ذهبية معتمدة شرعيًا تغطي كل فرع، تُشغَّل مع كل تغيير.': 'A set of scholarly-approved golden test cases covering every branch, run with every change.',
  'مجموعة حديث — {0} حديثًا': 'Hadith collection — {0} hadiths',
  'محتوى غير لائق': 'Inappropriate content',
  'محرك قواعد منفصل نقي قابل للاختبار، لا منطق مبعثر داخل الواجهة.': 'A separate, pure, testable rules engine, not logic scattered inside the interface.',
  'محفوظ: {0} آية ({1}٪ من المصحف) • ورد اليوم: {2}/{3} آية • نقاط: {4}': 'Memorized: {0} ayahs ({1}% of the mushaf) • Today\'s wird: {2}/{3} ayahs • Points: {4}',
  'محمد صديق المنشاوي': 'Mohamed Siddiq El-Minshawi',
  'محمود خليل الحصري': 'Mahmoud Khalil Al-Husary',
  'مخارج الحروف': 'Letter articulation points',
  'مخارج الحروف من الأساس': 'Letter articulation points from the basics',
  'مختلطة (تشمل قاصرين مع أولياء أمورهم)':
      'Mixed (includes minors with their parents)',
  'مد البدل': 'Madd al-badal',
  'مد العوض': 'Madd al-\'iwad',
  'مد اللين': 'Madd al-leen',
  'مدة الجلسة غير صالحة.': 'Invalid session duration.',
  'مدخل واحد': 'One entry',
  'مدخلان': 'Two entries',
  'مراجع': 'References',
  'مراجع موثقة': 'Verified references',
  'مراجعة': 'Review',
  'مراجعة الاعتماد': 'Accreditation review',
  'مراجعة تقنية:': 'Technical review:',
  'مراجعة شرعية:': 'Scholarly review:',
  'مراجعة عالم أو لجنة شرعية مؤهلة واعتماد مكتوب لنسخة القواعد قبل النشر.': 'Review by a scholar or qualified scholarly committee and written approval of the rules version before publishing.',
  'مرتل': 'Murattal',
  'مرجع المصدر': 'Source reference',
  'مرفوض بعد المراجعة': 'Dismissed after review',
  'مستوى {0}': '{0} level',
  'مسح البحث': 'Clear search',
  'مسح العنوان والمفتاح': 'Clear URL and key',
  'مشاري راشد العفاسي': 'Mishary Rashid Alafasy',
  'مشرف': 'Supervisor',
  'مصدر الأحاديث — hadith-api': 'Hadith source — hadith-api',
  'مصدر الأذكار — OpenDua / حصن المسلم':
      'Adhkar source — OpenDua / Hisnul Muslim',
  'مصدر التفسير — التفسير الميسر': 'Tafsir source — Tafsir al-Muyassar',
  'مصدر ترجمات المعاني — QuranEnc.com':
      'Meaning translations source — QuranEnc.com',
  'مصدر دروس التجويد': 'Tajweed lessons source',
  'مصدر المعرفة — السيرة والقصص والأسماء والأدعية':
      'Knowledge source — seerah, stories, names, and duas',
  'السيرة النبوية: «السيرة النبوية وأخبار الخلفاء» لابن حبان عبر ويكي مصدر العربية، وقصص الأنبياء لابن كثير عبر ويكي مصدر العربية أيضًا، وكلاهما منسوخ تحت CC BY-SA 4.0 مع الإسناد والمشاركة بالمثل عند إعادة التوزيع. أسماء الله الحسنى: حزمة esmaulhusna_muslimbg بترخيص MIT، بالاسم العربي والمعنى الإنجليزي كما وردا في المصدر. الأدعية: أبواب حصن المسلم لسعيد بن علي بن وهف القحطاني عبر OpenDua dataset v0.0.5 بترخيص CC BY 4.0 على النص التحريري وبنية البيانات. الإسناد الكامل لكل قسم ظاهر داخل قسمه في التطبيق.': 'Seerah: Ibn Hibban\'s al-Sirah al-Nabawiyyah wa Akhbar al-Khulafa via Arabic Wikisource, and Ibn Kathir\'s Stories of the Prophets via Arabic Wikisource as well, both transcribed under CC BY-SA 4.0 with attribution and share-alike on redistribution. Names of Allah: the esmaulhusna_muslimbg package under the MIT license, with the Arabic name and English meaning as in the source. Duas: chapters of Hisnul Muslim by Sa\'id ibn Ali ibn Wahf al-Qahtani via OpenDua dataset v0.0.5 under CC BY 4.0 for the editorial text and dataset structure. The full attribution for each section is shown inside its section in the app.',
  'مصدر خط المصحف — Amiri Quran': 'Mushaf font source — Amiri Quran',
  'خط Amiri Quran إصدار 1.003 من خالد حسني / Alif Type، من الإصدار الرسمي لمشروع Amiri، بترخيص SIL Open Font License 1.1 (OFL-1.1) ونصه مدمج مع التطبيق. يُستخدم لنص الآيات فقط، ولا يخضع لترخيص AGPL الخاص بكود التطبيق، ولا يُباع منفردًا. وخط Noto Nastaliq Urdu إصدار 3.009 من مشروع Noto (The Noto Project Authors)، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة الأردية فقط. وخط Noto Sans Bengali إصدار 3.011 من مشروع Noto أيضًا، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة البنغالية فقط.': 'Amiri Quran font version 1.003 by Khaled Hosny / Alif Type, from the official Amiri project release, under the SIL Open Font License 1.1 (OFL-1.1), whose text is bundled with the app. It is used for ayah text only, is not covered by the app code\'s AGPL license, and must not be sold by itself. The Noto Nastaliq Urdu font version 3.009 by the Noto Project Authors, from its official release, is under the same OFL-1.1 license, whose text is bundled with the app, and is used for the Urdu translation text only. The Noto Sans Bengali font version 3.011, also by the Noto Project Authors, from its official release, is under the same OFL-1.1 license, whose text is bundled with the app, and is used for the Bengali translation text only.',
  'مصدر روايات ورش وقالون والدوري — مجمع الملك فهد':
      'Warsh, Qalun, and al-Duri riwayat source — King Fahd Complex',
  'مصدر نص القرآن — Tanzil': 'Quran text source — Tanzil',
  'مطابقة بصيغة الكلمة': 'Word-form match',
  'مطابقة تامة': 'Exact match',
  'مطابقة تقريبية': 'Approximate match',
  'مطابقة جزئية': 'Partial match',
  'معلم مجاز': 'Certified teacher',
  'معلم مساعد': 'Assistant teacher',
  'مفتاح النفق (X-API-Key)': 'Tunnel key (X-API-Key)',
  'مقاطع عند الوقفات: {0} · حجم الرفع بعد تقليم الصمت الطويل: {1} كيلوبايت بدل {2}': 'Segments at pauses: {0} · upload size after trimming long silence: {1} KB instead of {2}',
  'مقاطع عند الوقفات: {0} · حجم الرفع: {1} كيلوبايت':
      'Segments at pauses: {0} · upload size: {1} KB',
  'مقطع واضح بمستواك الحقيقي': 'A clear clip at your real level',
  'مقعد مؤكد': 'Confirmed seat',
  'مكتبة القراء': 'Reciters library',
  'مكية أم مدنية؟': 'Makki or Madani?',
  'ملاحظة المراجعة': 'Review note',
  'ملاحظة المراجعة: {0}': 'Review note: {0}',
  'ملحوظات': 'notes',
  'ملحوظات للمراجعة': 'Notes to review',
  'ملحوظة': 'note',
  'ملحوظة خفيفة': 'Light note',
  'ملحوظة في التلاوة': 'Recitation note',
  'ملحوظة للمراجعة': 'Note to review',
  'ملحوظتان': 'notes',
  'ملغاة': 'Canceled',
  'ملف': 'file',
  'ملف الصوت فارغ؛ سجّل تلاوتك أولًا.':
      'The audio file is empty; record your recitation first.',
  'ملف شخصي محلي على هذا الجهاز فقط: بلا حساب وبلا محادثات وبلا إعلانات. الاسم المستعار والعمر التقريبي اختياريان.': 'A local profile on this device only: no account, no chats, and no ads. The nickname and approximate age are optional.',
  'ملفات': 'files',
  'ملفاتك المحلية ({0})': 'Your local files ({0})',
  'من جهازي': 'From my device',
  'مناسبات قادمة': 'Upcoming occasions',
  'منتهية': 'Ended',
  'منجز ورد اليوم (آيات)': 'Today\'s wird completed (ayahs)',
  'منزّلة': 'Downloaded',
  'منزّلة {0} من ١١٤ سورة • {1} على الجهاز':
      'Downloaded {0} of 114 surahs • {1} on device',
  'منزّلة {0} من ١١٤ سورة • المحفوظ {1}':
      'Downloaded {0} of 114 surahs • stored {1}',
  'منزّلة ومثبّتة': 'Downloaded and pinned',
  'منفذ العنوان خارج النطاق الصالح.':
      'The URL port is outside the valid range.',
  'مهمة للمراجعة': 'Important to review',
  'موافقة تسجيل القاصر من ولي أمره فقط.':
      'Recording consent for a minor comes from their parent only.',
  'مُسح العنوان والمفتاح من هذا الجهاز نهائيًا.':
      'The URL and key were permanently cleared from this device.',
  'نتائج البحث: {0}': 'Search results: {0}',
  'نتائجك على هذا الجهاز': 'Your results on this device',
  'نتيجة تجريبية': 'Experimental result',
  'نتيجة تجريبية من نموذج وهمي للاختبار — ليست تصحيحًا حقيقيًا لتلاوتك.': 'An experimental result from a dummy test model — not a real correction of your recitation.',
  'نتيجتك: {0} من {1}': 'Your score: {0} of {1}',
  'نجمة تشجيع': 'Encouragement star',
  'نساء': 'Women',
  'نسخ نص التصدير': 'Copy export text',
  'نص القرآن من مشروع Tanzil: النص العثماني إصدار 1.1 بخط مصحف المدينة (رواية حفص)، والبيانات الوصفية (أسماء السور وعدد الآيات والمكي/المدني وترتيب النزول وبدايات الأجزاء والصفحات) من ملف quran-data.xml إصدار 1.0.\nالمصدر: https://tanzil.net/download/\nالبيانات الوصفية: https://tanzil.net/res/text/metadata/quran-data.xml\nالترخيص: Creative Commons Attribution 3.0 (CC BY 3.0). شروطه: يجوز توزيع نسخ حرفية، ولا يجوز تغيير النص، ويجب ذكر المصدر (مشروع Tanzil) بوضوح مع رابط https://tanzil.net ليتتبع المستخدمون التحديثات، وإعادة إشعار حقوق النشر في الملفات التي تحتوي جزءًا معتبرًا من النص.': 'Quran text from the Tanzil project: the Uthmani text, version 1.1, in the Madinah mushaf font (Hafs riwaya), and the metadata (surah names, ayah counts, Makki/Madani, revelation order, and juz and page starts) from the quran-data.xml file, version 1.0.\nSource: https://tanzil.net/download/\nMetadata: https://tanzil.net/res/text/metadata/quran-data.xml\nLicense: Creative Commons Attribution 3.0 (CC BY 3.0). Its terms: verbatim copies may be distributed, the text may not be changed, the source (the Tanzil project) must be clearly credited with a link to https://tanzil.net so users can track updates, and the copyright notice must be reproduced in files containing a substantial part of the text.',
  'نص ملف التصدير': 'Export file text',
  'نصوص روايات ورش وقالون عن نافع والدوري عن أبي عمرو وخطوطها من مجمع الملك فهد لطباعة المصحف الشريف (KFGQPC)، بيانات الرسم العثماني: ورش وقالون الإصدار 0.10 والدوري الإصدار 0.09، منقولة حرفيًا دون أي تعديل. شروط المجمع: الاستخدام والنسخ والتوزيع مجانًا، دون بيع النص أو الخط أو تعديلهما، مع الإسناد. تبقى بشروط المجمع ولا تنتقل إلى AGPL. القراءة بها يدوية، والتصحيح بالذكاء الاصطناعي لحفص فقط حاليًا.': 'The texts of the Warsh and Qalun riwayat from Nafi\' and al-Duri from Abu \'Amr, and their fonts, are from the King Fahd Glorious Quran Printing Complex (KFGQPC), Uthmani script data: Warsh and Qalun version 0.10 and al-Duri version 0.09, reproduced verbatim without any modification. The Complex\'s terms: free use, copying, and distribution, without selling or modifying the text or font, with attribution. They remain under the Complex\'s terms and do not transfer to AGPL. Reading with them is manual, and AI correction is currently for Hafs only.',
  'نطاق آيات غير صالح: {0}–{1}': 'Invalid ayah range: {0}–{1}',
  'نقاط': 'Points',
  'نهاية النطاق ({0}) تتجاوز آيات السورة ({1}).':
      'Range end ({0}) exceeds the surah ayahs ({1}).',
  'نوع الأسئلة': 'Question type',
  'نُفذ «{0}» محليًا{1}.': 'Executed “{0}” locally{1}.',
  'هدف ورد اليوم (آيات)': 'Today\'s wird goal (ayahs)',
  'هذا القسم ضمن خطة المجمع، وسيبنى بمحتوى مرخص ومراجع قبل الإطلاق.': 'This section is part of the complex plan and will be built with licensed, reviewed content before launch.',
  'هذا القسم قيد المراجعة.\n{0}': 'This section is under review.\n{0}',
  'هذا المشارك محظور محليًا.': 'This participant is blocked locally.',
  'هذا المشغل لصوتك أنت: تسجيلاتك داخل التطبيق، ودروس مسجلة موجودة على جهازك، وملفات تختارها بنفسك فتُنسخ إلى مجلد التطبيق. لا توجد هنا تسجيلات قرّاء أو محتوى خارجي؛ ذلك ينتظر تراخيصه ومراجعته قبل أي إضافة.': 'This player is for your own audio: your in-app recordings, recorded lessons on your device, and files you choose yourself, which are copied to the app folder. There are no reciter recordings or external content here; that awaits its licenses and review before any addition.',
  'هذا المعلّم القرآني نموذج ذكاء اصطناعي قد يخطئ؛ فهو للإعانة فقط ولا يُعتمد عليه، وليس بديلاً عن معلّمٍ مُتقِنٍ مُجاز؛ لأنّ القرآن لا يُؤخذ إلا بالمشافهة.': 'This Quran teacher is an AI model that can err; it is for assistance only and must not be relied upon, and it is not a substitute for a qualified, certified teacher, because the Quran is only taken by direct oral transmission.',
  'هذا النص ليس ملف عائلة صالحًا من «إصغاء». لم يتم استيراد شيء.':
      'This text is not a valid Isghaa family file. Nothing was imported.',
  'هذا تقدير مساعد بسيط، وليس فتوى، ولا يغني عن سؤال عالم موثوق يعرف حالك.': 'This is a simple assisting estimate, not a fatwa, and does not replace asking a trusted scholar who knows your situation.',
  'هذه الجلسة تحتاج شيخًا موثقًا بالكامل.':
      'This session needs a fully verified sheikh.',
  'هذه الجلسة ليست مخصصة للقاصرين.':
      'This session is not designated for minors.',
  'هذه الجلسة ملغاة.': 'This session is canceled.',
  'هذه حاسبة تقدير مساعدة لزكاة مال نقدي بسيط، وليست فتوى. أموال كعروض التجارة والديون والذهب والأسهم لها أحكام وتفاصيل لا تشملها. راجع عالمًا موثوقًا يعرف حالك قبل إخراج زكاتك، خاصة عند الشك.': 'This is an assisting estimation calculator for simple cash zakat, not a fatwa. Assets such as trade goods, debts, gold, and stocks have rulings and details it does not cover. Consult a trusted scholar who knows your situation before paying your zakat, especially when in doubt.',
  'هوية موثقة': 'Verified identity',
  'هوية موثقة فقط — لا إجازة موثقة':
      'Verified identity only — no verified ijaza',
  'وثائق يتحقق منها مع جهة الإصدار أو المجيز':
      'Documents verified with the issuing authority or the certifier',
  'ورد': 'Wird',
  'ورد (آيات)': 'Wird (ayahs)',
  'ورد رمضان: ختمة على أيام الشهر':
      'Ramadan wird: a khatma over the days of the month',
  'وردك اليومي: {0} صفحة (نحو {1} جزء)، أي نحو {2} صفحات بعد كل صلاة من الصلوات الخمس.': 'Your daily wird: {0} pages (about {1} juz), i.e. about {2} pages after each of the five prayers.',
  'وضع الأطفال': 'Kids mode',
  'وضع الضيف يعمل الآن': 'Guest mode is active now',
  'ولي أمر': 'Parent/guardian',
  'ولي الأمر': 'Parent/guardian',
  'ولي الأمر حاضر وموافق على الحضور':
      'Parent is present and consents to attendance',
  'ولي الأمر يجب أن يكون بالغًا.': 'The parent must be an adult.',
  'ولي الأمر يوافق على التسجيل': 'Parent consents to recording',
  'يبدأ غير موثق؛ الاعتماد من اللجنة':
      'Starts unverified; accreditation is by the committee',
  'الإملاء من لوحة مفاتيح جهازك؛ التطبيق لا يسجّل صوتك.': 'Dictation is your device keyboard\'s; the app does not record your voice.',
  'يحتاج ولي أمر حاضرًا وشيخًا موثقًا بالكامل وجلسة غير خاصة.': 'Needs a parent present, a fully verified sheikh, and a non-private session.',
  'يحسب فقط: مالًا نقديًا مدّخرًا بلغ النصاب الذي ضبطته، بنسبة ٢٫٥٪.': 'It calculates only: saved cash money that reached the nisab you set, at 2.5%.',
  'يدك مرفوعة': 'Your hand is raised',
  'يسارًا': 'left',
  'مخطط أن يساعد في المراجعة تحت إشراف':
      'Planned to help with review under supervision',
  'يمينًا': 'right',
  'يوم واحد': 'one day',
  'يومان': 'two days',
  'يُحفظ ملف مشفَّر بكلمة مرور بتشفير قياسي (Argon2id + ChaCha20-Poly1305) مع تحقق سلامة يرفض أي تعديل. التطبيق نفسه لم يُدقَّق أمنيًا من جهة خارجية بعد — احتفظ بالملف وكلمة المرور في مكان آمن، فبدون كلمة المرور لا يمكن استرجاع البيانات.': 'An encrypted file is saved with a password using standard encryption (Argon2id + ChaCha20-Poly1305) with integrity checking that rejects any modification. The app itself has not yet been security-audited by an external party — keep the file and password in a safe place; without the password the data cannot be recovered.',
  'خروج من وضع التركيز': 'Exit focus mode',
  'إنقاص خط التركيز': 'Decrease focus font size',
  'زيادة خط التركيز': 'Increase focus font size',
  'حجم خط التركيز {0}': 'Focus font size {0}',
  'عدم الإزعاج داخل إصغاء': 'Do not disturb in Isghaa',
  'يكتم إشعارات إصغاء وحدها: التذكيرات الهادئة الذكية وتذكير الورد. لا يكتم إشعارات التطبيقات الأخرى ولا يفعّل وضع عدم إزعاج نظام التشغيل؛ ذلك من إعدادات جهازك.': 'Mutes Isghaa notifications only: the gentle smart reminders and the wird reminder. It does not mute other apps\' notifications or turn on your operating system\'s do-not-disturb mode; that is in your device settings.',
  'الكتم أثناء وضع تركيز القراءة': 'Mute during reading focus mode',
  'عند دخول التركيز تُستبعد إشعارات إصغاء القادمة، وتعود عند الخروج منه.': 'When you enter focus mode, upcoming Isghaa notifications are held back, and they return when you exit.',
  'جدول عدم إزعاج يومي': 'Daily do-not-disturb schedule',
  'من {0} إلى {1} كل يوم': 'From {0} to {1} every day',
  'كتم إشعارات إصغاء في ساعات تختارها كل يوم.':
      'Mute Isghaa notifications during hours you choose every day.',
  'بداية الجدول ونهايته متساويتان، فلن يُكتم شيء بالجدول. اختر وقتين مختلفين.': 'The schedule start and end are the same, so the schedule will not mute anything. Choose two different times.',
  'اختر بداية الجدول': 'Choose schedule start',
  'اختر نهاية الجدول': 'Choose schedule end',
  'شمول إشعارات الصلاة في الكتم': 'Include prayer notifications in muting',
  'مطفأ افتراضيًا حتى لا يفوتك أذان. فعّله فقط إن أردت كتم إشعارات الصلاة أيضًا أثناء الجدول والتركيز.': 'Off by default so you do not miss an adhan. Turn it on only if you also want prayer notifications muted during the schedule and focus mode.',
  'وضع تركيز القراءة': 'Reading focus mode',
  'إشعارات إصغاء مكتومة أثناء التركيز، عدا إشعارات الصلاة.': 'Isghaa notifications are muted during focus mode, except prayer notifications.',
  'إشعارات إصغاء مكتومة أثناء التركيز، بما فيها إشعارات الصلاة.': 'Isghaa notifications are muted during focus mode, including prayer notifications.',
  'خط وضع التركيز': 'Focus mode font',
  'حجم خط أكبر لقراءة التركيز بملء الشاشة؛ يُضبط أيضًا من داخل وضع التركيز نفسه.': 'A larger font size for full-screen focus reading; it can also be adjusted inside focus mode itself.',
  'أنشطة ممتعة': 'Fun activities',
  'حروف وكلمات وآيات من المصحف، وذكر قصير من الأذكار — كلها على هذا الجهاز.': 'Letters, words and ayahs from the mushaf, and a short dhikr from the adhkar — all on this device.',
  'حرف وكلمة': 'Letter and word',
  'ابحث عن الكلمة': 'Find the word',
  'عدّ كلمات الآية': 'Count the ayah words',
  'رتّب كلمات الآية': 'Order the ayah words',
  'عدّاد ذكر قصير': 'Short dhikr counter',
  'رجوع للأنشطة': 'Back to activities',
  'نشاط آخر': 'Another activity',
  'من سورة {0}، الآية {1}': 'From surah {0}, ayah {1}',
  'أي كلمة تبدأ بحرف {0}؟': 'Which word starts with the letter {0}?',
  'ابحث عن نفس الكلمة': 'Find the same word',
  'كم كلمة في هذه الآية؟': 'How many words are in this ayah?',
  'لا نشاط متاحًا الآن.': 'No activity is available right now.',
  'اختر الكلمات بالترتيب': 'Choose the words in order',
  'امسح آخر كلمة': 'Remove the last word',
  'ابدأ من جديد': 'Start again',
  'اختر ذكرًا قصيرًا وعدّه بهدوء': 'Choose a short dhikr and count it calmly',
  '{0} • {1} • ×{2}': '{0} • {1} • ×{2}',
  '{0} • {1}': '{0} • {1}',
  '{0} من {1}': '{0} of {1}',
  'اضغط للعدّ': 'Tap to count',
  'عدّ من جديد': 'Count again',
  'ذكر آخر': 'Another dhikr',
  'الكلمة الناقصة': 'The missing word',
  'نهاية الآية': 'End of the ayah',
  'ذاكرة الكلمات': 'Word memory',
  'عدّ الكلمة المتكررة': 'Count the repeated word',
  'رتّب آيات السورة': 'Order the surah ayahs',
  'من سورة {0}': 'From surah {0}',
  'ما الكلمة الناقصة؟': 'Which word is missing?',
  'ما نهاية الآية؟': 'How does the ayah end?',
  'اقرأ الآية جيدًا، ثم أخفِها عندما تكون جاهزًا':
      'Read the ayah well, then hide it when you are ready',
  'أي كلمة كانت في الآية؟': 'Which word was in the ayah?',
  'أنا جاهز، أخفِ الآية': 'I am ready, hide the ayah',
  'أظهر الآية من جديد': 'Show the ayah again',
  'كم مرة تظهر كلمة {0} في السورة؟':
      'How many times does the word {0} appear in the surah?',
  'اخترت {0} من {1}': 'You chose {0} of {1}',
  'امسح آخر آية': 'Remove the last ayah',
  'تعذّر تحميل البيانات المحلية.': 'Could not load the local data.',
  'حاول مجددًا': 'Try again',
  // إحصاءات ملحوظات التسميع المحلية (error_stats_page.dart).
  'إحصاءات ملحوظات التسميع': 'Recitation note statistics',
  'ملحوظاتك على جهازك فقط، لتتابع تقدمك بهدوء وتراجع درس كل نوع. لا مقارنة بأحد، وكل ملحوظة خطوة نحو إتقان أجمل.': 'Your notes stay on this device only, so you can follow your progress calmly and review the lesson for each kind. No comparison with anyone — every note is a step toward finer mastery.',
  'لا ملحوظات مسجلة بعد': 'No notes recorded yet',
  'ستظهر هنا ملحوظات تقارير تحليل حقيقية لرواية حفص بعد تسميعك، ويمكنك أيضًا إضافة علامة يدوية بنفسك. النتائج التجريبية لا تدخل هذه الإحصاءات.': 'Notes from real Hafs analysis reports will appear here after you recite, and you can also add a manual mark yourself. Experimental results never enter these statistics.',
  'إضافة علامة يدوية': 'Add a manual mark',
  'آخر ٩٠ يومًا': 'Last 90 days',
  'كل الوقت': 'All time',
  '{0} ملحوظة': '{0} notes',
  '{0} جلسة تحليل': '{0} analysis sessions',
  '{0} علامة يدوية': '{0} manual marks',
  '{0} غير مؤكدة الإسناد': '{0} with uncertain attribution',
  'اتجاه آخر ٣٠ يومًا': 'Trend of the last 30 days',
  'لا بيانات كافية بعد لعرض اتجاه عادل: نحتاج {0} جلسات تحليل و{1} آية مسمّعة على الأقل في كلٍّ من آخر ٣٠ يومًا والـ٣٠ قبلها. واصل التسميع وسيظهر الاتجاه هنا.': 'Not enough data yet for a fair trend: we need at least {0} analysis sessions and {1} recited ayahs in each of the last 30 days and the 30 before them. Keep reciting and the trend will appear here.',
  'ملحوظات أقل لكل ١٠٠ آية مسمّعة من الفترة السابقة، بارك الله فيك. واصل المراجعة بهدوء.': 'Fewer notes per 100 recited ayahs than the previous period — may Allah bless you. Keep reviewing calmly.',
  'معدل الملحوظات قريب من الفترة السابقة. الثبات مع المراجعة تقدم أيضًا.': 'Your note rate is close to the previous period. Steadiness with review is progress too.',
  'ملحوظات أكثر لكل ١٠٠ آية مسمّعة من الفترة السابقة. قد يعني ذلك مقاطع أصعب أو تدربًا أكثر، فلا لوم؛ راجع درس النوع الأكثر تكرارًا بهدوء.': 'More notes per 100 recited ayahs than the previous period. That may mean harder passages or more practice, so no blame; calmly review the lesson for your most frequent kind.',
  'آخر ٣٠ يومًا: {0} ملحوظة لكل ١٠٠ آية ({1} جلسة) · قبلها: {2} ({3} جلسة)': 'Last 30 days: {0} notes per 100 ayahs ({1} sessions) · before: {2} ({3} sessions)',
  'لا ملحوظات في هذه الفترة بعد.': 'No notes in this period yet.',
  'الأكثر تكرارًا': 'Most frequent',
  '{0} مرة': '{0} times',
  'تحليل {0} · يدوي {1}': 'Analysis {0} · manual {1}',
  'منها {0} غير مؤكدة': '{0} of them uncertain',
  'التوزيع حسب النوع': 'Distribution by kind',
  'التوزيع حسب السورة': 'Distribution by surah',
  '{0} ملحوظة · {1} جلسة تحليل': '{0} notes · {1} analysis sessions',
  '{0} لكل ١٠٠ آية': '{0} per 100 ayahs',
  'آخر ٨ أسابيع': 'Last 8 weeks',
  '{0} ملحوظة · {1} جلسة': '{0} notes · {1} sessions',
  'أحدث الملحوظات': 'Latest notes',
  'السورة {0}': 'Surah {0}',
  'يدوي': 'Manual',
  'تحليل': 'Analysis',
  'غير مؤكدة الإسناد': 'Uncertain attribution',
  'حذف هذه الملحوظة': 'Delete this note',
  'حُذفت الملحوظة.': 'Note deleted.',
  'حذف كل الملحوظات': 'Delete all notes',
  'حذف كل ملحوظات الإحصاءات؟': 'Delete all statistics notes?',
  'سيُحذف سجلّ الملحوظات وجلسات التحليل من هذا الجهاز نهائيًا، ولا يمكن التراجع. تقدمك ودروسك لا يتأثران.': 'The note log and analysis sessions will be permanently deleted from this device, with no undo. Your progress and lessons are unaffected.',
  'حُذف سجلّ الملحوظات من هذا الجهاز.':
      'The note log was deleted from this device.',
  'نوع الملحوظة': 'Note kind',
  'السورة': 'Surah',
  'رقم الآية': 'Ayah number',
  'اختر سورة وآية صحيحتين داخل المصحف.':
      'Choose a valid surah and ayah within the mushaf.',
  'حُفظت العلامة اليدوية على جهازك.': 'Manual mark saved on your device.',
  'حدود هذه الإحصاءات: ملحوظات التحليل مساعدة قد تصيب وقد تخطئ وليست حكمًا نهائيًا ولا قياسًا لدقة النموذج، والعرض على شيخ متقن هو الأصل. تُحفظ على جهازك فقط وتدخل نسختك الاحتياطية المشفرة ويشملها «حذف كل البيانات» في الإعدادات، ولا تُرسل لأي خادم. النوع غير المعروف بعد يظهر بتسمية عامة بلا درس، ويُحتفظ بأحدث {0} ملحوظة و{1} جلسة فقط.': 'Limits of these statistics: analysis notes are an aid that may be right or wrong, not a final judgment and not a measure of model accuracy; reciting to a qualified sheikh is the foundation. They are stored only on your device, included in your encrypted backup, covered by "Delete all data" in Settings, and never sent to any server. A not-yet-known kind appears with a general label and no lesson, and only the latest {0} notes and {1} sessions are kept.',
  'إحصاءات ملحوظات تسميعك ودرس كل نوع':
      'Your recitation note statistics and the lesson for each kind',
  'حُفظت ملحوظات هذا التحليل في إحصاءاتك المحلية على جهازك.': 'Notes from this analysis were saved to your local statistics on this device.',
  'عرض إحصاءات ملحوظاتي': 'View my note statistics',
  'الحساب غير مهيأ في هذا البناء بعد؛ الاستخدام كضيف كامل وكل بياناتك على جهازك.': 'The account is not set up in this build yet; guest use is complete and all your data stays on your device.',
  'أدخل بريدًا إلكترونيًا صحيحًا.': 'Enter a valid email address.',
  'كلمة المرور قصيرة أو مرفوضة؛ اختر كلمة أطول (٨ أحرف على الأقل).': 'That password is too short or was rejected; choose a longer one (at least 8 characters).',
  'البريد أو كلمة المرور غير صحيحة.': 'The email or password is incorrect.',
  'بريدك غير مؤكد بعد؛ افتح رسالة التأكيد في بريدك ثم سجّل الدخول.': 'Your email is not confirmed yet; open the confirmation message in your inbox, then sign in.',
  'هذا البريد مسجل أصلًا؛ سجّل الدخول بدل إنشاء حساب جديد.': 'This email is already registered; sign in instead of creating a new account.',
  'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول مجددًا.':
      'Too many attempts in a short time; wait a little, then try again.',
  'تعذّر الوصول إلى خادم الحساب؛ تحقق من الاتصال وحاول مجددًا. استخدامك كضيف لا يتأثر.': 'Could not reach the account server; check your connection and try again. Your guest use is unaffected.',
  'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.': 'Your session has ended; sign in again whenever you like. Your local data is unchanged.',
  'حدث خطأ في خادم الحساب؛ حاول مجددًا بعد قليل.': 'Something went wrong on the account server; try again in a little while.',
  'الحساب الاختياري': 'Optional account',
  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط، وسيُستخدم لاحقًا لمزامنة تقدمك ومتابعة عائلتك بين أجهزتك؛ لا شيء في التطبيق محجوب خلفه.': 'Your guest use is always complete and free, and your data stays on your device. The account is optional only, and will later be used to sync your progress and follow your family across your devices; nothing in the app is locked behind it.',
  'جارٍ التحقق من جلسة محفوظة على هذا الجهاز…':
      'Checking for a saved session on this device…',
  'أنت مسجّل الدخول.': 'You are signed in.',
  'أنت مسجّل الدخول بـ{0}.': 'You are signed in as {0}.',
  'جلستك محفوظة في مخزن جهازك الآمن. المزامنة لم تُفعَّل بعد؛ تقدمك وعائلتك ما زالا على هذا الجهاز فقط.': 'Your session is kept in your device\'s secure storage. Sync is not enabled yet; your progress and family are still on this device only.',
  'تسجيل الخروج': 'Sign out',
  'أُنشئ حسابك. أكّد بريدك من رسالة التأكيد المرسلة إلى {0}، ثم سجّل الدخول هنا.': 'Your account was created. Confirm your email from the confirmation message sent to {0}, then sign in here.',
  'تسجيل الدخول': 'Sign in',
  'إنشاء حساب': 'Create account',
  'البريد الإلكتروني': 'Email',
  'كلمة المرور': 'Password',
  '٨ أحرف على الأقل؛ لا تُحفظ كلمة المرور على الجهاز.':
      'At least 8 characters; the password is not stored on the device.',
  'إخفاء كلمة المرور': 'Hide password',
  'إظهار كلمة المرور': 'Show password',
  'جارٍ التنفيذ…': 'Working…',
  'إنشاء الحساب': 'Create the account',
  'بريدك وكلمة مرورك يُرسلان فقط عند ضغط الزر، إلى خادم الحساب المضبوط لهذا البناء، ولا يُحفظان على الجهاز. لا نبيع بياناتك ولا نعرض إعلانات.': 'Your email and password are sent only when you tap the button, to the account server configured for this build, and are not stored on the device. We do not sell your data and show no ads.',
  'بيانات العائلة محفوظة على هذا الجهاز فقط حتى الآن، حتى مع تسجيل الدخول؛ المزامنة لم تُفعَّل بعد. استخدم التصدير المحمي بكلمة مرور لنقلها أو حفظ نسخة احتياطية.': 'Family data is stored on this device only for now, even when signed in; sync is not enabled yet. Use the password-protected export to move it or keep a backup.',
  'جلسة الحساب الاختياري': 'Optional account session',
  'محفوظة في مخزن جهازك الآمن (توكنا دخول فقط، بلا كلمة مرور)؛ تُمسح بتسجيل الخروج أو «حذف كل البيانات»، ولا تدخل النسخة الاحتياطية.': 'Kept in your device\'s secure storage (sign-in tokens only, no password); cleared by signing out or by "Delete all data", and never included in the backup.',
  'لا جلسة حساب محفوظة على هذا الجهاز؛ الاستخدام كضيف كامل.':
      'No account session is saved on this device; guest use is complete.',
  'استعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد؛ لم يُرسل بريد ولم يُحذف حساب. استخدامك كضيف كامل وبياناتك المحلية كما هي.': 'Password recovery and account deletion are not enabled in this build yet; no email was sent and no account was deleted. Your guest use is complete and your local data is unchanged.',
  'انتظر {0} ثانية قبل طلب رسالة أخرى.':
      'Wait {0} seconds before requesting another message.',
  'أكمل التأكيد: اكتب بريد حسابك وكلمة مرورك وفعّل إقرار الحذف.': 'Complete the confirmation: type your account email and password and turn on the deletion acknowledgement.',
  'كلمة المرور غير صحيحة أو تعذّر تأكيد حسابك، فلم نكمل الحذف. إن كنت حذفته قبل قليل وانقطع الاتصال فقد يكون الحذف قد تمّ؛ سجّل الخروج وحاول الدخول للتحقق.': 'The password is incorrect or your account could not be confirmed, so we did not complete the deletion. If you deleted it moments ago and the connection dropped, the deletion may already have gone through; sign out and try signing in to check.',
  'حدود حالية صريحة: لا مزامنة بعد؛ تقدمك وعائلتك على هذا الجهاز فقط. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: no sync yet; your progress and family stay on this device only. Signing out clears the session from this device and does not touch your local data.',
  'حدود حالية صريحة: لا مزامنة بعد، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: no sync yet, and password recovery and account deletion are not enabled in this build yet, so no email is sent and no account is actually deleted. Signing out clears the session from this device and does not touch your local data.',
  'حذف الحساب': 'Delete account',
  'حُذف حسابك. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل.': 'Your account was deleted. Your local data on this device is unchanged, and your guest use is complete.',
  'نسيت كلمة المرور؟': 'Forgot your password?',
  'استعادة كلمة المرور': 'Recover password',
  'رابط الاستعادة غير صالح أو انتهت صلاحيته أو فُتح على جهاز آخر. اطلب رسالة جديدة من هذا الجهاز وافتح رابطها عليه نفسه.': 'The recovery link is invalid, has expired, or was opened on another device. Request a new message from this device and open its link on this same device.',
  'كلمتا المرور غير متطابقتين؛ أعد كتابتهما.':
      'The two passwords do not match; type them again.',
  'حدود حالية صريحة: لا مزامنة بعد، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: no sync yet, and some account services (password recovery or account deletion) are not enabled in this build yet. Signing out clears the session from this device and does not touch your local data.',
  'جارٍ التحقق من رابط الاستعادة…': 'Verifying the recovery link…',
  'غُيّرت كلمة مرورك. سجّل الدخول بها من قسم الحساب متى شئت؛ استخدامك كضيف كامل وبياناتك المحلية كما هي.': 'Your password has been changed. Sign in with it from the account section whenever you like; your guest use is complete and your local data is unchanged.',
  'تعذّر إبطال جلسات حسابك الأخرى تلقائيًا؛ إن شككت أن أحدًا يعرف كلمتك القديمة، راجع أجهزتك وسجّل الخروج منها.': 'Your other account sessions could not be revoked automatically; if you suspect someone knows your old password, review your devices and sign out on them.',
  'تعيين كلمة مرور جديدة لحساب {0}.': 'Set a new password for account {0}.',
  'تعيين كلمة مرور جديدة لحسابك.': 'Set a new password for your account.',
  'كلمة المرور الجديدة': 'New password',
  'تأكيد كلمة المرور الجديدة': 'Confirm the new password',
  'تعيين كلمة المرور الجديدة': 'Set the new password',
  'اكتب بريد حسابك وسنطلب من خادم الحساب إرسال رسالة لإعادة تعيين كلمة المرور. لن نؤكد هنا وجود حساب بهذا البريد من عدمه حمايةً لخصوصيتك.': 'Type your account email and we will ask the account server to send a password-reset message. We will not confirm here whether an account exists for this email, to protect your privacy.',
  'إن كان لهذا البريد حساب في «إصغاء»، فستصلك رسالة لإعادة تعيين كلمة المرور. تحقق من بريدك ومجلد الرسائل غير المرغوبة، وافتح رابط الرسالة على هذا الجهاز نفسه الذي طلبتها منه، ولا تشاركه مع أحد؛ الرابط مؤقت، وإن انتهت صلاحيته اطلب رسالة جديدة.': 'If an Isghaa account exists for this email, you will receive a password-reset message. Check your inbox and spam folder, open the message link on this same device you requested it from, and do not share it with anyone; the link is temporary, and if it expires, request a new message.',
  'يمكنك طلب رسالة أخرى بعد {0} ثانية.':
      'You can request another message in {0} seconds.',
  'إعادة إرسال الرسالة': 'Resend the message',
  'إرسال رسالة الاستعادة': 'Send recovery message',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب. المزامنة لم تُفعَّل بعد، فلا تقدم ولا عائلة على الخادم حاليًا.': 'Deleted permanently on the server: your account, email, session, and any server data linked to the account. Sync is not enabled yet, so no progress or family data is on the server now.',
  'يبقى على هذا الجهاز كما هو: تقدمك وخططك وعائلتك وأطفالك وتسجيلاتك وإعداداتك، ويستمر استخدامك كضيف كاملًا. ملفات الأطفال محلية بلا حسابات أطفال، فلا تُحذف بحذف حساب وليّ الأمر؛ لحذف البيانات المحلية استخدم «حذف كل البيانات» في الإعدادات.': 'Stays on this device unchanged: your progress, plans, family, children, recordings, and settings, and your guest use stays complete. Children profiles are local with no child accounts, so deleting the guardian account does not delete them; to delete local data, use "Delete all data" in Settings.',
  'قبل الحذف يمكنك حفظ نسخة احتياطية محلية مشفرة من الإعدادات، وتصدير ملف العائلة المحمي بكلمة مرور من صفحة العائلة.': 'Before deleting, you can save an encrypted local backup from Settings and export the password-protected family file from the Family page.',
  'حفظ نسخة احتياطية أولًا': 'Save a backup first',
  'لتأكيد الحذف النهائي لحساب {0}، اكتب بريد الحساب وكلمة مرورك وفعّل الإقرار.': 'To confirm permanently deleting account {0}, type the account email and your password and turn on the acknowledgement.',
  'بريد الحساب': 'Account email',
  'أفهم أن حذف الحساب نهائي ولا يمكن التراجع عنه، وأن بياناتي المحلية ستبقى على هذا الجهاز.': 'I understand that deleting the account is permanent and cannot be undone, and that my local data will stay on this device.',
  'لم يكتمل الحذف؛ حسابك وجلستك وبياناتك المحلية كما هي.': 'Deletion did not complete; your account, session, and local data are unchanged.',
  'حُذف حسابك نهائيًا. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل ومجاني.': 'Your account was permanently deleted. Your local data on this device is unchanged, and your guest use is complete and free.',
  'تعذّر مسح جلسة الحساب من مخزن هذا الجهاز الآمن؛ سجّل الخروج أو استخدم «حذف كل البيانات» في الإعدادات لمسحها.': 'The account session could not be cleared from this device secure storage; sign out or use "Delete all data" in Settings to clear it.',
  'متابعة الحذف': 'Continue deletion',
  'رجوع': 'Back',
  'جارٍ حذف الحساب…': 'Deleting account…',
  'المزامنة غير مهيأة في هذا البناء بعد؛ تقدمك على جهازك واستخدامك كضيف كامل.': 'Sync is not set up in this build yet; your progress stays on your device and guest use is complete.',
  'سجّل الدخول أولًا لمزامنة تقدمك؛ استخدامك كضيف كامل وتقدمك على جهازك.': 'Sign in first to sync your progress; guest use is complete and your progress stays on your device.',
  'حالة المزامنة على هذا الجهاز مرتبطة بحساب آخر، فلم تُزامَن أي بيانات حمايةً لتقدمك. يمكنك إعادة ضبط حالة المزامنة بعد قراءة التنبيه.': 'The sync state on this device is linked to another account, so nothing was synced, to protect your progress. You can reset the sync state after reading the notice.',
  'حالة المزامنة المحفوظة على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن أي بيانات. يمكنك إعادة ضبطها بعد قراءة التنبيه؛ تقدمك المحلي لن يُحذف.': 'The saved sync state on this device is damaged or from an unknown version, so nothing was synced. You can reset it after reading the notice; your local progress will not be deleted.',
  'تعذّر الوصول إلى خادم المزامنة؛ تحقق من الاتصال ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Could not reach the sync server; check your connection and try again. Your local progress is unchanged.',
  'محاولات مزامنة كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Too many sync attempts in a short time; wait a little, then try again. Your local progress is unchanged.',
  'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Your session has ended or was rejected by the server; sign in again, then try again. Your local progress is unchanged.',
  'حدث خطأ في خادم المزامنة؛ أعد المحاولة بعد قليل. تقدمك المحلي كما هو.': 'Something went wrong on the sync server; try again in a little while. Your local progress is unchanged.',
  'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ تقدمك المحلي كما هو. أعد المحاولة لاحقًا.': 'Unexpected data arrived from the server and was rejected in full; your local progress is unchanged. Try again later.',
  'تعذّر حفظ حالة المزامنة على هذا الجهاز؛ أعد المحاولة وستتقارب المزامنة بأمان دون فقدان تقدمك.': 'The sync state could not be saved on this device; try again and sync will converge safely without losing your progress.',
  'إعادة ضبط حالة المزامنة؟': 'Reset the sync state?',
  'لن يُحذف تقدمك على هذا الجهاز ولن تُرسل أي بيانات الآن. لكن عند أول مزامنة تالية سيُدمج تقدم هذا الجهاز الحالي مع حسابك الحالي وقد يُرفع إليه، فلا تتابع إن كان هذا التقدم يخص شخصًا آخر.': 'Your progress on this device will not be deleted and nothing will be sent now. But at the next sync, this device\'s current progress will be merged with your current account and may be uploaded to it, so do not continue if this progress belongs to someone else.',
  'إعادة الضبط': 'Reset',
  'جارٍ مزامنة تقدمك… لا تغلق التطبيق حتى تنتهي.':
      'Syncing your progress… do not close the app until it finishes.',
  'جارٍ التحقق من جلستك قبل إتاحة المزامنة…':
      'Checking your session before enabling sync…',
  'جارٍ تنفيذ عملية حساب…': 'Working on your account…',
  'غير مسجّل الدخول: المزامنة متاحة بعد تسجيل الدخول فقط، واستخدامك كضيف كامل وتقدمك محفوظ على جهازك.': 'Not signed in: sync is available only after signing in, guest use is complete, and your progress is kept on your device.',
  'نجحت المزامنة في {0}.': 'Sync succeeded at {0}.',
  'جاهز للمزامنة. لن يحدث شيء حتى تضغط الزر؛ لا مزامنة تلقائية.': 'Ready to sync. Nothing happens until you tap the button; there is no automatic sync.',
  'مزامنة تقدمي': 'Sync my progress',
  'تُزامَن فقط الآيات المحفوظة والإشارات المرجعية وآخر موضع قراءة وخطة الحفظ وإحصاءات نشاط يومية مجمّعة لحسابك، ولا تُزامَن العائلة أو إعدادات التطبيق أو الأذكار أو ملحوظات الأخطاء أو التسجيلات أو إشارات تسميع الذكاء الاصطناعي.': 'Only your memorized ayahs, bookmarks, last reading position, memorization plan, and daily aggregated activity statistics are synced for your account. Family, app settings, adhkar, error notes, recordings, and AI tasmee signals are not synced.',
  'مزامنة خطة الحفظ والإحصاءات غير مفعّلة على الخادم بعد؛ زومنت آياتك وموضعك فقط، وخطتك وإحصاءاتك على جهازك كما هي.': 'Memorization-plan and statistics sync is not enabled on the server yet; only your ayahs and position were synced, and your plan and statistics stay on your device as they are.',
  'خطة الحفظ على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن ولم تُمسّ؛ زومنت آياتك وموضعك وإحصاءاتك.': 'The memorization plan on this device is damaged or from an unknown version, so it was not synced or touched; your ayahs, position, and statistics were synced.',
  'خطة الحفظ على هذا الجهاز أكبر من حدّ المزامنة، فبقيت محلية كاملة ولم تُزامَن؛ زومنت آياتك وموضعك وإحصاءاتك.': 'The memorization plan on this device is larger than the sync limit, so it stayed fully local and was not synced; your ayahs, position, and statistics were synced.',
  'زومنت خطة الحفظ وإحصاءات النشاط اليومية أيضًا.':
      'Your memorization plan and daily activity statistics were synced too.',
  'آخر مزامنة ناجحة: {0}': 'Last successful sync: {0}',
  'رُفعت {0} علامة ونُزّلت {1} علامة.':
      '{0} marks uploaded and {1} marks downloaded.',
  'حُذفت {0} علامة على هذا الجهاز و{1} على الخادم احترامًا لحذف صريح من أحد أجهزتك.': '{0} marks were deleted on this device and {1} on the server, honoring an explicit deletion from one of your devices.',
  'غيّرت تقدمك أثناء المزامنة؛ حُفظ تعديلك على هذا الجهاز وسيُزامَن عند ضغطك الزر مجددًا.': 'You changed your progress during sync; your change is kept on this device and will sync when you tap the button again.',
  'جارٍ مزامنة التقدم…': 'Syncing progress…',
  'مزامنة التقدم مجددًا': 'Sync progress again',
  'مزامنة التقدم الآن': 'Sync progress now',
  'إعادة ضبط حالة المزامنة': 'Reset sync state',
  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط لمزامنة تقدمك عند ضغطك زر المزامنة بنفسك، ولا شيء في التطبيق محجوب خلفه.': 'Your guest use is always complete and free, and your data stays on your device. The account is optional only for syncing your progress when you tap the sync button yourself, and nothing in the app is locked behind it.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, and your family stays on this device only. Signing out clears the session from this device and does not touch your local data.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, your family stays on this device only, and password recovery and account deletion are not enabled in this build yet, so no email is sent and no account is actually deleted. Signing out clears the session from this device and does not touch your local data.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, your family stays on this device only, and some account services (password recovery or account deletion) are not enabled in this build yet. Signing out clears the session from this device and does not touch your local data.',
  'جلستك محفوظة في مخزن جهازك الآمن. عائلتك ما زالت على هذا الجهاز فقط، وتقدمك لا يُزامَن إلا عند ضغطك زر المزامنة أدناه.': 'Your session is kept in your device\'s secure storage. Your family is still on this device only, and your progress is synced only when you tap the sync button below.',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب، ومنها تقدمك المُزامَن إن كنت قد زامنته. عائلتك ليست على الخادم.': 'Deleted permanently on the server: your account, email, session, and any server data linked to the account, including your synced progress if you synced it. Your family is not on the server.',
  'بيانات العائلة محفوظة على هذا الجهاز فقط حتى الآن، حتى مع تسجيل الدخول؛ مزامنة العائلة لم تُفعَّل بعد. استخدم التصدير المحمي بكلمة مرور لنقلها أو حفظ نسخة احتياطية.': 'Family data is stored on this device only for now, even when signed in; family sync is not enabled yet. Use the password-protected export to move it or keep a backup.',
  'حذف الحساب نهائيًا': 'Delete account permanently',
  'أنا ولي أمر الطفل، وأوافق على إنشاء هذا الملف المحلي على هذا الجهاز.': 'I am the child\'s guardian, and I agree to creating this local profile on this device.',
  'يلزم تأكيد موافقة ولي الأمر للمتابعة.':
      'Guardian consent confirmation is required to continue.',
  'احتفظ بالرقم السري: إن نسيته، أغلق التطبيق وافتحه من جديد ثم احذف بيانات «وضع الأطفال» وحدها من الإعدادات ← الخصوصية، وأعد الإعداد. بقية بياناتك لا تُمس.': 'Keep the PIN safe: if you forget it, close and reopen the app, then delete only the "Kids mode" data from Settings → Privacy and set it up again. Your other data is untouched.',
  'اختر رقمًا أقل توقّعًا: لا أرقام متطابقة ولا متسلسلة مثل ١٢٣٤.': 'Choose a less predictable PIN: no repeated or sequential digits like 1234.',
  'الاسم المستعار حتى ٣٠ حرفًا.': 'The nickname can be up to 30 characters.',
  'حذف ملف الطفل؟': 'Delete the child\'s profile?',
  'سيُحذف ملف الطفل ونجومه وتقدمه ورقم ولي الأمر من هذا الجهاز نهائيًا، ولا يمكن التراجع.': 'The child\'s profile, stars, progress, and the parent PIN will be permanently deleted from this device. This cannot be undone.',
  'أنا ولي أمر هذا الابن/الابنة أو أضيفه بموافقة ولي أمره.': 'I am this child\'s guardian, or I am adding them with their guardian\'s consent.',
  'يلزم تأكيد موافقة ولي الأمر قبل إضافة ابن/ابنة.':
      'Guardian consent confirmation is required before adding a child.',
  'ولي الأمر يجب أن يكون بالغًا (١٨ سنة فأكثر) إن ذُكر عمره.':
      'A guardian must be an adult (18 or older) if their age is given.',
  'يوجد أبناء بلا ولي أمر مسجَّل: أضف فردًا بدور «ولي أمر» لمتابعتهم والإشراف عليهم.': 'There are children with no registered guardian: add a member with the "Guardian" role to follow and supervise them.',
  'حذف بيانات {0}؟': 'Delete {0} data?',
  'ستُحذف هذه البيانات من هذا الجهاز نهائيًا وحدها، ولا تُمس بقية بياناتك. لا يمكن التراجع.': 'Only this data will be permanently deleted from this device; your other data is untouched. This cannot be undone.',
  'حذف هذه البيانات وحدها': 'Delete only this data',
  'حُذفت بيانات {0}.': '{0} data deleted.',
  // عائلة الخادم وموافقة مشاركة تقدم الطفل (family_sync_page.dart).
  'مزامنة العائلة غير مهيأة في هذا البناء بعد؛ عائلتك على جهازك واستخدامك كضيف كامل.': 'Family sync is not configured in this build yet; your family stays on your device and your guest use is complete.',
  'سجّل الدخول أولًا لاستخدام عائلة الخادم؛ استخدامك كضيف كامل وعائلتك المحلية على جهازك.': 'Sign in first to use the server family; your guest use is complete and your local family stays on your device.',
  'تحقق من المدخلات: الاسم والعمر والأرقام ضمن الحدود الموضحة، ثم أعد المحاولة.': 'Check the inputs: name, age, and numbers within the shown limits, then try again.',
  'تعذّر الوصول إلى خادم العائلة؛ تحقق من الاتصال ثم أعد المحاولة. بياناتك المحلية كما هي.': 'Could not reach the family server; check your connection and try again. Your local data is unchanged.',
  'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة.':
      'Too many attempts in a short time; wait a little and try again.',
  'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة.':
      'Your session ended or the server rejected it; sign in again and retry.',
  'الخادم رفض هذا الفعل لصلاحيتك في هذه العائلة؛ حدّث القائمة ثم تحقق من دورك.': 'The server refused this action for your role in this family; refresh the list and check your role.',
  'حدث خطأ في خادم العائلة؛ أعد المحاولة بعد قليل.':
      'A family server error occurred; try again shortly.',
  'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ أعد المحاولة لاحقًا.': 'Unexpected data arrived from the server, so we rejected it entirely; try again later.',
  'لا موافقة نشطة على مشاركة تقدم هذا الطفل، فلم يُرفع شيء. امنح الموافقة الصريحة أولًا إن أردت المشاركة.': 'There is no active consent to share this child\'s progress, so nothing was uploaded. Grant explicit consent first if you want sharing.',
  'موافقة مشاركة تقدم الأطفال غير مفعّلة على الخادم بعد، فلا يُرفع تقدم أي طفل. إدارة العائلة والدعوات تعمل، والمشاركة تنتظر تفعيل الموافقة خادميًا.': 'Child progress-sharing consent is not enabled on the server yet, so no child progress is uploaded. Family and invite management work; sharing waits for consent to be enabled on the server.',
  'هذا الحساب لا يملك منح هذه الموافقة أو تأكيدها أو إلغاءها؛ حدّث القائمة وتحقق من الدور.': 'This account cannot grant, confirm, or revoke this consent; refresh the list and check the role.',
  'كود الدعوة غير صالح أو منتهٍ أو استُخدم من قبل؛ اطلب كودًا جديدًا من ولي الأمر.': 'The invite code is invalid, expired, or already used; ask the guardian for a new code.',
  'أنت عضو في هذه العائلة أصلًا؛ حدّث القائمة لتراها.':
      'You are already a member of this family; refresh the list to see it.',
  'هذا آخر ولي أمر في العائلة، فلا يُزال ولا يُخفَض دوره. ادعُ ولي أمر آخر أولًا أو احذف العائلة.': 'This is the last guardian in the family, so they cannot be removed or demoted. Invite another guardian first or delete the family.',
  'بلغت حدًا خادميًا (أعضاء العائلة أو عدد عائلات ولي الأمر)؛ احذف ما لا تحتاجه ثم أعد المحاولة.': 'You reached a server limit (family members or guardian families); delete what you do not need and try again.',
  'النقاط وهدف الورد بيد ولي الأمر وقد تغيّرا على الخادم؛ حدّث القائمة ثم أعد المحاولة.': 'Points and the wird target are guardian-controlled and changed on the server; refresh the list and try again.',
  'حدث تعارض على الخادم أثناء الفعل؛ حدّث القائمة ثم أعد المحاولة.': 'A server conflict happened during the action; refresh the list and try again.',
  'لم يعد هذا العنصر موجودًا على الخادم، ربما حُذف من جهاز آخر؛ حدّث القائمة.': 'This item no longer exists on the server, perhaps deleted from another device; refresh the list.',
  'عائلة الخادم (اختيارية)': 'Server family (optional)',
  'عائلة مستقلة على الخادم لأولياء الأمور والأبناء المرتبطين بحسابات، بأفعال صريحة فقط. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا من هنا، وتقدم أي طفل لا يُشارك إلا بموافقة صريحة مسجلة يمكن إلغاؤها وحذف ملخصها في أي وقت.': 'A separate server family for guardians and account-linked children, by explicit actions only. Your local family on this device is never uploaded from here, and no child\'s progress is shared except with recorded explicit consent that can be revoked and its summary deleted at any time.',
  'جارٍ تنفيذ فعل العائلة على الخادم…':
      'Running the family action on the server…',
  'القائمة المعروضة قديمة لأن إعادة تحميلها فشلت؛ حدّثها قبل أي فعل جديد.': 'The shown list is stale because reloading it failed; refresh it before any new action.',
  'حُمّلت عائلاتك من الخادم.': 'Your families were loaded from the server.',
  'تحميل عائلاتي من الخادم': 'Load my families from the server',
  'تحديث القائمة': 'Refresh the list',
  'إنشاء عائلة خادمية': 'Create a server family',
  'قبول دعوة': 'Accept an invite',
  'لا عائلات خادمية لهذا الحساب بعد. أنشئ عائلة أو اقبل دعوة ولي أمر.': 'No server families for this account yet. Create a family or accept a guardian\'s invite.',
  'أنت ولي أمر': 'You are a guardian',
  'أنت ابن/ابنة': 'You are a child',
  'إعادة تسمية': 'Rename',
  'إضافة طفل بلا حساب': 'Add a child without an account',
  'دعوة بحساب': 'Invite by account',
  'مغادرة العائلة': 'Leave the family',
  'حذف العائلة': 'Delete the family',
  'الدعوات القائمة': 'Active invites',
  'طفل يديره ولي أمر (بلا حساب)': 'Guardian-managed child (no account)',
  'طفل مرتبط بحساب': 'Account-linked child',
  '{0} (أنت)': '{0} (you)',
  '{0} سنة': '{0} years old',
  'لا ملخص تقدم مشارك على الخادم.': 'No shared progress summary on the server.',
  'ملخص موجود على الخادم لكنه محجوب حتى تفعيل موافقة مشاركة نشطة.': 'A summary exists on the server but is withheld until active sharing consent is in place.',
  'موافقة مشاركة نشطة منذ {0}': 'Sharing consent active since {0}',
  'بانتظار تأكيد ولي الأمر بعد منح صاحب المقعد':
      'Waiting for guardian confirmation after the seat holder granted',
  'لا موافقة مشاركة: تقدم هذا الطفل لا يُرفع':
      'No sharing consent: this child\'s progress is not uploaded',
  'الموافقة غير مفعّلة خادميًا بعد: لا مشاركة':
      'Consent not enabled on the server yet: no sharing',
  'دعوة بدور ولي أمر': 'Invite with guardian role',
  'دعوة بدور ابن/ابنة': 'Invite with child role',
  'صالحة حتى {0} • استخدام واحد': 'Valid until {0} • single use',
  'منتهية أو مستخدمة • انتهت {0}': 'Expired or used • ended {0}',
  'إلغاء الدعوة': 'Revoke the invite',
  'إلغاء هذه الدعوة؟': 'Revoke this invite?',
  'سيتوقف كودها عن العمل فورًا ولا يستطيع أحد الانضمام به. يمكنك إنشاء دعوة جديدة عند الحاجة.': 'Its code stops working immediately and nobody can join with it. You can create a new invite when needed.',
  'أُلغيت الدعوة.': 'The invite was revoked.',
  'منح موافقة مشاركة التقدم': 'Grant progress-sharing consent',
  'تأكيد موافقة ولي الأمر': 'Confirm guardian consent',
  'إلغاء الموافقة وحذف الملخص': 'Revoke consent and delete the summary',
  'تحديث الملخص المشارك': 'Update the shared summary',
  'حذف الملخص من الخادم': 'Delete the summary from the server',
  'تعديل الاسم/العمر': 'Edit name/age',
  'ترقية إلى ولي أمر': 'Promote to guardian',
  'خفض إلى ابن/ابنة': 'Demote to child',
  'فك ربط الحساب': 'Unlink the account',
  'إزالة من العائلة': 'Remove from the family',
  'إجراءات {0}': 'Actions for {0}',
  'تأكيد موافقة ولي الأمر؟': 'Confirm guardian consent?',
  'منح صاحب المقعد موافقته على مشاركة ملخص تقدمه (آيات محفوظة وورد ونقاط فقط) مع أولياء أمور هذه العائلة. تأكيدك كولي أمر يفعّل المشاركة، ويمكن إلغاؤها وحذف الملخص في أي وقت.': 'The seat holder granted consent to share their progress summary (memorized ayahs, wird, and points only) with this family\'s guardians. Your guardian confirmation activates sharing, and it can be revoked and the summary deleted at any time.',
  'تأكيد الموافقة': 'Confirm consent',
  'فُعّلت موافقة مشاركة التقدم.': 'Progress-sharing consent was activated.',
  'إلغاء الموافقة وحذف الملخص؟': 'Revoke consent and delete the summary?',
  'ستتوقف مشاركة تقدم هذا الطفل فورًا ويُحذف ملخصه من الخادم نهائيًا. البيانات المحلية على الأجهزة لا تُمس، ويمكن منح موافقة جديدة لاحقًا.': 'Sharing this child\'s progress stops immediately and their summary is permanently deleted from the server. Local data on devices is untouched, and new consent can be granted later.',
  'إلغاء وحذف': 'Revoke and delete',
  'أُلغيت الموافقة وحُذف الملخص من الخادم.':
      'Consent was revoked and the summary deleted from the server.',
  'حذف الملخص من الخادم؟': 'Delete the summary from the server?',
  'سيُحذف ملخص التقدم المشارك لهذا العضو من الخادم، وتبقى الموافقة كما هي فيمكن دفع ملخص جديد لاحقًا. البيانات المحلية لا تُمس.': 'This member\'s shared progress summary will be deleted from the server, and consent stays as is so a new summary can be pushed later. Local data is untouched.',
  'حذف الملخص': 'Delete the summary',
  'حُذف الملخص من الخادم.': 'The summary was deleted from the server.',
  'ترقية إلى ولي أمر؟': 'Promote to guardian?',
  'سيصبح هذا الحساب ولي أمر في العائلة: يرى ملخصات الأبناء المشاركة بموافقة، ويدير الأعضاء والدعوات. لا ترقية إلا لحساب تثق به تمامًا.': 'This account becomes a guardian in the family: it sees children\'s consented shared summaries and manages members and invites. Only promote an account you fully trust.',
  'ترقية': 'Promote',
  'رُقّي العضو إلى ولي أمر.': 'The member was promoted to guardian.',
  'خفض إلى ابن/ابنة؟': 'Demote to child?',
  'سيفقد هذا الحساب صلاحيات ولي الأمر، ويُحذف ملخص تقدمه المشارك وموافقته إن وجدت لأن أساس المشاركة تغيّر. آخر ولي أمر لا يُخفَض.': 'This account loses guardian powers, and its shared progress summary and consent, if any, are deleted because the sharing basis changed. The last guardian cannot be demoted.',
  'خفض الدور': 'Demote',
  'خُفض دور العضو إلى ابن/ابنة.': 'The member\'s role was demoted to child.',
  'فك ربط الحساب؟': 'Unlink the account?',
  'سيصبح المقعد طفلًا يديره ولي أمر بلا حساب، وتُحذف موافقة المشاركة وملخص التقدم من الخادم لأن أساس الموافقة تغيّر. حساب الطفل وتقدمه الشخصي لا يُمسّان.': 'The seat becomes a guardian-managed child without an account, and sharing consent and the progress summary are deleted from the server because the consent basis changed. The child\'s account and personal progress are untouched.',
  'فك الربط': 'Unlink',
  'فُك ربط الحساب عن المقعد.': 'The account was unlinked from the seat.',
  'إزالة من العائلة؟': 'Remove from the family?',
  'سيُحذف مقعد هذا العضو وملخص تقدمه وموافقته من الخادم نهائيًا. إن كان مرتبطًا بحساب بقي حسابه وتقدمه الشخصي كما هما خارج العائلة.': 'This member\'s seat, progress summary, and consent are permanently deleted from the server. If linked to an account, their account and personal progress stay as they are outside the family.',
  'إزالة العضو': 'Remove the member',
  'أُزيل العضو من العائلة.': 'The member was removed from the family.',
  'مغادرة هذه العائلة؟': 'Leave this family?',
  'ستفقد صلاحيات ولي الأمر في هذه العائلة. إن كنت آخر ولي أمر فلن تتم المغادرة: ادعُ ولي أمر آخر أولًا أو احذف العائلة. حسابك وتقدمك الشخصي لا يُمسّان.': 'You lose guardian powers in this family. If you are the last guardian, leaving will not happen: invite another guardian first or delete the family. Your account and personal progress are untouched.',
  'سيُحذف مقعدك وملخص تقدمك المشارك وموافقتك من هذه العائلة نهائيًا. حسابك وتقدمك الشخصي على جهازك لا يُمسّان.': 'Your seat, shared progress summary, and consent are permanently deleted from this family. Your account and personal progress on your device are untouched.',
  'مغادرة': 'Leave',
  'غادرت العائلة.': 'You left the family.',
  'ستصبح ولي أمر هذه العائلة. لا يُرفع أي تقدم طفل عند الإنشاء؛ المشاركة لاحقًا بموافقة صريحة لكل طفل.': 'You become this family\'s guardian. No child progress is uploaded at creation; sharing later needs explicit consent per child.',
  'اسم العائلة': 'Family name',
  'اسمك في العائلة (اختياري)': 'Your name in the family (optional)',
  'اسم العائلة مطلوب ضمن الحد الموضح.':
      'A family name within the shown limit is required.',
  'أُنشئت العائلة الخادمية.': 'The server family was created.',
  'إنشاء العائلة': 'Create the family',
  'قبول دعوة عائلة': 'Accept a family invite',
  'قبول الدعوة انضمام إلى العائلة فقط، وليس موافقة على مشاركة تقدمك. لن يُشارك ملخص تقدمك إلا بموافقة صريحة منفصلة منك، ويمكنك مغادرة العائلة في أي وقت.': 'Accepting an invite is joining the family only, not consent to share your progress. Your progress summary is shared only with separate explicit consent from you, and you can leave the family at any time.',
  'كود الدعوة': 'Invite code',
  'انضممت إلى العائلة. تقدمك غير مشارك حتى تمنح موافقة صريحة.': 'You joined the family. Your progress is not shared until you grant explicit consent.',
  'انضمام': 'Join',
  'إعادة تسمية العائلة': 'Rename the family',
  'أُعيدت تسمية العائلة.': 'The family was renamed.',
  'حذف العائلة نهائيًا؟': 'Delete the family permanently?',
  'سيُحذف من الخادم نهائيًا: العائلة وكل مقاعدها وملخصات تقدمها وموافقاتها ودعواتها. حسابات الأعضاء وتقدمهم الشخصي وبياناتهم المحلية لا تُمس. اكتب اسم العائلة للتأكيد.': 'Permanently deleted from the server: the family and all its seats, progress summaries, consents, and invites. Members\' accounts, personal progress, and local data are untouched. Type the family name to confirm.',
  'حُذفت العائلة من الخادم.': 'The family was deleted from the server.',
  'حذف العائلة نهائيًا': 'Delete the family permanently',
  'مقعد لطفل قاصر تديره أنت بلا حساب له. إضافة المقعد وحدها لا ترفع أي تقدم؛ المشاركة بعدها بموافقة صريحة منفصلة. البالغ ينضم بدعوة بحسابه ويوافق بنفسه.': 'A seat for a minor child you manage, without an account for them. Adding the seat alone uploads no progress; sharing after that needs separate explicit consent. An adult joins by invite with their account and consents themselves.',
  'اسم الطفل': 'Child\'s name',
  'أنا ولي أمر هذا الطفل القاصر، وأضيفه بموافقتي كولي أمره.': 'I am this minor child\'s guardian, and I add them with my consent as their guardian.',
  'تحقق من اسم الطفل وعمره: قاصر دون ١٨ إن ذُكر العمر.':
      'Check the child\'s name and age: a minor under 18 if age is given.',
  'أُضيف مقعد الطفل. تقدمه غير مشارك حتى تمنح موافقة صريحة.': 'The child seat was added. Their progress is not shared until you grant explicit consent.',
  'إضافة الطفل': 'Add the child',
  'تغيير العمر قد يغيّر أساس موافقة المشاركة فيحذف الخادم الموافقة أو الملخص حمايةً للطفل، ويلزم منح جديد صريح عند الحاجة.': 'Changing the age may change the sharing-consent basis, so the server deletes the consent or summary to protect the child, and a new explicit grant is needed when required.',
  'تحقق من الاسم والعمر ضمن الحدود الموضحة.':
      'Check the name and age within the shown limits.',
  'حُدّث العضو.': 'The member was updated.',
  'كود أحادي الاستخدام ينضم به حساب واحد بالدور المختار. من يملك الكود يستطيع الانضمام حتى انتهائه، فشاركه مع صاحبه فقط. الانضمام لا يشارك تقدم المنضم؛ الموافقة خطوة منفصلة منه.': 'A single-use code one account joins with, in the chosen role. Whoever holds the code can join until it expires, so share it only with its owner. Joining does not share the joiner\'s progress; consent is a separate step by them.',
  'حساس ككلمة مرور: يرى ملخصات الأبناء المشاركة ويدير العائلة.': 'Sensitive like a password: sees children\'s shared summaries and manages the family.',
  'صلاحية الكود': 'Code validity',
  '٢٤ ساعة': '24 hours',
  '٤٨ ساعة': '48 hours',
  '٧ أيام': '7 days',
  'إنشاء الكود': 'Create the code',
  'يُعرض هذا الكود مرة واحدة ولا يُحفظ على الجهاز. شاركه مع صاحب الدعوة فقط، وألغِ الدعوة من القائمة إن وصل لغيره.': 'This code is shown once and is not stored on the device. Share it only with the invitee, and revoke the invite from the list if it reaches someone else.',
  'نُسخ الكود.': 'The code was copied.',
  'نسخ الكود': 'Copy the code',
  'تم': 'Done',
  'موافقة مشاركة تقدم الطفل': 'Child progress-sharing consent',
  'بصفتك ولي أمر {0}، ستمنح موافقة صريحة على مشاركة ملخص تقدمه مع أولياء أمور هذه العائلة على الخادم.': 'As {0}\'s guardian, you will grant explicit consent to share their progress summary with this family\'s guardians on the server.',
  'ستمنح موافقة صريحة على مشاركة ملخص تقدمك مع أولياء أمور هذه العائلة على الخادم.': 'You will grant explicit consent to share your progress summary with this family\'s guardians on the server.',
  'يُشارك فقط: عدد الآيات المحفوظة، وهدف الورد ومنجزه، والنقاط. لا تُشارك الآيات المفصلة ولا التسجيلات ولا ملحوظات الأخطاء ولا الموقع، وتبقى بيانات الجهاز المحلية كما هي.': 'Shared only: memorized ayah count, wird target and done, and points. Detailed ayahs, recordings, error notes, and location are not shared, and local device data stays as it is.',
  'لأن العمر المذكور دون ١٨، لن تفعّل المشاركة إلا بعد تأكيد ولي أمر في العائلة أيضًا. ويمكن إلغاء الموافقة وحذف الملخص من الخادم في أي وقت.': 'Because the stated age is under 18, sharing activates only after a family guardian also confirms. Consent can be revoked and the summary deleted from the server at any time.',
  'يمكن إلغاء هذه الموافقة وحذف الملخص من الخادم في أي وقت، من صاحب المقعد أو أي ولي أمر في العائلة.': 'This consent can be revoked and the summary deleted from the server at any time, by the seat holder or any family guardian.',
  'أنا ولي أمر هذا الطفل القاصر، وأوافق على مشاركة ملخص تقدمه كما هو موضح.': 'I am this minor child\'s guardian, and I consent to sharing their progress summary as described.',
  'أفهم ما سيُشارك ولمن، وأوافق على مشاركة ملخص تقدمي كما هو موضح.': 'I understand what will be shared and with whom, and I consent to sharing my progress summary as described.',
  'سُجلت موافقتك وبانتظار تأكيد ولي الأمر.':
      'Your consent was recorded and waits for guardian confirmation.',
  'سُجلت موافقة المشاركة. لم يُرفع تقدم بعد؛ ادفع الملخص بفعل صريح.': 'Sharing consent was recorded. No progress was uploaded yet; push the summary by an explicit action.',
  'منح الموافقة': 'Grant consent',
  'سيُرفع هذا الملخص فقط إلى الخادم ويراه أولياء أمور العائلة. أرقامك المحلية على الجهاز لا تتغير.': 'Only this summary is uploaded to the server and seen by the family guardians. Your local numbers on the device do not change.',
  'هدف ورد اليوم بالآيات': 'Today\'s wird target in ayahs',
  'منجز ورد اليوم بالآيات': 'Today\'s wird done in ayahs',
  'نقاط تشجيعية': 'Encouragement points',
  'النقاط وهدف الورد يضبطهما ولي الأمر، فيبقيان كما هما على الخادم.': 'Points and the wird target are set by the guardian, so they stay as they are on the server.',
  'كل الحقول أرقام ضمن الحدود الموضحة.':
      'All fields are numbers within the shown limits.',
  'رُفع الملخص المشارك إلى الخادم.':
      'The shared summary was uploaded to the server.',
  'رفع الملخص': 'Upload the summary',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, your local family on this device is never uploaded, and the server family works by explicit actions with sharing consent per child. Signing out clears the session from this device and does not touch your local data.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, your local family on this device is never uploaded, the server family works by explicit actions with sharing consent per child, and some account services (password recovery or account deletion) are not enabled in this build yet. Signing out clears the session from this device and does not touch your local data.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Current limits, plainly: progress sync is by explicit button only with no automatic sync, your local family on this device is never uploaded, the server family works by explicit actions with sharing consent per child, and password recovery and account deletion are not enabled in this build yet, so no email is sent and no account is actually deleted. Signing out clears the session from this device and does not touch your local data.',
  'جلستك محفوظة في مخزن جهازك الآمن. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وتقدمك وعائلة الخادم لا يتحركان إلا بأفعالك الصريحة أدناه.': 'Your session is kept in your device\'s secure storage. Your local family on this device is never uploaded, and your progress and server family move only by your explicit actions below.',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب، ومنها تقدمك المُزامَن ومقاعدك في عائلات الخادم وموافقات منحتها ودعوات أنشأتها. إن كنت ولي الأمر الوحيد حُذفت العائلة كلها بملخصاتها، وإن بقي أولياء آخرون بقيت العائلة بدونك.': 'Deleted permanently on the server: your account, email, session, and any server data linked to the account, including your synced progress, your seats in server families, consents you granted, and invites you created. If you are the only guardian, the whole family with its summaries is deleted; if other guardians remain, the family stays without you.',
  'بيانات العائلة المحلية هذه محفوظة على هذا الجهاز فقط ولا تُرفع أبدًا، حتى مع تسجيل الدخول. عائلة الخادم الاختيارية في قسم الحساب أعلاه مساحة مستقلة بأفعال صريحة وموافقة مشاركة لكل طفل. استخدم التصدير المحمي بكلمة مرور لنقل العائلة المحلية أو حفظ نسخة احتياطية.': 'This local family data is stored on this device only and is never uploaded, even when signed in. The optional server family in the account section above is a separate space with explicit actions and sharing consent per child. Use the password-protected export to move the local family or keep a backup.',
  // Quiz generated questions (prompt/explanation/source/options),
  // adhkar category titles, and ExamsPage topic chips: interface
  // chrome around religious content, localized like the rest of the
  // UI; ayah/dhikr quotes themselves stay Arabic RTL.
  'أكمل الآية:': 'Complete the ayah:',
  'الآية كاملة: «{0}» — سورة {1}، الآية {2}.':
      'The full ayah: “{0}” — Surah {1}, ayah {2}.',
  'سورة {0}، الآية {1} — المصحف المحلي': 'Surah {0}, ayah {1} — local mushaf',
  'هذه الآية من أي سورة؟': 'Which surah is this ayah from?',
  'هذه الآية {0} من سورة {1}، وهي في الجزء {2}.':
      'This is ayah {0} of Surah {1}, in juz {2}.',
  'سورة {0}: هل هي مكية أم مدنية؟': 'Surah {0}: is it Makki or Madani?',
  'سورة {0} سورة {1} كما في بيانات المصحف المحلي، وترتيبها في المصحف {2}، وترتيب نزولها {3}.': 'Surah {0} is {1} in the local mushaf data; it is number {2} in the mushaf and {3} in revelation order.',
  'بيانات سورة {0} — المصحف المحلي': 'Surah {0} data — local mushaf',
  'ما ترتيب سورة {0} في المصحف؟': "What is Surah {0}'s order in the mushaf?",
  'سورة {0} هي السورة رقم {1} في المصحف، وعدد آياتها {2}، وهي {3}.':
      'Surah {0} is surah number {1} in the mushaf, has {2} ayahs, and is {3}.',
  'في أي جزء تبدأ سورة {0}؟': 'In which juz does Surah {0} begin?',
  'تبدأ سورة {0} في الجزء {1}، وهي السورة رقم {2} في المصحف.':
      'Surah {0} begins in juz {1} and is surah number {2} in the mushaf.',
  'كم عدد آيات سورة {0}؟': 'How many ayahs does Surah {0} have?',
  'عدد آيات سورة {0} هو {1} آية كما في المصحف المحلي، وهي {2}.':
      'Surah {0} has {1} ayahs in the local mushaf, and is {2}.',
  'أكمل الذكر من «{0}»:': 'Complete the dhikr from “{0}”:',
  'الذكر من «{0}»{1}: «{2}»': 'The dhikr from “{0}”{1}: “{2}”',
  'كم مرة يُكرَّر هذا الذكر في «{0}»؟':
      'How many times is this dhikr repeated in “{0}”?',
  'عدد تكرار هذا الذكر في «{0}» هو {1}{2}.':
      'This dhikr is repeated {1} times in “{0}”{2}.',
  '{0}{1} — الأذكار المحلية': '{0}{1} — local adhkar',
  'مكية': 'Makki',
  'مدنية': 'Madani',
  'الجزء {0}': 'Juz {0}',
  'سورة {0} • آية {1}': 'Surah {0} • ayah {1}',
  'حديث': 'Hadith',
  'تجويد': 'Tajweed',
  'أذكار الصباح': 'Morning adhkar',
  'أذكار المساء': 'Evening adhkar',
  'أذكار بعد الصلاة': 'Adhkar after prayer',
  'الأربعون النووية': 'The Forty Nawawi',
  'الأربعون القدسية': 'The Forty Qudsi',
  'هذا التسجيل من جلسة سابقة، فلا يُحلَّل على نطاق هذه الجلسة. يمكنك تشغيله أو حذفه، وسجّل من جديد لهذه الجلسة.': 'This recording is from a previous session, so it will not be analyzed against this session’s range. You can play or delete it, and record again for this session.',
  'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن الخادم حي والنموذج جاهز.': 'Address and key saved on this device only. Test the connection to make sure the server is alive and the model is ready.',
  'صحّح العنوان والمفتاح أولًا ثم اختبر الاتصال.':
      'Fix the address and key first, then test the connection.',
  'تعذّر بناء عميل التجربة من العنوان المدخل.':
      'Could not build the trial client from the entered address.',
  'رد الخادم لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.': 'The server responded but is not ready yet. Wait for the model to finish loading in the Kaggle session, then test again.',
  'تنبيه: هذا الخادم يعمل بنموذج وهمي تجريبي موسوم، لا بالنموذج الحقيقي؛ نتائجه لا تصف تلاوتك.': 'Warning: this server runs a labelled fake test model, not the real model; its results do not describe your recitation.',
  'الخادم حي والمفتاح صحيح، لكن تسجيل هوية الجهاز غير مفعّل عليه؛ التحليل سيرفض حتى يُضبط سر الجهاز في الجلسة.': 'The server is alive and the key is correct, but device-identity registration is not enabled on it; analysis will be refused until the device secret is set in the session.',
  'الخادم حي والمفتاح صحيح، والنموذج ما زال يُحمَّل في جلسة Kaggle. انتظر ظهور MODEL READY هناك ثم أعد الاختبار.': 'The server is alive and the key is correct, and the model is still loading in the Kaggle session. Wait for MODEL READY there, then test again.',
  'متصل: خادم التجربة حي والنموذج {0} جاهز. هذا خادم مؤقت يموت بانتهاء جلسة Kaggle؛ حلّل الآن من التسميع، واقفل الجلسة عند الانتهاء.': 'Connected: the trial server is alive and model {0} is ready. This is a temporary server that dies when the Kaggle session ends; analyze now from tasmee, and close the session when done.',
  'تعذّر اختبار الاتصال بالخادم؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.': 'Could not test the connection to the server; check the address and that the Kaggle session is still running.',
  'جارٍ تحميل إعدادات خادم التجربة': 'Loading trial server settings',
  'خادم تجربة التحليل (Kaggle، مؤقت)':
      'Trial analysis server (Kaggle, temporary)',
  'هذه نسخة تجربة: تحليل التلاوة بالذكاء الاصطناعي يعمل فقط إن شغّلت جلسة Kaggle بنفسك ولصقت هنا الرابط والمفتاح اللذين تطبعها الجلسة. بلا ذلك لا يُرفع تسجيلك لأي مكان، والتسميع اليدوي يعمل كاملًا. العنوان والمفتاح يُحفظان على هذا الجهاز فقط (المفتاح في مخزن المنصة الآمن)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة فتتغير قيمتاهما كل جلسة جديدة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا الخادم. التحليل لحفص فقط، والتطبيق نفسه مجاني بالكامل بلا إعلانات.': 'This is a trial build: AI recitation analysis works only if you run a Kaggle session yourself and paste here the address and key it prints. Without that, your recording is not uploaded anywhere, and manual tasmee works fully. The address and key are stored on this device only (the key in platform secure storage), sent only to this address, and die when the session ends, so both change every new session. After saving, the “Analyze my recitation” button in tasmee uses this server. Analysis is Hafs-only, and the app itself is completely free with no ads.',
  'عنوان خادم التجربة (https)': 'Trial server address (https)',
  'مفتاح خادم التجربة (X-API-Key)': 'Trial server key (X-API-Key)',
};

/// Indonesian renderings keyed by the same exact Arabic source text
/// as [kEnglishUi] — the key sets must stay identical;
/// test/i18n_indonesian_test.dart fails on any missing, extra,
/// empty, placeholder-mismatched, or Arabic-script entry.
const Map<String, String> kIndonesianUi = {
  'بحث في أقسام المجمع': 'Cari bagian Kompleks',
  'المفضلة': 'Favorit',
  'لا أقسام مطابقة لبحثك': 'Tidak ada bagian yang cocok',
  'الصلاة القادمة': 'Salat berikutnya',
  'أذكار اليوم': 'Zikir hari ini',
  'اختر السورة': 'Pilih surah',
  'الآية {0} من {1}': 'Ayat {0} dari {1}',
  'جارٍ تحميل الأحاديث': 'Memuat hadis',
  'جارٍ تحميل التفسير': 'Memuat tafsir',
  'التفسير': 'Tafsir',
  'تصغير خط المصحف': 'Perkecil ukuran huruf mushaf',
  'تكبير خط المصحف': 'Perbesar ukuran huruf mushaf',
  'يمكنك الإملاء بزر الميكروفون في لوحة مفاتيح جهازك إن وُجد؛ التطبيق نفسه لا يسجّل صوتك ولا يتعرّف عليه، لكن إملاء لوحة المفاتيح خدمة جهازك وقد يعالج الصوت خارج الجهاز بحسب إعداداتها.': 'Anda dapat mendikte dengan tombol mikrofon di keyboard perangkat jika ada; aplikasi ini sendiri tidak merekam atau mengenali suara Anda, tetapi dikte keyboard adalah layanan perangkat Anda dan dapat memproses audio di luar perangkat tergantung pengaturannya.',
  'جارٍ تحميل دروس التجويد': 'Memuat pelajaran tajwid',
  'جارٍ تحميل المسابقة': 'Memuat kuis',
  'الإجابة الصحيحة': 'Jawaban yang benar',
  'إجابتك': 'Jawaban Anda',
  'إجابتك — الإجابة الصحيحة': 'Jawaban Anda — jawaban yang benar',
  'موضع الحكم: {0}': 'Titik hukum: {0}',
  'تقدم دروس التجويد': 'Kemajuan pelajaran tajwid',
  'تقدم التمارين': 'Kemajuan latihan',
  'تقدم المسابقة': 'Kemajuan kuis',
  'الوقت المتبقي: {0} ثانية': 'Sisa waktu: {0} detik',
  'مكتمل': 'Selesai',
  'تظهر أول {0} نتيجة فقط؛ أضف كلمات لتضييق البحث.': 'Hanya menampilkan {0} hasil pertama; tambahkan kata untuk mempersempit pencarian.',
  'إزالة العلامة المرجعية': 'Hapus penanda',
  'المتطوعون والجلسات المحلية': 'Sukarelawan dan sesi lokal',
  'وقت الجلسة الآن — بلا بث': 'Waktu sesi sekarang — tanpa siaran',
  'تعذّر الحفظ على هذا الجهاز؛ التغيير ظاهر الآن لكنه قد لا يبقى بعد إغلاق التطبيق.': 'Tidak dapat menyimpan di perangkat ini; perubahan tampil sekarang tetapi mungkin tidak bertahan setelah aplikasi ditutup.',
  'تعذّر تحميل بيانات المتطوعين المحلية. لم تُحذف بياناتك؛ أعد المحاولة.': 'Tidak dapat memuat data sukarelawan lokal. Data Anda tidak dihapus; coba lagi.',
  'العمر (إلزامي — أقل من ١٨ يعني قاصرًا)':
      'Usia (wajib — di bawah 18 berarti anak di bawah umur)',
  'عمر ولي الأمر (إلزامي — يجب أن يكون بالغًا)':
      'Usia wali (wajib — harus dewasa)',
  'موافقة التسجيل مكتملة ووقت الجلسة الآن (لا تسجيل فعلي ولا بث في هذه الطبقة).': 'Persetujuan perekaman lengkap dan ini waktu sesi (tidak ada perekaman atau siaran sebenarnya pada lapisan ini).',
  ' ووقت الجلسة لم يبدأ أو انتهى':
      ' dan waktu sesi belum mulai atau sudah berakhir',
  'جدولة وحجز جلسات محلية': 'Jadwalkan dan pesan sesi lokal',
  'مواعيد وحجوزات وغرف انتظار على هذا الجهاز — لا بث بعد':
      'Jadwal, pemesanan, dan ruang tunggu di perangkat ini — belum ada siaran',
  'المايك — غير مفعّل بعد': 'Mikrofon — belum diaktifkan',
  'الكاميرا — غير مفعّلة بعد': 'Kamera — belum diaktifkan',
  'رفع اليد — غير مفعّل بعد': 'Angkat tangan — belum diaktifkan',
  'قائمة تحضيرية محلية فقط: التعليم ذاتي ولا يُحفظ ولا يعني تحققًا، ولا يُرسل طلب ولا اعتماد فعلي بعد. لا لقب بلا إثبات.': 'Daftar persiapan lokal saja: tanda bersifat laporan mandiri, tidak disimpan, dan bukan berarti terverifikasi; tidak ada permohonan yang dikirim dan belum ada akreditasi nyata. Tidak ada gelar tanpa bukti.',
  'وقت غير معروف': 'waktu tidak diketahui',
  'اختر ملف النسخة الاحتياطية': 'Pilih berkas cadangan',
  'سيُستبدل {0} عنصرًا، ويُضاف {1}، ويُحذف من الجهاز {2} عنصرًا غائبًا من النسخة، ويبقى {3} بلا تغيير.': '{0} item akan diganti, {1} ditambah, {2} item yang tidak ada dalam cadangan dihapus dari perangkat, dan {3} tetap tidak berubah.',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة. الأسرار والمفاتيح غير المعروفة لا تُمس.': 'Sebelum apa pun diganti, salinan pengaman data Anda saat ini disimpan di perangkat ini, dan Anda dapat membatalkannya setelah pemulihan dari halaman ini. Rahasia dan kunci yang tidak dikenal tidak pernah disentuh.',
  'ستعود بياناتك إلى ما كانت عليه قبل آخر استرجاع. حالتك الحالية تُحفظ نسخة أمان جديدة أولًا، فيمكنك التراجع عن هذا التراجع أيضًا.': 'Data Anda akan kembali seperti sebelum pemulihan terakhir. Keadaan Anda saat ini terlebih dahulu disimpan sebagai salinan pengaman baru, sehingga Anda juga dapat membatalkan pembatalan ini.',
  'هذه نسخة تلقائية من بياناتك قبل ترقية شكلها عند تحديث التطبيق. قبل الاستبدال تُحفظ نسخة أمان من حالتك الحالية، ورقم إصدار البيانات نفسه لا يتغير.': 'Ini salinan otomatis data Anda dari sebelum tata letaknya ditingkatkan saat aplikasi diperbarui. Sebelum apa pun diganti, salinan pengaman keadaan Anda saat ini disimpan, dan nomor versi data itu sendiri tidak berubah.',
  'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب وستبقى النسخة محفوظة كما هي.': 'Berisi {0} item yang tidak dikenal versi aplikasi ini; item itu tidak akan ditulis dan salinannya tetap tersimpan apa adanya.',
  'ستُحذف نسخة الأمان المحفوظة على الجهاز نهائيًا، ولن يمكنك التراجع عن آخر استرجاع بعدها. بياناتك الحالية لا تتغير.': 'Salinan pengaman di perangkat ini akan dihapus permanen, dan Anda tidak lagi dapat membatalkan pemulihan terakhir. Data Anda saat ini tidak berubah.',
  'ستُحذف النسخة التلقائية المحفوظة قبل ترقية بياناتك نهائيًا، ولن يمكنك استرجاعها بعدها. بياناتك الحالية لا تتغير.': 'Salinan otomatis yang disimpan sebelum peningkatan data Anda akan dihapus permanen, dan Anda tidak lagi dapat memulihkannya. Data Anda saat ini tidak berubah.',
  'الاسترجاع اليدوي': 'Pemulihan manual',
  'استرجع نسختك الاحتياطية أو نسخة ما قبل ترقية البيانات بمعاينة كاملة قبل أي استبدال. قبل كل استرجاع تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز وحده، فلا يضيع تقدمك إن فشل شيء أو غيّرت رأيك.': 'Pulihkan cadangan Anda atau salinan data sebelum peningkatan dengan pratinjau penuh sebelum apa pun diganti. Sebelum setiap pemulihan, salinan pengaman data Anda saat ini disimpan hanya di perangkat ini, sehingga kemajuan Anda tidak hilang jika sesuatu gagal atau Anda berubah pikiran.',
  'اختر ملف نسخة': 'Pilih berkas cadangan',
  'النسخة المحفوظة داخل التطبيق': 'Cadangan yang tersimpan di dalam aplikasi',
  'أو الصق محتوى النسخة هنا': 'Atau tempel isi cadangan di sini',
  'لصق من الحافظة': 'Tempel dari papan klip',
  'تحقق ومعاينة': 'Verifikasi & pratinjau',
  'التحقق لا يكتب أي شيء: ملف تالف أو كلمة مرور خاطئة أو نسخة من إصدار أحدث تُرفض كليًا وتبقى بياناتك كما هي.': 'Verifikasi tidak menulis apa pun: berkas rusak, kata sandi salah, atau cadangan dari versi lebih baru ditolak seluruhnya dan data Anda tetap apa adanya.',
  'نسخة بتاريخ {0}.': 'Cadangan bertanggal {0}.',
  'نسخة مشفّرة بكلمة مرور، تحققنا من سلامتها وفككناها بنجاح.': 'Cadangan terenkripsi kata sandi; integritasnya terverifikasi dan berhasil didekripsi.',
  'تحذير: هذه نسخة قديمة غير مشفّرة؛ أي شخص وصل إليه الملف كان يستطيع قراءته. بعد الاسترجاع أنشئ نسخة مشفّرة جديدة واحذف الملف القديم.': 'Peringatan: ini cadangan lama tanpa enkripsi; siapa pun yang memiliki berkasnya dapat membacanya. Setelah memulihkan, buat cadangan terenkripsi baru dan hapus berkas lama.',
  'فيها بيانات وصفية لتنزيلات {0} سورة (بلا ملفات صوت) ستُستعاد معها.': 'Berisi metadata unduhan untuk {0} surah (tanpa berkas audio), yang akan dipulihkan bersamanya.',
  'فيها بيانات وصفية لتنزيلات {0} سورة، لكن مدير التنزيلات غير مربوط بهذه الشاشة فستُتخطى وحدها.': 'Berisi metadata unduhan untuk {0} surah, tetapi pengelola unduhan tidak terhubung ke layar ini, sehingga hanya metadata itu yang dilewati.',
  'تنبيه: بيانات هذا الجهاز من إصدار أحدث من التطبيق. الاسترجاع سيستبدلها ببيانات النسخة، ونسخة الأمان قبل الاسترجاع تحفظ الحالية للتراجع.': 'Catatan: data perangkat ini dari versi aplikasi yang lebih baru. Pemulihan akan menggantinya dengan data cadangan, dan salinan pengaman sebelum pemulihan menyimpan data saat ini untuk pembatalan.',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها بعد الاسترجاع من هذه الصفحة.': 'Sebelum apa pun diganti, salinan pengaman data Anda saat ini disimpan di perangkat ini, dan Anda dapat membatalkannya setelah pemulihan dari halaman ini.',
  'استرجاع هذه النسخة': 'Pulihkan cadangan ini',
  'إلغاء المعاينة': 'Batalkan pratinjau',
  'حُفظت قبل استرجاع يدوي': 'Disimpan sebelum pemulihan manual',
  'حُفظت قبل استرجاع نسخة ما قبل الترقية':
      'Disimpan sebelum memulihkan salinan sebelum peningkatan',
  'حُفظت قبل تراجع يدوي': 'Disimpan sebelum pembatalan manual',
  'توجد نسخة أمان على الجهاز لكنها تالفة ولا يمكن التراجع إليها. الاسترجاع التالي سيستبدلها بنسخة أمان جديدة سليمة قبل أي استبدال.': 'Ada salinan pengaman di perangkat ini tetapi rusak dan tidak dapat dibatalkan. Pemulihan berikutnya akan menggantinya dengan salinan pengaman baru yang valid sebelum apa pun diganti.',
  'لا توجد نسخة أمان بعد؛ تُحفظ تلقائيًا قبل أول استرجاع يدوي.': 'Belum ada salinan pengaman; salinan disimpan otomatis sebelum pemulihan manual pertama.',
  'نسخة أمان بتاريخ {0} فيها {1} عنصرًا. {2}.':
      'Salinan pengaman bertanggal {0} dengan {1} item. {2}.',
  'التراجع عن آخر استرجاع': 'Batalkan pemulihan terakhir',
  'حذف نسخة الأمان': 'Hapus salinan pengaman',
  'بياناتك على أحدث شكل يدعمه هذا التطبيق (إصدار البيانات {0}).': 'Data Anda dalam tata letak terbaru yang didukung aplikasi ini (versi data {0}).',
  'بياناتك على شكل أقدم (إصدار البيانات {0} من {1}) وستُرقّى تلقائيًا عند فتح التطبيق التالي، مع نسخة احتياطية قبل الترقية.': 'Data Anda dalam tata letak yang lebih lama (versi data {0} dari {1}) dan akan ditingkatkan otomatis saat aplikasi dibuka berikutnya, dengan salinan yang disimpan sebelum peningkatan.',
  'لا بيانات محلية سابقة على هذا الجهاز بعد.':
      'Belum ada data lokal sebelumnya di perangkat ini.',
  'بيانات هذا الجهاز من إصدار أحدث من التطبيق (إصدار البيانات {0}، وهذا التطبيق يدعم {1}). حدّث التطبيق؛ لن نلمس بياناتك الأحدث.': 'Data perangkat ini dari versi aplikasi yang lebih baru (versi data {0}; aplikasi ini mendukung {1}). Perbarui aplikasi; kami tidak akan menyentuh data Anda yang lebih baru.',
  'علامة إصدار البيانات على الجهاز تالفة؛ لن نلمس بياناتك حتى لا تضيع، واسترجاع نسخة ما قبل الترقية محظور.': 'Penanda versi data di perangkat ini rusak; kami tidak akan menyentuh data Anda agar tidak hilang, dan memulihkan salinan sebelum peningkatan diblokir.',
  'توجد نسخة ما قبل ترقية على الجهاز لكنها تالفة ولا يمكن استرجاعها. بياناتك الحالية لا تتأثر بها.': 'Ada salinan sebelum peningkatan di perangkat ini tetapi rusak dan tidak dapat dipulihkan. Data Anda saat ini tidak terpengaruh olehnya.',
  'لا توجد نسخة ما قبل ترقية محفوظة؛ تُحفظ تلقائيًا قبل ترقية شكل بياناتك عند تحديث التطبيق.': 'Tidak ada salinan sebelum peningkatan yang tersimpan; salinan disimpan otomatis sebelum tata letak data Anda ditingkatkan saat aplikasi diperbarui.',
  'نسخة ما قبل ترقية بتاريخ {0}، من إصدار بيانات {1} إلى {2}، فيها {3} عناصر معروفة لهذا التطبيق.': 'Salinan sebelum peningkatan bertanggal {0}, dari versi data {1} ke {2}, dengan {3} item yang dikenal aplikasi ini.',
  'فيها {0} عناصر لا يعرفها هذا الإصدار من التطبيق؛ لن تُكتب عند الاسترجاع وستبقى النسخة محفوظة كما هي.': 'Berisi {0} item yang tidak dikenal versi aplikasi ini; item itu tidak akan ditulis saat pemulihan dan salinannya tetap tersimpan apa adanya.',
  'استرجاع نسخة ما قبل الترقية': 'Pulihkan salinan sebelum peningkatan',
  'حذف نسخة ما قبل الترقية': 'Hapus salinan sebelum peningkatan',
  'سيُستبدل': 'Akan diganti',
  'سيُضاف': 'Akan ditambah',
  'سيُحذف من الجهاز لأنه غائب من النسخة':
      'Akan dihapus dari perangkat karena tidak ada dalam cadangan',
  'قبل الاستبدال تُحفظ نسخة أمان من بياناتك الحالية على هذا الجهاز، ويمكنك التراجع إليها من صفحة الاسترجاع اليدوي.': 'Sebelum apa pun diganti, salinan pengaman data Anda saat ini disimpan di perangkat ini, dan Anda dapat membatalkannya dari halaman pemulihan manual.',
  'الاسترجاع اليدوي ونسخ الأمان والترقيات':
      'Pemulihan manual, salinan pengaman & peningkatan',
  'تعذّرت قراءة حالة البيانات المحلية على هذا الجهاز.':
      'Status data lokal di perangkat ini tidak dapat dibaca.',
  'تعذّر التحقق من النسخة؛ لم يُغيَّر أي شيء من بياناتك.':
      'Cadangan tidak dapat diverifikasi; tidak ada data Anda yang diubah.',
  'الملف أكبر من أن يكون نسخة إصغاء صالحة؛ لم يُغيَّر أي شيء.': 'Berkas terlalu besar untuk menjadi cadangan Isghaa yang valid; tidak ada yang diubah.',
  'بياناتك أكبر من أن تدخل نسخة احتياطية واحدة قابلة للاسترجاع؛ لم يُنتج ملف.': 'Data Anda terlalu besar untuk muat dalam satu cadangan yang dapat dipulihkan; tidak ada berkas yang dibuat.',
  'تعذّرت قراءة الملف المختار؛ تأكد أنه ملف نسخة إصغاء نصي. لم يُغيَّر أي شيء.': 'Berkas yang dipilih tidak dapat dibaca; pastikan itu berkas cadangan teks Isghaa. Tidak ada yang diubah.',
  'لا توجد نسخة محفوظة داخل التطبيق بعد؛ أنشئ نسخة من الإعدادات واحفظها ملفًا، أو اختر ملفًا من جهازك.': 'Belum ada cadangan yang tersimpan di dalam aplikasi; buat satu di Pengaturan dan simpan sebagai berkas, atau pilih berkas dari perangkat Anda.',
  'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.': 'Pemulihan selesai: {0} item dipulihkan dan {1} item yang tidak ada dalam cadangan dihapus. Salinan pengaman keadaan Anda sebelum pemulihan disimpan di perangkat untuk pembatalan bila perlu.',
  'تعذّر الاسترجاع؛ راجع نسخة الأمان أدناه للتراجع إن لزم.': 'Pemulihan tidak dapat diselesaikan; periksa salinan pengaman di bawah untuk membatalkan bila perlu.',
  'تم التراجع: عادت {0} عناصر إلى حالتها قبل آخر استرجاع.': 'Pembatalan selesai: {0} item kembali ke keadaannya sebelum pemulihan terakhir.',
  'تعذّر التراجع؛ بياناتك الحالية لم تتغير.':
      'Pembatalan tidak dapat diselesaikan; data Anda saat ini tidak berubah.',
  'تم استرجاع نسخة ما قبل الترقية: استُعيد {0} عنصرًا. نسخة أمان من حالتك قبل الاسترجاع محفوظة للتراجع عند الحاجة.': 'Salinan sebelum peningkatan dipulihkan: {0} item dipulihkan. Salinan pengaman keadaan Anda sebelum pemulihan disimpan untuk pembatalan bila perlu.',
  'حُذفت نسخة الأمان من الجهاز.': 'Salinan pengaman dihapus dari perangkat.',
  'تعذّر حذف نسخة الأمان؛ ما تزال محفوظة على الجهاز.':
      'Salinan pengaman tidak dapat dihapus; masih ada di perangkat.',
  'حُذفت نسخة ما قبل الترقية من الجهاز.':
      'Salinan sebelum peningkatan dihapus dari perangkat.',
  'تعذّر حذف نسخة ما قبل الترقية؛ ما تزال محفوظة على الجهاز.': 'Salinan sebelum peningkatan tidak dapat dihapus; masih ada di perangkat.',
  'تأكيد الاسترجاع': 'Konfirmasi pemulihan',
  'استرجاع الآن': 'Pulihkan sekarang',
  'التراجع عن آخر استرجاع؟': 'Batalkan pemulihan terakhir?',
  'تراجع الآن': 'Batalkan sekarang',
  'استرجاع نسخة ما قبل الترقية؟': 'Pulihkan salinan sebelum peningkatan?',
  'حذف نسخة الأمان؟': 'Hapus salinan pengaman?',
  'حذف نسخة ما قبل الترقية؟': 'Hapus salinan sebelum peningkatan?',
  'حذف النسخة': 'Hapus salinan',
  'استرجاع من نسخة احتياطية': 'Pulihkan dari cadangan',
  'معاينة قبل الاستبدال': 'Pratinjau sebelum mengganti',
  'نسخة الأمان والتراجع': 'Salinan pengaman & pembatalan',
  'ترقيات البيانات ونسخة ما قبل الترقية':
      'Peningkatan data & salinan sebelum peningkatan',
  'سيُستبدل ({0})': 'Akan diganti ({0})',
  'سيُضاف ({0})': 'Akan ditambah ({0})',
  'سيُحذف من الجهاز لأنه غائب من النسخة ({0})':
      'Akan dihapus dari perangkat karena tidak ada dalam cadangan ({0})',
  'بلا تغيير ({0})': 'Tidak berubah ({0})',
  'العودة إلى ما قبل التراجع': 'Kembali ke sebelum pembatalan',
  'تم الاسترجاع: استُعيد {0} عنصرًا وحُذف {1} عنصرًا غائبًا من النسخة، وتُخطيت بيانات تنزيلات وصفية لعدد {2} سورة. نسخة أمان من حالتك قبل الاسترجاع محفوظة على الجهاز للتراجع عند الحاجة.': 'Pemulihan selesai: {0} item dipulihkan, {1} item yang tidak ada dalam cadangan dihapus, dan metadata unduhan untuk {2} surah dilewati. Salinan pengaman keadaan Anda sebelum pemulihan disimpan di perangkat untuk pembatalan bila perlu.',
  'ملحوظة: استرجاع نسخة ما قبل الترقية الآن لا يوقف الترقية التلقائية عند فتح التطبيق التالي؛ ستُرقّى البيانات المسترجعة من جديد مع نسخة احتياطية قبلها.': 'Catatan: memulihkan salinan sebelum peningkatan sekarang tidak menghentikan peningkatan otomatis saat aplikasi dibuka berikutnya; data yang dipulihkan akan ditingkatkan lagi, dengan salinan yang disimpan sebelumnya.',
  'تعذّر حساب المواقيت: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.': 'Waktu salat tidak dapat dihitung: koordinat tidak valid. Pilih kota atau perbaiki lintang dan bujur.',
  'الشمس لا تشرق أو لا تغرب اليوم في هذا المكان (نهار/ليل قطبي)، فالمواقيت المعروضة تقديرية محسوبة عند خط عرض 48°. راجع جدول أو مسجدًا محليًا لما يُعمل به عندكم.': 'Matahari tidak terbit atau tidak terbenam hari ini di tempat ini (siang/malam kutub), jadi waktu yang ditampilkan adalah perkiraan yang dihitung pada lintang 48°. Periksa jadwal atau masjid setempat untuk yang diamalkan di sana.',
  'بعض المواقيت تقديرية اليوم لأن الشمس لا تبلغ زاوية الفجر/العشاء أو ارتفاع العصر في خط العرض هذا (حُسبت بنسبة من الليل/منتصف النهار). راجع جدولًا محليًا عند الحاجة.': 'Sebagian waktu hari ini adalah perkiraan karena matahari tidak mencapai sudut Subuh/Isya atau ketinggian Asar pada lintang ini (dihitung sebagai bagian dari malam / tengah hari). Periksa jadwal setempat bila perlu.',
  'تعذّر حساب القبلة: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.': 'Kiblat tidak dapat dihitung: koordinat tidak valid. Pilih kota atau perbaiki lintang dan bujur.',
  'أنت عند الكعبة أو نقطة مقابلتها أو أحد القطبين، فلا اتجاه واحدًا ذا معنى هنا.': 'Anda berada di Ka\'bah, titik antipodanya, atau salah satu kutub, jadi tidak ada satu arah yang bermakna di sini.',
  'لا اتجاه قبلة واحدًا يُحسب من هذا الموضع تحديدًا؛ ابتعد قليلًا عن النقطة نفسها وسيظهر الاتجاه.': 'Tidak ada satu arah kiblat yang dapat dihitung dari titik persis ini; menjauhlah sedikit dari titik itu dan arahnya akan muncul.',
  '\nالتسجيل مطلوب — بموافقة الجميع فقط':
      '\nPerekaman diminta — hanya dengan persetujuan semua orang',
  ' (الختمة {0}{1})': ' (khataman {0}{1})',
  ' · قائمة الانتظار {0}': ' · daftar tunggu {0}',
  ' إلى {0}': ' sampai {0}',
  ' والجلسة ليست جارية': ' dan sesi tidak sedang berlangsung',
  ' ورُقّي {0}': ' dan {0} dinaikkan',
  ' ورُقّي {0} من الانتظار': ' dan {0} dinaikkan dari daftar tunggu',
  ' — التكرار ×{0}': ' — pengulangan ×{0}',
  ' — مرجع المصدر: كتاب {0}': ' — rujukan sumber: Kitab {0}',
  ' • أفضل نتيجة {0}/{1}': ' • nilai terbaik {0}/{1}',
  ' • محفوظ {0}': ' • tersimpan {0}',
  ' • مكتمل': ' • selesai',
  '(٣٥٤ يومًا)': '(354 hari)',
  '٣ ختمات': '3 khataman',
  '{0}\n\nحروف الحكم: {1}': '{0}\n\nHuruf-huruf kaidah: {1}',
  '{0}\n{1} دقائق تقريبًا • {2} تمارين{3}{4}':
      '{0}\nSekitar {1} menit • {2} latihan{3}{4}',
  '{0} ({1} نقاط للسؤال)': '{0} ({1} poin per soal)',
  '{0} {1} بلا ملحوظات، و': '{0} {1} tanpa catatan, dan',
  '{0} آيات': '{0} ayat',
  '{0} آية': '{0} ayat',
  '{0} آية — {1}': '{0} ayat — {1}',
  '{0} أيام': '{0} hari',
  '{0} إجابة صحيحة من {1} ({2}٪) — المستوى {3}':
      '{0} jawaban benar dari {1} ({2}%) — tingkat {3}',
  '{0} ثانية': '{0} detik',
  '{0} ثانية في المستوى {1}، والمؤقت لتنظيم وقتك فقط؛ النقاط على الصواب لا على السرعة': '{0} detik pada tingkat {1}; pengatur waktu hanya membantu ritme — poin untuk ketepatan, bukan kecepatan',
  '{0} جلسة — {1} مراجعة': '{0} sesi — {1} ulangan',
  '{0} دقيقة': '{0} menit',
  '{0} سورة {1}': '{0} Surah {1}',
  '{0} صفحة': '{0} halaman',
  '{0} عضو — ورد جماعي: {1}\nتقدم اليوم: {2} من {3} آية':
      '{0} anggota — wirid kelompok: {1}\nKemajuan hari ini: {2} dari {3} ayat',
  '{0} كلمة بلا ملحوظات': '{0} kata tanpa catatan',
  '{0} مداخل': '{0} entri',
  '{0} مدخلًا': '{0} entri',
  '{0} ملحوظة للمراجعة': '{0} catatan untuk ditinjau',
  '{0} من {1} آية': '{0} dari {1} ayat',
  '{0} من {1} آية ({2}٪) — أتمّ الورد {3} من {4} تسجيلًا متوقعًا': '{0} dari {1} ayat ({2}%) — menyelesaikan wirid {3} dari {4} laporan yang diharapkan',
  '{0} من {1} آية — أتمّ الورد {2} يومًا':
      '{0} dari {1} ayat — menyelesaikan wirid {2} hari',
  '{0} من {1} يومًا': '{0} dari {1} hari',
  '{0} نتيجة، مرتبة بالصلة': '{0} hasil, diurutkan berdasarkan relevansi',
  '{0} نقطة': '{0} poin',
  '{0} نقطة — {1} من {2} ({3})': '{0} poin — {1} dari {2} ({3})',
  '{0} يومًا': '{0} hari',
  '{0} — {1}\n{2} · {3}\nالمقاعد المؤكدة {4}/{5}{6}{7}':
      '{0} — {1}\n{2} · {3}\nKursi terkonfirmasi {4}/{5}{6}{7}',
  '{0} — {1} حسابيًا — {2}': '{0} — {1} menurut perhitungan — {2}',
  '{0} — {1} حسابيًا{2}': '{0} — {1} menurut perhitungan{2}',
  '{0} — الحديث {1}': '{0} — Hadis {1}',
  '{0} — اليوم: {1} من {2} آية': '{0} — hari ini: {1} dari {2} ayat',
  '{0} — حديث رقم {1}': '{0} — Hadis nomor {1}',
  '{0} • {1} دقائق تقريبًا{2}': '{0} • sekitar {1} menit{2}',
  '{0} • {1} • حزمة المصحف ~{2} تقديريًا (Opus ‏24kbps)':
      '{0} • {1} • paket mushaf ~{2} perkiraan (Opus 24kbps)',
  '{0} • {1} • حجم حزمة مصحف كامل تقديري عند التفعيل':
      '{0} • {1} • Perkiraan ukuran paket mushaf lengkap saat diaktifkan',
  '{0} • ~{1} تقديريًا{2}': '{0} • ~{1} perkiraan{2}',
  '{0}. {1} ({2} آية)': '{0}. {1} ({2} ayat)',
  '{0}/{1}: {2} حفظ ومراجعة، {3} ورد':
      '{0}/{1}: {2} hafalan dan ulangan, {3} wirid',
  '{0}: {1} نقطة': '{0}: {1} poin',
  '{0}، عليها ملحوظة: {1}': '{0}, dengan catatan: {1}',
  '{0}٪ من أيام الخطة منجزة': '{0}% hari rencana selesai',
  '{0}٪ من المصحف — {1} إشارة مرجعية': '{0}% dari mushaf — {1} penanda',
  'آخر ٣٠ يومًا': '30 hari terakhir',
  'آخر ٧ أيام': '7 hari terakhir',
  'آيات': 'Ayat',
  'آيات أنجزها من ورد اليوم ({0})':
      'Ayat yang diselesaikan dari wirid hari ini ({0})',
  'آيات الفترة (حفظ + ورد + مراجعة)':
      'Ayat periode (hafalan + wirid + ulangan)',
  'آيات الورد لكل عضو في اليوم': 'Ayat wirid per anggota per hari',
  'آيات محفوظة': 'Ayat yang dihafal',
  'آيات محفوظة (٠–٦٢٣٦)': 'Ayat yang dihafal (0–6236)',
  'آية من أي سورة؟': 'Ayat ini dari surah apa?',
  'أ': 'A',
  'أبناء': 'Anak-anak',
  'أتممت {0} من {1} دروس': 'Anda menyelesaikan {0} dari {1} pelajaran',
  'أتممت التسميع. لم يرصد هذا التحليل التجريبي ملحوظات — والحكم الحقيقي على التلاوة يكون بالعرض على شيخ متقن.': 'Anda menyelesaikan setoran. Analisis percobaan ini tidak menemukan catatan — dan penilaian bacaan yang sebenarnya datang dari menyetorkannya kepada syaikh yang ahli.',
  'أتممت التسميع، بارك الله فيك. {0}{1} {2} للمراجعة بهدوء في: {3}. كل ملحوظة خطوة نحو إتقان أجمل.': 'Anda menyelesaikan setoran, semoga Allah memberkahi Anda. {0}{1} {2} untuk ditinjau dengan tenang pada: {3}. Setiap catatan adalah langkah menuju penguasaan yang lebih indah.',
  'أتمّ {0} ورد اليوم.': '{0} menyelesaikan wirid hari ini.',
  'أحسنت! تقدّم واضح، والمراجعة القصيرة تثبّته.':
      'Bagus sekali! Kemajuan yang jelas, dan ulangan singkat memantapkannya.',
  'أحسنت! قراءة جميلة': 'Bagus sekali! Bacaan yang indah',
  'أحسنت! نجمة جديدة لك': 'Bagus sekali! Bintang baru untukmu',
  'أحسنت، أتممت التسميع ولم يرصد التحليل ملحوظات على هذه الآيات. واصل المراجعة، والعرض على شيخ متقن يزيدك إتقانًا.': 'Bagus sekali, Anda menyelesaikan setoran dan analisis tidak menemukan catatan pada ayat-ayat ini. Teruslah mengulang; menyetor kepada syaikh yang ahli menambah penguasaan Anda.',
  'أحكام التجويد على رواية حفص، شرح مختصر بأمثلة من المصحف وتمارين فورية. لا يغني عن التلقي على معلم متقن.': 'Kaidah tajwid untuk riwayat Hafs: penjelasan ringkas dengan contoh dari mushaf dan latihan seketika. Ia tidak menggantikan belajar dari guru yang ahli.',
  'أحكام النون الساكنة': 'Hukum nun sukun',
  'أخرى': 'Lainnya',
  'أخفِ بعض الكلمات': 'Sembunyikan sebagian kata',
  'أدخل اسم الحلقة (حتى ٦٠ حرفًا) واسم المشرف (حتى ٤٠ حرفًا).': 'Masukkan nama halaqah (sampai 60 karakter) dan nama pembimbing (sampai 40 karakter).',
  'أدخل اسم عضو صحيحًا (حتى ٤٠ حرفًا).':
      'Masukkan nama anggota yang valid (sampai 40 karakter).',
  'أدخل سعر جرام الذهب اليوم بعملتك بنفسك؛ التطبيق لا يجلب أسعارًا.': 'Masukkan sendiri harga gram emas hari ini dalam mata uang Anda; aplikasi tidak mengambil harga.',
  'أدخل عدد آيات صحيحًا (٠–٦٢٣٦).': 'Masukkan jumlah ayat yang valid (0–6236).',
  'أدخل عدد جرامات النصاب أكبر من صفر، أو اتركه كما هو.': 'Masukkan gram nisab lebih besar dari nol, atau biarkan sebagaimana adanya.',
  'أدخل عنوان النفق أولًا.': 'Masukkan URL terowongan terlebih dahulu.',
  'أدخل مبلغ المال المدّخر رقمًا صحيحًا.':
      'Masukkan jumlah uang simpanan sebagai angka yang valid.',
  'أدخل مبلغ النصاب بعملة مالك، أكبر من صفر.':
      'Masukkan jumlah nisab dalam mata uang uang Anda, lebih besar dari nol.',
  'أدخل مفتاح النفق (X-API-Key) أولًا.':
      'Masukkan kunci terowongan (X-API-Key) terlebih dahulu.',
  'أدخل مقدار آيات صحيحًا (١–٦٢٣٦) واختر يومًا واحدًا على الأقل.': 'Masukkan jumlah ayat yang valid (1–6236) dan pilih setidaknya satu hari.',
  'أدر الهاتف {0} بمقدار {1}° حتى تتجه نحو القبلة (حسب {2}).': 'Putar ponsel {0} sebesar {1}° sampai Anda menghadap kiblat (menurut {2}).',
  'أدوات الكتم والإخراج والحظر هنا إشراف محلي للتجربة؛ الخادم لاحقًا هو من يفرض الصلاحيات فعليًا. لا مراسلة خاصة بين الشيخ والمشاركين.': 'Alat untuk membisukan, mengeluarkan, dan memblokir di sini adalah pengawasan lokal untuk pengalaman; server akan menegakkan izin secara nyata nanti. Tidak ada pesan pribadi antara syaikh dan peserta.',
  'إرسال الطلب غير مفعّل بعد': 'Pengiriman permohonan belum diaktifkan',
  'أسبوعي': 'Mingguan',
  'أصبح {0} {1}ًا في الحلقة.': '{0} sekarang menjadi {1} dalam halaqah.',
  'أظهر الكلمات': 'Tampilkan kata-katanya',
  'أعد الرقم السري': 'Ulangi PIN',
  'أعلى من الفترة السابقة بـ{0}٪':
      'Lebih tinggi dari periode sebelumnya sebesar {0}%',
  'أفراد العائلة': 'Anggota keluarga',
  'أفضل نتيجة جديدة لك على هذا الجهاز!':
      'Hasil terbaik baru untuk Anda di perangkat ini!',
  'أفضل نتيجة: {0} نقطة ({1} من {2} — المستوى {3})':
      'Hasil terbaik: {0} poin ({1} dari {2} — tingkat {3})',
  'أقل من الفترة السابقة بـ{0}٪':
      'Lebih rendah dari periode sebelumnya sebesar {0}%',
  'أكمل الآية': 'Lengkapi ayat',
  'أنت في رمضان {0} هـ: اليوم {1}، والمتبقي {2} حسابيًا': 'Anda berada di Ramadan {0} H: hari ke-{1}, tersisa {2} menurut perhitungan',
  'أنت متجه نحو القبلة تقريبًا (حسب {0}).':
      'Anda menghadap kira-kira ke arah kiblat (menurut {0}).',
  'أنجز الورد كاملًا': 'Menyelesaikan wirid penuh',
  'أهلًا {0}': 'Halo {0}',
  'أهلًا بك': 'Selamat datang',
  'أوافق على تسجيل الجلسة': 'Saya menyetujui perekaman sesi',
  'أولياء الأمور': 'Orang tua/wali',
  'أيام النشاط': 'Hari aktif',
  'أيام الورد:': 'Hari wirid:',
  'أُخرج من الجلسة': 'Dikeluarkan dari sesi',
  'أُخرجت من هذه الجلسة ولا يمكن إعادة الحجز فيها.':
      'Anda dikeluarkan dari sesi ini dan tidak dapat memesannya lagi.',
  'أُزيل «{0}» من القائمة (الملف باقٍ على جهازك).':
      'Menghapus “{0}” dari daftar (berkas tetap di perangkat Anda).',
  'أُضيف {0} {1} من جهازك ونُسخ إلى مجلد التطبيق.': 'Menambahkan {0} {1} dari perangkat Anda dan menyalinnya ke folder aplikasi.',
  'أُضيف «{0}» إلى الحلقة.': 'Menambahkan “{0}” ke halaqah.',
  'أُضيف الملف الشخصي للشيخ «غير موثق بعد». الاعتماد تسجله اللجنة، ولا يستطيع الجدولة قبل توثيق الهوية على الأقل.': 'Profil syaikh ditambahkan sebagai “belum terverifikasi”. Akreditasi dicatat oleh panitia, dan ia tidak dapat menjadwalkan sebelum setidaknya verifikasi identitas.',
  'أُغلق البلاغ محليًا بملاحظة مراجعة.':
      'Laporan ditutup secara lokal dengan catatan peninjauan.',
  'أُلغيت الجلسة محليًا وأُلغي {0} حجز نشط.':
      'Sesi dibatalkan secara lokal dan {0} pemesanan aktif dibatalkan.',
  'أُنشئت حلقة «{0}» على هذا الجهاز.': 'Halaqah “{0}” dibuat di perangkat ini.',
  'أُوقف التشغيل.': 'Pemutaran berhenti.',
  'إبدال': 'Penggantian (ibdal)',
  'خطة الاعتماد: هوية وإجازة واختبار حي — التقديم غير مفعّل بعد': 'Akreditasi yang direncanakan: identitas, ijazah, dan tes langsung — pendaftaran belum diaktifkan',
  'إجابة صحيحة. ': 'Jawaban benar. ',
  'إجابة صحيحة، أحسنت! +{0} نقطة': 'Jawaban benar, bagus sekali! +{0} poin',
  'إجابة غير صحيحة. ': 'Jawaban salah. ',
  'إجازة موثقة': 'Ijazah terverifikasi',
  'يشترط إجازة موثقة واختبارًا حيًا ناجحًا':
      'Mensyaratkan ijazah terverifikasi dan tes langsung yang lulus',
  'إجازة موثقة — بلا اختبار حي': 'Ijazah terverifikasi — tanpa tes langsung',
  'إجراءات المشارك': 'Tindakan peserta',
  'إخراج': 'Keluarkan',
  'إخراج من الجلسة': 'Pengeluaran dari sesi',
  'إخفاء المفتاح': 'Sembunyikan kunci',
  'إدغام المتجانسين': 'Idgam mutajanisain (huruf semakhraj)',
  'إدغام المتقاربين': 'Idgam mutaqaribain (huruf berdekatan makhraj)',
  'إدغام المثلين': 'Idgam mutamasilain (huruf yang sama)',
  'إذن الميكروفون غير ممنوح، فلم يبدأ التسجيل.':
      'Izin mikrofon tidak diberikan, jadi perekaman tidak dimulai.',
  'إذن الميكروفون مرفوض نهائيًا. فعّله من إعدادات الجهاز ثم حاول مجددًا.': 'Izin mikrofon ditolak permanen. Aktifkan dari pengaturan perangkat, lalu coba lagi.',
  'إزالة من القائمة (لا يحذف الملف)':
      'Hapus dari daftar (tidak menghapus berkas)',
  'إصدار التطبيق': 'Versi aplikasi',
  'إصدار مرقّم لمجموعة القواعد وسجل تغييرات، حتى يُعرف بأي نسخة حُسب أي ناتج.': 'Versi bernomor dari kumpulan kaidah dan catatan perubahan, agar diketahui dengan versi apa suatu hasil dihitung.',
  'إصدار ملف التصدير أو طريقة تشفيره غير مدعومة في هذه النسخة من التطبيق.': 'Versi berkas ekspor atau metode enkripsinya tidak didukung dalam versi aplikasi ini.',
  'إصغاء — نُصغي لتلاوتك': 'Isghaa — Kami menyimak bacaan Anda',
  'إضافة': 'Tambah',
  'إضافة عضو': 'Tambah anggota',
  'إضافة فرد': 'Tambah orang',
  'إضافة ملف شخصي': 'Tambah profil',
  'إظهار المفتاح': 'Tampilkan kunci',
  'إعادة التمارين': 'Ulangi latihan',
  'إعادة المحاولة': 'Coba lagi',
  'إعداد ولي الأمر': 'Pengaturan orang tua',
  'إعدادات ولي الأمر': 'Pengaturan orang tua',
  'إغلاق': 'Tutup',
  'خيارات متقدمة': 'Opsi lanjutan',
  'إغلاق البلاغ': 'Tutup laporan',
  'إغلاق البلاغ يحتاج ملاحظة مراجعة.':
      'Menutup laporan memerlukan catatan peninjauan.',
  'إكمال آية': 'Lengkapi ayat',
  'إكمال ذكر': 'Selesaikan zikir',
  'إكمال حديث': 'Lengkapi hadis',
  'الحديث من أي مجموعة؟': 'Hadis ini dari kumpulan mana?',
  'معنى الآية': 'Makna ayat',
  'أحاديث': 'Hadis',
  'معاني الآيات': 'Makna ayat',
  'أكمل الحديث:': 'Lengkapi hadisnya:',
  'هذا الحديث من أي مجموعة؟': 'Hadis ini dari kumpulan mana?',
  'ما معنى هذه الآية؟': 'Apa makna ayat ini?',
  'الحديث رقم {0} من «{1}»: «{2}»': 'Hadis {0} dari “{1}”: “{2}”',
  'هذا الحديث رقم {0} من «{1}».': 'Ini hadis {0} dari “{1}”.',
  'معنى الآية {0} من سورة {1} في التفسير الميسر: «{2}»':
      'Makna ayat {0} Surah {1} dalam Tafsir al-Muyassar: “{2}”',
  '{0}، الحديث {1} — {2}': '{0}, hadis {1} — {2}',
  'سورة {0}، الآية {1} — {2}': 'Surah {0}, ayat {1} — {2}',
  'تعذّر تحميل محتوى الاختبارات المحلي': 'Tidak dapat memuat konten kuis lokal',
  'اختبر حفظك بأسئلة مولّدة من المصحف والأذكار والأحاديث والتفسير المحلية فقط، مع شرح فوري ومصدر كل سؤال.': 'Uji hafalan Anda dengan soal yang dihasilkan hanya dari mushaf, zikir, hadis, dan tafsir lokal, dengan penjelasan seketika dan sumber untuk setiap soal.',
  'إلغاء': 'Batal',
  'إلغاء الجلسة': 'Batalkan sesi',
  'إلغاء الحجز': 'Batalkan pemesanan',
  'إلغاء الكتم': 'Bunyikan lagi',
  'إن بدأ الشهر في بلدك بعد هذا الحساب بيوم اختر «-١»، وإن بدأ قبله بيوم اختر «+١»، فينضبط العرض والعدّ معًا.': 'Jika bulan dimulai di negara Anda sehari setelah perhitungan ini, pilih “-1”; jika dimulai sehari sebelumnya, pilih “+1”, dan tampilan serta hitung mundur menyesuaikan bersama.',
  'إنجاز {0} اليوم': 'Kemajuan {0} hari ini',
  'إنجاز الورد': 'Penyelesaian wirid',
  'إنشاء الحساب غير مفعّل في هذه الشاشة التجريبية بعد':
      'Pembuatan akun belum diaktifkan di layar uji ini',
  'إيقاف': 'Berhenti',
  'إيقاف مؤقت': 'Jeda',
  'ابحث في {0}…': 'Cari di {0}…',
  'ابحث في السيرة والقصص والأسماء والأدعية…':
      'Cari sirah, kisah, nama, dan doa…',
  'ابحث في كل المصادر': 'Cari semua sumber',
  'ابحث في نص الحديث…': 'Cari teks hadis…',
  'ابدأ التمارين ({0})': 'Mulai latihan ({0})',
  'ابدأ المسابقة': 'Mulai kompetisi',
  'ابدأ وضع الأطفال': 'Mulai mode anak',
  'ابن ١': 'Anak laki-laki 1',
  'ابن/ابنة': 'Anak laki-laki/perempuan',
  'ابنة ١': 'Anak perempuan 1',
  'اتجاه أعلى الهاتف يدويًا (إن عرفته من بوصلة أخرى): {0}°': 'Arah atas ponsel secara manual (jika Anda mengetahuinya dari kompas lain): {0}°',
  'اتجاه القبلة: {0}° ({1})': 'Arah kiblat: {0}° ({1})',
  'اتخاذ إجراء': 'Ambil tindakan',
  'اتُّخذ إجراء': 'Tindakan diambil',
  'احجز محليًا': 'Pesan secara lokal',
  'احسب التقدير (٢٫٥٪)': 'Hitung perkiraan (2,5%)',
  'اختبار الاتصال': 'Uji koneksi',
  'اختبار تلاوة حي ناجح': 'Lulus tes bacaan langsung',
  'اختبار حي': 'Tes langsung',
  'اختبارات حدود ومدخلات ناقصة/متناقضة ترفض الحساب بدل تخمين نتيجة.': 'Tes batas dan masukan yang hilang/bertentangan yang menolak perhitungan alih-alih menebak hasil.',
  'اختبر حفظك بأسئلة مولّدة من المصحف والأذكار المحلية فقط، مع شرح فوري ومصدر كل سؤال.': 'Uji hafalan Anda dengan soal yang dihasilkan hanya dari mushaf dan zikir lokal, dengan penjelasan seketika dan sumber untuk setiap soal.',
  'اختر سورة قصيرة': 'Pilih surah pendek',
  'اختر ملفات صوت من جهازك': 'Pilih berkas audio dari perangkat Anda',
  'اختر ملفًا للتشغيل': 'Pilih berkas untuk diputar',
  'اختيار الوقت': 'Pilih waktu',
  'ارفع يدك': 'Angkat tangan Anda',
  'استئناف': 'Lanjutkan',
  'استماع بالبث — بعد التحقق': 'Streaming — setelah verifikasi',
  'استمع بالبث دون أن يمتلئ هاتفك، أو نزّل مصحف شيخ كاملًا (~{0} تقديريًا) للاستخدام دون اتصال، سورةً سورة قابلة للاستئناف والحذف والتثبيت.': 'Streaming tanpa memenuhi ponsel Anda, atau unduh mushaf penuh seorang syaikh (~{0} perkiraan) untuk luring, surah demi surah, dapat dilanjutkan, dihapus, dan disematkan.',
  'استيراد': 'Impor',
  'استيراد العائلة': 'Impor keluarga',
  'استيراد ملف عائلة': 'Impor berkas keluarga',
  'اسم الحلقة': 'Nama halaqah',
  'اسم العضو': 'Nama anggota',
  'اسم العضو غير صالح.': 'Nama anggota tidak valid.',
  'اسم المشارك': 'Nama peserta',
  'اسم المشرف': 'Nama pembimbing',
  'اسم شيخ متطوع جديد': 'Nama syaikh sukarelawan baru',
  'اسم مستعار (اختياري)': 'Nama panggilan (opsional)',
  'اسم ولي الأمر الحاضر': 'Nama orang tua yang hadir',
  'اعتماد مرجعية شرعية واضحة: مذهب أو قول معتمد، أو عرض الخلاف بصدق عند وجوده.': 'Mengacu pada rujukan syariah yang jelas: mazhab atau pendapat yang dipilih, atau menyajikan perbedaan secara jujur di mana ia ada.',
  'اعتماد مسحوب': 'Akreditasi dicabut',
  'اعتماد هذا الشيخ مسحوب.': 'Akreditasi syaikh ini dicabut.',
  'افتح الكاميرا': 'Buka kamera',
  'افتح المايك': 'Buka mikrofon',
  'اكتمل التحليل': 'Analisis selesai',
  'اكتمل التحليل.': 'Analisis selesai.',
  'اكتمل التسجيل.': 'Perekaman selesai.',
  'تعذّر إيقاف التسجيل: {0}. ما زال الميكروفون يسجّل؛ حاول الإيقاف مجددًا أو ألغِ التسجيل.': 'Tidak dapat menghentikan perekaman: {0}. Mikrofon masih merekam; coba hentikan lagi atau batalkan perekaman.',
  'تعذّر إيقاف التسجيل مؤقتًا: {0}. ما زال الميكروفون يسجّل؛ يمكنك إيقافه وحفظه أو إلغاءه.': 'Tidak dapat menjeda perekaman: {0}. Mikrofon masih merekam; Anda dapat menghentikan dan menyimpannya atau membatalkannya.',
  'تعذّر إلغاء التسجيل: {0}. ما زال التسجيل قائمًا؛ حاول الإلغاء مجددًا أو أوقفه لحفظه.': 'Tidak dapat membatalkan perekaman: {0}. Perekaman masih aktif; coba batalkan lagi atau hentikan untuk menyimpannya.',
  'اكتمل التسجيل وحُفظ على جهازك، لكنه أطول من حد التحليل (٣ دقائق)؛ قسّم التسميع لمقاطع أقصر عند الوقفات لتحليله.': 'Perekaman selesai dan tersimpan di perangkat Anda, tetapi lebih panjang dari batas analisis (3 menit); bagi bacaan menjadi klip yang lebih pendek di jeda untuk menganalisisnya.',
  'أُوقف التسجيل مؤقتًا. اضغط استئناف للمتابعة من حيث توقفت.': 'Perekaman dijeda. Ketuk Lanjutkan untuk meneruskan dari tempat Anda berhenti.',
  'استُؤنف التسجيل…': 'Perekaman dilanjutkan…',
  'أُلغي التسجيل وحُذف ما سُجّل منه.':
      'Perekaman dibatalkan dan yang telah direkam dihapus.',
  'أُلغي التسجيل، لكن تعذّر حذف ملفه من الجهاز؛ احذفه من زر حذف الملف المتبقي.': 'Perekaman dibatalkan, tetapi berkasnya tidak dapat dihapus dari perangkat; hapus dengan tombol hapus berkas tersisa.',
  'حذف الملف المتبقي': 'Hapus berkas tersisa',
  'إلغاء التسجيل': 'Batalkan perekaman',
  'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق). ما سُجّل قبلها محفوظ على جهازك؛ يمكنك تشغيله أو تحليله أو تسجيل جديد.': 'Perekaman berhenti karena gangguan (panggilan atau keluar dari aplikasi). Yang direkam sebelumnya tersimpan di perangkat Anda; Anda dapat memutarnya, menganalisisnya, atau merekam lagi.',
  'توقّف التسجيل بسبب مقاطعة (مكالمة أو خروج من التطبيق)، ولم يكتمل حفظه. سجّل مجددًا.': 'Perekaman berhenti karena gangguan (panggilan atau keluar dari aplikasi), dan tidak dapat disimpan sepenuhnya. Silakan rekam lagi.',
  'توقّف التسجيل بسبب مقاطعة، وما سُجّل قبلها قصير جدًا أو تالف فلا يصلح للتحليل. سجّل مجددًا.': 'Perekaman berhenti karena gangguan, dan yang direkam sebelumnya terlalu pendek atau rusak sehingga tidak dapat dianalisis. Silakan rekam lagi.',
  'توقّف تشغيل تسجيلك بسبب مقاطعة. التسجيل نفسه محفوظ على جهازك.': 'Pemutaran rekaman Anda berhenti karena gangguan. Rekamannya sendiri tersimpan di perangkat Anda.',
  'تعذّر إيقاف التسجيل مؤقتًا: {0}': 'Tidak dapat menjeda perekaman: {0}',
  'تعذّر استئناف التسجيل: {0}. ما سُجّل قبل الإيقاف ما زال محفوظًا؛ أوقف التسجيل لحفظه أو ألغِه.': 'Tidak dapat melanjutkan perekaman: {0}. Yang direkam sebelum jeda masih tersimpan; hentikan perekaman untuk menyimpannya, atau batalkan.',
  'تعذّر إلغاء التسجيل: {0}': 'Tidak dapat membatalkan perekaman: {0}',
  'ملف الصوت فارغ فلا يوجد ما يُحلَّل. سجّل مجددًا.': 'Berkas audio kosong, jadi tidak ada yang dianalisis. Silakan rekam lagi.',
  'ملف الصوت تالف أو غير مكتمل فلا يصلح للتحليل. سجّل مجددًا؛ إعادة المحاولة بالملف نفسه لن تنجح.': 'Berkas audio rusak atau tidak lengkap sehingga tidak dapat dianalisis. Silakan rekam lagi; mencoba lagi dengan berkas yang sama tidak akan berhasil.',
  'ملف الصوت قصير جدًا (أقل من ثانية) فلا يصلح للتحليل. سجّل مجددًا واقرأ بهدوء.': 'Berkas audio terlalu pendek (kurang dari satu detik) sehingga tidak dapat dianalisis. Silakan rekam lagi dan bacalah dengan tenang.',
  'الآية {0}': 'Ayat {0}',
  'الآية {0} — كلمة «{1}»': 'Ayat {0} — kata “{1}”',
  'السورة {0}، الآية {1}': 'Surah {0}, ayat {1}',
  'السورة {0}، الآية {1} — كلمة «{2}»': 'Surah {0}, ayat {1} — kata “{2}”',
  'الآية التالية': 'Ayat berikutnya',
  'الآية السابقة': 'Ayat sebelumnya',
  'الأبناء': 'Anak-anak',
  'الأحاديث': 'Hadis',
  'الأحد': 'Minggu',
  'الأذكار': 'Zikir',
  'الأذكار من مجموعة «حصن المسلم» لسعيد بن علي بن وهف القحطاني، عبر مجموعة بيانات OpenDua إصدار v0.0.5 من Ihsan Labs في Human Development Fund، نُزّلت من الـAPI الرسمي.\nالموقع: https://opendua.org\nصفحة المطوّرين والـAPI: https://opendua.org/developers\nالترخيص: CC BY 4.0 على النص التحريري والبيانات الوصفية وبنية مجموعة البيانات (https://opendua.org/licence/data وhttps://creativecommons.org/licenses/by/4.0/). وOpenDua لا تدّعي ملكية النصوص الدينية نفسها (قرآن/حديث/دعاء)، وتطلب نسبة المجموعة إلى حصن المسلم وإيراد نص الإسناد التالي مع أي إعادة استخدام. لم تُستخدم التسجيلات الصوتية ولا الترجمة الإنجليزية ولا النقحرة من المصدر.': 'Zikir dari kumpulan “Hisnul Muslim” karya Sa\'id bin Ali bin Wahf al-Qahtani, melalui kumpulan data OpenDua versi v0.0.5 dari Ihsan Labs di Human Development Fund, diunduh dari API resmi.\nSitus web: https://opendua.org\nHalaman pengembang dan API: https://opendua.org/developers\nLisensi: CC BY 4.0 pada teks editorial, metadata, dan struktur dataset (https://opendua.org/licence/data dan https://creativecommons.org/licenses/by/4.0/). OpenDua tidak mengklaim kepemilikan teks agama itu sendiri (Al-Qur\'an/hadis/doa), dan meminta kumpulan ini diatribusikan kepada Hisnul Muslim serta teks atribusi berikut disertakan dalam penggunaan ulang apa pun. Rekaman audio, terjemahan Inggris, dan transliterasi dari sumber tidak digunakan.',
  'الأربعاء': 'Rabu',
  'الأربعون النووية والأربعون القدسية من مشروع fawazahmed0/hadith-api بترخيص The Unlicense (ملكية عامة)، منقولتان حرفيًا بإسنادهما كما نشرهما المصدر، والإسناد محفوظ أمانة علمية. المصدر: https://github.com/fawazahmed0/hadith-api (الفرع 1، طبعتا ara-nawawi وara-qudsi). يلزم مراجعة شرعية قبل الإطلاق.': 'Hadis Arbain Nawawi dan Arbain Qudsi dari proyek fawazahmed0/hadith-api di bawah The Unlicense (domain publik), direproduksi apa adanya dengan sanadnya sebagaimana diterbitkan sumber; sanad dipertahankan sebagai amanah ilmiah. Sumber: https://github.com/fawazahmed0/hadith-api (cabang 1, edisi ara-nawawi dan ara-qudsi). Peninjauan syariah diperlukan sebelum peluncuran.',
  'الأرقام المدخلة خارج النطاق القابل للحساب؛ راجعها.': 'Angka yang dimasukkan di luar rentang yang dapat dihitung; periksa kembali.',
  'عند التفعيل: الأطفال والنساء للموثقين كاملًا فقط، وأي تزوير أو مخالفة يعني سحب الاعتماد والتحقيق.': 'Saat diaktifkan: anak-anak dan perempuan hanya untuk yang terverifikasi penuh, dan pemalsuan atau pelanggaran apa pun berarti pencabutan akreditasi dan penyelidikan.',
  'الأعضاء وإنجاز اليوم': 'Anggota dan kemajuan hari ini',
  'الإجازة والسند': 'Ijazah dan sanad',
  'الإحصاءات والتقارير': 'Statistik dan laporan',
  'الإخفاء الحقيقي': 'Ikhfa haqiqi',
  'الإخفاء الشفوي': 'Ikhfa syafawi',
  'الإدخال اليدوي': 'Masukan manual',
  'الإدغام الشفوي': 'Idgam syafawi',
  'الإدغام بغنة': 'Idgam bigunnah',
  'الإدغام بغير غنة': 'Idgam bilagunnah',
  'الإشراف لشيخ الجلسة أو المشرف فقط.':
      'Pengawasan hanya untuk syaikh sesi atau pembimbing.',
  'الإظهار الحلقي': 'Izhar halqi',
  'الإظهار الشفوي': 'Izhar syafawi',
  'الإظهار المطلق': 'Izhar mutlak',
  'الإقلاب': 'Iqlab',
  'الإنجليزية: English Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع مكتب الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.22. الإندونيسية: Indonesian Translation - Ministry of Religious Affairs، صادرة عن وزارة الشؤون الدينية الإندونيسية ومطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.0.1. التركية: Turkish Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.4. الأردية: Urdu Translation - Muhammad Junagarhi، ترجمة محمد إبراهيم جوناگڑھی مطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.1.3. البنغالية: Bengali Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.1.4. الفرنسية: French Translation - Rachid Maach، ترجمة Rashid Ma’ash كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.3. الإسبانية: Spanish Translation - Isa Garcia، ترجمة Muhammad Isa Garcia كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.2. الصينية: Chinese Translation - Muhammad Suleiman، ترجمة Muhammad Makeen بمراجعة Muhammad Sulaiman وخبراء لغة آخرين كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.8. اليابانية: Japanese Translation - Saeed Sato، ترجمة Saeed Sato مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.13. الروسية: Russian Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.1. البرتغالية: Portuguese Translation - Helmi Nasr، ترجمة Dr. Helmi Nasr مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.4.1. كلها منقولة حرفيًا بحواشيها بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، وتُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. نصوص الترجمات تبقى بشروط مصدرها ولا تنتقل إلى AGPL.': 'Inggris: English Translation - Rowwad Translation Center, diterjemahkan oleh tim Rowwad Translation Center bekerja sama dengan Kantor Dakwah Rabwah, Asosiasi Layanan Konten Islam dalam Berbagai Bahasa, dan IslamHouse.com, melalui QuranEnc.com versi 1.0.22. Indonesia: Indonesian Translation - Ministry of Religious Affairs, diterbitkan oleh Kementerian Agama Republik Indonesia dan dikembangkan di bawah pengawasan Rowwad Translation Center, melalui QuranEnc.com versi 1.0.1. Turki: Turkish Translation - Rowwad Translation Center, diterjemahkan oleh tim Rowwad Translation Center bekerja sama dengan Asosiasi Dakwah Rabwah, Asosiasi Layanan Konten Islam dalam Berbagai Bahasa, dan IslamHouse.com, melalui QuranEnc.com versi 1.0.4. Urdu: Urdu Translation - Muhammad Junagarhi, diterjemahkan oleh Muhammad Ibrahim Junagarhi dan dikembangkan di bawah pengawasan Rowwad Translation Center, melalui QuranEnc.com versi 1.1.3. Bengali: Bengali Translation - Rowwad Translation Center, diterjemahkan oleh tim Rowwad Translation Center bekerja sama dengan Asosiasi Dakwah di Rabwah, Asosiasi Layanan Konten Islam dalam Berbagai Bahasa, dan IslamHouse.com, melalui QuranEnc.com versi 1.1.4. Prancis: French Translation - Rachid Maach, diterjemahkan oleh Rashid Ma’ash sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.0.3. Spanyol: Spanish Translation - Isa Garcia, diterjemahkan oleh Muhammad Isa Garcia sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.0.2. Cina: Chinese Translation - Muhammad Suleiman, diterjemahkan oleh Muhammad Makeen dan ditinjau oleh Muhammad Sulaiman serta ahli bahasa lain sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.0.8. Jepang: Japanese Translation - Saeed Sato, diterjemahkan oleh Saeed Sato dan dikembangkan di bawah pengawasan Rowwad Translation Center sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.0.13. Rusia: Russian Translation - Rowwad Translation Center, diterjemahkan oleh tim Rowwad Translation Center bekerja sama dengan Asosiasi Dakwah Rabwah, Asosiasi Layanan Konten Islam dalam Berbagai Bahasa, dan IslamHouse.com sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.0.1. Portugis: Portuguese Translation - Helmi Nasr, diterjemahkan oleh Dr. Helmi Nasr dan dikembangkan di bawah pengawasan Rowwad Translation Center sebagaimana dalam deskripsi halaman sumber, melalui QuranEnc.com versi 1.4.1. Semuanya direproduksi apa adanya dengan catatan kakinya, tanpa perubahan, dengan atribusi penerbit dan sumber serta penyebutan versi, menurut ketentuan QuranEnc, dan diperbarui ke versi terbaru sebelum setiap rilis aplikasi. Teks terjemahan tetap di bawah ketentuan sumbernya dan tidak berpindah ke AGPL.',
  'الابتداء': 'Ibtida (memulai)',
  'الاثنين': 'Senin',
  'الاختبارات': 'Kuis',
  'الاسم': 'Nama',
  'الافتراضي {0} جرامًا وهو الشائع، ولك تغييره أو مراجعة عالم.': 'Nilai bawaannya {0} gram, yaitu pendapat yang umum, dan Anda boleh mengubahnya atau berkonsultasi dengan ulama.',
  'الافتراضي الرفض، ورفض واحد يمنع التسجيل كله.': 'Pilihan bawaannya adalah menolak, dan satu penolakan mencegah semua perekaman.',
  'الانتظار {0}': 'Daftar tunggu {0}',
  'روابط البث والتنزيل غير مفعّلة بعد: تُفعَّل فقط بعد التحقق من مصادر تسجيلات القراء وتراخيص البث والتنزيل. الأحجام المعروضة تقديرية لما بعد التفعيل (Opus ‏24kbps).': 'Tautan streaming dan unduhan belum diaktifkan: keduanya hanya akan diaktifkan setelah memverifikasi sumber rekaman qari dan lisensi streaming/unduhan. Ukuran yang ditampilkan adalah perkiraan untuk setelah pengaktifan (Opus 24kbps).',
  'البحث الموحّد': 'Pencarian terpadu',
  'البدء: {0}': 'Mulai: {0}',
  'البلاغ الآن قيد المراجعة محليًا.':
      'Laporan sekarang sedang ditinjau secara lokal.',
  'البلاغ غير موجود.': 'Laporan tidak ditemukan.',
  'البلاغ يُحفظ على هذا الجهاز فقط ولا يصل أي جهة بعد.': 'Laporan tersimpan hanya di perangkat ini dan belum sampai ke pihak mana pun.',
  'البلاغات محفوظة على هذا الجهاز فقط ولا تصل أي جهة بعد؛ حالات المراجعة هنا لتنظيمها حتى يصل الخادم.': 'Laporan tersimpan hanya di perangkat ini dan belum sampai ke pihak mana pun; status peninjauan di sini mengaturnya sampai server tiba.',
  'التالي': 'Berikutnya',
  'التالي: جدول الورد': 'Berikutnya: jadwal wirid',
  'التجويد': 'Tajwid',
  'التسجيل غير مؤهل: {0} مشارك مؤكد لم يوافق بعد{1}.': 'Perekaman belum dapat dilakukan: {0} peserta terkonfirmasi belum menyetujui{1}.',
  'التسجيل غير مطلوب لهذه الجلسة.': 'Perekaman tidak diminta untuk sesi ini.',
  'التسجيل لا يبدأ إلا بموافقة واضحة. للمشرف كتم أو إخراج أو حظر أي مسيء، والقاصرون بحضور ولي الأمر فقط.': 'Perekaman hanya dimulai dengan persetujuan yang jelas. Pembimbing dapat membisukan, mengeluarkan, atau memblokir pelanggar, dan anak di bawah umur hanya hadir dengan orang tua yang mendampingi.',
  'التسجيل مؤهل: موافقة الجميع موجودة والجلسة جارية (لا تسجيل فعلي في هذه الطبقة).': 'Perekaman dapat dilakukan: persetujuan semua orang ada dan sesi sedang berlangsung (tidak ada perekaman sebenarnya pada lapisan ini).',
  'التصحيح بالذكاء الاصطناعي متاح حاليًا لرواية حفص فقط، حتى لا يُحسب اختلاف رواية صحيح خطأً.': 'Koreksi AI saat ini hanya tersedia untuk riwayat Hafs, agar perbedaan riwayat yang benar tidak pernah dihitung sebagai kesalahan.',
  'التطبيق مجاني بالكامل للمستخدم، بلا إعلانات وبلا اشتراكات. خط المصحف والتسجيلات والنموذج لكلٍّ منها شروط مصدرها وتُوثَّق منفصلة في صفحة المصادر. والشعار الحالي مؤقت وقابل للاستبدال.': 'Aplikasi ini sepenuhnya gratis bagi pengguna, tanpa iklan dan tanpa langganan. Huruf mushaf, rekaman, dan model masing-masing memiliki ketentuan sumbernya, didokumentasikan terpisah di halaman Sumber. Logo saat ini sementara dan dapat diganti.',
  'التفخيم والترقيق': 'Tafkhim dan tarqiq',
  'التفسير الميسر': 'Tafsir al-Muyassar',
  'التفسير الميسر — الجزء {0} — ': 'Tafsir al-Muyassar — Juz {0} — ',
  'التفسير الميسر — سورة {0} آية {1}':
      'Tafsir al-Muyassar — Surah {0}, ayat {1}',
  'التفسير الميسر، الناشر مجمع الملك فهد لطباعة المصحف الشريف، عبر QuranEnc.com إصدار 1.0.1، منقول حرفيًا بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، ويُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. المصدر: https://quranenc.com/ar/browse/arabic_moyassar (المفتاح arabic_moyassar). نص التفسير يبقى بشروط مصدره ولا ينتقل إلى AGPL.': 'Tafsir al-Muyassar, diterbitkan oleh Kompleks Percetakan Al-Qur\'an Raja Fahd, melalui QuranEnc.com versi 1.0.1, direproduksi apa adanya tanpa perubahan, dengan atribusi penerbit dan sumber serta penyebutan versi, menurut ketentuan QuranEnc, dan diperbarui ke versi terbaru sebelum setiap rilis aplikasi. Sumber: https://quranenc.com/ar/browse/arabic_moyassar (kunci arabic_moyassar). Teks tafsir tetap di bawah ketentuan sumbernya dan tidak berpindah ke AGPL.',
  'التقويم الهجري': 'Kalender Hijriah',
  'التمرين التالي': 'Latihan berikutnya',
  'الثلاثاء': 'Selasa',
  'الجدول': 'Jadwal',
  'الجزء {0} — ': 'Juz {0} — ',
  'الجلسات وغرف الانتظار': 'Sesi dan ruang tunggu',
  'الجلسة غير موجودة.': 'Sesi tidak ditemukan.',
  'الجمعة': 'Jumat',
  'الجمهور': 'Penonton',
  'الحجب: وجود وارث قد يحجب غيره كليًا أو ينقص نصيبه، ويتغير الحكم بتغير التركيبة كلها.': 'Penghalangan (hajb): keberadaan seorang ahli waris dapat sepenuhnya menghalangi yang lain atau mengurangi bagiannya, dan hukumnya berubah mengikuti keseluruhan susunan.',
  'الحجز غير موجود.': 'Pemesanan tidak ditemukan.',
  'الحديث': 'Hadis',
  'الحروف: {0}': 'Huruf: {0}',
  'الحساب اختياري للمزامنة، والتطبيق كامل من غيره.': 'Akun bersifat opsional untuk sinkronisasi, dan aplikasi lengkap tanpanya.',
  'الحساب محلي على الجهاز باتجاه الدائرة العظمى إلى الكعبة، والدرجة من الشمال الحقيقي باتجاه عقارب الساعة. حساسات الهواتف تقيس الشمال المغناطيسي وقد تتأثر بالمعدن والمغناطيس القريب، فابعد الهاتف عنهما وعايِر البوصلة عند الحاجة.': 'Perhitungan dilakukan lokal di perangkat menggunakan arah lingkaran besar ke Ka\'bah, dengan derajat searah jarum jam dari utara sejati. Sensor ponsel mengukur utara magnetik dan dapat terpengaruh logam dan magnet di dekatnya, jadi jauhkan ponsel darinya dan kalibrasi kompas bila perlu.',
  'الحساب والعائلة': 'Akun & keluarga',
  'الحلقات محلية على هذا الجهاز فقط حاليًا: بلا حسابات ولا دعوات ولا مزامنة بين الأجهزة، والمشرف يسجّل إنجاز كل عضو يدويًا هنا.': 'Halaqah untuk saat ini hanya lokal di perangkat ini: tanpa akun, undangan, atau sinkronisasi antarperangkat, dan pembimbing mencatat kemajuan setiap anggota secara manual di sini.',
  'الحلقة ممتلئة.': 'Halaqah penuh.',
  'بلغت الحد الأقصى للحلقات على هذا الجهاز؛ احذف حلقة لا تحتاجها ثم أعد المحاولة.': 'Anda telah mencapai jumlah maksimum halaqah di perangkat ini; hapus halaqah yang tidak lagi diperlukan lalu coba lagi.',
  'الخروج برقم ولي الأمر': 'Keluar dengan PIN orang tua',
  'الخروج من وضع الأطفال': 'Keluar dari mode anak',
  'الخميس': 'Kamis',
  'الدخول للبث — ينتظر خادم WebRTC': 'Gabung siaran — menunggu server WebRTC',
  'الدرجة': 'Nilai',
  'الدرجة ({0})': 'Nilai ({0})',
  'الدرس المناسب: {0}': 'Pelajaran yang cocok: {0}',
  'الدور': 'Peran',
  'الرقم السري لولي الأمر': 'PIN orang tua',
  'الرقم السري من ٤ إلى ٨ أرقام.': 'PIN terdiri dari 4 sampai 8 digit.',
  'الرقم غير صحيح، حاول مجددًا.': 'PIN salah, coba lagi.',
  'الرقمان غير متطابقين.': 'Kedua PIN tidak cocok.',
  'الروايات — قراءة يدوية': 'Riwayat — membaca manual',
  'الزكاة التقديرية (٢٫٥٪ من {0}{1}): {2}{3}':
      'Perkiraan zakat (2,5% dari {0}{1}): {2}{3}',
  'الزكاة والميراث': 'Zakat & waris',
  'السؤال التالي': 'Soal berikutnya',
  'السابق': 'Sebelumnya',
  'السبت': 'Sabtu',
  'السرعة': 'Kecepatan',
  'موضع التشغيل': 'Posisi pemutaran',
  'اتجاه أعلى الهاتف يدويًا': 'Arah ponsel manual',
  'السعة القصوى للمقاعد': 'Kapasitas kursi maksimum',
  'السور (غير مفعّلة بعد)': 'Surah (belum diaktifkan)',
  'السورة التالية': 'Surah berikutnya',
  'السورة السابقة': 'Surah sebelumnya',
  'الشيخ': 'Syaikh',
  'مكان الشيخ (قيد البناء)': 'Tempat syaikh (dalam pengembangan)',
  'الشيخ غير موجود.': 'Syaikh tidak ditemukan.',
  'غرفة تجريبية محلية: لا بث مباشر ولا شيخ متصل بعد؛ وعند التفعيل تكون المشاركة بإذن وإشراف.': 'Ruang uji lokal: belum ada siaran langsung dan belum ada syaikh yang terhubung; saat diaktifkan, keikutsertaan dengan izin dan pengawasan.',
  'الشيوخ وشارات الاعتماد': 'Para syaikh dan lencana akreditasi',
  'الصق نص ملف التصدير وأدخل كلمة مروره. يُتحقق من سلامة الملف أولًا؛ كلمة خاطئة أو ملف معدَّل يُرفض كليًا.': 'Tempel teks berkas ekspor dan masukkan kata sandinya. Integritas berkas diperiksa terlebih dahulu; kata sandi yang salah atau berkas yang diubah ditolak seluruhnya.',
  'الصوت والخصوصية': 'Audio dan privasi',
  'العائلة': 'Keluarga',
  'العلق': 'Al-\'Alaq',
  'العمر (اختياري — أقل من ١٨ يعني قاصرًا)':
      'Usia (opsional — di bawah 18 berarti anak di bawah umur)',
  'العمر (اختياري)': 'Usia (opsional)',
  'العمر التقريبي (اختياري)': 'Perkiraan usia (opsional)',
  'العمر من ٣ إلى ١٧ أو فارغ.': 'Usia dari 3 sampai 17, atau kosong.',
  'العمر يجب أن يكون رقمًا.': 'Usia harus berupa angka.',
  'العملة (اختياري، للعرض فقط)': 'Mata uang (opsional, hanya untuk tampilan)',
  'العنوان بلا مضيف صالح.': 'URL tidak memiliki host yang valid.',
  'العنوان يجب أن يبدأ بـ https:// حتى لا يسافر صوتك ومفتاحك بنص صريح.': 'URL harus dimulai dengan https:// agar audio dan kunci Anda tidak terkirim tanpa enkripsi.',
  'العنوان يجب أن يكون عنوان النفق الأساسي فقط، بلا إضافات بعد ؟ أو #.':
      'URL harus hanya URL dasar terowongan, tanpa tambahan setelah ? atau #.',
  'العنوان يحتوي شرطة مائلة عكسية؛ انسخه كما هو من جلسة Kaggle.': 'URL mengandung garis miring terbalik; salin apa adanya dari sesi Kaggle.',
  'العنوان يحتوي مسافات؛ انسخه كما هو من جلسة Kaggle.':
      'URL mengandung spasi; salin apa adanya dari sesi Kaggle.',
  'العول والردّ: قد تزيد السهام عن التركة أو تنقص عنها، ولكل حالة معالجة مقررة.': '\'Aul dan radd: bagian-bagian dapat melebihi harta warisan atau kurang darinya, dan setiap kasus memiliki penanganan yang ditentukan.',
  'الغنة': 'Gunnah',
  'الفاتحة': 'Al-Fatihah',
  'القاصر يحتاج ولي أمر حاضرًا وموافقًا باسمه.': 'Anak di bawah umur memerlukan orang tua yang hadir dan menyetujui dengan nama.',
  'القاهرة (افتراضيًا حتى يُربط الموقع)':
      'Kairo (pilihan bawaan hingga lokasi terhubung)',
  'القبلة': 'Kiblat',
  'القرآن الكريم': 'Al-Qur\'an yang Mulia',
  'القسم': 'Bagian',
  'الكاميرا مفتوحة': 'Kamera terbuka',
  'الكل': 'Semua',
  'الكل ({0})': 'Semua ({0})',
  'الكلمات المسطّرة بخط مموّج عليها ملحوظة للمراجعة في القائمة أسفل.': 'Kata yang digarisbawahi bergelombang memiliki catatan untuk ditinjau dalam daftar di bawah.',
  'المال النقدي المدّخر': 'Uang tunai simpanan',
  'المال لا يكون سالبًا؛ راجع المبلغ المدخل.':
      'Uang tidak boleh negatif; periksa jumlah yang dimasukkan.',
  'المال: {0}{1} — النصاب المضبوط: {2}{3}':
      'Uang: {0}{1} — nisab yang ditetapkan: {2}{3}',
  'المايك مفتوح': 'Mikrofon terbuka',
  'المتطوعون واللايف': 'Sukarelawan dan siaran langsung',
  'المجموعة': 'Kumpulan',
  'المحفوظ إجمالًا': 'Total yang dihafal',
  'المحفوظ على الجهاز الآن: {0} — سقف الكاش {1} يسري على غير المثبّت فقط، والمثبّت لا يُحذف تلقائيًا.': 'Tersimpan di perangkat sekarang: {0} — batas tembolok {1} hanya berlaku untuk item tak tersemat, dan item tersemat tidak pernah dihapus otomatis.',
  'المد الطبيعي': 'Mad tabi\'i (asli)',
  'المد العارض للسكون': 'Mad \'arid lissukun',
  'المد اللازم': 'Mad lazim',
  'المد المتصل': 'Mad muttasil',
  'المد المنفصل': 'Mad munfasil',
  'المدة بالدقائق (١٠–١٨٠)': 'Durasi dalam menit (10–180)',
  'المدثر': 'Al-Muddassir',
  'المرجع': 'Rujukan',
  'المسابقات': 'Kompetisi',
  'المسابقات والاختبارات': 'Kompetisi & kuis',
  'المسافة التقريبية إلى الكعبة: {0} كم': 'Perkiraan jarak ke Ka\'bah: {0} km',
  'المستوى': 'Tingkat',
  'المشارك قاصر': 'Peserta adalah anak di bawah umur',
  'المشاركون المؤكدون': 'Peserta terkonfirmasi',
  'المشرف الوحيد لا يُحذف؛ احذف الحلقة كلها بدلًا من ذلك.':
      'Pembimbing tunggal tidak dapat dihapus; hapus seluruh halaqah saja.',
  'المشغل المحلي': 'Pemutar lokal',
  'المصحف منزّل كاملًا': 'Mushaf penuh terunduh',
  'المصدر: {0}': 'Sumber: {0}',
  'المعرفة': 'Pengetahuan',
  'المعلم والمتطوعون': 'Guru & sukarelawan',
  'المعنى كما ورد في المصدر': 'Makna sebagaimana diberikan dalam sumber',
  'المقاعد {0}/{1}': 'Kursi {0}/{1}',
  'المقاعد ممتلئة: {0} في قائمة الانتظار رقم {1}.':
      'Kursi penuh: {0} adalah daftar tunggu nomor {1}.',
  'الملفات المختارة موجودة في القائمة أصلًا.':
      'Berkas yang dipilih sudah ada dalam daftar.',
  'المناسبة القادمة: {0}': 'Momen berikutnya: {0}',
  'الموضوعات': 'Topik',
  'الميراث علم دقيق متشابك: أصحاب فروض مقدّرة، وعصبات يأخذون الباقي، وترتيب بينهم.': 'Ilmu waris adalah ilmu yang teliti dan saling terkait: ahli waris dengan bagian tetap, \'ashabah yang mengambil sisa, dan urutan di antara mereka.',
  'الميراث: لماذا لا توجد حاسبة؟': 'Waris: mengapa tidak ada kalkulator?',
  'النتيجة': 'Nilai',
  'النصاب: كيف تريد ضبطه؟': 'Nisab: bagaimana Anda ingin menetapkannya?',
  'النفق حي: النموذج {0} على {1} ({2}). هذا نفق مؤقت يموت بانتهاء جلسة Kaggle. تنبيه: اختبار الصحة لا يتحقق من المفتاح؛ خطأ المفتاح يظهر عند أول تحليل (401).': 'Terowongan aktif: model {0} pada {1} ({2}). Ini terowongan sementara yang berhenti saat sesi Kaggle berakhir. Catatan: pemeriksaan kesehatan tidak memverifikasi kunci; kunci yang salah muncul pada analisis pertama (401).',
  'النقاط': 'Poin',
  'النقد المدّخر فقط؛ لا تضف بضائع تجارة أو ديونًا هنا.': 'Hanya uang tunai simpanan; jangan tambahkan barang dagangan atau utang di sini.',
  'النوع': 'Jenis',
  'الهوية الرسمية': 'Identitas resmi',
  'الوقف': 'Waqaf (berhenti)',
  'اليوم {0} من {1} في {2}، والسنة {3} هـ {4} حسابيًا':
      'Hari ke-{0} dari {1} di {2}, dan tahun {3} H {4} menurut perhitungan',
  'اليوم {0}: من صفحة {1} إلى {2}{3}':
      'Hari {0}: dari halaman {1} sampai {2}{3}',
  'اليوم ليس من أيام الورد المجدولة لهذه الحلقة.':
      'Hari ini bukan salah satu hari wirid terjadwal halaqah ini.',
  'انتحال صفة شيخ': 'Meniru syaikh',
  'انتقال حالة البلاغ غير مسموح.':
      'Perpindahan status laporan ini tidak diizinkan.',
  'انتهت هذه الجلسة.': 'Sesi ini telah berakhir.',
  'انتهى التشغيل': 'Pemutaran selesai',
  'انتهى الوقت. الصواب: {0}': 'Waktu habis. Yang benar: {0}',
  'انتهى تشغيل «{0}».': 'Selesai memutar “{0}”.',
  'ب': 'B',
  'بالغون': 'Dewasa',
  'غرفة البث (قيد البناء)': 'Ruang siaran (dalam pengembangan)',
  'بث وتنزيل تلاوات القراء غير مفعّلين بعد: يُفعَّلان بعد التحقق من مصادر التسجيلات وتراخيصها قبل الإطلاق.': 'Streaming dan pengunduhan rekaman qari belum diaktifkan: keduanya akan diaktifkan setelah memverifikasi sumber rekaman dan lisensi sebelum peluncuran.',
  'بحث': 'Cari',
  'بحث واحد محلي في {0} مدخلًا، بلا شبكة. التشكيل وصور الألف والياء والتاء المربوطة لا تهم، ويفهم صيغ الكلمة (تعريف وجمع وضمائر)، وإن أخطأت حرفًا اقترح الأقرب موسومًا تقريبيًا.': 'Satu pencarian lokal di {0} entri, tanpa jaringan. Harakat dan bentuk alif, ya, dan ta marbuta tidak berpengaruh; ia memahami bentuk kata (kata sandang, jamak, kata ganti), dan jika Anda salah ketik satu huruf ia menyarankan yang terdekat, ditandai perkiraan.',
  'بدء المراجعة': 'Mulai ulangan',
  'بداية طيبة! راجع ما فاتك وستتحسن النتيجة سريعًا.': 'Awal yang baik! Tinjau yang Anda lewatkan dan hasilnya akan membaik dengan cepat.',
  'بداية كلمة': 'Awal kata',
  'بسعر الذهب': 'Menurut harga emas',
  'بلا تصحيح': 'Tanpa koreksi',
  'بلاغ إساءة': 'Laporan penyalahgunaan',
  'بلاغ عن {0}': 'Laporan tentang {0}',
  'بلاغات الإساءة المحلية': 'Laporan penyalahgunaan lokal',
  'بلغ مالك النصاب الذي ضبطتَه في هذا التقدير البسيط وحده؛ وهذا ليس حكمًا بوجوب الزكاة عليك.': 'Uang Anda mencapai nisab yang Anda tetapkan dalam perkiraan sederhana ini saja; ini bukan ketetapan bahwa zakat wajib atas Anda.',
  'بلغت حد التحليل المسموح مؤقتًا. حاول لاحقًا.': 'Anda telah mencapai batas analisis yang diizinkan untuk sementara. Coba lagi nanti.',
  'به تخرج من وضع الأطفال وتعدّل الإعدادات.':
      'Dengan itu Anda keluar dari mode anak dan mengubah pengaturan.',
  'بيان حدود الوصية والديون وترتيب الحقوق قبل القسمة داخل الواجهة نفسها.': 'Menyatakan batas wasiat dan utang serta urutan hak sebelum pembagian di dalam antarmuka itu sendiri.',
  'بيانات تجريبية للمعاينة': 'Data pratinjau percobaan',
  'بيانات تجريبية للمعاينة فقط — ليست تصحيحًا لتلاوتك، وسيظهر تقريرك الحقيقي هنا بعد التحليل.': 'Hanya data pratinjau percobaan — bukan koreksi bacaan Anda; laporan Anda yang sebenarnya akan muncul di sini setelah analisis.',
  'بيانات غير صالحة، راجع المدخلات.': 'Data tidak valid; periksa masukannya.',
  'تأخير ١٠ ثوانٍ': 'Mundur 10 detik',
  'تأكيد': 'Konfirmasi',
  'تأكيد كلمة المرور': 'Konfirmasi kata sandi',
  'تثبيت ضد الحذف التلقائي': 'Sematkan agar tidak terhapus otomatis',
  'تجاوزت حصتك اليومية، فدخل طلبك طابورًا متدرجًا بأولوية أقل بدل رفضه؛ سيُحلَّل عند توفر سعة.': 'Anda melampaui kuota harian, jadi permintaan Anda masuk antrean bertahap dengan prioritas lebih rendah alih-alih ditolak; ia akan dianalisis saat kapasitas tersedia.',
  'تجريبي': 'Percobaan',

  'تحتاج انتباهًا': 'Perlu perhatian',
  'تحديث': 'Segarkan',
  'تحديث التقدم': 'Perbarui kemajuan',
  'تحرش أو إساءة لفظية': 'Pelecehan atau kekerasan verbal',
  'تحقق من الاسم (١–٤٠ حرفًا) والعمر (١–١٢٠).':
      'Periksa nama (1–40 karakter) dan usia (1–120).',
  'تحقق هوية، خصوصًا لتعليم الأطفال والنساء':
      'Verifikasi identitas, terutama untuk mengajar anak-anak dan perempuan',
  'تذكير: تقدير مساعد لا فتوى؛ تحقق من حولان الحول وأنواع مالك الأخرى، وراجع عالمًا موثوقًا.': 'Pengingat: perkiraan yang membantu, bukan fatwa; verifikasi berlalunya haul dan jenis harta Anda yang lain, dan berkonsultasilah dengan ulama tepercaya.',
  'تراجع': 'Kembali',
  'تقدم الأعضاء آخر ٧ أيام': 'Kemajuan anggota, 7 hari terakhir',
  'ترتيب السورة': 'Urutan surah',
  'ترجمة المعاني — {0}': 'Terjemahan makna — {0}',
  'تسجيل إنجاز جزئي': 'Catat kemajuan sebagian',
  'تسجيل تلاوة': 'Perekaman bacaan',
  'تسجيلي': 'Rekaman saya',
  'تشغيل': 'Putar',
  'تشكيل': 'Harakat',
  'تصحيح التلاوة بنموذج Quran Muaalem الكبير على الخادم. الذكاء الاصطناعي مساعد قد يخطئ، وليس بديلًا عن شيخ أو معلم متقن مجاز؛ فاعرض تلاوتك على معلم مجاز للإجازة والضبط النهائي.': 'Koreksi bacaan menggunakan model besar Quran Muaalem di server. AI adalah alat bantu yang bisa keliru, bukan pengganti syaikh atau guru yang ahli dan bersanad; setorkan bacaan Anda kepada guru bersanad untuk ijazah dan ketelitian akhir.',
  'تصحيح الرؤية المحلية': 'Koreksi rukyat lokal',
  'تصدير': 'Ekspor',
  'تصدير العائلة': 'Ekspor keluarga',
  'تصدير تقرير PDF للعائلة أو المعلم':
      'Ekspor laporan PDF untuk keluarga atau guru',
  'تصدير تقرير تقدم PDF': 'Ekspor PDF laporan kemajuan',
  'سيُنشأ ملف PDF عربي على جهازك فقط من بياناتك المحلية (المحفوظ والورد والمراجعة في {0})، ولن يُرفع إلى أي خادم. بعد قراءة تنبيه الخصوصية اختر بنفسك: حفظه عبر نظام التشغيل، أو فتح ورقة مشاركة النظام لإرساله للعائلة أو المعلم. لا يُرسل شيء قبل أن تختار وجهة في ورقة المشاركة.': 'PDF berbahasa Arab akan dibuat di perangkat Anda hanya dari data lokal Anda (hafalan, wirid, dan ulangan untuk {0}), dan tidak ada yang diunggah ke server. Setelah membaca pemberitahuan privasi, pilih sendiri: simpan melalui sistem operasi, atau buka lembar berbagi sistem untuk mengirimkannya kepada keluarga atau guru. Tidak ada yang terkirim sebelum Anda memilih tujuan di lembar berbagi.',
  'تنبيه خصوصية: ملف PDF غير مشفَّر، ومن يصله يستطيع قراءة كل ما فيه. راجع محتواه وتأكد من المستلم قبل إرساله، خصوصًا إن تضمن بيانات طفل.': 'Pemberitahuan privasi: berkas PDF tidak terenkripsi, dan siapa pun yang menerimanya dapat membaca semua isinya. Tinjau isinya dan konfirmasi penerimanya sebelum mengirim, terutama jika mencakup data anak.',
  'لا أبناء مسجلين في قسم العائلة، فلن يتضمن التقرير أسماء أو بيانات عائلة.': 'Tidak ada anak yang terdaftar di bagian keluarga, jadi laporan tidak akan mencakup nama atau data keluarga.',
  'تضمين أسماء الأبناء وتقدمهم من قسم العائلة':
      'Sertakan nama dan kemajuan anak-anak dari bagian keluarga',
  'مغلق افتراضيًا. عند فتحه يظهر اسم كل ابن ومحفوظه وورده ونقاطه كما أُدخلت، بلا عمره.': 'Nonaktif secara bawaan. Saat aktif, nama setiap anak, ayat yang dihafal, wirid, dan poin muncul sebagaimana dimasukkan, tanpa usia mereka.',
  'إنشاء وحفظ PDF': 'Buat dan simpan PDF',
  'أُلغي الحفظ، ولم يُحفظ أي ملف.':
      'Penyimpanan dibatalkan; tidak ada berkas yang tersimpan.',
  'حُفظ تقرير PDF في: {0}': 'Laporan PDF tersimpan di: {0}',
  'تعذّر إنشاء ملف PDF أو حفظه. لم يُرسل شيء إلى أي مكان.': 'PDF tidak dapat dibuat atau disimpan. Tidak ada yang dikirim ke mana pun.',
  'إنشاء ومشاركة PDF': 'Buat dan bagikan PDF',
  'تقرير تقدم الحفظ والمراجعة — إصغاء':
      'Laporan kemajuan hafalan dan ulangan — Isghaa',
  'اخترت وجهة مشاركة لتقرير PDF. تأكد من إتمام الإرسال في التطبيق الذي اخترته.': 'Anda memilih tujuan berbagi untuk laporan PDF. Pastikan pengiriman selesai di aplikasi yang Anda pilih.',
  'فُتحت ورقة المشاركة، لكن النظام لم يؤكد ما اخترته. إن اخترت وجهة فتأكد من إتمام الإرسال في تطبيقها.': 'Lembar berbagi terbuka, tetapi sistem tidak mengonfirmasi pilihan Anda. Jika Anda memilih tujuan, pastikan pengiriman selesai di aplikasinya.',
  'أُلغيت المشاركة، ولم يُرسل التقرير إلى أي مكان. يمكنك المحاولة مجددًا أو حفظ PDF بدلًا من ذلك.': 'Berbagi dibatalkan dan laporan tidak dikirim ke mana pun. Anda dapat mencoba lagi atau menyimpan PDF saja.',
  'تعذّر إنشاء ملف PDF. لم يُرسل شيء إلى أي مكان.':
      'PDF tidak dapat dibuat. Tidak ada yang dikirim ke mana pun.',
  'تعذّرت مشاركة ملف PDF من التطبيق. يمكنك حفظه بدلًا من ذلك وإرساله بنفسك.': 'PDF tidak dapat dibagikan dari aplikasi. Anda dapat menyimpannya dan mengirimnya sendiri.',
  'تصدير محمي بكلمة مرور': 'Ekspor terlindungi kata sandi',
  'تطبيق مجاني بالكامل لحفظ القرآن وتصحيح التلاوة بالذكاء الاصطناعي، بلا إعلانات وبلا اشتراكات وبلا حسابات إجبارية. التقدم يُخزَّن على جهاز المستخدم.': 'Aplikasi yang sepenuhnya gratis untuk menghafal Al-Qur\'an dan koreksi bacaan dengan AI, tanpa iklan, tanpa langganan, dan tanpa akun wajib. Kemajuan tersimpan di perangkat pengguna.',
  'تعديل الفرد': 'Ubah orang',
  'تعديل جدول الورد': 'Ubah jadwal wirid',
  'تعديل فرد': 'Ubah orang',
  'تعذّر إيقاف التسجيل: {0}': 'Tidak dapat menghentikan perekaman: {0}',
  'تعذّر الإيقاف المؤقت. ({0})': 'Tidak dapat menjeda. ({0})',
  'تعذّر الاتصال بخادم التحليل. تحقق من اتصالك بالإنترنت وحاول مجددًا؛ تسجيلك محفوظ على جهازك ولم يُرفع.': 'Tidak dapat terhubung ke server analisis. Periksa koneksi internet Anda dan coba lagi; rekaman Anda tersimpan di perangkat dan tidak diunggah.',
  'تعذّر الاستئناف. ({0})': 'Tidak dapat melanjutkan. ({0})',
  'تعذّر التشغيل': 'Tidak dapat memutar',
  'تعذّر التقديم/التأخير. ({0})': 'Tidak dapat berpindah posisi putar. ({0})',
  'تعذّر بدء التسجيل: {0}': 'Tidak dapat memulai perekaman: {0}',
  'تعذّر تشغيل «{0}». قد يكون الملف تالفًا أو بترميز لا يدعمه جهازك. ({1})': 'Tidak dapat memutar “{0}”. Berkas mungkin rusak atau dalam codec yang tidak didukung perangkat Anda. ({1})',
  'تعذّر تشغيل التسجيل: {0}': 'Tidak dapat memutar rekaman: {0}',
  'تعذّر تغيير سرعة التشغيل. ({0})':
      'Tidak dapat mengubah kecepatan pemutaran. ({0})',
  'تعذّر حذف التسجيل: {0}': 'Tidak dapat menghapus rekaman: {0}',
  'تعذّر عرض نص الآية من بيانات المصحف المحلية.':
      'Tidak dapat menampilkan teks ayat dari data mushaf lokal.',
  'تعذّر فتح منتقي الملفات. ({0})': 'Tidak dapat membuka pemilih berkas. ({0})',
  'تعذّر قراءة مجلدات الصوت المحلية. ({0})':
      'Tidak dapat membaca folder audio lokal. ({0})',
  'تعذّر نسخ {0} {1} فتُرك.': 'Tidak dapat menyalin {0} {1}, jadi dilewati.',
  'تعذّر إنشاء الحلقة: راجع الأسماء والمقدار.':
      'Tidak dapat membuat halaqah: periksa nama dan jumlahnya.',
  'تعذّر اختبار الاتصال بالنفق؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.': 'Tidak dapat menguji koneksi terowongan; periksa URL dan bahwa sesi Kaggle masih berjalan.',
  'تعذّر الحفظ على هذا الجهاز؛ حاول مجددًا.':
      'Tidak dapat menyimpan di perangkat ini; coba lagi.',
  'تعذّر بناء عميل النفق من العنوان المدخل.':
      'Tidak dapat membangun klien terowongan dari URL yang dimasukkan.',
  'تعذّر تحميل الترجمة من الجهاز.':
      'Tidak dapat memuat terjemahan dari perangkat.',
  'تعذّر تحميل التفسير': 'Tidak dapat memuat tafsir',
  'تعذّر تحميل المصحف والأذكار المحلية':
      'Tidak dapat memuat mushaf dan zikir lokal',
  'تعذّر تحميل بيانات الأحاديث المحلية.':
      'Tidak dapat memuat data hadis lokal.',
  'تعذّر تحميل بيانات المعرفة المحلية.':
      'Tidak dapat memuat data pengetahuan lokal.',
  'تعذّر تحميل دروس التجويد': 'Tidak dapat memuat pelajaran tajwid',
  'تعذّر تحميل مصادر البحث المحلية':
      'Tidak dapat memuat sumber pencarian lokal',
  'تعذّر تحميل نص الرواية من الجهاز.':
      'Tidak dapat memuat teks riwayat dari perangkat.',
  'تعذّر تحميل: {0} — البحث يعمل ببقية المصادر':
      'Tidak dapat memuat: {0} — pencarian bekerja dengan sumber yang tersisa',
  'تعذّر توليد أسئلة الآن، حاول مرة أخرى':
      'Tidak dapat menghasilkan soal sekarang; coba lagi',
  'تعذّر حفظ ملف التصدير على الجهاز.':
      'Tidak dapat menyimpan berkas ekspor di perangkat.',
  'تعذّر طلب إذن الإشعارات: {0}': 'Tidak dapat meminta izin notifikasi: {0}',
  'تعذّر مسح الإعدادات من هذا الجهاز؛ حاول مجددًا.':
      'Tidak dapat membersihkan pengaturan dari perangkat ini; coba lagi.',
  'تعذّرت إعادة جدولة الإشعارات: {0}':
      'Tidak dapat menjadwalkan ulang notifikasi: {0}',
  'تعذّرت جدولة الإشعارات بالإعدادات الجديدة: {0}':
      'Tidak dapat menjadwalkan notifikasi dengan pengaturan baru: {0}',
  'تعذّرت قراءة الإعدادات المحفوظة على هذا الجهاز؛ أدخلها من جديد.': 'Tidak dapat membaca pengaturan yang tersimpan di perangkat ini; masukkan lagi.',
  'تعقيده الشرعي باختصار:': 'Kerumitan hukumnya secara ringkas:',
  'تغطية معتمدة للحجب والعول والردّ وذوي الأرحام والجد مع الإخوة والحالات الخاصة.': 'Cakupan yang disetujui tentang hajb, \'aul, radd, zawil arham, kakek bersama saudara, dan kasus-kasus khusus.',
  'تغيير الإعدادات': 'Ubah pengaturan',
  'تفاصيل البلاغ (١٠ أحرف على الأقل)':
      'Detail laporan (setidaknya 10 karakter)',
  'تفسير الآية {0} من السورة {1}': 'Tafsir ayat {0} dari surah {1}',
  'تفسير سورة {0} — الآية {1}': 'Tafsir Surah {0} — ayat {1}',
  'تفسير سورة رقم {0} — الآية {1}': 'Tafsir surah nomor {0} — ayat {1}',
  'تفصيل الفترات الجزئية': 'Rincian subperiode',
  'تقدم {0}': 'Kemajuan {0}',
  'تقدم الحلقة آخر ٧ أيام': 'Kemajuan halaqah, 7 hari terakhir',
  'تقدم الحلقة اليوم': 'Kemajuan halaqah hari ini',
  'تقدمك محفوظ على جهازك. أنشئ حسابًا فقط إن أردت مزامنة بين أجهزتك ومتابعة عائلتك.': 'Kemajuan Anda tersimpan di perangkat. Buat akun hanya jika Anda ingin sinkronisasi antarperangkat dan pemantauan keluarga.',
  'تقديم متطوع': 'Permohonan sukarelawan',
  'تقديم ١٠ ثوانٍ': 'Maju 10 detik',
  'تقرير {0}': 'Laporan {0}',
  'تلاوة وتسميع وتصحيح أمام لجنة':
      'Bacaan, setoran, dan koreksi di hadapan panitia',
  'تم الاستيراد واستبدال البيانات الحالية.':
      'Diimpor dan menggantikan data saat ini.',
  'تم الاستيراد والدمج: أُضيف {0}، وحُدّث {1}.':
      'Diimpor dan digabungkan: {0} ditambahkan, {1} diperbarui.',
  'الدمج يتجاوز حد أفراد العائلة على هذا الجهاز، فلم يُستورد شيء. احذف أفرادًا لا تحتاجهم أو استبدل البيانات بدل الدمج.': 'Penggabungan akan melewati batas anggota keluarga di perangkat ini, jadi tidak ada yang diimpor. Hapus anggota yang tidak diperlukan, atau ganti alih-alih menggabungkan.',
  'تم التحقق من المصدر والإذن (انظر قائمة تحقق التراخيص)':
      'Sumber dan izin terverifikasi (lihat daftar periksa lisensi)',
  'تم الحفظ في: {0}': 'Tersimpan di: {0}',
  'تم تحديث تقدم «{0}».': 'Kemajuan “{0}” diperbarui.',
  'تم حذف «{0}».': '“{0}” dihapus.',
  'تم حفظ التعديل.': 'Perubahan tersimpan.',
  'تمارين الدرس': 'Latihan pelajaran',
  'تمت إضافة الفرد.': 'Orang ditambahkan.',
  'تمرين {0} من {1}': 'Latihan {0} dari {1}',
  'تنبيه الذكاء الاصطناعي': 'Pemberitahuan AI',
  'تنبيه صريح أن الناتج إرشادي وأن قسمة تركة حقيقية تُعرض على عالم/جهة مختصة.': 'Pemberitahuan eksplisit bahwa keluarannya adalah panduan dan pembagian harta warisan yang sebenarnya harus diajukan kepada ulama/pihak berwenang yang kompeten.',
  'تنبيه قبل الحساب': 'Pemberitahuan sebelum menghitung',
  'تنبيه: التصحيح بالذكاء الاصطناعي مساعد للمراجعة والتدرب، وليس بديلًا عن شيخ متقن تُعرض عليه التلاوة ويُتلقى عنه القرآن. قد يخطئ النموذج، فلا تعتمد عليه وحده في الحكم على قراءتك.': 'Catatan: koreksi AI adalah alat bantu untuk peninjauan dan latihan, bukan pengganti syaikh ahli tempat bacaan disetorkan dan Al-Qur\'an diterima darinya. Model dapat keliru, jadi jangan mengandalkannya semata untuk menilai bacaan Anda.',
  'تنبيه: هذا تقويم حسابي مدني يعمل على الجهاز بلا إنترنت، للتنظيم والتخطيط. قد يفرق يومًا عن تقويم أم القرى وعن رؤية الهلال في بلدك، وبدايات رمضان وشوال وذي الحجة تثبت بالرؤية وإعلان الجهة المختصة، لا بهذا الحساب. واليوم الهجري شرعًا يبدأ بالمغرب، بينما يبدّل هذا العرض المدني التاريخ عند منتصف الليل.': 'Catatan: ini kalender sipil hasil perhitungan yang bekerja di perangkat tanpa internet, untuk pengaturan dan perencanaan. Ia dapat berbeda sehari dari kalender Ummul Qura dan dari rukyat hilal di negara Anda, dan awal Ramadan, Syawal, dan Zulhijah ditetapkan dengan rukyat dan pengumuman pihak berwenang, bukan perhitungan ini. Hari Hijriah secara syar\'i dimulai saat Magrib, sedangkan tampilan sipil ini mengganti tanggal pada tengah malam.',
  'تنزيل الآن': 'Unduh sekarang',
  'تنزيل السورة': 'Unduh surah',
  'تنزيل المصحف كاملًا (~{0})': 'Unduh mushaf penuh (~{0})',
  'تنزيل المصحف كاملًا يثبّت سوره فلا يحذفها سقف الكاش تلقائيًا. التنزيل المنفرد غير مثبّت حتى تثبّته بنفسك.': 'Mengunduh mushaf penuh menyematkan surah-surahnya agar batas tembolok tidak menghapusnya otomatis. Unduhan tersendiri tidak disematkan sampai Anda menyematkannya sendiri.',
  'تنزيل كبير — يُفضّل Wi-Fi': 'Unduhan besar — Wi-Fi lebih disukai',
  'تنفيذ': 'Jalankan',
  'توثيق مصدر كل قاعدة (آية/حديث/إجماع/قول فقهي) وربطها بحالتها في المحرك.': 'Mendokumentasikan sumber setiap kaidah (ayat/hadis/ijmak/pendapat fikih) dan menghubungkannya dengan kasusnya dalam mesin.',
  'توزيع مقترح على أيام رمضان من صفحات المصحف المدني (٦٠٤ صفحات)؛ اختر ٢٩ احتياطًا إن ثبت الشهر تسعة وعشرين بالرؤية.': 'Distribusi yang disarankan selama hari-hari Ramadan dari halaman mushaf Madinah (604 halaman); pilih 29 sebagai kehati-hatian seandainya bulan ditetapkan dua puluh sembilan hari dengan rukyat.',
  'توزيع مقترح على ما تبقى من رمضان شاملًا اليوم ({0} حسابيًا) من صفحات المصحف المدني (٦٠٤ صفحات).': 'Distribusi yang disarankan selama sisa Ramadan termasuk hari ini ({0} menurut perhitungan), dari halaman mushaf Madinah (604 halaman).',
  'ثبت: {0}': 'Terverifikasi: {0}',
  'ج': 'C',
  'جارية الآن': 'Langsung sekarang',
  'جارٍ التسجيل…': 'Merekam…',
  'جارٍ التشغيل': 'Memutar',
  'جارٍ التنزيل': 'Mengunduh',
  'جارٍ التنزيل… منزّلة {0} من ١١٤ سورة':
      'Mengunduh… terunduh {0} dari 114 surah',
  'جارٍ تجهيز «{0}»…': 'Menyiapkan “{0}”…',
  'جارٍ تجهيز الملف…': 'Menyiapkan berkas…',
  'جارٍ تجهيز فهرس البحث…': 'Menyiapkan indeks pencarian…',
  'يُبنى مرة واحدة على جهازك من المصادر المحلية، ويمكنك كتابة ما تبحث عنه الآن وستظهر النتائج فور جهوزيته.': 'Dibangun sekali di perangkat Anda dari sumber lokal. Anda dapat mengetik yang dicari sekarang dan hasil akan muncul segera setelah siap.',
  'جارٍ تحليل تلاوتك': 'Menganalisis bacaan Anda',
  'جارٍ تحليل تلاوتك…': 'Menganalisis bacaan Anda…',
  'جارٍ تحميل بيانات المعرفة': 'Memuat data pengetahuan',
  'جارٍ تشغيل «{0}».': 'Memutar “{0}”.',
  'جارٍ تشغيل تسجيلك…': 'Memutar rekaman Anda…',
  'جارٍ رفع تسجيلك للتحليل…': 'Mengunggah rekaman Anda untuk dianalisis…',
  'جدول الأيام ({0})': 'Jadwal hari ({0})',
  'جدول الورد الجماعي': 'Jadwal wirid kelompok',
  'جدول الورد الجماعي: {0}': 'Jadwal wirid kelompok: {0}',
  'جدولة جلسة': 'Jadwalkan sesi',
  'جدولة محليًا': 'Jadwalkan secara lokal',
  'جدولة وحجز وإشراف على هذا الجهاز فقط. لا بث صوت أو فيديو بعد — الدخول الفعلي ينتظر خادم بث WebRTC، والبلاغات والحظر محليان ولا يُرسلان لأي جهة بعد.': 'Penjadwalan, pemesanan, dan pengawasan hanya di perangkat ini. Belum ada streaming audio atau video — masuk yang sebenarnya menunggu server streaming WebRTC, dan laporan serta blokir bersifat lokal dan belum dikirim ke pihak mana pun.',
  'جديد': 'Baru',
  'جرامات النصاب (قابلة للضبط)': 'Gram nisab (dapat disesuaikan)',
  'جزء بداية السورة': 'Juz tempat surah dimulai',
  'جعله عضوًا': 'Jadikan anggota',
  'جعله مشرفًا': 'Jadikan pembimbing',
  'جلسات القاصرين والنساء للموثقين بالكامل فقط.': 'Sesi untuk anak di bawah umur dan perempuan hanya untuk yang terverifikasi penuh.',
  'جلسات محدودة مشرفة قبل الاعتماد الكامل':
      'Sesi terbatas yang diawasi sebelum akreditasi penuh',
  'جلسات ومراجعات الفترة': 'Sesi dan ulangan periode',
  'اختبار': 'Kuis',
  'اختبارات الفترة': 'Kuis periode',
  '{0} اختبارًا — {1} من {2} سؤالًا صحيحًا':
      '{0} kuis — {1} dari {2} soal benar',
  'أذكار الفترة': 'Zikir periode',
  '{0} تكرارًا — {1} فئة مكتملة': '{0} pengulangan — {1} kategori selesai',
  'جلسة تسميع': 'Sesi setoran',
  'جلسة جديدة بنفس الإعدادات': 'Sesi baru dengan pengaturan yang sama',
  'جنوب': 'Selatan',
  'جنوب شرق': 'Tenggara',
  'جنوب غرب': 'Barat daya',
  'جهات أو شيوخ معروفون يعرفونك':
      'Lembaga atau para syaikh dikenal yang mengenal Anda',
  'جُدولت «{0}» محليًا. لا بث فعلي حتى يصل خادم WebRTC.': '“{0}” terjadwal secara lokal. Tidak ada streaming sebenarnya sampai server WebRTC tiba.',
  'حاسبة زكاة المال (تقدير بسيط)':
      'Kalkulator zakat uang tunai (perkiraan sederhana)',
  'حافظ': 'Hafiz',
  'حالات خاصة وخلافية: الجد مع الإخوة، وذوو الأرحام، والحمل، والمفقود، وغيرها مما اختلف فيه الفقهاء.': 'Kasus khusus dan diperselisihkan: kakek bersama saudara, zawil arham, janin, orang hilang, dan lain-lain yang diperselisihkan para ahli fikih.',
  'حالة غير معروفة': 'Status tidak diketahui',
  'حاول مرة أخرى': 'Coba lagi',
  'حجز مقعد': 'Pesan kursi',
  'حجز ملغي': 'Pemesanan dibatalkan',
  'حجم التسجيل خارج الحد المسموح للرفع.':
      'Ukuran rekaman di luar batas unggah yang diizinkan.',
  'حدث خطأ غير متوقع.': 'Terjadi kesalahan tak terduga.',
  'حدث خطأ في خادم التحليل ({0}).':
      'Terjadi kesalahan di server analisis ({0}).',
  'حدود البيانات: الآيات المحفوظة إجمالًا بلا تواريخ في الحفظ المحلي، فالسلسلة الزمنية تأتي من خطة الحفظ وسجل النشاط وسجل نتائج الاختبارات. المحفوظ السابق لإنشاء خطة الحفظ يظهر كله في يوم إنشائها، وجلسات التسميع والأذكار تُحسب من أول تسجيل لها على هذا الجهاز. كل شيء يُحسب على جهازك فقط.': 'Batas data: total ayat yang dihafal tidak memiliki tanggal dalam penyimpanan lokal, jadi deret waktu berasal dari rencana hafalan, catatan aktivitas, dan riwayat hasil kuis. Hafalan dari sebelum rencana dibuat semuanya muncul pada hari pembuatannya, dan sesi tasmi serta zikir dihitung sejak pencatatan pertamanya di perangkat ini. Semuanya dihitung hanya di perangkat Anda.',
  'حدود هذه الحاسبة': 'Batas kalkulator ini',
  'حديث رقم {0} {1} {2}': 'Hadis nomor {0} {1} {2}',
  'حذف': 'Hapus',
  'حذف الحلقة': 'Hapus halaqah',
  'حذف الحلقة؟': 'Hapus halaqah?',
  'حذف العضو': 'Hapus anggota',
  'حذف العضو؟': 'Hapus anggota?',
  'حذف الفرد': 'Hapus orang',
  'حذف الكل': 'Hapus semua',
  'حذف الملف الشخصي': 'Hapus profil',
  'حذف فرد؟': 'Hapus orang?',
  'حذف كل المنزّل؟': 'Hapus semua unduhan?',
  'حذف من الجهاز': 'Hapus dari perangkat',
  'حرف أو كلمة': 'Huruf atau kata',
  'حساب بالكسور الدقيقة (أعداد نسبية) لا بالأعداد العشرية، حتى لا تضيع فروق صغيرة.': 'Perhitungan dengan pecahan eksak (bilangan rasional), bukan desimal, agar perbedaan kecil tidak hilang.',
  'حسابات الأطفال يديرها ولي الأمر، بلا محادثات مفتوحة وبلا إعلانات، ومع حذف كامل للبيانات بطلب ولي الأمر.': 'Akun anak dikelola oleh orang tua, tanpa obrolan terbuka dan tanpa iklan, dan penghapusan data penuh atas permintaan orang tua.',
  'حساس البوصلة': 'Sensor kompas',
  'حظر محلي': 'Blokir lokal',
  'حفص عن عاصم': 'Hafs dari \'Ashim',
  'حفظ': 'Simpan',
  'حفظ {0} — ورد {1} — مراجعة {2} آية ({3} مرة) — {4} جلسة — {5} اختبارًا — {6} تكرار ذكر': 'Hafalan {0} — wirid {1} — ulangan {2} ayat ({3} kali) — {4} sesi — {5} kuis — {6} pengulangan zikir',
  'حفظ البلاغ محليًا': 'Simpan laporan secara lokal',
  'حفظ جديد': 'Hafalan baru',
  'حفظ جديد + مراجعة (آيات)': 'Hafalan baru + ulangan (ayat)',
  'حفظ جديد في الفترة': 'Hafalan baru dalam periode',
  'حفظ جماعي وتشجيع متبادل': 'Hafalan kelompok dan saling menyemangati',
  'حفظ على هذا الجهاز': 'Simpan di perangkat ini',

  'حكم تجويد': 'Kaidah tajwid',
  'حلقات الحفظ': 'Halaqah hafalan',
  'غرفة تسميع (قيد البناء)': 'Ruang setoran (dalam pengembangan)',
  'حلقة جديدة': 'Halaqah baru',
  'حلقة حفظ جديدة': 'Halaqah hafalan baru',
  'حول / المصادر': 'Tentang / Sumber',
  'حُجز مقعد مؤكد لـ{0} محليًا.':
      'Kursi terkonfirmasi dipesan untuk {0} secara lokal.',
  'حُدّث جدول الورد الجماعي.': 'Jadwal wirid kelompok diperbarui.',
  'حُذف {0} من الحلقة.': '{0} dihapus dari halaqah.',
  'حُذفت الحلقة.': 'Halaqah dihapus.',
  'أُلغي حجز {0}{1}.': 'Pemesanan {0} dibatalkan{1}.',
  'حُذف التسجيل.': 'Rekaman dihapus.',
  'حُفظ البلاغ محليًا بحالة «جديد».':
      'Laporan tersimpan secara lokal dengan status “Baru”.',
  'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن النفق حي.': 'URL dan kunci tersimpan hanya di perangkat ini. Uji koneksi untuk memastikan terowongan aktif.',
  'ختمة واحدة': 'Satu khataman',
  'ختمتان': 'Dua khataman',
  'خدمة التحليل غير مضبوطة في هذه النسخة بعد. تسجيلك محفوظ على جهازك ولم يُرفع لأي مكان.': 'Layanan analisis belum dikonfigurasi dalam versi ini. Rekaman Anda tersimpan di perangkat dan tidak diunggah ke mana pun.',
  'خطأ واحد في سهم وارث يظلم بقية الورثة؛ لذلك لا نقدّم حاسبة ميراث غير مراجعة.': 'Satu kesalahan dalam bagian seorang ahli waris menzalimi ahli waris lainnya; karena itu kami tidak menyajikan kalkulator waris yang belum ditinjau.',
  'خطة الورد (الختمة)': 'Rencana wirid (khataman)',
  'خيار للمطوّر لاختبار النموذج الحقيقي قبل وجود خادم إنتاجي، وليس جزءًا من الاستخدام العادي للتطبيق المجاني. الصق العنوان والمفتاح من جلسة Kaggle الحالية؛ يُحفظان على هذا الجهاز فقط (بلا تشفير إضافي)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا النفق. التحليل لحفص فقط.': 'Opsi pengembang untuk menguji model sebenarnya sebelum server produksi ada; ia bukan bagian dari penggunaan normal aplikasi gratis. Tempel URL dan kunci dari sesi Kaggle saat ini; keduanya tersimpan hanya di perangkat ini (tanpa enkripsi tambahan), dikirim hanya ke URL ini, dan mati saat sesi berakhir. Setelah menyimpan, tombol “Analisis bacaan saya” dalam setoran menggunakan terowongan ini. Analisis hanya untuk Hafs.',
  'خيارات العضو': 'Opsi anggota',
  'د': 'D',
  'درس {0} — قسم {1} — ': 'Pelajaran {0} — bagian {1} — ',
  'درس تجويد — مستوى {0} — ': 'Pelajaran tajwid — tingkat {0} — ',
  'درس محلي': 'Pelajaran lokal',
  'درس: {0}': 'Pelajaran: {0}',
  'دروس التجويد': 'Pelajaran tajwid',
  'قيد البناء: لا دروس منشورة بعد':
      'Dalam pengembangan: belum ada pelajaran yang diterbitkan',
  'دروس مسجلة': 'Pelajaran terekam',
  'دمج مع الحالي (بدل الاستبدال)':
      'Gabungkan dengan yang saat ini (alih-alih mengganti)',
  'راجع الاسم أو العمر (العمر من ٣ إلى ١٧).':
      'Periksa nama atau usia (usia dari 3 sampai 17).',
  'راجع الحقول المظللة قبل الحفظ.':
      'Periksa kolom yang disorot sebelum menyimpan.',
  'راجع خاصة: {0}': 'Tinjau terutama: {0}',
  'راجع هذا الموضع بهدوء، واستمع إلى قراءة متقنة ثم أعد التسميع.': 'Tinjau tempat ini dengan tenang, dengarkan bacaan yang tepat, lalu ulangi setoran.',
  'راجعها واحدة واحدة بهدوء؛ هذه ملحوظات مساعدة من التحليل قد تصيب وقد تخطئ، وليست حكمًا نهائيًا على تلاوتك.': 'Tinjau satu per satu, dengan tenang; ini catatan bantuan dari analisis yang mungkin benar atau salah, bukan penilaian akhir atas bacaan Anda.',
  'رجوع للسور': 'Kembali ke surah',
  'رد النفق لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.': 'Terowongan merespons tetapi belum siap. Tunggu model selesai dimuat dalam sesi Kaggle, lalu uji lagi.',
  'رد خادم التحليل أكبر من الحد المسموح.':
      'Respons server analisis lebih besar dari batas yang diizinkan.',
  'رد غير مفهوم من خادم التحليل.':
      'Respons dari server analisis tidak dapat diuraikan.',
  'رسم أعمدة النشاط. {0}': 'Grafik batang aktivitas. {0}',
  'رفض النفق المفتاح (401). تأكد أنك نسخت مفتاح جلسة Kaggle الحالية نفسها؛ كل جلسة جديدة لها عنوان ومفتاح جديدان.': 'Terowongan menolak kunci (401). Pastikan Anda menyalin kunci sesi Kaggle saat ini itu sendiri; setiap sesi baru memiliki URL dan kunci baru.',
  'رفض بعد المراجعة': 'Tutup setelah peninjauan',
  'رقم الحديث': 'Nomor hadis',
  'رقم السورة بين ١ و١١٤': 'Nomor surah antara 1 dan 114',
  'رقم سري جديد (اتركه فارغًا للإبقاء)':
      'PIN baru (biarkan kosong untuk mempertahankan)',
  'رقم سري لولي الأمر (٤–٨ أرقام)': 'PIN orang tua (4–8 digit)',
  'رمضان {0} هـ {1} ({2} حسابيًا)':
      'Ramadan {0} H adalah {1} ({2} menurut perhitungan)',
  'زيادة': 'Penambahan',
  'سؤال {0} من {1}': 'Soal {0} dari {1}',
  'سؤال تجريبي · {0}': 'Soal contoh · {0}',
  'سبب الإجراء (يُسجل محليًا)': 'Alasan tindakan (dicatat secara lokal)',
  'ستنزّل نحو {0} لتلاوة {1}. يُفضّل الاتصال بـWi-Fi حتى لا تُستهلك باقة البيانات. يمكنك الإيقاف والاستئناف في أي وقت، والسور المنزّلة تبقى محفوظة.': 'Anda akan mengunduh sekitar {0} untuk bacaan {1}. Wi-Fi lebih disukai agar kuota data Anda tidak habis. Anda dapat menjeda dan melanjutkan kapan saja, dan surah yang terunduh tetap tersimpan.',
  'ستُحذف «{0}» وأعضاؤها وتسجيلاتها من هذا الجهاز.':
      '“{0}”, anggota, dan catatannya akan dihapus dari perangkat ini.',
  'تسجيل الدروس للشيوخ المعتمدين — غير مفعّل بعد':
      'Perekaman pelajaran untuk syaikh terakreditasi — belum diaktifkan',
  'سعر الجرام أو الجرامات خارج النطاق القابل للحساب؛ راجعهما.': 'Harga gram atau gramnya di luar rentang yang dapat dihitung; periksa kembali.',
  'سعر الذهب والنصاب تدخلهما أنت محليًا؛ التطبيق لا يجلب أسعارًا ولا يخزّن مدخلاتك.': 'Anda memasukkan sendiri harga emas dan nisab secara lokal; aplikasi tidak mengambil harga dan tidak menyimpan masukan Anda.',
  'سعر اليوم من مصدر تثق به': 'Harga hari ini dari sumber yang Anda percaya',
  'سعر جرام الذهب بعملتك (تدخله أنت)':
      'Harga gram emas dalam mata uang Anda (Anda memasukkannya)',
  'سلامة قاصر': 'Keamanan anak di bawah umur',
  'سلسلة حالية: {0} يومًا متتاليًا':
      'Rentetan saat ini: {0} hari berturut-turut',
  'يشترط سندًا موثقًا وخبرة إقراء مثبتة':
      'Mensyaratkan sanad terverifikasi dan pengalaman iqra yang terbukti',
  'سهل': 'Mudah',
  'سور': 'Surah',
  'سورة {0}': 'Surah {0}',
  'سورة {0} ({1} آية)': 'Surah {0} ({1} ayat)',
  'سورة {0} — {1} — ': 'Surah {0} — {1} — ',
  'سورة {0} — الآية {1}': 'Surah {0} — ayat {1}',
  'سورة رقم {0} — {1} — ': 'Surah nomor {0} — {1} — ',
  'سيرة': 'Sirah',
  'سيُحذف {0} وتسجيلات إنجازه من الحلقة.':
      '{0} dan catatan kemajuannya akan dihapus dari halaqah.',
  'سيُحذف «{0}» وتقدمه من هذا الجهاز نهائيًا.':
      '“{0}” dan kemajuannya akan dihapus permanen dari perangkat ini.',
  'سيُحذف ما نُزّل من تلاوة {0} من الجهاز ({1})، بما فيه المثبّت. يمكنك التنزيل مجددًا لاحقًا.': 'Yang terunduh dari bacaan {0} akan dihapus dari perangkat ({1}), termasuk item tersemat. Anda dapat mengunduh lagi nanti.',
  'سُجّل إنجاز {0}: {1} آية اليوم.':
      'Kemajuan {0} tercatat: {1} ayat hari ini.',
  'سُحب الاعتماد{0}': 'Akreditasi dicabut{0}',
  'مستويات مخططة وشروطها: لا اعتماد فعلي ولا شارات ممنوحة بعد.': 'Tingkatan yang direncanakan dan syaratnya: belum ada akreditasi nyata dan belum ada lencana yang diberikan.',
  'شرح تعليمي مختصر من إعداد التطبيق مستند إلى المقدمة الجزرية لابن الجزري وتحفة الأطفال للجمزوري، وهما متنان من الملك العام، وأمثلة الآيات من نص المصحف المحلي. الشرح والتمارين من عمل التطبيق بترخيص AGPL، وأمثلة الآيات من نص Tanzil العثماني بترخيص CC BY 3.0 مع الإسناد. لا يغني عن التلقي على معلم.': 'Penjelasan edukatif ringkas yang disiapkan aplikasi, berdasarkan Muqaddimah al-Jazariyyah karya Ibnu al-Jazari dan Tuhfat al-Atfal karya al-Jamzuri, keduanya syair domain publik, dengan contoh ayat dari teks mushaf lokal. Penjelasan dan latihannya adalah karya aplikasi di bawah AGPL, dan contoh ayatnya dari teks Utsmani Tanzil di bawah CC BY 3.0 dengan atribusi. Ia tidak menggantikan belajar dari guru.',
  'شرح قابل للتتبع لكل سهم: لماذا أخذ هذا الوارث هذا النصيب، وبأي قاعدة.': 'Penjelasan yang dapat ditelusuri untuk setiap bagian: mengapa ahli waris ini mengambil porsi ini, dan dengan kaidah apa.',
  'شرق': 'Timur',
  'شمال': 'Utara',
  'شمال شرق': 'Timur laut',
  'شمال غرب': 'Barat laut',
  'شهري': 'Bulanan',
  'شيخ غير معروف': 'Syaikh tidak dikenal',
  'شيخ مقرئ': 'Syaikh yang membaca',
  'شيخ موثق بالكامل': 'Syaikh terverifikasi penuh',
  'قيد البناء: لا بث مباشر ولا شيخ متصل بعد': 'Dalam pengembangan: belum ada siaran langsung dan belum ada syaikh yang terhubung',
  'صحّح العنوان أولًا ثم اختبر الاتصال.':
      'Perbaiki URL terlebih dahulu, lalu uji koneksi.',
  'صعب': 'Sulit',
  'صفات الحروف': 'Sifat-sifat huruf',
  'صفحة المصحف {0}': 'Halaman mushaf {0}',
  'طال انتظار نتيجة التحليل (آخر حالة: {0}). يمكنك إعادة المتابعة لاحقًا بنفس رقم الطلب.': 'Menunggu hasil analisis terlalu lama (status terakhir: {0}). Anda dapat melanjutkan nanti dengan ID pekerjaan yang sama.',
  'طلب تحليل غير صالح.': 'Permintaan analisis tidak valid.',
  'طلب تسجيل الجلسة': 'Minta perekaman sesi',
  'طلبك في طابور التحليل…': 'Permintaan Anda dalam antrean analisis…',
  'عدد آيات السورة': 'Jumlah ayat dalam surah',
  'عدد الأسئلة': 'Jumlah soal',
  'عدد تكرار الذكر': 'Jumlah pengulangan zikir',
  'عرض {0} من {1} نتيجة، مرتبة بالصلة':
      'Menampilkan {0} dari {1} hasil, diurutkan berdasarkan relevansi',
  'عرض المزيد': 'Tampilkan lebih banyak',
  'عرض النتيجة': 'Tampilkan hasil',
  'عضو': 'Anggota',
  'عضو جديد': 'Anggota baru',
  'عمر ولي الأمر (يجب أن يكون بالغًا)': 'Usia orang tua (harus dewasa)',
  'عند الشك أو اختلاط أنواع المال، راجع عالمًا قبل إخراج الزكاة.': 'Bila ragu atau jenis harta bercampur, berkonsultasilah dengan ulama sebelum membayar zakat.',
  'عند طلب التحليل يُرفع تسجيلك لخدمة التحليل، والباك إند الحالي يحذف نسخته المؤقتة بعد انتهاء المهمة؛ أما الملف على جهازك فيبقى حتى تحذفه بنفسك. التفاصيل والحدود الحالية في مسودة سياسة الخصوصية أعلاه.': 'Saat Anda meminta analisis, rekaman Anda diunggah ke layanan analisis, dan layanan saat ini menghapus salinan sementaranya setelah pekerjaan berakhir; berkas di perangkat Anda tetap ada sampai Anda menghapusnya sendiri. Detail dan batas saat ini ada dalam draf kebijakan privasi di atas.',
  'عنوان الجلسة': 'Judul sesi',
  'عنوان النفق (https)': 'URL terowongan (https)',
  'عنوان غير مفهوم. الصقه كاملًا كما ظهر في جلسة Kaggle.': 'URL tidak dapat diuraikan. Tempel utuh sebagaimana muncul dalam sesi Kaggle.',
  'عودة لقائمة الدروس': 'Kembali ke daftar pelajaran',
  'عودة للدروس': 'Kembali ke pelajaran',
  'غرب': 'Barat',
  'غرفة الانتظار': 'Ruang tunggu',
  'غرفة الانتظار مفتوحة': 'Ruang tunggu terbuka',
  'غرفة الانتظار والحجز': 'Ruang tunggu dan pemesanan',
  'غير منزّلة': 'Tidak terunduh',
  'غير متاحة بعد — لا بث ولا تنزيل قبل اكتمال التراخيص': 'Belum tersedia — tidak ada streaming atau unduhan sebelum lisensi lengkap',
  'غير موثق بعد': 'Belum terverifikasi',
  'غير مُتحقق بعد: لا بث ولا تنزيل قبل التحقق من مصدر التسجيل وإذن البث والتنزيل': 'Belum terverifikasi: tidak ada streaming atau pengunduhan sebelum memverifikasi sumber rekaman dan izin streaming/unduhan',
  'فئة أذكار — {0} ذكرًا': 'Kategori zikir — {0} zikir',
  'أذكار': 'Zikir',
  'تجويد · مثال مخطط غير متاح بعد':
      'Tajwid · contoh yang direncanakan, belum tersedia',
  'حفظ ومراجعة · مثال مخطط غير متاح بعد':
      'Hafalan dan ulangan · contoh yang direncanakan, belum tersedia',
  'مثال مخطط — لا بيانات حقيقية بعد':
      'Contoh yang direncanakan — belum ada data nyata',
  'فتح في موضعه': 'Buka di tempat',
  'فترة تجربة': 'Masa percobaan',
  'فترة تجربة مشرفة مكتملة': 'Masa percobaan dengan pengawasan yang selesai',
  'فريق العائلة': 'Tim keluarga',
  'فشل التحليل': 'Analisis gagal',
  'فشل التحليل على الخادم. تسجيلك على جهازك، ويمكنك إعادة المحاولة.': 'Analisis gagal di server. Rekaman Anda ada di perangkat, dan Anda dapat mencoba lagi.',
  'فشل التنزيل — أعد المحاولة': 'Pengunduhan gagal — coba lagi',
  'فقه': 'Fikih',
  'فك التثبيت': 'Lepaskan sematan',
  'في طابور التحليل': 'Dalam antrean analisis',
  'في فترة التجربة السعة محدودة وتحت إشراف.':
      'Selama masa percobaan, kapasitas terbatas dan diawasi.',
  'قائمة الانتظار': 'Daftar tunggu',
  'قائمة الانتظار رقم {0}': 'Daftar tunggu nomor {0}',
  'قائمة الانتظار ممتلئة.': 'Daftar tunggu penuh.',
  'بلغت البيانات المحلية حدها الأقصى على هذا الجهاز؛ احذف بيانات قديمة أو انتظر الخادم.': 'Data lokal telah mencapai batasnya di perangkat ini; hapus data lama atau tunggu server.',
  'سحب موافقة التسجيل': 'Tarik persetujuan perekaman',
  'سُحبت موافقة تسجيل {0}.': 'Persetujuan perekaman ditarik untuk {0}.',
  ' (قاصر — وليه {0})': ' (anak — wali {0})',
  ' — مكتوم': ' — dibisukan',
  'قابل للضبط بالكامل؛ التطبيق لا يفرض مبلغًا.':
      'Sepenuhnya dapat disesuaikan; aplikasi tidak memaksakan jumlah.',
  'قادمة': 'Mendatang',
  'قاصرون مع أولياء أمورهم': 'Anak di bawah umur bersama orang tuanya',
  'قبل القسمة حقوق مرتبة: تجهيز الميت، ثم الديون، ثم الوصية في حدودها، ثم الميراث.': 'Sebelum pembagian ada hak-hak berurutan: mengurus jenazah, lalu utang, lalu wasiat dalam batasnya, lalu warisan.',
  'قرآن': 'Al-Qur\'an',
  'قراءة يدوية بالرواية المختارة (ورش، قالون، الدوري). التصحيح بالذكاء الاصطناعي متاح لرواية حفص فقط حاليًا، حتى لا تُخطَّأ قراءة صحيحة برواية أخرى.': 'Membaca manual dalam riwayat pilihan (Warsy, Qalun, ad-Duri). Koreksi AI saat ini hanya tersedia untuk riwayat Hafs, agar bacaan yang benar dalam riwayat lain tidak pernah dianggap salah.',
  'قريب! حاول مرة أخرى': 'Hampir! Coba lagi',
  'قسم الفتاوى مؤجل حتى اكتمال بناء التطبيق، ثم بحث تكامل رسمي مع إسلام ويب وأخذ إذن قبل أي استخدام لمحتواهم. لا محتوى منسوخ هنا.': 'Bagian fatwa ditunda sampai aplikasi dibangun, lalu integrasi resmi dengan IslamWeb akan dijajaki dan izin diperoleh sebelum penggunaan konten mereka apa pun. Tidak ada konten salinan di sini.',
  'قسم معرفة — {0} مدخلًا': 'Bagian pengetahuan — {0} entri',
  'قيد المراجعة': 'Sedang ditinjau',
  'قيد المراجعة — لم يتوفر مصدر مرخّص موثق بعد': 'Sedang ditinjau — belum ada sumber berlisensi terverifikasi yang tersedia',
  'قيم غير صالحة: المحفوظ والورد ٠–٦٢٣٦، والنقاط ٠–١٠٠٠٠٠٠٠.':
      'Nilai tidak valid: hafalan dan wirid 0–6236, poin 0–10000000.',
  'كبيسة (٣٥٥ يومًا)': 'kabisat (355 hari)',
  'كتاب {0}، حديث {1}': 'Kitab {0}, Hadis {1}',
  'كتم': 'Bisukan',
  'كل الحلقات': 'Semua halaqah',
  'كل القيم يجب أن تكون أرقامًا.': 'Semua nilai harus berupa angka.',
  'كل المدخلات محلية على جهازك: لا تُحفظ ولا تُرسل، ولا يوجد سعر ذهب جاهز في التطبيق.': 'Semua masukan lokal di perangkat Anda: tidak disimpan dan tidak dikirim, dan tidak ada harga emas siap pakai dalam aplikasi.',
  'قيد البناء: لا دروس منشورة بعد؛ العناوين أدناه أمثلة مخططة، وأي درس مستقبلي يُراجع قبل النشر.': 'Dalam pengembangan: belum ada pelajaran yang diterbitkan; judul di bawah adalah contoh yang direncanakan, dan pelajaran apa pun di masa depan akan ditinjau sebelum diterbitkan.',
  'كل محاولة خطوة في الحفظ. راجع الآيات والأذكار ثم حاول مرة أخرى.': 'Setiap usaha adalah langkah dalam menghafal. Tinjau ayat dan zikir, lalu coba lagi.',
  'كل يوم': 'Setiap hari',
  'كلمات': 'kata',
  'كلمة': 'kata',
  'كلمة أو عبارة، بلا تشكيل إن شئت':
      'Sebuah kata atau frasa, tanpa harakat jika Anda suka',
  'كلمة المرور (٨ أحرف على الأقل)': 'Kata sandi (setidaknya 8 karakter)',
  'كلمة المرور غير صحيحة أو الملف تالف/معدَّل. لم يتم استيراد شيء.':
      'Kata sandi salah, atau berkas rusak/diubah. Tidak ada yang diimpor.',
  'كلمة المرور قصيرة: ٨ أحرف على الأقل.':
      'Kata sandi terlalu pendek: setidaknya 8 karakter.',
  'كلمة مرور الملف': 'Kata sandi berkas',
  'كلمتا المرور غير متطابقتين.': 'Kedua kata sandi tidak cocok.',
  'اختر كلمة مرور لتشفير النسخة (Argon2id + XChaCha20-Poly1305). بدونها لا يمكن استعادة النسخة أبدًا، ولا توجد طريقة استرجاع؛ احفظها في مكان آمن منفصل عن الملف.': 'Pilih kata sandi untuk mengenkripsi cadangan (Argon2id + XChaCha20-Poly1305). Tanpanya cadangan tidak akan pernah dapat dipulihkan dan tidak ada pemulihan; simpan di tempat aman, terpisah dari berkas.',
  'أدخل كلمة مرور هذه النسخة المشفّرة لاستعادتها. كلمة خاطئة أو ملف معدَّل يُرفض كليًا دون مساس ببياناتك.': 'Masukkan kata sandi cadangan terenkripsi ini untuk memulihkannya. Kata sandi yang salah atau berkas yang diubah ditolak seluruhnya tanpa menyentuh data Anda.',
  'إنشاء النسخة المشفّرة': 'Buat cadangan terenkripsi',
  'فك التشفير والتحقق': 'Dekripsi & verifikasi',
  'كلمة مرور النسخة الاحتياطية': 'Kata sandi cadangan',
  'أدخل كلمة مرور النسخة.': 'Masukkan kata sandi cadangan.',
  'كلمتان': 'kata',
  'كما يفتيك عالم تثق به': 'Sebagaimana dinasihatkan ulama yang Anda percaya',
  'كيف تثبت الحفظ': 'Cara memantapkan hafalan',
  'لا أقسام معرفة متاحة بعد. ستظهر هنا عند توفر مصادر موثقة الترخيص.': 'Belum ada bagian pengetahuan yang tersedia. Bagian-bagian itu akan muncul di sini saat sumber terverifikasi lisensinya tersedia.',
  'لا بلاغات بعد.': 'Belum ada laporan.',
  'لا بيانات في الفترة السابقة للمقارنة':
      'Tidak ada data pada periode sebelumnya untuk perbandingan',
  'لا ترجمة لهذا المرجع.': 'Tidak ada terjemahan untuk rujukan ini.',
  'لا تضع بيانات اعتماد داخل العنوان؛ المفتاح في خانته.':
      'Jangan letakkan kredensial di dalam URL; kunci masuk ke kolomnya.',
  'لا توجد أحاديث محمّلة بعد.': 'Belum ada hadis yang dimuat.',
  'لا توجد حاسبة ميراث في التطبيق حتى الآن، وهذا قرار مقصود: لن نقدّم حسابًا شرعيًا غير مراجع قد يظلم وارثًا. هذا القسم توثيق وشفافية فقط، بلا مدخلات ولا نتائج، وقسمة أي تركة حقيقية تُعرض على عالم أو جهة مختصة.': 'Belum ada kalkulator waris dalam aplikasi, dan itu keputusan yang disengaja: kami tidak akan menyajikan perhitungan hukum yang belum ditinjau yang dapat menzalimi ahli waris. Bagian ini hanya dokumentasi dan transparansi, tanpa masukan dan tanpa hasil, dan pembagian harta warisan apa pun yang sebenarnya harus diajukan kepada ulama atau pihak berwenang yang kompeten.',
  'لا جلسات خاصة مع قاصر إطلاقًا.':
      'Tidak ada sesi pribadi dengan anak di bawah umur, selamanya.',
  'لا جلسات مجدولة بعد.': 'Belum ada sesi terjadwal.',
  'لا حلقات بعد. أنشئ أول حلقة بزر «حلقة جديدة».':
      'Belum ada halaqah. Buat halaqah pertama dengan tombol “Halaqah baru”.',
  'لا سعر جاهز ولا اتصال بالإنترنت؛ الرقم منك محليًا.': 'Tidak ada harga siap pakai dan tidak ada koneksi internet; angkanya datang dari Anda, secara lokal.',
  'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل من اللجنة.': 'Belum ada syaikh yang memenuhi syarat untuk menjadwalkan: setidaknya verifikasi identitas oleh panitia diperlukan.',
  'لا شيخ مؤهل للجدولة بعد: يلزم توثيق هوية على الأقل، وجلسات القاصرين والنساء للموثقين بالكامل فقط.': 'Belum ada syaikh yang memenuhi syarat untuk menjadwalkan: setidaknya verifikasi identitas diperlukan, dan sesi untuk anak di bawah umur dan perempuan hanya untuk yang terverifikasi penuh.',
  'قائمة تحضيرية محلية فقط: لا يُرسل طلب ولا اعتماد فعلي بعد. لا لقب بلا إثبات.': 'Daftar persiapan lokal saja: tidak ada permohonan yang dikirim dan belum ada akreditasi nyata. Tidak ada gelar tanpa bukti.',
  'لا لقب بلا إثبات، ولا جلسة بلا إشراف.':
      'Tidak ada gelar tanpa bukti, dan tidak ada sesi tanpa pengawasan.',
  'لا مدخلات بعد': 'Belum ada entri',
  'لا مدخلات في هذا القسم بعد.': 'Belum ada entri dalam bagian ini.',
  'لا مشاركين بعد.': 'Belum ada peserta.',
  'لا ملحوظات في هذا التقرير. أحسنت، وواصل التسميع والمراجعة؛ فالإتقان يثبت بالتكرار والعرض على شيخ متقن.': 'Tidak ada catatan dalam laporan ini. Bagus sekali — teruskan setoran dan ulangan; penguasaan dimantapkan dengan pengulangan dan menyetor kepada syaikh yang ahli.',
  'لا ملفات شخصية للشيوخ بعد.': 'Belum ada profil syaikh.',
  'لا ملفات صوت محلية بعد. سجّل تلاوتك من قسم التسميع فتظهر هنا، أو اختر ملفات صوت من جهازك بالزر أعلاه.': 'Belum ada berkas audio lokal. Rekam bacaan Anda dari bagian setoran dan ia akan muncul di sini, atau pilih berkas audio dari perangkat Anda dengan tombol di atas.',
  'لا نتائج مطابقة لبحثك في {0}. جرّب كلمات أقل؛ البحث يتجاهل التشكيل.': 'Tidak ada hasil yang cocok dengan pencarian Anda di {0}. Coba lebih sedikit kata; pencarian mengabaikan harakat.',
  'لا نتائج مطابقة لبحثك.': 'Tidak ada hasil yang cocok dengan pencarian Anda.',
  'لا نتائج مطابقة لبحثك. جرّب كلمات أقل أو صياغة أخرى؛ البحث يتجاهل التشكيل.': 'Tidak ada hasil yang cocok dengan pencarian Anda. Coba lebih sedikit kata atau redaksi lain; pencarian mengabaikan harakat.',
  'لا مطابقة حرفية؛ هذه نتائج تقريبية لما يشبه نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.': 'Tidak ada kecocokan harfiah; ini hasil perkiraan untuk yang terdengar seperti yang Anda ketik atau diktekan, jadi verifikasi teksnya sebelum mengandalkannya.',
  'لا مطابقة حرفية هنا؛ هذه نتائج بصيغة أخرى للكلمة نفسها (تعريف أو جمع أو ضمير).': 'Tidak ada kecocokan harfiah di sini; hasil ini menggunakan bentuk lain dari kata yang sama (kata sandang, jamak, atau kata ganti).',
  'لا مطابقة حرفية ولا بصيغة الكلمة؛ هذه نتائج تقريبية لما يشبه كتابة أو نطق ما كتبته أو أمليته، فتحقق من النص قبل الاعتماد عليه.': 'Tidak ada kecocokan harfiah atau bentuk kata; ini hasil perkiraan untuk yang menyerupai ejaan atau bunyi yang Anda ketik atau diktekan, jadi verifikasi teksnya sebelum mengandalkannya.',
  'لا نتائج مطابقة — جرّب كلمات أقل أو مصدرًا آخر':
      'Tidak ada hasil yang cocok — coba lebih sedikit kata atau sumber lain',
  'لا نشاط مؤرخًا بعد: ابدأ خطة حفظ أو سجّل جلسات، وستظهر هنا تقارير أسبوعية وشهرية من بياناتك المحلية.': 'Belum ada aktivitas bertanggal: mulai rencana hafalan atau catat sesi, dan laporan mingguan serta bulanan dari data lokal Anda akan muncul di sini.',
  'لا نص لهذا المدخل في المصدر المتاح.':
      'Tidak ada teks untuk entri ini dalam sumber yang tersedia.',
  'لا يبدأ أي تسجيل إلا بموافقة كل مشارك مؤكد (ولي القاصر عنه)، ولا تسجيل فعلي في هذه الطبقة.': 'Tidak ada perekaman yang dimulai kecuali dengan persetujuan setiap peserta terkonfirmasi (orang tua anak di bawah umur atas namanya), dan tidak ada perekaman sebenarnya pada lapisan ini.',
  'لا يتحقق من حولان الحول (مرور سنة قمرية على المال)، وهو شرط له تفاصيله.': 'Ia tidak memverifikasi berlalunya haul (setahun qamariah atas uang itu), syarat yang memiliki rinciannya sendiri.',
  'لا يتوفر حساس بوصلة حاليًا، فالبوصلة ثابتة وشمالها لأعلى. وجّه أعلى الهاتف نحو الشمال ثم أدره {0}° باتجاه عقارب الساعة ({1})، أو أدخل اتجاه الهاتف يدويًا بالأسفل.': 'Tidak ada sensor kompas yang tersedia sekarang, jadi kompas tetap dengan utara di atas. Arahkan bagian atas ponsel ke utara, lalu putar {0}° searah jarum jam ({1}), atau masukkan arah ponsel secara manual di bawah.',
  'لا يستطيع شيخ غير موثق الهوية جدولة جلسة.':
      'Syaikh tanpa identitas terverifikasi tidak dapat menjadwalkan sesi.',
  'لا يشمل الديون: ما لك عند الناس وما عليك، فلزكاتها وخصمها أحكام وخلاف.': 'Ia tidak mencakup utang: yang orang utang kepada Anda dan yang Anda utang, yang zakat dan pengurangannya memiliki hukum dan perbedaan pendapat.',
  'لا يشمل الذهب والفضة والحلي والأسهم والرواتب والعقار المؤجر ونحوها، ولكلٍّ أحكامه.': 'Ia tidak mencakup emas, perak, perhiasan, saham, gaji, properti sewaan, dan sejenisnya; masing-masing memiliki hukumnya.',
  'لا يشمل عروض التجارة وبضائعها، فلها تقويم وأحكام خاصة.': 'Ia tidak mencakup barang dagangan dan komoditas, yang memiliki penilaian dan hukumnya sendiri.',
  'لا يمكن إشراف شيخ الجلسة نفسه.': 'Syaikh sesi tidak dapat diawasi.',
  'لا يمكن الإبلاغ عن نفسك.': 'Anda tidak dapat melaporkan diri sendiri.',
  'لا يمكن ترك الحلقة بلا مشرف.':
      'Halaqah tidak dapat ditinggalkan tanpa pembimbing.',
  'لا يمكن جدولة جلسة في الماضي.': 'Sesi tidak dapat dijadwalkan di masa lalu.',
  'لا يوجد أبناء بعد — أضف فردًا بدور «ابن/ابنة» لتتبّع تقدمه.': 'Belum ada anak — tambahkan orang dengan peran “Anak laki-laki/perempuan” untuk mengikuti kemajuannya.',
  'لا يوجد تفسير متاح لهذه الآية':
      'Tidak ada tafsir yang tersedia untuk ayat ini',
  'لا يوجد تقرير تحليل بعد. سمّع وسجّل، وسيظهر تقرير الملحوظات هنا بعد اكتمال التحليل.': 'Belum ada laporan analisis. Bacalah dan rekam, dan laporan catatan akan muncul di sini setelah analisis selesai.',
  'لا يوجد ولي أمر بعد — أضف فردًا بدور «ولي أمر».': 'Belum ada orang tua/wali — tambahkan orang dengan peran “Orang tua/wali”.',
  'مستويات الاعتماد المخططة وشروطها — لا اعتماد فعلي بعد': 'Tingkatan akreditasi yang direncanakan dan syaratnya — belum ada akreditasi nyata',
  'لديك حجز نشط في هذه الجلسة.':
      'Anda memiliki pemesanan aktif dalam sesi ini.',
  'للشيخ جلسة أخرى في وقت متداخل.':
      'Syaikh memiliki sesi lain pada waktu yang tumpang tindih.',
  'لم يتوفر مصدر مرخّص موثق لهذا القسم بعد، ولن نعرض محتوى غير موثق المصدر.': 'Belum ada sumber berlisensi terverifikasi yang tersedia untuk bagian ini, dan kami tidak akan menampilkan konten dari sumber yang belum terverifikasi.',
  'لم يثبت بعد: {0}': 'Belum terverifikasi: {0}',
  'لم يحدد التحليل كلمة بعينها هنا، فراجع الآية كلها بهدوء واستمع لقراءة متقنة.': 'Analisis tidak menunjuk kata tertentu di sini, jadi tinjau seluruh ayat dengan tenang dan dengarkan bacaan yang tepat.',
  'لم يكن هناك تسجيل جارٍ.': 'Tidak ada perekaman yang sedang berjalan.',
  'لم ينشر المصدر درجة منفصلة لهذا الحديث.':
      'Sumber tidak menerbitkan derajat terpisah untuk hadis ini.',
  'لم يُعثر على ملف التسجيل على الجهاز. سجّل مجددًا.':
      'Berkas rekaman tidak ditemukan di perangkat. Rekam lagi.',
  'لم يُعثر على ملف التسجيل.': 'Berkas rekaman tidak ditemukan.',
  'لوحة ولي الأمر': 'Dasbor orang tua',
  'ليست الإجابة الصحيحة. الصواب: {0}':
      'Bukan jawaban yang benar. Yang benar: {0}',
  'مؤقت لكل سؤال': 'Penghitung waktu per soal',
  'ما الذي حدث؟ (إلزامي للإغلاق)': 'Apa yang terjadi? (wajib untuk menutup)',
  'ما شاء الله، أداء ممتاز! واصل التثبيت والمراجعة.':
      'Masyaallah, bacaan yang luar biasa! Teruslah memantapkan dan mengulang.',
  'ما يلزم قبل بناء حاسبة ميراث':
      'Apa yang diperlukan sebelum membangun kalkulator waris',
  'مالك دون النصاب في هذا التقدير البسيط، فلا زكاة فيه بهذا الحساب وحده.': 'Uang Anda di bawah nisab dalam perkiraan sederhana ini, jadi tidak ada zakat yang wajib atasnya menurut perhitungan ini semata.',
  'مبتدئ': 'Pemula',
  'مبلغ النصاب بعملتك': 'Jumlah nisab dalam mata uang Anda',
  'مبلغ مباشر': 'Jumlah langsung',
  'متابعة وإشراف': 'Pemantauan dan pengawasan',
  'متقدم': 'Lanjutan',
  'متوسط': 'Menengah',
  'متوقف مؤقتًا': 'Dijeda',
  'متوقف مؤقتًا عند {0}.': 'Dijeda pada {0}.',
  'متوقف مؤقتًا.': 'Dijeda.',
  'متوقفة — قابلة للاستئناف': 'Dijeda — dapat dilanjutkan',
  'مثال تجريبي لعرض شكل التقرير فقط — ليست ملحوظة على تلاوتك. في التقرير الحقيقي يظهر هنا شرح النموذج لموضع «{0}».': 'Contoh percobaan hanya untuk menunjukkan bentuk laporan — bukan catatan atas bacaan Anda. Dalam laporan sebenarnya, penjelasan model untuk “{0}” muncul di sini.',
  'مثال: 100000': 'Contoh: 100000',
  'مثال: جنيه': 'Contoh: rupiah',
  'مثل الفترة السابقة تمامًا': 'Persis seperti periode sebelumnya',
  'قريب جدًا من الفترة السابقة (تغير أقل من ١٪)':
      'Sangat dekat dengan periode sebelumnya (perubahan di bawah 1%)',
  '{0}/{1} إلى {2}/{3}: {4} حفظ ومراجعة، {5} ورد':
      '{0}/{1} sampai {2}/{3}: {4} hafalan dan ulangan, {5} wirid',
  'مجاز باختبار حي — اعتماد غير مكتمل':
      'Bersanad dengan tes langsung — akreditasi belum lengkap',
  'لا شيخ معتمد متصل بعد': 'Belum ada syaikh terakreditasi yang terhubung',
  'مجاني للجميع': 'Gratis untuk semua orang',
  'مجموعة حالات اختبار ذهبية معتمدة شرعيًا تغطي كل فرع، تُشغَّل مع كل تغيير.': 'Seperangkat kasus uji acuan yang disetujui secara syariah mencakup setiap cabang, dijalankan pada setiap perubahan.',
  'مجموعة حديث — {0} حديثًا': 'Kumpulan hadis — {0} hadis',
  'محتوى غير لائق': 'Konten tidak pantas',
  'محرك قواعد منفصل نقي قابل للاختبار، لا منطق مبعثر داخل الواجهة.': 'Mesin kaidah yang terpisah, murni, dan dapat diuji, bukan logika yang tersebar di dalam antarmuka.',
  'محفوظ: {0} آية ({1}٪ من المصحف) • ورد اليوم: {2}/{3} آية • نقاط: {4}': 'Dihafal: {0} ayat ({1}% dari mushaf) • Wirid hari ini: {2}/{3} ayat • Poin: {4}',
  'محمد صديق المنشاوي': 'Mohamed Siddiq El-Minshawi',
  'محمود خليل الحصري': 'Mahmoud Khalil Al-Husary',
  'مخارج الحروف': 'Makhraj huruf',
  'مخارج الحروف من الأساس': 'Makhraj huruf dari dasar',
  'مختلطة (تشمل قاصرين مع أولياء أمورهم)':
      'Campuran (termasuk anak di bawah umur bersama orang tuanya)',
  'مد البدل': 'Mad badal',
  'مد العوض': 'Mad \'iwad',
  'مد اللين': 'Mad lin',
  'مدة الجلسة غير صالحة.': 'Durasi sesi tidak valid.',
  'مدخل واحد': 'Satu entri',
  'مدخلان': 'Dua entri',
  'مراجع': 'Rujukan',
  'مراجع موثقة': 'Rujukan terverifikasi',
  'مراجعة': 'Peninjauan',
  'مراجعة الاعتماد': 'Peninjauan akreditasi',
  'مراجعة تقنية:': 'Peninjauan teknis:',
  'مراجعة شرعية:': 'Peninjauan syariah:',
  'مراجعة عالم أو لجنة شرعية مؤهلة واعتماد مكتوب لنسخة القواعد قبل النشر.': 'Peninjauan oleh ulama atau panitia ahli syariah dan persetujuan tertulis atas versi kaidah sebelum diterbitkan.',
  'مرتل': 'Murattal',
  'مرجع المصدر': 'Rujukan sumber',
  'مرفوض بعد المراجعة': 'Ditutup setelah peninjauan',
  'مستوى {0}': 'tingkat {0}',
  'مسح البحث': 'Bersihkan pencarian',
  'مسح العنوان والمفتاح': 'Bersihkan URL dan kunci',
  'مشاري راشد العفاسي': 'Mishary Rashid Alafasy',
  'مشرف': 'Pembimbing',
  'مصدر الأحاديث — hadith-api': 'Sumber hadis — hadith-api',
  'مصدر الأذكار — OpenDua / حصن المسلم':
      'Sumber zikir — OpenDua / Hisnul Muslim',
  'مصدر التفسير — التفسير الميسر': 'Sumber tafsir — Tafsir al-Muyassar',
  'مصدر ترجمات المعاني — QuranEnc.com':
      'Sumber terjemahan makna — QuranEnc.com',
  'مصدر دروس التجويد': 'Sumber pelajaran tajwid',
  'مصدر المعرفة — السيرة والقصص والأسماء والأدعية':
      'Sumber pengetahuan — sirah, kisah, nama, dan doa',
  'السيرة النبوية: «السيرة النبوية وأخبار الخلفاء» لابن حبان عبر ويكي مصدر العربية، وقصص الأنبياء لابن كثير عبر ويكي مصدر العربية أيضًا، وكلاهما منسوخ تحت CC BY-SA 4.0 مع الإسناد والمشاركة بالمثل عند إعادة التوزيع. أسماء الله الحسنى: حزمة esmaulhusna_muslimbg بترخيص MIT، بالاسم العربي والمعنى الإنجليزي كما وردا في المصدر. الأدعية: أبواب حصن المسلم لسعيد بن علي بن وهف القحطاني عبر OpenDua dataset v0.0.5 بترخيص CC BY 4.0 على النص التحريري وبنية البيانات. الإسناد الكامل لكل قسم ظاهر داخل قسمه في التطبيق.': 'Sirah: as-Sirah an-Nabawiyyah wa Akhbar al-Khulafa karya Ibnu Hibban melalui Wikisource Arab, dan Qashash al-Anbiya karya Ibnu Katsir melalui Wikisource Arab juga, keduanya ditranskripsikan di bawah CC BY-SA 4.0 dengan atribusi dan berbagi serupa pada redistribusi. Nama-nama Allah: paket esmaulhusna_muslimbg di bawah lisensi MIT, dengan nama Arab dan makna Inggris sebagaimana dalam sumber. Doa: bab-bab Hisnul Muslim karya Sa\'id bin Ali bin Wahf al-Qahtani melalui kumpulan data OpenDua v0.0.5 di bawah CC BY 4.0 untuk teks editorial dan struktur dataset. Atribusi penuh untuk setiap bagian ditampilkan di dalam bagiannya dalam aplikasi.',
  'مصدر خط المصحف — Amiri Quran': 'Sumber huruf mushaf — Amiri Quran',
  'خط Amiri Quran إصدار 1.003 من خالد حسني / Alif Type، من الإصدار الرسمي لمشروع Amiri، بترخيص SIL Open Font License 1.1 (OFL-1.1) ونصه مدمج مع التطبيق. يُستخدم لنص الآيات فقط، ولا يخضع لترخيص AGPL الخاص بكود التطبيق، ولا يُباع منفردًا. وخط Noto Nastaliq Urdu إصدار 3.009 من مشروع Noto (The Noto Project Authors)، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة الأردية فقط. وخط Noto Sans Bengali إصدار 3.011 من مشروع Noto أيضًا، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة البنغالية فقط.': 'Huruf Amiri Quran versi 1.003 karya Khaled Hosny / Alif Type, dari rilis resmi proyek Amiri, di bawah SIL Open Font License 1.1 (OFL-1.1), yang teksnya dibundel dengan aplikasi. Ia digunakan hanya untuk teks ayat, tidak tercakup lisensi AGPL kode aplikasi, dan tidak boleh dijual tersendiri. Huruf Noto Nastaliq Urdu versi 3.009 karya Noto Project Authors, dari rilis resminya, di bawah lisensi OFL-1.1 yang sama, yang teksnya dibundel dengan aplikasi, dan digunakan hanya untuk teks terjemahan Urdu. Huruf Noto Sans Bengali versi 3.011, juga karya Noto Project Authors, dari rilis resminya, di bawah lisensi OFL-1.1 yang sama, yang teksnya dibundel dengan aplikasi, dan digunakan hanya untuk teks terjemahan Bengali.',
  'مصدر روايات ورش وقالون والدوري — مجمع الملك فهد':
      'Sumber riwayat Warsy, Qalun, dan ad-Duri — Kompleks Raja Fahd',
  'مصدر نص القرآن — Tanzil': 'Sumber teks Al-Qur\'an — Tanzil',
  'مطابقة بصيغة الكلمة': 'Kecocokan bentuk kata',
  'مطابقة تامة': 'Kecocokan persis',
  'مطابقة تقريبية': 'Kecocokan perkiraan',
  'مطابقة جزئية': 'Kecocokan sebagian',
  'معلم مجاز': 'Guru bersanad',
  'معلم مساعد': 'Guru asisten',
  'مفتاح النفق (X-API-Key)': 'Kunci terowongan (X-API-Key)',
  'مقاطع عند الوقفات: {0} · حجم الرفع بعد تقليم الصمت الطويل: {1} كيلوبايت بدل {2}': 'Segmen pada jeda: {0} · ukuran unggah setelah memangkas keheningan panjang: {1} KB alih-alih {2}',
  'مقاطع عند الوقفات: {0} · حجم الرفع: {1} كيلوبايت':
      'Segmen pada jeda: {0} · ukuran unggah: {1} KB',
  'مقطع واضح بمستواك الحقيقي':
      'Klip yang jelas pada tingkat Anda yang sebenarnya',
  'مقعد مؤكد': 'Kursi terkonfirmasi',
  'مكتبة القراء': 'Pustaka qari',
  'مكية أم مدنية؟': 'Makkiyah atau Madaniyah?',
  'ملاحظة المراجعة': 'Catatan peninjauan',
  'ملاحظة المراجعة: {0}': 'Catatan peninjauan: {0}',
  'ملحوظات': 'catatan',
  'ملحوظات للمراجعة': 'Catatan untuk ditinjau',
  'ملحوظة': 'catatan',
  'ملحوظة خفيفة': 'Catatan ringan',
  'ملحوظة في التلاوة': 'Catatan bacaan',
  'ملحوظة للمراجعة': 'Catatan untuk ditinjau',
  'ملحوظتان': 'catatan',
  'ملغاة': 'Dibatalkan',
  'ملف': 'berkas',
  'ملف الصوت فارغ؛ سجّل تلاوتك أولًا.':
      'Berkas audio kosong; rekam bacaan Anda terlebih dahulu.',
  'ملف شخصي محلي على هذا الجهاز فقط: بلا حساب وبلا محادثات وبلا إعلانات. الاسم المستعار والعمر التقريبي اختياريان.': 'Profil lokal hanya di perangkat ini: tanpa akun, tanpa obrolan, dan tanpa iklan. Nama panggilan dan perkiraan usia bersifat opsional.',
  'ملفات': 'berkas',
  'ملفاتك المحلية ({0})': 'Berkas lokal Anda ({0})',
  'من جهازي': 'Dari perangkat saya',
  'مناسبات قادمة': 'Momen mendatang',
  'منتهية': 'Berakhir',
  'منجز ورد اليوم (آيات)': 'Wirid hari ini selesai (ayat)',
  'منزّلة': 'Terunduh',
  'منزّلة {0} من ١١٤ سورة • {1} على الجهاز':
      'Terunduh {0} dari 114 surah • {1} di perangkat',
  'منزّلة {0} من ١١٤ سورة • المحفوظ {1}':
      'Terunduh {0} dari 114 surah • tersimpan {1}',
  'منزّلة ومثبّتة': 'Terunduh dan disematkan',
  'منفذ العنوان خارج النطاق الصالح.': 'Port URL di luar rentang yang valid.',
  'مهمة للمراجعة': 'Penting untuk ditinjau',
  'موافقة تسجيل القاصر من ولي أمره فقط.': 'Persetujuan perekaman untuk anak di bawah umur hanya datang dari orang tuanya.',
  'مُسح العنوان والمفتاح من هذا الجهاز نهائيًا.':
      'URL dan kunci dibersihkan permanen dari perangkat ini.',
  'نتائج البحث: {0}': 'Hasil pencarian: {0}',
  'نتائجك على هذا الجهاز': 'Hasil Anda di perangkat ini',
  'نتيجة تجريبية': 'Hasil percobaan',
  'نتيجة تجريبية من نموذج وهمي للاختبار — ليست تصحيحًا حقيقيًا لتلاوتك.': 'Hasil percobaan dari model uji contoh — bukan koreksi sebenarnya atas bacaan Anda.',
  'نتيجتك: {0} من {1}': 'Nilai Anda: {0} dari {1}',
  'نجمة تشجيع': 'Bintang penyemangat',
  'نساء': 'Perempuan',
  'نسخ نص التصدير': 'Salin teks ekspor',
  'نص القرآن من مشروع Tanzil: النص العثماني إصدار 1.1 بخط مصحف المدينة (رواية حفص)، والبيانات الوصفية (أسماء السور وعدد الآيات والمكي/المدني وترتيب النزول وبدايات الأجزاء والصفحات) من ملف quran-data.xml إصدار 1.0.\nالمصدر: https://tanzil.net/download/\nالبيانات الوصفية: https://tanzil.net/res/text/metadata/quran-data.xml\nالترخيص: Creative Commons Attribution 3.0 (CC BY 3.0). شروطه: يجوز توزيع نسخ حرفية، ولا يجوز تغيير النص، ويجب ذكر المصدر (مشروع Tanzil) بوضوح مع رابط https://tanzil.net ليتتبع المستخدمون التحديثات، وإعادة إشعار حقوق النشر في الملفات التي تحتوي جزءًا معتبرًا من النص.': 'Teks Al-Qur\'an dari proyek Tanzil: teks Utsmani, versi 1.1, dalam huruf mushaf Madinah (riwayat Hafs), dan metadata (nama surah, jumlah ayat, Makkiyah/Madaniyah, urutan turun, serta awal juz dan halaman) dari berkas quran-data.xml, versi 1.0.\nSumber: https://tanzil.net/download/\nMetadata: https://tanzil.net/res/text/metadata/quran-data.xml\nLisensi: Creative Commons Attribution 3.0 (CC BY 3.0). Ketentuannya: salinan apa adanya boleh didistribusikan, teks tidak boleh diubah, sumber (proyek Tanzil) harus dikreditkan dengan jelas dengan tautan ke https://tanzil.net agar pengguna dapat mengikuti pembaruan, dan pemberitahuan hak cipta harus direproduksi dalam berkas yang mengandung bagian substansial dari teks.',
  'نص ملف التصدير': 'Teks berkas ekspor',
  'نصوص روايات ورش وقالون عن نافع والدوري عن أبي عمرو وخطوطها من مجمع الملك فهد لطباعة المصحف الشريف (KFGQPC)، بيانات الرسم العثماني: ورش وقالون الإصدار 0.10 والدوري الإصدار 0.09، منقولة حرفيًا دون أي تعديل. شروط المجمع: الاستخدام والنسخ والتوزيع مجانًا، دون بيع النص أو الخط أو تعديلهما، مع الإسناد. تبقى بشروط المجمع ولا تنتقل إلى AGPL. القراءة بها يدوية، والتصحيح بالذكاء الاصطناعي لحفص فقط حاليًا.': 'Teks riwayat Warsy dan Qalun dari Nafi\' serta ad-Duri dari Abu \'Amr, dan hurufnya, berasal dari Kompleks Percetakan Al-Qur\'an Raja Fahd (KFGQPC), data rasm Utsmani: Warsy dan Qalun versi 0.10 dan ad-Duri versi 0.09, direproduksi apa adanya tanpa perubahan apa pun. Ketentuan Kompleks: penggunaan, penyalinan, dan distribusi gratis, tanpa menjual atau mengubah teks atau huruf, dengan atribusi. Keduanya tetap di bawah ketentuan Kompleks dan tidak berpindah ke AGPL. Membaca dengannya manual, dan koreksi AI saat ini hanya untuk Hafs.',
  'نطاق آيات غير صالح: {0}–{1}': 'Rentang ayat tidak valid: {0}–{1}',
  'نقاط': 'Poin',
  'نهاية النطاق ({0}) تتجاوز آيات السورة ({1}).':
      'Akhir rentang ({0}) melebihi ayat surah ({1}).',
  'نوع الأسئلة': 'Jenis soal',
  'نُفذ «{0}» محليًا{1}.': '“{0}” dijalankan secara lokal{1}.',
  'هدف ورد اليوم (آيات)': 'Target wirid hari ini (ayat)',
  'هذا القسم ضمن خطة المجمع، وسيبنى بمحتوى مرخص ومراجع قبل الإطلاق.': 'Bagian ini adalah bagian dari rencana kompleks dan akan dibangun dengan konten berlisensi yang ditinjau sebelum peluncuran.',
  'هذا القسم قيد المراجعة.\n{0}': 'Bagian ini sedang ditinjau.\n{0}',
  'هذا المشارك محظور محليًا.': 'Peserta ini diblokir secara lokal.',
  'هذا المشغل لصوتك أنت: تسجيلاتك داخل التطبيق، ودروس مسجلة موجودة على جهازك، وملفات تختارها بنفسك فتُنسخ إلى مجلد التطبيق. لا توجد هنا تسجيلات قرّاء أو محتوى خارجي؛ ذلك ينتظر تراخيصه ومراجعته قبل أي إضافة.': 'Pemutar ini untuk audio Anda sendiri: rekaman dalam aplikasi, pelajaran terekam di perangkat Anda, dan berkas yang Anda pilih sendiri, yang disalin ke folder aplikasi. Tidak ada rekaman qari atau konten eksternal di sini; itu menunggu lisensi dan peninjauannya sebelum penambahan apa pun.',
  'هذا المعلّم القرآني نموذج ذكاء اصطناعي قد يخطئ؛ فهو للإعانة فقط ولا يُعتمد عليه، وليس بديلاً عن معلّمٍ مُتقِنٍ مُجاز؛ لأنّ القرآن لا يُؤخذ إلا بالمشافهة.': 'Guru Al-Qur\'an ini adalah model AI yang dapat keliru; ia hanya untuk bantuan dan tidak boleh diandalkan, dan bukan pengganti guru yang ahli dan bersanad, karena Al-Qur\'an hanya diambil dengan talaqqi lisan langsung.',
  'هذا النص ليس ملف عائلة صالحًا من «إصغاء». لم يتم استيراد شيء.': 'Teks ini bukan berkas keluarga Isghaa yang valid. Tidak ada yang diimpor.',
  'هذا تقدير مساعد بسيط، وليس فتوى، ولا يغني عن سؤال عالم موثوق يعرف حالك.': 'Ini perkiraan bantuan sederhana, bukan fatwa, dan tidak menggantikan bertanya kepada ulama tepercaya yang mengetahui keadaan Anda.',
  'هذه الجلسة تحتاج شيخًا موثقًا بالكامل.':
      'Sesi ini memerlukan syaikh yang terverifikasi penuh.',
  'هذه الجلسة ليست مخصصة للقاصرين.':
      'Sesi ini tidak diperuntukkan bagi anak di bawah umur.',
  'هذه الجلسة ملغاة.': 'Sesi ini dibatalkan.',
  'هذه حاسبة تقدير مساعدة لزكاة مال نقدي بسيط، وليست فتوى. أموال كعروض التجارة والديون والذهب والأسهم لها أحكام وتفاصيل لا تشملها. راجع عالمًا موثوقًا يعرف حالك قبل إخراج زكاتك، خاصة عند الشك.': 'Ini kalkulator perkiraan bantuan untuk zakat uang tunai sederhana, bukan fatwa. Harta seperti barang dagangan, utang, emas, dan saham memiliki hukum dan rincian yang tidak dicakupnya. Berkonsultasilah dengan ulama tepercaya yang mengetahui keadaan Anda sebelum membayar zakat, terutama bila ragu.',
  'هوية موثقة': 'Identitas terverifikasi',
  'هوية موثقة فقط — لا إجازة موثقة':
      'Hanya identitas terverifikasi — tanpa ijazah terverifikasi',
  'وثائق يتحقق منها مع جهة الإصدار أو المجيز':
      'Dokumen terverifikasi dengan pihak penerbit atau pemberi ijazah',
  'ورد': 'Wirid',
  'ورد (آيات)': 'Wirid (ayat)',
  'ورد رمضان: ختمة على أيام الشهر':
      'Wirid Ramadan: khataman selama hari-hari bulan itu',
  'وردك اليومي: {0} صفحة (نحو {1} جزء)، أي نحو {2} صفحات بعد كل صلاة من الصلوات الخمس.': 'Wirid harian Anda: {0} halaman (sekitar {1} juz), yaitu sekitar {2} halaman setelah setiap salat lima waktu.',
  'وضع الأطفال': 'Mode anak',
  'وضع الضيف يعمل الآن': 'Mode tamu aktif sekarang',
  'ولي أمر': 'Orang tua/wali',
  'ولي الأمر': 'Orang tua/wali',
  'ولي الأمر حاضر وموافق على الحضور':
      'Orang tua hadir dan menyetujui kehadiran',
  'ولي الأمر يجب أن يكون بالغًا.': 'Orang tua harus dewasa.',
  'ولي الأمر يوافق على التسجيل': 'Orang tua menyetujui perekaman',
  'يبدأ غير موثق؛ الاعتماد من اللجنة':
      'Dimulai belum terverifikasi; akreditasi oleh panitia',
  'الإملاء من لوحة مفاتيح جهازك؛ التطبيق لا يسجّل صوتك.': 'Dikte dari papan ketik perangkat Anda; aplikasi tidak merekam suara Anda.',
  'يحتاج ولي أمر حاضرًا وشيخًا موثقًا بالكامل وجلسة غير خاصة.': 'Memerlukan orang tua yang hadir, syaikh terverifikasi penuh, dan sesi yang tidak pribadi.',
  'يحسب فقط: مالًا نقديًا مدّخرًا بلغ النصاب الذي ضبطته، بنسبة ٢٫٥٪.': 'Ia hanya menghitung: uang tunai simpanan yang mencapai nisab yang Anda tetapkan, sebesar 2,5%.',
  'يدك مرفوعة': 'Tangan Anda terangkat',
  'يسارًا': 'kiri',
  'مخطط أن يساعد في المراجعة تحت إشراف':
      'Direncanakan membantu peninjauan di bawah pengawasan',
  'يمينًا': 'kanan',
  'يوم واحد': 'satu hari',
  'يومان': 'dua hari',
  'يُحفظ ملف مشفَّر بكلمة مرور بتشفير قياسي (Argon2id + ChaCha20-Poly1305) مع تحقق سلامة يرفض أي تعديل. التطبيق نفسه لم يُدقَّق أمنيًا من جهة خارجية بعد — احتفظ بالملف وكلمة المرور في مكان آمن، فبدون كلمة المرور لا يمكن استرجاع البيانات.': 'Berkas terenkripsi disimpan dengan kata sandi menggunakan enkripsi standar (Argon2id + ChaCha20-Poly1305) dengan pemeriksaan integritas yang menolak perubahan apa pun. Aplikasi itu sendiri belum diaudit keamanannya oleh pihak eksternal — simpan berkas dan kata sandi di tempat aman; tanpa kata sandi data tidak dapat dipulihkan.',
  'خروج من وضع التركيز': 'Keluar dari mode fokus',
  'إنقاص خط التركيز': 'Kurangi ukuran huruf fokus',
  'زيادة خط التركيز': 'Tambah ukuran huruf fokus',
  'حجم خط التركيز {0}': 'Ukuran huruf fokus {0}',
  'عدم الإزعاج داخل إصغاء': 'Jangan ganggu di Isghaa',
  'يكتم إشعارات إصغاء وحدها: التذكيرات الهادئة الذكية وتذكير الورد. لا يكتم إشعارات التطبيقات الأخرى ولا يفعّل وضع عدم إزعاج نظام التشغيل؛ ذلك من إعدادات جهازك.': 'Hanya membisukan notifikasi Isghaa: pengingat cerdas yang lembut dan pengingat wirid. Ia tidak membisukan notifikasi aplikasi lain atau menyalakan mode jangan ganggu sistem operasi Anda; itu ada di pengaturan perangkat Anda.',
  'الكتم أثناء وضع تركيز القراءة': 'Bisukan selama mode fokus membaca',
  'عند دخول التركيز تُستبعد إشعارات إصغاء القادمة، وتعود عند الخروج منه.': 'Saat Anda masuk mode fokus, notifikasi Isghaa yang akan datang ditahan, dan kembali saat Anda keluar.',
  'جدول عدم إزعاج يومي': 'Jadwal mode jangan ganggu harian',
  'من {0} إلى {1} كل يوم': 'Dari {0} sampai {1} setiap hari',
  'كتم إشعارات إصغاء في ساعات تختارها كل يوم.':
      'Bisukan notifikasi Isghaa selama jam yang Anda pilih setiap hari.',
  'بداية الجدول ونهايته متساويتان، فلن يُكتم شيء بالجدول. اختر وقتين مختلفين.': 'Awal dan akhir jadwal sama, jadi jadwal tidak akan membisukan apa pun. Pilih dua waktu yang berbeda.',
  'اختر بداية الجدول': 'Pilih awal jadwal',
  'اختر نهاية الجدول': 'Pilih akhir jadwal',
  'شمول إشعارات الصلاة في الكتم': 'Sertakan notifikasi salat untuk dibisukan',
  'مطفأ افتراضيًا حتى لا يفوتك أذان. فعّله فقط إن أردت كتم إشعارات الصلاة أيضًا أثناء الجدول والتركيز.': 'Nonaktif secara bawaan agar Anda tidak melewatkan azan. Aktifkan hanya jika Anda juga ingin notifikasi salat dibisukan selama jadwal dan mode fokus.',
  'وضع تركيز القراءة': 'Mode fokus membaca',
  'إشعارات إصغاء مكتومة أثناء التركيز، عدا إشعارات الصلاة.': 'Notifikasi Isghaa dibisukan selama mode fokus, kecuali notifikasi salat.',
  'إشعارات إصغاء مكتومة أثناء التركيز، بما فيها إشعارات الصلاة.': 'Notifikasi Isghaa dibisukan selama mode fokus, termasuk notifikasi salat.',
  'خط وضع التركيز': 'Huruf mode fokus',
  'حجم خط أكبر لقراءة التركيز بملء الشاشة؛ يُضبط أيضًا من داخل وضع التركيز نفسه.': 'Ukuran huruf lebih besar untuk membaca fokus layar penuh; ia juga dapat disesuaikan di dalam mode fokus itu sendiri.',
  'أنشطة ممتعة': 'Aktivitas menyenangkan',
  'حروف وكلمات وآيات من المصحف، وذكر قصير من الأذكار — كلها على هذا الجهاز.': 'Huruf, kata, dan ayat dari mushaf, dan zikir pendek dari zikir — semuanya di perangkat ini.',
  'حرف وكلمة': 'Huruf dan kata',
  'ابحث عن الكلمة': 'Temukan kata',
  'عدّ كلمات الآية': 'Hitung kata ayat',
  'رتّب كلمات الآية': 'Urutkan kata ayat',
  'عدّاد ذكر قصير': 'Penghitung zikir pendek',
  'رجوع للأنشطة': 'Kembali ke aktivitas',
  'نشاط آخر': 'Aktivitas lain',
  'من سورة {0}، الآية {1}': 'Dari surah {0}, ayat {1}',
  'أي كلمة تبدأ بحرف {0}؟': 'Kata apa yang dimulai dengan huruf {0}?',
  'ابحث عن نفس الكلمة': 'Temukan kata yang sama',
  'كم كلمة في هذه الآية؟': 'Berapa kata dalam ayat ini?',
  'لا نشاط متاحًا الآن.': 'Tidak ada aktivitas yang tersedia sekarang.',
  'اختر الكلمات بالترتيب': 'Pilih kata menurut urutan',
  'امسح آخر كلمة': 'Hapus kata terakhir',
  'ابدأ من جديد': 'Mulai lagi',
  'اختر ذكرًا قصيرًا وعدّه بهدوء':
      'Pilih zikir pendek dan hitung dengan tenang',
  '{0} • {1} • ×{2}': '{0} • {1} • ×{2}',
  '{0} • {1}': '{0} • {1}',
  '{0} من {1}': '{0} dari {1}',
  'اضغط للعدّ': 'Ketuk untuk menghitung',
  'عدّ من جديد': 'Hitung lagi',
  'ذكر آخر': 'Zikir lain',
  'الكلمة الناقصة': 'Kata yang hilang',
  'نهاية الآية': 'Akhir ayat',
  'ذاكرة الكلمات': 'Memori kata',
  'عدّ الكلمة المتكررة': 'Hitung kata yang berulang',
  'رتّب آيات السورة': 'Urutkan ayat surah',
  'من سورة {0}': 'Dari surah {0}',
  'ما الكلمة الناقصة؟': 'Kata apa yang hilang?',
  'ما نهاية الآية؟': 'Bagaimana ayat berakhir?',
  'اقرأ الآية جيدًا، ثم أخفِها عندما تكون جاهزًا':
      'Baca ayat dengan baik, lalu sembunyikan saat Anda siap',
  'أي كلمة كانت في الآية؟': 'Kata apa yang ada dalam ayat?',
  'أنا جاهز، أخفِ الآية': 'Saya siap, sembunyikan ayat',
  'أظهر الآية من جديد': 'Tampilkan ayat lagi',
  'كم مرة تظهر كلمة {0} في السورة؟': 'Berapa kali kata {0} muncul dalam surah?',
  'اخترت {0} من {1}': 'Anda memilih {0} dari {1}',
  'امسح آخر آية': 'Hapus ayat terakhir',
  'تعذّر تحميل البيانات المحلية.': 'Data lokal tidak dapat dimuat.',
  'حاول مجددًا': 'Coba lagi',
  'إحصاءات ملحوظات التسميع': 'Statistik catatan bacaan',
  'ملحوظاتك على جهازك فقط، لتتابع تقدمك بهدوء وتراجع درس كل نوع. لا مقارنة بأحد، وكل ملحوظة خطوة نحو إتقان أجمل.': 'Catatan Anda tetap hanya di perangkat ini, agar Anda dapat mengikuti kemajuan dengan tenang dan meninjau pelajaran untuk setiap jenis. Tanpa perbandingan dengan siapa pun — setiap catatan adalah langkah menuju penguasaan yang lebih halus.',
  'لا ملحوظات مسجلة بعد': 'Belum ada catatan yang terekam',
  'ستظهر هنا ملحوظات تقارير تحليل حقيقية لرواية حفص بعد تسميعك، ويمكنك أيضًا إضافة علامة يدوية بنفسك. النتائج التجريبية لا تدخل هذه الإحصاءات.': 'Catatan dari laporan analisis Hafs yang sebenarnya akan muncul di sini setelah Anda membaca, dan Anda juga dapat menambahkan tanda manual sendiri. Hasil percobaan tidak pernah masuk statistik ini.',
  'إضافة علامة يدوية': 'Tambah tanda manual',
  'آخر ٩٠ يومًا': '90 hari terakhir',
  'كل الوقت': 'Sepanjang waktu',
  '{0} ملحوظة': '{0} catatan',
  '{0} جلسة تحليل': '{0} sesi analisis',
  '{0} علامة يدوية': '{0} tanda manual',
  '{0} غير مؤكدة الإسناد': '{0} dengan atribusi tidak pasti',
  'اتجاه آخر ٣٠ يومًا': 'Tren 30 hari terakhir',
  'لا بيانات كافية بعد لعرض اتجاه عادل: نحتاج {0} جلسات تحليل و{1} آية مسمّعة على الأقل في كلٍّ من آخر ٣٠ يومًا والـ٣٠ قبلها. واصل التسميع وسيظهر الاتجاه هنا.': 'Belum cukup data untuk tren yang adil: kami memerlukan setidaknya {0} sesi analisis dan {1} ayat yang dibaca pada masing-masing 30 hari terakhir dan 30 hari sebelumnya. Teruslah membaca dan tren akan muncul di sini.',
  'ملحوظات أقل لكل ١٠٠ آية مسمّعة من الفترة السابقة، بارك الله فيك. واصل المراجعة بهدوء.': 'Catatan per 100 ayat yang dibaca lebih sedikit daripada periode sebelumnya — semoga Allah memberkahi Anda. Teruslah mengulang dengan tenang.',
  'معدل الملحوظات قريب من الفترة السابقة. الثبات مع المراجعة تقدم أيضًا.': 'Tingkat catatan Anda dekat dengan periode sebelumnya. Keteguhan dengan ulangan juga kemajuan.',
  'ملحوظات أكثر لكل ١٠٠ آية مسمّعة من الفترة السابقة. قد يعني ذلك مقاطع أصعب أو تدربًا أكثر، فلا لوم؛ راجع درس النوع الأكثر تكرارًا بهدوء.': 'Catatan per 100 ayat yang dibaca lebih banyak daripada periode sebelumnya. Itu mungkin berarti bagian yang lebih sulit atau latihan yang lebih banyak, jadi tidak ada celaan; tinjau dengan tenang pelajaran untuk jenis Anda yang paling sering.',
  'آخر ٣٠ يومًا: {0} ملحوظة لكل ١٠٠ آية ({1} جلسة) · قبلها: {2} ({3} جلسة)': '30 hari terakhir: {0} catatan per 100 ayat ({1} sesi) · sebelumnya: {2} ({3} sesi)',
  'لا ملحوظات في هذه الفترة بعد.': 'Belum ada catatan dalam periode ini.',
  'الأكثر تكرارًا': 'Paling sering',
  '{0} مرة': '{0} kali',
  'تحليل {0} · يدوي {1}': 'Analisis {0} · manual {1}',
  'منها {0} غير مؤكدة': '{0} di antaranya tidak pasti',
  'التوزيع حسب النوع': 'Distribusi menurut jenis',
  'التوزيع حسب السورة': 'Distribusi menurut surah',
  '{0} ملحوظة · {1} جلسة تحليل': '{0} catatan · {1} sesi analisis',
  '{0} لكل ١٠٠ آية': '{0} per 100 ayat',
  'آخر ٨ أسابيع': '8 minggu terakhir',
  '{0} ملحوظة · {1} جلسة': '{0} catatan · {1} sesi',
  'أحدث الملحوظات': 'Catatan terbaru',
  'السورة {0}': 'Surah {0}',
  'يدوي': 'Manual',
  'تحليل': 'Analisis',
  'غير مؤكدة الإسناد': 'Atribusi tidak pasti',
  'حذف هذه الملحوظة': 'Hapus catatan ini',
  'حُذفت الملحوظة.': 'Catatan dihapus.',
  'حذف كل الملحوظات': 'Hapus semua catatan',
  'حذف كل ملحوظات الإحصاءات؟': 'Hapus semua catatan statistik?',
  'سيُحذف سجلّ الملحوظات وجلسات التحليل من هذا الجهاز نهائيًا، ولا يمكن التراجع. تقدمك ودروسك لا يتأثران.': 'Catatan log dan sesi analisis akan dihapus permanen dari perangkat ini, tanpa dapat dibatalkan. Kemajuan dan pelajaran Anda tidak terpengaruh.',
  'حُذف سجلّ الملحوظات من هذا الجهاز.':
      'Log catatan dihapus dari perangkat ini.',
  'نوع الملحوظة': 'Jenis catatan',
  'السورة': 'Surah',
  'رقم الآية': 'Nomor ayat',
  'اختر سورة وآية صحيحتين داخل المصحف.':
      'Pilih surah dan ayat yang valid dalam mushaf.',
  'حُفظت العلامة اليدوية على جهازك.':
      'Tanda manual tersimpan di perangkat Anda.',
  'حدود هذه الإحصاءات: ملحوظات التحليل مساعدة قد تصيب وقد تخطئ وليست حكمًا نهائيًا ولا قياسًا لدقة النموذج، والعرض على شيخ متقن هو الأصل. تُحفظ على جهازك فقط وتدخل نسختك الاحتياطية المشفرة ويشملها «حذف كل البيانات» في الإعدادات، ولا تُرسل لأي خادم. النوع غير المعروف بعد يظهر بتسمية عامة بلا درس، ويُحتفظ بأحدث {0} ملحوظة و{1} جلسة فقط.': 'Batas statistik ini: catatan analisis adalah alat bantu yang mungkin benar atau salah, bukan penilaian akhir dan bukan ukuran ketepatan model; menyetor kepada syaikh yang ahli adalah fondasinya. Catatan hanya tersimpan di perangkat Anda, termasuk dalam cadangan terenkripsi Anda, tercakup oleh "Hapus semua data" di Pengaturan, dan tidak pernah dikirim ke server mana pun. Jenis yang belum diketahui muncul dengan label umum dan tanpa pelajaran, dan hanya {0} catatan serta {1} sesi terbaru yang disimpan.',
  'إحصاءات ملحوظات تسميعك ودرس كل نوع':
      'Statistik catatan bacaan Anda dan pelajaran untuk setiap jenis',
  'حُفظت ملحوظات هذا التحليل في إحصاءاتك المحلية على جهازك.': 'Catatan dari analisis ini tersimpan ke statistik lokal Anda di perangkat ini.',
  'عرض إحصاءات ملحوظاتي': 'Lihat statistik catatan saya',
  'الحساب غير مهيأ في هذا البناء بعد؛ الاستخدام كضيف كامل وكل بياناتك على جهازك.': 'Akun belum disiapkan dalam build ini; penggunaan tamu lengkap dan semua data Anda tetap di perangkat Anda.',
  'أدخل بريدًا إلكترونيًا صحيحًا.': 'Masukkan alamat email yang valid.',
  'كلمة المرور قصيرة أو مرفوضة؛ اختر كلمة أطول (٨ أحرف على الأقل).': 'Kata sandi itu terlalu pendek atau ditolak; pilih yang lebih panjang (minimal 8 karakter).',
  'البريد أو كلمة المرور غير صحيحة.': 'Email atau kata sandi salah.',
  'بريدك غير مؤكد بعد؛ افتح رسالة التأكيد في بريدك ثم سجّل الدخول.': 'Email Anda belum dikonfirmasi; buka pesan konfirmasi di kotak masuk Anda, lalu masuk.',
  'هذا البريد مسجل أصلًا؛ سجّل الدخول بدل إنشاء حساب جديد.':
      'Email ini sudah terdaftar; masuklah alih-alih membuat akun baru.',
  'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم حاول مجددًا.': 'Terlalu banyak percobaan dalam waktu singkat; tunggu sebentar, lalu coba lagi.',
  'تعذّر الوصول إلى خادم الحساب؛ تحقق من الاتصال وحاول مجددًا. استخدامك كضيف لا يتأثر.': 'Tidak dapat menjangkau server akun; periksa koneksi Anda dan coba lagi. Penggunaan tamu Anda tidak terpengaruh.',
  'انتهت جلستك؛ سجّل الدخول مجددًا متى شئت. بياناتك المحلية كما هي.': 'Sesi Anda telah berakhir; masuk lagi kapan pun Anda mau. Data lokal Anda tidak berubah.',
  'حدث خطأ في خادم الحساب؛ حاول مجددًا بعد قليل.':
      'Terjadi kesalahan di server akun; coba lagi sebentar lagi.',
  'الحساب الاختياري': 'Akun opsional',
  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط، وسيُستخدم لاحقًا لمزامنة تقدمك ومتابعة عائلتك بين أجهزتك؛ لا شيء في التطبيق محجوب خلفه.': 'Penggunaan tamu Anda selalu lengkap dan gratis, dan data Anda tetap di perangkat Anda. Akun hanya opsional, dan nanti akan digunakan untuk menyinkronkan kemajuan Anda dan mengikuti keluarga Anda di berbagai perangkat; tidak ada apa pun di aplikasi yang terkunci di baliknya.',
  'جارٍ التحقق من جلسة محفوظة على هذا الجهاز…':
      'Memeriksa sesi tersimpan di perangkat ini…',
  'أنت مسجّل الدخول.': 'Anda sudah masuk.',
  'أنت مسجّل الدخول بـ{0}.': 'Anda masuk sebagai {0}.',
  'جلستك محفوظة في مخزن جهازك الآمن. المزامنة لم تُفعَّل بعد؛ تقدمك وعائلتك ما زالا على هذا الجهاز فقط.': 'Sesi Anda disimpan di penyimpanan aman perangkat Anda. Sinkronisasi belum diaktifkan; kemajuan dan keluarga Anda masih hanya di perangkat ini.',
  'تسجيل الخروج': 'Keluar',
  'أُنشئ حسابك. أكّد بريدك من رسالة التأكيد المرسلة إلى {0}، ثم سجّل الدخول هنا.': 'Akun Anda telah dibuat. Konfirmasikan email Anda dari pesan konfirmasi yang dikirim ke {0}, lalu masuk di sini.',
  'تسجيل الدخول': 'Masuk',
  'إنشاء حساب': 'Buat akun',
  'البريد الإلكتروني': 'Email',
  'كلمة المرور': 'Kata sandi',
  '٨ أحرف على الأقل؛ لا تُحفظ كلمة المرور على الجهاز.':
      'Minimal 8 karakter; kata sandi tidak disimpan di perangkat.',
  'إخفاء كلمة المرور': 'Sembunyikan kata sandi',
  'إظهار كلمة المرور': 'Tampilkan kata sandi',
  'جارٍ التنفيذ…': 'Memproses…',
  'إنشاء الحساب': 'Buat akun',
  'بريدك وكلمة مرورك يُرسلان فقط عند ضغط الزر، إلى خادم الحساب المضبوط لهذا البناء، ولا يُحفظان على الجهاز. لا نبيع بياناتك ولا نعرض إعلانات.': 'Email dan kata sandi Anda hanya dikirim saat Anda menekan tombol, ke server akun yang dikonfigurasi untuk build ini, dan tidak disimpan di perangkat. Kami tidak menjual data Anda dan tidak menampilkan iklan.',
  'بيانات العائلة محفوظة على هذا الجهاز فقط حتى الآن، حتى مع تسجيل الدخول؛ المزامنة لم تُفعَّل بعد. استخدم التصدير المحمي بكلمة مرور لنقلها أو حفظ نسخة احتياطية.': 'Data keluarga tersimpan hanya di perangkat ini untuk saat ini, bahkan saat masuk; sinkronisasi belum diaktifkan. Gunakan ekspor terlindungi kata sandi untuk memindahkannya atau menyimpan cadangan.',
  'جلسة الحساب الاختياري': 'Sesi akun opsional',
  'محفوظة في مخزن جهازك الآمن (توكنا دخول فقط، بلا كلمة مرور)؛ تُمسح بتسجيل الخروج أو «حذف كل البيانات»، ولا تدخل النسخة الاحتياطية.': 'Disimpan di penyimpanan aman perangkat Anda (hanya token masuk, tanpa kata sandi); dihapus dengan keluar atau "Hapus semua data", dan tidak pernah masuk cadangan.',
  'لا جلسة حساب محفوظة على هذا الجهاز؛ الاستخدام كضيف كامل.': 'Tidak ada sesi akun tersimpan di perangkat ini; penggunaan tamu lengkap.',
  'استعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد؛ لم يُرسل بريد ولم يُحذف حساب. استخدامك كضيف كامل وبياناتك المحلية كما هي.': 'Pemulihan kata sandi dan penghapusan akun belum diaktifkan dalam build ini; tidak ada email yang dikirim dan tidak ada akun yang dihapus. Penggunaan tamu Anda lengkap dan data lokal Anda tidak berubah.',
  'انتظر {0} ثانية قبل طلب رسالة أخرى.':
      'Tunggu {0} detik sebelum meminta pesan lain.',
  'أكمل التأكيد: اكتب بريد حسابك وكلمة مرورك وفعّل إقرار الحذف.': 'Lengkapi konfirmasi: ketik email akun dan kata sandi Anda lalu aktifkan pengakuan penghapusan.',
  'كلمة المرور غير صحيحة أو تعذّر تأكيد حسابك، فلم نكمل الحذف. إن كنت حذفته قبل قليل وانقطع الاتصال فقد يكون الحذف قد تمّ؛ سجّل الخروج وحاول الدخول للتحقق.': 'Kata sandi salah atau akun Anda tidak dapat dikonfirmasi, jadi kami tidak menyelesaikan penghapusan. Jika Anda baru saja menghapusnya dan koneksi terputus, penghapusan mungkin sudah terjadi; keluarlah dan coba masuk untuk memeriksa.',
  'حدود حالية صريحة: لا مزامنة بعد؛ تقدمك وعائلتك على هذا الجهاز فقط. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: belum ada sinkronisasi; kemajuan dan keluarga Anda tetap hanya di perangkat ini. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حدود حالية صريحة: لا مزامنة بعد، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: belum ada sinkronisasi, dan pemulihan kata sandi serta penghapusan akun belum diaktifkan dalam build ini, jadi tidak ada email yang dikirim dan tidak ada akun yang benar-benar dihapus. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حذف الحساب': 'Hapus akun',
  'حُذف حسابك. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل.': 'Akun Anda telah dihapus. Data lokal Anda di perangkat ini tidak berubah, dan penggunaan tamu Anda lengkap.',
  'نسيت كلمة المرور؟': 'Lupa kata sandi Anda?',
  'استعادة كلمة المرور': 'Pulihkan kata sandi',
  'رابط الاستعادة غير صالح أو انتهت صلاحيته أو فُتح على جهاز آخر. اطلب رسالة جديدة من هذا الجهاز وافتح رابطها عليه نفسه.': 'Tautan pemulihan tidak valid, telah kedaluwarsa, atau dibuka di perangkat lain. Minta pesan baru dari perangkat ini dan buka tautannya di perangkat yang sama.',
  'كلمتا المرور غير متطابقتين؛ أعد كتابتهما.':
      'Kedua kata sandi tidak cocok; ketik ulang keduanya.',
  'حدود حالية صريحة: لا مزامنة بعد، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: belum ada sinkronisasi, dan sebagian layanan akun (pemulihan kata sandi atau penghapusan akun) belum diaktifkan dalam build ini. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'جارٍ التحقق من رابط الاستعادة…': 'Memverifikasi tautan pemulihan…',
  'غُيّرت كلمة مرورك. سجّل الدخول بها من قسم الحساب متى شئت؛ استخدامك كضيف كامل وبياناتك المحلية كما هي.': 'Kata sandi Anda telah diubah. Masuklah dengannya dari bagian akun kapan pun Anda mau; penggunaan tamu Anda lengkap dan data lokal Anda tidak berubah.',
  'تعذّر إبطال جلسات حسابك الأخرى تلقائيًا؛ إن شككت أن أحدًا يعرف كلمتك القديمة، راجع أجهزتك وسجّل الخروج منها.': 'Sesi akun Anda yang lain tidak dapat dicabut secara otomatis; jika Anda curiga seseorang mengetahui kata sandi lama Anda, periksa perangkat Anda dan keluarlah di sana.',
  'تعيين كلمة مرور جديدة لحساب {0}.':
      'Tetapkan kata sandi baru untuk akun {0}.',
  'تعيين كلمة مرور جديدة لحسابك.': 'Tetapkan kata sandi baru untuk akun Anda.',
  'كلمة المرور الجديدة': 'Kata sandi baru',
  'تأكيد كلمة المرور الجديدة': 'Konfirmasi kata sandi baru',
  'تعيين كلمة المرور الجديدة': 'Tetapkan kata sandi baru',
  'اكتب بريد حسابك وسنطلب من خادم الحساب إرسال رسالة لإعادة تعيين كلمة المرور. لن نؤكد هنا وجود حساب بهذا البريد من عدمه حمايةً لخصوصيتك.': 'Ketik email akun Anda dan kami akan meminta server akun mengirim pesan pengaturan ulang kata sandi. Kami tidak akan mengonfirmasi di sini apakah akun untuk email ini ada, demi melindungi privasi Anda.',
  'إن كان لهذا البريد حساب في «إصغاء»، فستصلك رسالة لإعادة تعيين كلمة المرور. تحقق من بريدك ومجلد الرسائل غير المرغوبة، وافتح رابط الرسالة على هذا الجهاز نفسه الذي طلبتها منه، ولا تشاركه مع أحد؛ الرابط مؤقت، وإن انتهت صلاحيته اطلب رسالة جديدة.': 'Jika akun Isghaa untuk email ini ada, Anda akan menerima pesan pengaturan ulang kata sandi. Periksa kotak masuk dan folder spam Anda, buka tautan pesan di perangkat yang sama dengan yang Anda gunakan untuk memintanya, dan jangan bagikan kepada siapa pun; tautan itu sementara, dan jika kedaluwarsa, mintalah pesan baru.',
  'يمكنك طلب رسالة أخرى بعد {0} ثانية.':
      'Anda dapat meminta pesan lain dalam {0} detik.',
  'إعادة إرسال الرسالة': 'Kirim ulang pesan',
  'إرسال رسالة الاستعادة': 'Kirim pesan pemulihan',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب. المزامنة لم تُفعَّل بعد، فلا تقدم ولا عائلة على الخادم حاليًا.': 'Dihapus permanen di server: akun, email, sesi, dan data server apa pun yang terhubung ke akun Anda. Sinkronisasi belum diaktifkan, jadi saat ini tidak ada data kemajuan atau keluarga di server.',
  'يبقى على هذا الجهاز كما هو: تقدمك وخططك وعائلتك وأطفالك وتسجيلاتك وإعداداتك، ويستمر استخدامك كضيف كاملًا. ملفات الأطفال محلية بلا حسابات أطفال، فلا تُحذف بحذف حساب وليّ الأمر؛ لحذف البيانات المحلية استخدم «حذف كل البيانات» في الإعدادات.': 'Tetap di perangkat ini tanpa berubah: kemajuan, rencana, keluarga, anak, rekaman, dan pengaturan Anda, dan penggunaan tamu Anda tetap lengkap. Profil anak bersifat lokal tanpa akun anak, jadi menghapus akun wali tidak menghapusnya; untuk menghapus data lokal, gunakan "Hapus semua data" di Pengaturan.',
  'قبل الحذف يمكنك حفظ نسخة احتياطية محلية مشفرة من الإعدادات، وتصدير ملف العائلة المحمي بكلمة مرور من صفحة العائلة.': 'Sebelum menghapus, Anda dapat menyimpan cadangan lokal terenkripsi dari Pengaturan dan mengekspor berkas keluarga terlindungi kata sandi dari halaman Keluarga.',
  'حفظ نسخة احتياطية أولًا': 'Simpan cadangan terlebih dahulu',
  'لتأكيد الحذف النهائي لحساب {0}، اكتب بريد الحساب وكلمة مرورك وفعّل الإقرار.': 'Untuk mengonfirmasi penghapusan permanen akun {0}, ketik email akun dan kata sandi Anda lalu aktifkan pengakuan.',
  'بريد الحساب': 'Email akun',
  'أفهم أن حذف الحساب نهائي ولا يمكن التراجع عنه، وأن بياناتي المحلية ستبقى على هذا الجهاز.': 'Saya memahami bahwa menghapus akun bersifat permanen dan tidak dapat dibatalkan, dan data lokal saya akan tetap di perangkat ini.',
  'لم يكتمل الحذف؛ حسابك وجلستك وبياناتك المحلية كما هي.': 'Penghapusan tidak selesai; akun, sesi, dan data lokal Anda tidak berubah.',
  'حُذف حسابك نهائيًا. بياناتك المحلية على هذا الجهاز كما هي، واستخدامك كضيف كامل ومجاني.': 'Akun Anda telah dihapus permanen. Data lokal Anda di perangkat ini tidak berubah, dan penggunaan tamu Anda lengkap dan gratis.',
  'تعذّر مسح جلسة الحساب من مخزن هذا الجهاز الآمن؛ سجّل الخروج أو استخدم «حذف كل البيانات» في الإعدادات لمسحها.': 'Sesi akun tidak dapat dihapus dari penyimpanan aman perangkat ini; keluarlah atau gunakan "Hapus semua data" di Pengaturan untuk menghapusnya.',
  'متابعة الحذف': 'Lanjutkan penghapusan',
  'رجوع': 'Kembali',
  'جارٍ حذف الحساب…': 'Menghapus akun…',
  'المزامنة غير مهيأة في هذا البناء بعد؛ تقدمك على جهازك واستخدامك كضيف كامل.': 'Sinkronisasi belum disiapkan dalam build ini; kemajuan Anda tetap di perangkat dan penggunaan tamu lengkap.',
  'سجّل الدخول أولًا لمزامنة تقدمك؛ استخدامك كضيف كامل وتقدمك على جهازك.': 'Masuk terlebih dahulu untuk menyinkronkan kemajuan Anda; penggunaan tamu lengkap dan kemajuan Anda tetap di perangkat.',
  'حالة المزامنة على هذا الجهاز مرتبطة بحساب آخر، فلم تُزامَن أي بيانات حمايةً لتقدمك. يمكنك إعادة ضبط حالة المزامنة بعد قراءة التنبيه.': 'Status sinkronisasi di perangkat ini terhubung ke akun lain, jadi tidak ada yang disinkronkan demi melindungi kemajuan Anda. Anda dapat mengatur ulang status sinkronisasi setelah membaca pemberitahuan.',
  'حالة المزامنة المحفوظة على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن أي بيانات. يمكنك إعادة ضبطها بعد قراءة التنبيه؛ تقدمك المحلي لن يُحذف.': 'Status sinkronisasi tersimpan di perangkat ini rusak atau dari versi yang tidak dikenal, jadi tidak ada yang disinkronkan. Anda dapat mengatur ulangnya setelah membaca pemberitahuan; kemajuan lokal Anda tidak akan dihapus.',
  'تعذّر الوصول إلى خادم المزامنة؛ تحقق من الاتصال ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Tidak dapat menjangkau server sinkronisasi; periksa koneksi Anda lalu coba lagi. Kemajuan lokal Anda tidak berubah.',
  'محاولات مزامنة كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Terlalu banyak percobaan sinkronisasi dalam waktu singkat; tunggu sebentar lalu coba lagi. Kemajuan lokal Anda tidak berubah.',
  'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة. تقدمك المحلي كما هو.': 'Sesi Anda telah berakhir atau ditolak server; masuk lagi lalu coba lagi. Kemajuan lokal Anda tidak berubah.',
  'حدث خطأ في خادم المزامنة؛ أعد المحاولة بعد قليل. تقدمك المحلي كما هو.': 'Terjadi kesalahan di server sinkronisasi; coba lagi nanti. Kemajuan lokal Anda tidak berubah.',
  'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ تقدمك المحلي كما هو. أعد المحاولة لاحقًا.': 'Data tak terduga tiba dari server dan ditolak sepenuhnya; kemajuan lokal Anda tidak berubah. Coba lagi nanti.',
  'تعذّر حفظ حالة المزامنة على هذا الجهاز؛ أعد المحاولة وستتقارب المزامنة بأمان دون فقدان تقدمك.': 'Status sinkronisasi tidak dapat disimpan di perangkat ini; coba lagi dan sinkronisasi akan menyatu dengan aman tanpa kehilangan kemajuan Anda.',
  'إعادة ضبط حالة المزامنة؟': 'Atur ulang status sinkronisasi?',
  'لن يُحذف تقدمك على هذا الجهاز ولن تُرسل أي بيانات الآن. لكن عند أول مزامنة تالية سيُدمج تقدم هذا الجهاز الحالي مع حسابك الحالي وقد يُرفع إليه، فلا تتابع إن كان هذا التقدم يخص شخصًا آخر.': 'Kemajuan Anda di perangkat ini tidak akan dihapus dan tidak ada yang dikirim sekarang. Namun pada sinkronisasi berikutnya, kemajuan perangkat ini saat ini akan digabungkan dengan akun Anda saat ini dan mungkin diunggah ke sana, jadi jangan lanjutkan jika kemajuan ini milik orang lain.',
  'إعادة الضبط': 'Atur ulang',
  'جارٍ مزامنة تقدمك… لا تغلق التطبيق حتى تنتهي.':
      'Menyinkronkan kemajuan Anda… jangan tutup aplikasi sampai selesai.',
  'جارٍ التحقق من جلستك قبل إتاحة المزامنة…':
      'Memeriksa sesi Anda sebelum mengaktifkan sinkronisasi…',
  'جارٍ تنفيذ عملية حساب…': 'Memproses akun Anda…',
  'غير مسجّل الدخول: المزامنة متاحة بعد تسجيل الدخول فقط، واستخدامك كضيف كامل وتقدمك محفوظ على جهازك.': 'Belum masuk: sinkronisasi hanya tersedia setelah masuk, penggunaan tamu lengkap, dan kemajuan Anda tersimpan di perangkat.',
  'نجحت المزامنة في {0}.': 'Sinkronisasi berhasil pada {0}.',
  'جاهز للمزامنة. لن يحدث شيء حتى تضغط الزر؛ لا مزامنة تلقائية.': 'Siap menyinkronkan. Tidak ada yang terjadi sampai Anda mengetuk tombol; tidak ada sinkronisasi otomatis.',
  'مزامنة تقدمي': 'Sinkronkan kemajuan saya',
  'تُزامَن فقط الآيات المحفوظة والإشارات المرجعية وآخر موضع قراءة وخطة الحفظ وإحصاءات نشاط يومية مجمّعة لحسابك، ولا تُزامَن العائلة أو إعدادات التطبيق أو الأذكار أو ملحوظات الأخطاء أو التسجيلات أو إشارات تسميع الذكاء الاصطناعي.': 'Hanya ayat yang dihafal, penanda, posisi bacaan terakhir, rencana hafalan, dan statistik aktivitas harian teragregasi akun Anda yang disinkronkan. Keluarga, pengaturan aplikasi, zikir, catatan kesalahan, rekaman, dan sinyal setoran AI tidak disinkronkan.',
  'مزامنة خطة الحفظ والإحصاءات غير مفعّلة على الخادم بعد؛ زومنت آياتك وموضعك فقط، وخطتك وإحصاءاتك على جهازك كما هي.': 'Sinkronisasi rencana hafalan dan statistik belum diaktifkan di server; hanya ayat dan posisi Anda yang disinkronkan, dan rencana serta statistik Anda tetap di perangkat sebagaimana adanya.',
  'خطة الحفظ على هذا الجهاز تالفة أو من إصدار غير معروف، فلم تُزامَن ولم تُمسّ؛ زومنت آياتك وموضعك وإحصاءاتك.': 'Rencana hafalan di perangkat ini rusak atau dari versi yang tidak dikenal, jadi tidak disinkronkan dan tidak disentuh; ayat, posisi, dan statistik Anda telah disinkronkan.',
  'خطة الحفظ على هذا الجهاز أكبر من حدّ المزامنة، فبقيت محلية كاملة ولم تُزامَن؛ زومنت آياتك وموضعك وإحصاءاتك.': 'Rencana hafalan di perangkat ini lebih besar dari batas sinkronisasi, jadi tetap sepenuhnya lokal dan tidak disinkronkan; ayat, posisi, dan statistik Anda telah disinkronkan.',
  'زومنت خطة الحفظ وإحصاءات النشاط اليومية أيضًا.': 'Rencana hafalan dan statistik aktivitas harian Anda juga telah disinkronkan.',
  'آخر مزامنة ناجحة: {0}': 'Sinkronisasi berhasil terakhir: {0}',
  'رُفعت {0} علامة ونُزّلت {1} علامة.':
      '{0} tanda diunggah dan {1} tanda diunduh.',
  'حُذفت {0} علامة على هذا الجهاز و{1} على الخادم احترامًا لحذف صريح من أحد أجهزتك.': '{0} tanda dihapus di perangkat ini dan {1} di server, menghormati penghapusan eksplisit dari salah satu perangkat Anda.',
  'غيّرت تقدمك أثناء المزامنة؛ حُفظ تعديلك على هذا الجهاز وسيُزامَن عند ضغطك الزر مجددًا.': 'Anda mengubah kemajuan selama sinkronisasi; perubahan Anda tersimpan di perangkat ini dan akan disinkronkan saat Anda mengetuk tombol lagi.',
  'جارٍ مزامنة التقدم…': 'Menyinkronkan kemajuan…',
  'مزامنة التقدم مجددًا': 'Sinkronkan kemajuan lagi',
  'مزامنة التقدم الآن': 'Sinkronkan kemajuan sekarang',
  'إعادة ضبط حالة المزامنة': 'Atur ulang status sinkronisasi',
  'استخدامك كضيف كامل ومجاني دائمًا، وبياناتك على جهازك. الحساب اختياري فقط لمزامنة تقدمك عند ضغطك زر المزامنة بنفسك، ولا شيء في التطبيق محجوب خلفه.': 'Penggunaan tamu Anda selalu lengkap dan gratis, dan data Anda tetap di perangkat. Akun hanya opsional untuk menyinkronkan kemajuan Anda saat Anda sendiri mengetuk tombol sinkronisasi, dan tidak ada apa pun di aplikasi yang terkunci di baliknya.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, dan keluarga Anda tetap hanya di perangkat ini. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, keluarga Anda tetap hanya di perangkat ini, dan pemulihan kata sandi serta penghapusan akun belum diaktifkan dalam build ini, jadi tidak ada email yang dikirim dan tidak ada akun yang benar-benar dihapus. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك على هذا الجهاز فقط، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, keluarga Anda tetap hanya di perangkat ini, dan sebagian layanan akun (pemulihan kata sandi atau penghapusan akun) belum diaktifkan dalam build ini. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'جلستك محفوظة في مخزن جهازك الآمن. عائلتك ما زالت على هذا الجهاز فقط، وتقدمك لا يُزامَن إلا عند ضغطك زر المزامنة أدناه.': 'Sesi Anda disimpan di penyimpanan aman perangkat Anda. Keluarga Anda masih hanya di perangkat ini, dan kemajuan Anda hanya disinkronkan saat Anda mengetuk tombol sinkronisasi di bawah.',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب، ومنها تقدمك المُزامَن إن كنت قد زامنته. عائلتك ليست على الخادم.': 'Dihapus permanen di server: akun, email, sesi, dan data server apa pun yang terhubung ke akun Anda, termasuk kemajuan tersinkron jika Anda menyinkronkannya. Keluarga Anda tidak ada di server.',
  'بيانات العائلة محفوظة على هذا الجهاز فقط حتى الآن، حتى مع تسجيل الدخول؛ مزامنة العائلة لم تُفعَّل بعد. استخدم التصدير المحمي بكلمة مرور لنقلها أو حفظ نسخة احتياطية.': 'Data keluarga tersimpan hanya di perangkat ini untuk saat ini, bahkan saat masuk; sinkronisasi keluarga belum diaktifkan. Gunakan ekspor terlindungi kata sandi untuk memindahkannya atau menyimpan cadangan.',
  'حذف الحساب نهائيًا': 'Hapus akun permanen',
  'أنا ولي أمر الطفل، وأوافق على إنشاء هذا الملف المحلي على هذا الجهاز.': 'Saya wali anak ini, dan saya setuju membuat profil lokal ini di perangkat ini.',
  'يلزم تأكيد موافقة ولي الأمر للمتابعة.':
      'Konfirmasi persetujuan wali diperlukan untuk melanjutkan.',
  'احتفظ بالرقم السري: إن نسيته، أغلق التطبيق وافتحه من جديد ثم احذف بيانات «وضع الأطفال» وحدها من الإعدادات ← الخصوصية، وأعد الإعداد. بقية بياناتك لا تُمس.': 'Simpan PIN baik-baik: jika lupa, tutup dan buka lagi aplikasi, lalu hapus hanya data "Mode anak" dari Pengaturan → Privasi dan atur ulang. Data Anda yang lain tidak tersentuh.',
  'اختر رقمًا أقل توقّعًا: لا أرقام متطابقة ولا متسلسلة مثل ١٢٣٤.': 'Pilih PIN yang lebih sulit ditebak: tanpa digit berulang atau berurutan seperti 1234.',
  'الاسم المستعار حتى ٣٠ حرفًا.': 'Nama panggilan maksimal 30 karakter.',
  'حذف ملف الطفل؟': 'Hapus profil anak?',
  'سيُحذف ملف الطفل ونجومه وتقدمه ورقم ولي الأمر من هذا الجهاز نهائيًا، ولا يمكن التراجع.': 'Profil anak, bintang, kemajuan, dan PIN orang tua akan dihapus permanen dari perangkat ini. Ini tidak dapat dibatalkan.',
  'أنا ولي أمر هذا الابن/الابنة أو أضيفه بموافقة ولي أمره.': 'Saya wali anak ini, atau saya menambahkannya dengan persetujuan walinya.',
  'يلزم تأكيد موافقة ولي الأمر قبل إضافة ابن/ابنة.':
      'Konfirmasi persetujuan wali diperlukan sebelum menambahkan anak.',
  'ولي الأمر يجب أن يكون بالغًا (١٨ سنة فأكثر) إن ذُكر عمره.':
      'Wali harus dewasa (18 tahun ke atas) jika usianya disebutkan.',
  'يوجد أبناء بلا ولي أمر مسجَّل: أضف فردًا بدور «ولي أمر» لمتابعتهم والإشراف عليهم.': 'Ada anak tanpa wali terdaftar: tambahkan anggota dengan peran "Wali" untuk mengikuti dan mengawasi mereka.',
  'حذف بيانات {0}؟': 'Hapus data {0}?',
  'ستُحذف هذه البيانات من هذا الجهاز نهائيًا وحدها، ولا تُمس بقية بياناتك. لا يمكن التراجع.': 'Hanya data ini yang akan dihapus permanen dari perangkat ini; data Anda yang lain tidak tersentuh. Ini tidak dapat dibatalkan.',
  'حذف هذه البيانات وحدها': 'Hapus hanya data ini',
  'حُذفت بيانات {0}.': 'Data {0} dihapus.',
  // عائلة الخادم وموافقة مشاركة تقدم الطفل (family_sync_page.dart).
  'مزامنة العائلة غير مهيأة في هذا البناء بعد؛ عائلتك على جهازك واستخدامك كضيف كامل.': 'Sinkronisasi keluarga belum dikonfigurasi dalam build ini; keluarga Anda tetap di perangkat dan penggunaan tamu Anda lengkap.',
  'سجّل الدخول أولًا لاستخدام عائلة الخادم؛ استخدامك كضيف كامل وعائلتك المحلية على جهازك.': 'Masuk terlebih dahulu untuk menggunakan keluarga server; penggunaan tamu Anda lengkap dan keluarga lokal Anda tetap di perangkat.',
  'تحقق من المدخلات: الاسم والعمر والأرقام ضمن الحدود الموضحة، ثم أعد المحاولة.': 'Periksa masukan: nama, usia, dan angka dalam batas yang ditampilkan, lalu coba lagi.',
  'تعذّر الوصول إلى خادم العائلة؛ تحقق من الاتصال ثم أعد المحاولة. بياناتك المحلية كما هي.': 'Tidak dapat mencapai server keluarga; periksa koneksi dan coba lagi. Data lokal Anda tidak berubah.',
  'محاولات كثيرة في وقت قصير؛ انتظر قليلًا ثم أعد المحاولة.': 'Terlalu banyak percobaan dalam waktu singkat; tunggu sebentar dan coba lagi.',
  'انتهت جلستك أو رفضها الخادم؛ سجّل الدخول مجددًا ثم أعد المحاولة.':
      'Sesi Anda berakhir atau ditolak server; masuk lagi dan coba lagi.',
  'الخادم رفض هذا الفعل لصلاحيتك في هذه العائلة؛ حدّث القائمة ثم تحقق من دورك.': 'Server menolak tindakan ini untuk peran Anda di keluarga ini; muat ulang daftar dan periksa peran Anda.',
  'حدث خطأ في خادم العائلة؛ أعد المحاولة بعد قليل.':
      'Terjadi kesalahan server keluarga; coba lagi sebentar lagi.',
  'وصلت بيانات غير متوقعة من الخادم فرفضناها كاملة؛ أعد المحاولة لاحقًا.': 'Data tak terduga tiba dari server sehingga kami menolaknya sepenuhnya; coba lagi nanti.',
  'لا موافقة نشطة على مشاركة تقدم هذا الطفل، فلم يُرفع شيء. امنح الموافقة الصريحة أولًا إن أردت المشاركة.': 'Tidak ada persetujuan aktif untuk membagikan kemajuan anak ini, jadi tidak ada yang diunggah. Berikan persetujuan eksplisit terlebih dahulu jika Anda ingin berbagi.',
  'موافقة مشاركة تقدم الأطفال غير مفعّلة على الخادم بعد، فلا يُرفع تقدم أي طفل. إدارة العائلة والدعوات تعمل، والمشاركة تنتظر تفعيل الموافقة خادميًا.': 'Persetujuan berbagi kemajuan anak belum diaktifkan di server, jadi kemajuan anak mana pun tidak diunggah. Pengelolaan keluarga dan undangan berfungsi; berbagi menunggu persetujuan diaktifkan di server.',
  'هذا الحساب لا يملك منح هذه الموافقة أو تأكيدها أو إلغاءها؛ حدّث القائمة وتحقق من الدور.': 'Akun ini tidak dapat memberikan, mengonfirmasi, atau mencabut persetujuan ini; muat ulang daftar dan periksa peran.',
  'كود الدعوة غير صالح أو منتهٍ أو استُخدم من قبل؛ اطلب كودًا جديدًا من ولي الأمر.': 'Kode undangan tidak valid, kedaluwarsa, atau sudah digunakan; minta kode baru dari wali.',
  'أنت عضو في هذه العائلة أصلًا؛ حدّث القائمة لتراها.': 'Anda sudah menjadi anggota keluarga ini; muat ulang daftar untuk melihatnya.',
  'هذا آخر ولي أمر في العائلة، فلا يُزال ولا يُخفَض دوره. ادعُ ولي أمر آخر أولًا أو احذف العائلة.': 'Ini wali terakhir dalam keluarga, jadi tidak dapat dihapus atau diturunkan perannya. Undang wali lain terlebih dahulu atau hapus keluarga.',
  'بلغت حدًا خادميًا (أعضاء العائلة أو عدد عائلات ولي الأمر)؛ احذف ما لا تحتاجه ثم أعد المحاولة.': 'Anda mencapai batas server (anggota keluarga atau keluarga wali); hapus yang tidak diperlukan dan coba lagi.',
  'النقاط وهدف الورد بيد ولي الأمر وقد تغيّرا على الخادم؛ حدّث القائمة ثم أعد المحاولة.': 'Poin dan target wirid dikendalikan wali dan berubah di server; muat ulang daftar dan coba lagi.',
  'حدث تعارض على الخادم أثناء الفعل؛ حدّث القائمة ثم أعد المحاولة.': 'Terjadi konflik server selama tindakan; muat ulang daftar dan coba lagi.',
  'لم يعد هذا العنصر موجودًا على الخادم، ربما حُذف من جهاز آخر؛ حدّث القائمة.': 'Item ini tidak lagi ada di server, mungkin dihapus dari perangkat lain; muat ulang daftar.',
  'عائلة الخادم (اختيارية)': 'Keluarga server (opsional)',
  'عائلة مستقلة على الخادم لأولياء الأمور والأبناء المرتبطين بحسابات، بأفعال صريحة فقط. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا من هنا، وتقدم أي طفل لا يُشارك إلا بموافقة صريحة مسجلة يمكن إلغاؤها وحذف ملخصها في أي وقت.': 'Keluarga server terpisah untuk wali dan anak yang terhubung akun, hanya dengan tindakan eksplisit. Keluarga lokal Anda di perangkat ini tidak pernah diunggah dari sini, dan kemajuan anak mana pun hanya dibagikan dengan persetujuan eksplisit tercatat yang dapat dicabut dan ringkasannya dihapus kapan saja.',
  'جارٍ تنفيذ فعل العائلة على الخادم…':
      'Menjalankan tindakan keluarga di server…',
  'القائمة المعروضة قديمة لأن إعادة تحميلها فشلت؛ حدّثها قبل أي فعل جديد.': 'Daftar yang ditampilkan sudah usang karena pemuatan ulang gagal; muat ulang sebelum tindakan baru apa pun.',
  'حُمّلت عائلاتك من الخادم.': 'Keluarga Anda dimuat dari server.',
  'تحميل عائلاتي من الخادم': 'Muat keluarga saya dari server',
  'تحديث القائمة': 'Muat ulang daftar',
  'إنشاء عائلة خادمية': 'Buat keluarga server',
  'قبول دعوة': 'Terima undangan',
  'لا عائلات خادمية لهذا الحساب بعد. أنشئ عائلة أو اقبل دعوة ولي أمر.': 'Belum ada keluarga server untuk akun ini. Buat keluarga atau terima undangan wali.',
  'أنت ولي أمر': 'Anda adalah wali',
  'أنت ابن/ابنة': 'Anda adalah anak',
  'إعادة تسمية': 'Ganti nama',
  'إضافة طفل بلا حساب': 'Tambah anak tanpa akun',
  'دعوة بحساب': 'Undang dengan akun',
  'مغادرة العائلة': 'Keluar dari keluarga',
  'حذف العائلة': 'Hapus keluarga',
  'الدعوات القائمة': 'Undangan aktif',
  'طفل يديره ولي أمر (بلا حساب)': 'Anak dikelola wali (tanpa akun)',
  'طفل مرتبط بحساب': 'Anak terhubung akun',
  '{0} (أنت)': '{0} (Anda)',
  '{0} سنة': '{0} tahun',
  'لا ملخص تقدم مشارك على الخادم.':
      'Tidak ada ringkasan kemajuan bersama di server.',
  'ملخص موجود على الخادم لكنه محجوب حتى تفعيل موافقة مشاركة نشطة.': 'Ringkasan ada di server tetapi ditahan sampai persetujuan berbagi aktif berlaku.',
  'موافقة مشاركة نشطة منذ {0}': 'Persetujuan berbagi aktif sejak {0}',
  'بانتظار تأكيد ولي الأمر بعد منح صاحب المقعد':
      'Menunggu konfirmasi wali setelah pemilik kursi memberikan persetujuan',
  'لا موافقة مشاركة: تقدم هذا الطفل لا يُرفع':
      'Tidak ada persetujuan berbagi: kemajuan anak ini tidak diunggah',
  'الموافقة غير مفعّلة خادميًا بعد: لا مشاركة':
      'Persetujuan belum diaktifkan di server: tidak ada berbagi',
  'دعوة بدور ولي أمر': 'Undangan dengan peran wali',
  'دعوة بدور ابن/ابنة': 'Undangan dengan peran anak',
  'صالحة حتى {0} • استخدام واحد': 'Berlaku sampai {0} • sekali pakai',
  'منتهية أو مستخدمة • انتهت {0}': 'Kedaluwarsa atau terpakai • berakhir {0}',
  'إلغاء الدعوة': 'Cabut undangan',
  'إلغاء هذه الدعوة؟': 'Cabut undangan ini?',
  'سيتوقف كودها عن العمل فورًا ولا يستطيع أحد الانضمام به. يمكنك إنشاء دعوة جديدة عند الحاجة.': 'Kodenya berhenti bekerja seketika dan tidak ada yang dapat bergabung dengannya. Anda dapat membuat undangan baru bila perlu.',
  'أُلغيت الدعوة.': 'Undangan dicabut.',
  'منح موافقة مشاركة التقدم': 'Berikan persetujuan berbagi kemajuan',
  'تأكيد موافقة ولي الأمر': 'Konfirmasi persetujuan wali',
  'إلغاء الموافقة وحذف الملخص': 'Cabut persetujuan dan hapus ringkasan',
  'تحديث الملخص المشارك': 'Perbarui ringkasan bersama',
  'حذف الملخص من الخادم': 'Hapus ringkasan dari server',
  'تعديل الاسم/العمر': 'Ubah nama/usia',
  'ترقية إلى ولي أمر': 'Naikkan menjadi wali',
  'خفض إلى ابن/ابنة': 'Turunkan menjadi anak',
  'فك ربط الحساب': 'Putuskan tautan akun',
  'إزالة من العائلة': 'Keluarkan dari keluarga',
  'إجراءات {0}': 'Tindakan untuk {0}',
  'تأكيد موافقة ولي الأمر؟': 'Konfirmasi persetujuan wali?',
  'منح صاحب المقعد موافقته على مشاركة ملخص تقدمه (آيات محفوظة وورد ونقاط فقط) مع أولياء أمور هذه العائلة. تأكيدك كولي أمر يفعّل المشاركة، ويمكن إلغاؤها وحذف الملخص في أي وقت.': 'Pemilik kursi memberikan persetujuan untuk membagikan ringkasan kemajuannya (ayat hafalan, wirid, dan poin saja) dengan wali keluarga ini. Konfirmasi Anda sebagai wali mengaktifkan berbagi, dan dapat dicabut serta ringkasannya dihapus kapan saja.',
  'تأكيد الموافقة': 'Konfirmasi persetujuan',
  'فُعّلت موافقة مشاركة التقدم.': 'Persetujuan berbagi kemajuan diaktifkan.',
  'إلغاء الموافقة وحذف الملخص؟': 'Cabut persetujuan dan hapus ringkasan?',
  'ستتوقف مشاركة تقدم هذا الطفل فورًا ويُحذف ملخصه من الخادم نهائيًا. البيانات المحلية على الأجهزة لا تُمس، ويمكن منح موافقة جديدة لاحقًا.': 'Berbagi kemajuan anak ini berhenti seketika dan ringkasannya dihapus permanen dari server. Data lokal di perangkat tidak disentuh, dan persetujuan baru dapat diberikan nanti.',
  'إلغاء وحذف': 'Cabut dan hapus',
  'أُلغيت الموافقة وحُذف الملخص من الخادم.':
      'Persetujuan dicabut dan ringkasan dihapus dari server.',
  'حذف الملخص من الخادم؟': 'Hapus ringkasan dari server?',
  'سيُحذف ملخص التقدم المشارك لهذا العضو من الخادم، وتبقى الموافقة كما هي فيمكن دفع ملخص جديد لاحقًا. البيانات المحلية لا تُمس.': 'Ringkasan kemajuan bersama anggota ini akan dihapus dari server, dan persetujuan tetap sehingga ringkasan baru dapat dikirim nanti. Data lokal tidak disentuh.',
  'حذف الملخص': 'Hapus ringkasan',
  'حُذف الملخص من الخادم.': 'Ringkasan dihapus dari server.',
  'ترقية إلى ولي أمر؟': 'Naikkan menjadi wali?',
  'سيصبح هذا الحساب ولي أمر في العائلة: يرى ملخصات الأبناء المشاركة بموافقة، ويدير الأعضاء والدعوات. لا ترقية إلا لحساب تثق به تمامًا.': 'Akun ini menjadi wali dalam keluarga: melihat ringkasan anak yang dibagikan dengan persetujuan dan mengelola anggota serta undangan. Hanya naikkan akun yang sepenuhnya Anda percaya.',
  'ترقية': 'Naikkan',
  'رُقّي العضو إلى ولي أمر.': 'Anggota dinaikkan menjadi wali.',
  'خفض إلى ابن/ابنة؟': 'Turunkan menjadi anak?',
  'سيفقد هذا الحساب صلاحيات ولي الأمر، ويُحذف ملخص تقدمه المشارك وموافقته إن وجدت لأن أساس المشاركة تغيّر. آخر ولي أمر لا يُخفَض.': 'Akun ini kehilangan kuasa wali, dan ringkasan kemajuan bersama serta persetujuannya, jika ada, dihapus karena dasar berbagi berubah. Wali terakhir tidak dapat diturunkan.',
  'خفض الدور': 'Turunkan peran',
  'خُفض دور العضو إلى ابن/ابنة.': 'Peran anggota diturunkan menjadi anak.',
  'فك ربط الحساب؟': 'Putuskan tautan akun?',
  'سيصبح المقعد طفلًا يديره ولي أمر بلا حساب، وتُحذف موافقة المشاركة وملخص التقدم من الخادم لأن أساس الموافقة تغيّر. حساب الطفل وتقدمه الشخصي لا يُمسّان.': 'Kursi menjadi anak yang dikelola wali tanpa akun, dan persetujuan berbagi serta ringkasan kemajuan dihapus dari server karena dasar persetujuan berubah. Akun anak dan kemajuan pribadinya tidak disentuh.',
  'فك الربط': 'Putuskan tautan',
  'فُك ربط الحساب عن المقعد.': 'Akun diputuskan dari kursi.',
  'إزالة من العائلة؟': 'Keluarkan dari keluarga?',
  'سيُحذف مقعد هذا العضو وملخص تقدمه وموافقته من الخادم نهائيًا. إن كان مرتبطًا بحساب بقي حسابه وتقدمه الشخصي كما هما خارج العائلة.': 'Kursi anggota ini, ringkasan kemajuan, dan persetujuannya dihapus permanen dari server. Jika terhubung akun, akun dan kemajuan pribadinya tetap di luar keluarga.',
  'إزالة العضو': 'Keluarkan anggota',
  'أُزيل العضو من العائلة.': 'Anggota dikeluarkan dari keluarga.',
  'مغادرة هذه العائلة؟': 'Keluar dari keluarga ini?',
  'ستفقد صلاحيات ولي الأمر في هذه العائلة. إن كنت آخر ولي أمر فلن تتم المغادرة: ادعُ ولي أمر آخر أولًا أو احذف العائلة. حسابك وتقدمك الشخصي لا يُمسّان.': 'Anda kehilangan kuasa wali di keluarga ini. Jika Anda wali terakhir, keluar tidak akan terjadi: undang wali lain terlebih dahulu atau hapus keluarga. Akun dan kemajuan pribadi Anda tidak disentuh.',
  'سيُحذف مقعدك وملخص تقدمك المشارك وموافقتك من هذه العائلة نهائيًا. حسابك وتقدمك الشخصي على جهازك لا يُمسّان.': 'Kursi Anda, ringkasan kemajuan bersama, dan persetujuan Anda dihapus permanen dari keluarga ini. Akun dan kemajuan pribadi Anda di perangkat tidak disentuh.',
  'مغادرة': 'Keluar',
  'غادرت العائلة.': 'Anda keluar dari keluarga.',
  'ستصبح ولي أمر هذه العائلة. لا يُرفع أي تقدم طفل عند الإنشاء؛ المشاركة لاحقًا بموافقة صريحة لكل طفل.': 'Anda menjadi wali keluarga ini. Tidak ada kemajuan anak yang diunggah saat pembuatan; berbagi nanti memerlukan persetujuan eksplisit per anak.',
  'اسم العائلة': 'Nama keluarga',
  'اسمك في العائلة (اختياري)': 'Nama Anda dalam keluarga (opsional)',
  'اسم العائلة مطلوب ضمن الحد الموضح.':
      'Nama keluarga dalam batas yang ditampilkan diperlukan.',
  'أُنشئت العائلة الخادمية.': 'Keluarga server dibuat.',
  'إنشاء العائلة': 'Buat keluarga',
  'قبول دعوة عائلة': 'Terima undangan keluarga',
  'قبول الدعوة انضمام إلى العائلة فقط، وليس موافقة على مشاركة تقدمك. لن يُشارك ملخص تقدمك إلا بموافقة صريحة منفصلة منك، ويمكنك مغادرة العائلة في أي وقت.': 'Menerima undangan hanya bergabung dengan keluarga, bukan persetujuan membagikan kemajuan Anda. Ringkasan kemajuan Anda hanya dibagikan dengan persetujuan eksplisit terpisah dari Anda, dan Anda dapat keluar dari keluarga kapan saja.',
  'كود الدعوة': 'Kode undangan',
  'انضممت إلى العائلة. تقدمك غير مشارك حتى تمنح موافقة صريحة.': 'Anda bergabung dengan keluarga. Kemajuan Anda tidak dibagikan sampai Anda memberikan persetujuan eksplisit.',
  'انضمام': 'Bergabung',
  'إعادة تسمية العائلة': 'Ganti nama keluarga',
  'أُعيدت تسمية العائلة.': 'Nama keluarga diganti.',
  'حذف العائلة نهائيًا؟': 'Hapus keluarga permanen?',
  'سيُحذف من الخادم نهائيًا: العائلة وكل مقاعدها وملخصات تقدمها وموافقاتها ودعواتها. حسابات الأعضاء وتقدمهم الشخصي وبياناتهم المحلية لا تُمس. اكتب اسم العائلة للتأكيد.': 'Dihapus permanen dari server: keluarga dan semua kursi, ringkasan kemajuan, persetujuan, dan undangannya. Akun anggota, kemajuan pribadi, dan data lokal mereka tidak disentuh. Ketik nama keluarga untuk konfirmasi.',
  'حُذفت العائلة من الخادم.': 'Keluarga dihapus dari server.',
  'حذف العائلة نهائيًا': 'Hapus keluarga permanen',
  'مقعد لطفل قاصر تديره أنت بلا حساب له. إضافة المقعد وحدها لا ترفع أي تقدم؛ المشاركة بعدها بموافقة صريحة منفصلة. البالغ ينضم بدعوة بحسابه ويوافق بنفسه.': 'Kursi untuk anak di bawah umur yang Anda kelola, tanpa akun untuknya. Menambah kursi saja tidak mengunggah kemajuan apa pun; berbagi setelah itu memerlukan persetujuan eksplisit terpisah. Orang dewasa bergabung dengan undangan memakai akunnya dan menyetujui sendiri.',
  'اسم الطفل': 'Nama anak',
  'أنا ولي أمر هذا الطفل القاصر، وأضيفه بموافقتي كولي أمره.': 'Saya wali anak di bawah umur ini, dan saya menambahkannya dengan persetujuan saya sebagai walinya.',
  'تحقق من اسم الطفل وعمره: قاصر دون ١٨ إن ذُكر العمر.': 'Periksa nama dan usia anak: di bawah umur di bawah 18 jika usia disebutkan.',
  'أُضيف مقعد الطفل. تقدمه غير مشارك حتى تمنح موافقة صريحة.': 'Kursi anak ditambahkan. Kemajuannya tidak dibagikan sampai Anda memberikan persetujuan eksplisit.',
  'إضافة الطفل': 'Tambah anak',
  'تغيير العمر قد يغيّر أساس موافقة المشاركة فيحذف الخادم الموافقة أو الملخص حمايةً للطفل، ويلزم منح جديد صريح عند الحاجة.': 'Mengubah usia dapat mengubah dasar persetujuan berbagi, sehingga server menghapus persetujuan atau ringkasan untuk melindungi anak, dan pemberian baru yang eksplisit diperlukan bila dibutuhkan.',
  'تحقق من الاسم والعمر ضمن الحدود الموضحة.':
      'Periksa nama dan usia dalam batas yang ditampilkan.',
  'حُدّث العضو.': 'Anggota diperbarui.',
  'كود أحادي الاستخدام ينضم به حساب واحد بالدور المختار. من يملك الكود يستطيع الانضمام حتى انتهائه، فشاركه مع صاحبه فقط. الانضمام لا يشارك تقدم المنضم؛ الموافقة خطوة منفصلة منه.': 'Kode sekali pakai yang digunakan satu akun untuk bergabung dengan peran terpilih. Siapa pun yang memegang kode dapat bergabung sampai kedaluwarsa, jadi bagikan hanya kepada pemiliknya. Bergabung tidak membagikan kemajuan yang bergabung; persetujuan adalah langkah terpisah darinya.',
  'حساس ككلمة مرور: يرى ملخصات الأبناء المشاركة ويدير العائلة.': 'Sensitif seperti kata sandi: melihat ringkasan anak yang dibagikan dan mengelola keluarga.',
  'صلاحية الكود': 'Masa berlaku kode',
  '٢٤ ساعة': '24 jam',
  '٤٨ ساعة': '48 jam',
  '٧ أيام': '7 hari',
  'إنشاء الكود': 'Buat kode',
  'يُعرض هذا الكود مرة واحدة ولا يُحفظ على الجهاز. شاركه مع صاحب الدعوة فقط، وألغِ الدعوة من القائمة إن وصل لغيره.': 'Kode ini ditampilkan sekali dan tidak disimpan di perangkat. Bagikan hanya kepada yang diundang, dan cabut undangan dari daftar jika sampai ke orang lain.',
  'نُسخ الكود.': 'Kode disalin.',
  'نسخ الكود': 'Salin kode',
  'تم': 'Selesai',
  'موافقة مشاركة تقدم الطفل': 'Persetujuan berbagi kemajuan anak',
  'بصفتك ولي أمر {0}، ستمنح موافقة صريحة على مشاركة ملخص تقدمه مع أولياء أمور هذه العائلة على الخادم.': 'Sebagai wali {0}, Anda akan memberikan persetujuan eksplisit untuk membagikan ringkasan kemajuannya dengan wali keluarga ini di server.',
  'ستمنح موافقة صريحة على مشاركة ملخص تقدمك مع أولياء أمور هذه العائلة على الخادم.': 'Anda akan memberikan persetujuan eksplisit untuk membagikan ringkasan kemajuan Anda dengan wali keluarga ini di server.',
  'يُشارك فقط: عدد الآيات المحفوظة، وهدف الورد ومنجزه، والنقاط. لا تُشارك الآيات المفصلة ولا التسجيلات ولا ملحوظات الأخطاء ولا الموقع، وتبقى بيانات الجهاز المحلية كما هي.': 'Yang dibagikan hanya: jumlah ayat hafalan, target dan capaian wirid, dan poin. Ayat terperinci, rekaman, catatan kesalahan, dan lokasi tidak dibagikan, dan data lokal perangkat tetap sebagaimana adanya.',
  'لأن العمر المذكور دون ١٨، لن تفعّل المشاركة إلا بعد تأكيد ولي أمر في العائلة أيضًا. ويمكن إلغاء الموافقة وحذف الملخص من الخادم في أي وقت.': 'Karena usia yang disebutkan di bawah 18, berbagi hanya aktif setelah wali keluarga juga mengonfirmasi. Persetujuan dapat dicabut dan ringkasan dihapus dari server kapan saja.',
  'يمكن إلغاء هذه الموافقة وحذف الملخص من الخادم في أي وقت، من صاحب المقعد أو أي ولي أمر في العائلة.': 'Persetujuan ini dapat dicabut dan ringkasan dihapus dari server kapan saja, oleh pemilik kursi atau wali keluarga mana pun.',
  'أنا ولي أمر هذا الطفل القاصر، وأوافق على مشاركة ملخص تقدمه كما هو موضح.': 'Saya wali anak di bawah umur ini, dan saya menyetujui berbagi ringkasan kemajuannya sebagaimana dijelaskan.',
  'أفهم ما سيُشارك ولمن، وأوافق على مشاركة ملخص تقدمي كما هو موضح.': 'Saya memahami apa yang akan dibagikan dan kepada siapa, dan saya menyetujui berbagi ringkasan kemajuan saya sebagaimana dijelaskan.',
  'سُجلت موافقتك وبانتظار تأكيد ولي الأمر.':
      'Persetujuan Anda tercatat dan menunggu konfirmasi wali.',
  'سُجلت موافقة المشاركة. لم يُرفع تقدم بعد؛ ادفع الملخص بفعل صريح.': 'Persetujuan berbagi tercatat. Belum ada kemajuan yang diunggah; kirim ringkasan dengan tindakan eksplisit.',
  'منح الموافقة': 'Berikan persetujuan',
  'سيُرفع هذا الملخص فقط إلى الخادم ويراه أولياء أمور العائلة. أرقامك المحلية على الجهاز لا تتغير.': 'Hanya ringkasan ini yang diunggah ke server dan dilihat wali keluarga. Angka lokal Anda di perangkat tidak berubah.',
  'هدف ورد اليوم بالآيات': 'Target wirid hari ini dalam ayat',
  'منجز ورد اليوم بالآيات': 'Wirid hari ini yang selesai dalam ayat',
  'نقاط تشجيعية': 'Poin penyemangat',
  'النقاط وهدف الورد يضبطهما ولي الأمر، فيبقيان كما هما على الخادم.': 'Poin dan target wirid diatur oleh wali, jadi tetap sebagaimana adanya di server.',
  'كل الحقول أرقام ضمن الحدود الموضحة.':
      'Semua kolom adalah angka dalam batas yang ditampilkan.',
  'رُفع الملخص المشارك إلى الخادم.': 'Ringkasan bersama diunggah ke server.',
  'رفع الملخص': 'Unggah ringkasan',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, keluarga lokal Anda di perangkat ini tidak pernah diunggah, dan keluarga server bekerja dengan tindakan eksplisit serta persetujuan berbagi per anak. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، وبعض خدمات الحساب (استعادة كلمة المرور أو حذف الحساب) غير مفعّلة في هذا البناء بعد. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, keluarga lokal Anda di perangkat ini tidak pernah diunggah, keluarga server bekerja dengan tindakan eksplisit serta persetujuan berbagi per anak, dan sebagian layanan akun (pemulihan kata sandi atau penghapusan akun) belum diaktifkan dalam build ini. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'حدود حالية صريحة: مزامنة التقدم بزر صريح فقط ولا مزامنة تلقائية، وعائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وعائلة الخادم بأفعال صريحة وموافقة مشاركة لكل طفل، واستعادة كلمة المرور وحذف الحساب غير مفعّلين في هذا البناء بعد فلا يُرسل بريد ولا يُحذف حساب فعليًا. تسجيل الخروج يمسح الجلسة من هذا الجهاز ولا يمسّ بياناتك المحلية.': 'Batas saat ini, secara jelas: sinkronisasi kemajuan hanya melalui tombol eksplisit tanpa sinkronisasi otomatis, keluarga lokal Anda di perangkat ini tidak pernah diunggah, keluarga server bekerja dengan tindakan eksplisit serta persetujuan berbagi per anak, dan pemulihan kata sandi serta penghapusan akun belum diaktifkan dalam build ini, jadi tidak ada email yang dikirim dan tidak ada akun yang benar-benar dihapus. Keluar akan menghapus sesi dari perangkat ini dan tidak menyentuh data lokal Anda.',
  'جلستك محفوظة في مخزن جهازك الآمن. عائلتك المحلية على هذا الجهاز لا تُرفع أبدًا، وتقدمك وعائلة الخادم لا يتحركان إلا بأفعالك الصريحة أدناه.': 'Sesi Anda disimpan di penyimpanan aman perangkat Anda. Keluarga lokal Anda di perangkat ini tidak pernah diunggah, dan kemajuan serta keluarga server Anda hanya bergerak dengan tindakan eksplisit Anda di bawah.',
  'يُحذف خادميًا نهائيًا: حسابك وبريدك وجلستك وأي بيانات خادمية مرتبطة بالحساب، ومنها تقدمك المُزامَن ومقاعدك في عائلات الخادم وموافقات منحتها ودعوات أنشأتها. إن كنت ولي الأمر الوحيد حُذفت العائلة كلها بملخصاتها، وإن بقي أولياء آخرون بقيت العائلة بدونك.': 'Dihapus permanen di server: akun, email, sesi, dan data server apa pun yang terhubung ke akun Anda, termasuk kemajuan tersinkron, kursi Anda di keluarga server, persetujuan yang Anda berikan, dan undangan yang Anda buat. Jika Anda satu-satunya wali, seluruh keluarga beserta ringkasannya dihapus; jika wali lain tetap ada, keluarga tetap tanpa Anda.',
  'بيانات العائلة المحلية هذه محفوظة على هذا الجهاز فقط ولا تُرفع أبدًا، حتى مع تسجيل الدخول. عائلة الخادم الاختيارية في قسم الحساب أعلاه مساحة مستقلة بأفعال صريحة وموافقة مشاركة لكل طفل. استخدم التصدير المحمي بكلمة مرور لنقل العائلة المحلية أو حفظ نسخة احتياطية.': 'Data keluarga lokal ini tersimpan hanya di perangkat ini dan tidak pernah diunggah, bahkan saat masuk. Keluarga server opsional di bagian akun di atas adalah ruang terpisah dengan tindakan eksplisit dan persetujuan berbagi per anak. Gunakan ekspor terlindungi kata sandi untuk memindahkan keluarga lokal atau menyimpan cadangan.',
  // Quiz generated questions (prompt/explanation/source/options),
  // adhkar category titles, and ExamsPage topic chips: interface
  // chrome around religious content, localized like the rest of the
  // UI; ayah/dhikr quotes themselves stay Arabic RTL.
  'أكمل الآية:': 'Lengkapi ayatnya:',
  'الآية كاملة: «{0}» — سورة {1}، الآية {2}.':
      'Ayat lengkapnya: “{0}” — Surah {1}, ayat {2}.',
  'سورة {0}، الآية {1} — المصحف المحلي': 'Surah {0}, ayat {1} — mushaf lokal',
  'هذه الآية من أي سورة؟': 'Ayat ini dari surah apa?',
  'هذه الآية {0} من سورة {1}، وهي في الجزء {2}.':
      'Ini ayat {0} dari Surah {1}, berada di juz {2}.',
  'سورة {0}: هل هي مكية أم مدنية؟':
      'Surah {0}: apakah Makkiyah atau Madaniyah?',
  'سورة {0} سورة {1} كما في بيانات المصحف المحلي، وترتيبها في المصحف {2}، وترتيب نزولها {3}.': 'Surah {0} adalah surah {1} menurut data mushaf lokal; urutannya dalam mushaf {2} dan urutan turunnya {3}.',
  'بيانات سورة {0} — المصحف المحلي': 'Data Surah {0} — mushaf lokal',
  'ما ترتيب سورة {0} في المصحف؟': 'Berapa urutan Surah {0} dalam mushaf?',
  'سورة {0} هي السورة رقم {1} في المصحف، وعدد آياتها {2}، وهي {3}.': 'Surah {0} adalah surah nomor {1} dalam mushaf, jumlah ayatnya {2}, dan termasuk {3}.',
  'في أي جزء تبدأ سورة {0}؟': 'Di juz berapa Surah {0} dimulai?',
  'تبدأ سورة {0} في الجزء {1}، وهي السورة رقم {2} في المصحف.': 'Surah {0} dimulai di juz {1} dan merupakan surah nomor {2} dalam mushaf.',
  'كم عدد آيات سورة {0}؟': 'Berapa jumlah ayat Surah {0}?',
  'عدد آيات سورة {0} هو {1} آية كما في المصحف المحلي، وهي {2}.': 'Jumlah ayat Surah {0} adalah {1} ayat menurut mushaf lokal, dan termasuk {2}.',
  'أكمل الذكر من «{0}»:': 'Lengkapi zikir dari “{0}”:',
  'الذكر من «{0}»{1}: «{2}»': 'Zikir dari “{0}”{1}: “{2}”',
  'كم مرة يُكرَّر هذا الذكر في «{0}»؟':
      'Berapa kali zikir ini diulang dalam “{0}”?',
  'عدد تكرار هذا الذكر في «{0}» هو {1}{2}.':
      'Jumlah pengulangan zikir ini dalam “{0}” adalah {1}{2}.',
  '{0}{1} — الأذكار المحلية': '{0}{1} — zikir lokal',
  'مكية': 'Makkiyah',
  'مدنية': 'Madaniyah',
  'الجزء {0}': 'Juz {0}',
  'سورة {0} • آية {1}': 'Surah {0} • ayat {1}',
  'حديث': 'Hadis',
  'تجويد': 'Tajwid',
  'أذكار الصباح': 'Zikir pagi',
  'أذكار المساء': 'Zikir petang',
  'أذكار بعد الصلاة': 'Zikir setelah salat',
  'الأربعون النووية': 'Arbain Nawawi',
  'الأربعون القدسية': 'Arbain Qudsi',
  'هذا التسجيل من جلسة سابقة، فلا يُحلَّل على نطاق هذه الجلسة. يمكنك تشغيله أو حذفه، وسجّل من جديد لهذه الجلسة.': 'Rekaman ini dari sesi sebelumnya, jadi tidak akan dianalisis terhadap rentang sesi ini. Anda dapat memutar atau menghapusnya, dan merekam lagi untuk sesi ini.',
  'حُفظ العنوان والمفتاح على هذا الجهاز فقط. اختبر الاتصال للتأكد أن الخادم حي والنموذج جاهز.': 'Alamat dan kunci disimpan di perangkat ini saja. Uji koneksi untuk memastikan server aktif dan model siap.',
  'صحّح العنوان والمفتاح أولًا ثم اختبر الاتصال.':
      'Perbaiki alamat dan kunci terlebih dahulu, lalu uji koneksi.',
  'تعذّر بناء عميل التجربة من العنوان المدخل.':
      'Tidak dapat membuat klien uji dari alamat yang dimasukkan.',
  'رد الخادم لكنه غير جاهز بعد. انتظر اكتمال تحميل النموذج في جلسة Kaggle ثم أعد الاختبار.': 'Server merespons tetapi belum siap. Tunggu model selesai dimuat di sesi Kaggle, lalu uji lagi.',
  'تنبيه: هذا الخادم يعمل بنموذج وهمي تجريبي موسوم، لا بالنموذج الحقيقي؛ نتائجه لا تصف تلاوتك.': 'Peringatan: server ini menjalankan model uji palsu berlabel, bukan model sebenarnya; hasilnya tidak menggambarkan bacaan Anda.',
  'الخادم حي والمفتاح صحيح، لكن تسجيل هوية الجهاز غير مفعّل عليه؛ التحليل سيرفض حتى يُضبط سر الجهاز في الجلسة.': 'Server aktif dan kunci benar, tetapi pendaftaran identitas perangkat tidak diaktifkan di server; analisis akan ditolak sampai rahasia perangkat diatur di sesi.',
  'الخادم حي والمفتاح صحيح، والنموذج ما زال يُحمَّل في جلسة Kaggle. انتظر ظهور MODEL READY هناك ثم أعد الاختبار.': 'Server aktif dan kunci benar, dan model masih dimuat di sesi Kaggle. Tunggu MODEL READY di sana, lalu uji lagi.',
  'متصل: خادم التجربة حي والنموذج {0} جاهز. هذا خادم مؤقت يموت بانتهاء جلسة Kaggle؛ حلّل الآن من التسميع، واقفل الجلسة عند الانتهاء.': 'Terhubung: server uji aktif dan model {0} siap. Ini server sementara yang mati saat sesi Kaggle berakhir; analisis sekarang dari setoran, dan tutup sesi saat selesai.',
  'تعذّر اختبار الاتصال بالخادم؛ تأكد من العنوان وأن جلسة Kaggle ما زالت تعمل.': 'Tidak dapat menguji koneksi ke server; periksa alamat dan pastikan sesi Kaggle masih berjalan.',
  'جارٍ تحميل إعدادات خادم التجربة': 'Memuat pengaturan server uji',
  'خادم تجربة التحليل (Kaggle، مؤقت)':
      'Server analisis uji (Kaggle, sementara)',
  'هذه نسخة تجربة: تحليل التلاوة بالذكاء الاصطناعي يعمل فقط إن شغّلت جلسة Kaggle بنفسك ولصقت هنا الرابط والمفتاح اللذين تطبعها الجلسة. بلا ذلك لا يُرفع تسجيلك لأي مكان، والتسميع اليدوي يعمل كاملًا. العنوان والمفتاح يُحفظان على هذا الجهاز فقط (المفتاح في مخزن المنصة الآمن)، ولا يُرسلان إلا إلى هذا العنوان، ويموتان بانتهاء الجلسة فتتغير قيمتاهما كل جلسة جديدة. بعد الحفظ يستخدم زر «حلّل تلاوتي» في التسميع هذا الخادم. التحليل لحفص فقط، والتطبيق نفسه مجاني بالكامل بلا إعلانات.': 'Ini versi uji: analisis bacaan dengan AI hanya bekerja jika Anda menjalankan sesi Kaggle sendiri dan menempelkan di sini alamat dan kunci yang dicetak sesi tersebut. Tanpa itu, rekaman Anda tidak diunggah ke mana pun, dan setoran manual berfungsi penuh. Alamat dan kunci disimpan di perangkat ini saja (kunci di penyimpanan aman platform), dikirim hanya ke alamat ini, dan mati saat sesi berakhir sehingga keduanya berubah setiap sesi baru. Setelah disimpan, tombol “Analisis bacaan saya” di setoran menggunakan server ini. Analisis hanya untuk riwayat Hafs, dan aplikasinya sendiri sepenuhnya gratis tanpa iklan.',
  'عنوان خادم التجربة (https)': 'Alamat server uji (https)',
  'مفتاح خادم التجربة (X-API-Key)': 'Kunci server uji (X-API-Key)',
};

extension LocalizedSourceText on String {
  /// This Arabic source string in [language]: itself for Arabic, its
  /// [kEnglishUi]/[kIndonesianUi] entry for English/Indonesian
  /// (Arabic fallback if untranslated; the coverage tests make that
  /// fallback unreachable for wrapped UI strings).
  String tr(AppLanguage language) => switch (language) {
    AppLanguage.ar => this,
    AppLanguage.en => kEnglishUi[this] ?? this,
    AppLanguage.id => kIndonesianUi[this] ?? this,
  };

  /// Like [tr] for a template with {0}, {1}, … slots filled from [args]
  /// in order. The Arabic template is the call-site string itself.
  /// An arg that is a `String Function(AppLanguage)` is resolved in
  /// [language] first — for nested localized labels inside a stored
  /// notice template, so a language switch re-renders the whole notice.
  String trf(AppLanguage language, List<Object?> args) {
    // Single pass, like AppStrings.fmt: an arg that itself contains
    // a {n}-looking substring (a participant name in a stored notice
    // template) is inserted verbatim, never re-substituted. Numeric
    // args render in the language's digits, like AppStrings.fmt;
    // string args (names, versions, coordinates) stay verbatim.
    return tr(language).replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) {
      final index = int.parse(m.group(1)!);
      if (index >= args.length) return m.group(0)!;
      final arg = args[index];
      final value = arg is String Function(AppLanguage) ? arg(language) : arg;
      return value is num ? language.digits(value) : '$value';
    });
  }
}
