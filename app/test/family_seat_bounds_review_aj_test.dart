// SPDX-License-Identifier: AGPL-3.0-or-later
/// مراجعة aj: حساب وليٌّ في ١١ عائلة (حالة سمح بها قبول
/// الدعوات قبل سقف migration 11) ولكل عائلة ٥٠ دعوة حية —
/// الحد الأقصى للعائلة الواحدة. جلب الدعوات بدفعات ٥٠ عائلة
/// كان يصطدم بسقف ٥٠٠ صف للدفعة فيرفض اللقطة كلها رغم سلامة
/// كل عائلة وحدها، بما فيها شاشة المغادرة/الإلغاء. الدفعات
/// الآن عشر عائلات (١٠×٥٠=٥٠٠). HTTP وهمي بالكامل.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:muaalem_app/account_auth.dart';
import 'package:muaalem_app/family_sync.dart';
import 'package:muaalem_app/progress_sync.dart' show ProgressSyncCredentials;

const guardianId = '11111111-1111-4111-8111-111111111111';
const ts = '2026-12-19T12:00:00Z';
const familyCount = 11;
const invitesPerFamily = 50;

String uuid(String prefix, int n) =>
    '$prefix$prefix$prefix$prefix$prefix$prefix$prefix$prefix-'
    '$prefix$prefix$prefix$prefix-4$prefix$prefix$prefix-'
    '8$prefix$prefix$prefix-${n.toString().padLeft(12, '0')}';

String familyId(int i) => uuid('a', i);
String seatId(int i) => uuid('b', i);
String inviteId(int i) => uuid('c', i);

Set<String> inFilter(Uri url, String key) {
  final raw = url.queryParameters[key] ?? '';
  if (!raw.startsWith('in.(') || !raw.endsWith(')')) return const {};
  return raw.substring(4, raw.length - 1).split(',').toSet();
}

List<Map<String, dynamic>> page(Uri url, List<Map<String, dynamic>> rows) {
  final limit = int.parse(url.queryParameters['limit'] ?? '200');
  final offset = int.parse(url.queryParameters['offset'] ?? '0');
  if (offset >= rows.length) return const [];
  final end = offset + limit > rows.length ? rows.length : offset + limit;
  return rows.sublist(offset, end);
}

http.Response jsonRows(List<Map<String, dynamic>> rows) => http.Response.bytes(
  utf8.encode(jsonEncode(rows)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class FakeHttpClient extends http.BaseClient {
  FakeHttpClient(this._handler);

  final Future<http.Response> Function(http.Request request) _handler;
  final requests = <http.Request>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = request as http.Request;
    requests.add(req);
    final response = await _handler(req);
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  }
}

void main() {
  test('١١ عائلة ولاية بدعوات كاملة: اللقطة تحمل ولا تُرفض', () async {
    Map<String, dynamic> seatRow(int i) => {
      'id': seatId(i),
      'family_id': familyId(i),
      'profile_id': guardianId,
      'role': 'guardian',
      'display_name': 'ولي',
      'age_years': null,
      'created_at': ts,
      'updated_at': ts,
    };

    final client = FakeHttpClient((request) async {
      final path = request.url.path;
      if (path.endsWith('family_members')) {
        if (request.url.queryParameters.containsKey('profile_id')) {
          return jsonRows(
            page(request.url, [
              for (var i = 0; i < familyCount; i++) seatRow(i),
            ]),
          );
        }
        final ids = inFilter(request.url, 'family_id');
        return jsonRows(
          page(request.url, [
            for (var i = 0; i < familyCount; i++)
              if (ids.contains(familyId(i))) seatRow(i),
          ]),
        );
      }
      if (path.endsWith('families')) {
        final ids = inFilter(request.url, 'id');
        return jsonRows(
          page(request.url, [
            for (var i = 0; i < familyCount; i++)
              if (ids.contains(familyId(i)))
                {
                  'id': familyId(i),
                  'name': 'عائلة $i',
                  'created_by': guardianId,
                  'created_at': ts,
                  'updated_at': ts,
                },
          ]),
        );
      }
      if (path.endsWith('family_invites')) {
        final ids = inFilter(request.url, 'family_id');
        return jsonRows(
          page(request.url, [
            for (var i = 0; i < familyCount; i++)
              if (ids.contains(familyId(i)))
                for (var j = 0; j < invitesPerFamily; j++)
                  {
                    'id': inviteId(i * invitesPerFamily + j),
                    'family_id': familyId(i),
                    'role': 'child',
                    'created_by': guardianId,
                    'max_uses': 1,
                    'uses': 0,
                    'expires_at': '2026-12-21T12:00:00Z',
                    'created_at': ts,
                  },
          ]),
        );
      }
      // member_progress / family_progress_consents probe.
      return jsonRows(const []);
    });

    final remote = SupabaseFamilySyncRemote(
      config: const SupabaseAuthConfig(
        url: 'https://example.supabase.co',
        anonKey: 'test-anon-key-0123456789abcdef',
      ),
      httpClient: client,
      clock: () => DateTime.utc(2026, 12, 19, 12),
    );
    final snapshot = await remote.fetch(
      const ProgressSyncCredentials(
        userId: guardianId,
        accessToken: 'token-test',
      ),
    );

    expect(snapshot.families.length, familyCount);
    var totalInvites = 0;
    for (final view in snapshot.families) {
      expect(view.invites.length, invitesPerFamily);
      totalInvites += view.invites.length;
    }
    expect(totalInvites, familyCount * invitesPerFamily);
    // No invite request ever spans more than 10 families, so a
    // full 50-invite family can never push a chunk past 500 rows.
    for (final request in client.requests) {
      if (request.url.path.endsWith('family_invites')) {
        expect(
          inFilter(request.url, 'family_id').length,
          lessThanOrEqualTo(10),
        );
      }
    }
  });
}
