// Specialist review (2026-12-21), family/kids/accounts/sync layer:
// invisible format characters (zero-width space, word joiner,
// variation selectors, tag characters, braille blank, soft
// hyphen...) were not in any family/kids name cleaner, unlike the
// circles/volunteers cleaners. A name made only of them passed
// client validation, was stored, and rendered as a blank member /
// blank greeting; on the server it also survived migration 12's
// clean_display_name, so the client's strict snapshot parser
// would reject the whole family once the client learned to strip
// them — the same snapshot-poisoning class migration 12 closed
// for bidi/control names. ZWNJ/ZWJ stay: they are legitimate
// orthography in Arabic-script names and emoji sequences.
import 'package:flutter_test/flutter_test.dart';
import 'package:muaalem_app/family.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/kids.dart';

void main() {
  // One representative per invisible family: soft hyphen, CGJ,
  // Hangul fillers, Khmer inherent, Mongolian VS/MVS, ZWSP,
  // word joiner + invisible operators, braille blank, Hangul
  // filler, variation selector, halfwidth filler, specials,
  // shorthand/musical format, language tag + tag characters.
  const invisibles = [
    '\u00AD',
    '\u034F',
    '\u115F',
    '\u1160',
    '\u17B4',
    '\u17B5',
    '\u180B',
    '\u180E',
    '\u200B',
    '\u2060',
    '\u2061',
    '\u2064',
    '\u2800',
    '\u3164',
    '\uFE0F',
    '\uFFA0',
    '\uFFF9',
    '\u{1BCA0}',
    '\u{1D173}',
    '\u{E0001}',
    '\u{E0067}',
  ];

  test('server family names: invisible-only is not a name', () {
    for (final invisible in invisibles) {
      expect(
        validateFamilyInputName(invisible, maxLength: 40),
        isNull,
        reason: 'U+${invisible.runes.single.toRadixString(16)}',
      );
      expect(
        sanitizeServerName(invisible, maxLength: 40),
        isEmpty,
        reason: 'U+${invisible.runes.single.toRadixString(16)}',
      );
      // Mixed into a real name it is stripped, not shown.
      expect(sanitizeServerName('نور$invisible', maxLength: 40), 'نور');
      expect(validateFamilyInputName('نور$invisible', maxLength: 40), isNull);
    }
  });

  test('local family member names: invisible-only rejected, '
      'mixed stripped', () {
    for (final invisible in invisibles) {
      expect(cleanFamilyMemberName(invisible), isEmpty);
      expect(
        () => FamilyMember(id: 'm1', name: invisible, role: FamilyRole.child),
        throwsArgumentError,
      );
    }
    final member = FamilyMember(
      id: 'm1',
      name: 'نور\u200B\u2060',
      role: FamilyRole.child,
    );
    expect(member.name, 'نور');
    // A stored invisible-only name no longer poisons reload of
    // the rest of the family: it is dropped, siblings survive.
    final restored = FamilyState.decode(
      '{"v":1,"members":['
      '{"id":"bad","name":"\\u200b","role":"child","age":9,'
      '"progress":{"memorizedAyahs":0,"wirdTargetAyahs":0,'
      '"wirdDoneAyahs":0,"points":0,"updatedAt":"2026-12-21"},'
      '"createdAt":"2026-12-21"},'
      '{"id":"ok","name":"نور","role":"child","age":9,'
      '"progress":{"memorizedAyahs":0,"wirdTargetAyahs":0,'
      '"wirdDoneAyahs":0,"points":0,"updatedAt":"2026-12-21"},'
      '"createdAt":"2026-12-21"}]}',
    );
    expect(restored.members.single.id, 'ok');
  });

  test('kids nickname: invisible-only becomes no nickname, '
      'mixed stripped', () {
    for (final invisible in invisibles) {
      expect(KidsProfile(nickname: invisible).nickname, isEmpty);
      expect(createKidsProfile(nickname: invisible).nickname, isEmpty);
    }
    expect(KidsProfile(nickname: 'نور\u200B').nickname, 'نور');
  });

  test('ZWNJ and ZWJ are legitimate and preserved', () {
    const persian = 'می\u200Cخواهم';
    expect(validateFamilyInputName(persian, maxLength: 40), persian);
    expect(sanitizeServerName(persian, maxLength: 40), persian);
    expect(cleanFamilyMemberName(persian), persian);
    expect(KidsProfile(nickname: persian).nickname, persian);
    const familyEmoji = 'نور \u{1F468}\u200D\u{1F469}';
    expect(sanitizeServerName(familyEmoji, maxLength: 40), familyEmoji);
  });
}
