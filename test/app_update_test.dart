import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nicopocket/app_update.dart';

const old = AppVersion(0, 2, 0);

Map<String, Object?> fixture({
  String tag = 'v0.10.0',
  bool prerelease = false,
  bool draft = false,
  Map<String, Object?> changes = const {},
}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'draft': draft,
  'assets': [
    {
      'name': releaseApk,
      'browser_download_url':
          'https://github.com/$releaseRepo/releases/download/$tag/$releaseApk',
      'state': 'uploaded',
      'digest': 'sha256:${'0' * 64}',
      'size': 18000000,
      ...changes,
    },
  ],
};

void main() {
  test('uses numeric versions and never offers existing or older builds', () {
    expect(AppRelease.newerThan(fixture(), old)?.tag, 'v0.10.0');
    expect(AppRelease.newerThan(fixture(tag: 'v0.2.0'), old), isNull);
    expect(AppRelease.newerThan(fixture(tag: 'v0.1.9'), old), isNull);
    expect(AppRelease.newerThan(fixture(tag: 'v1.0.0'), old)?.tag, 'v1.0.0');
  });

  test('rejects prerelease, draft, malformed tags and trailing characters', () {
    for (final bad in [
      fixture(prerelease: true),
      fixture(draft: true),
      fixture(tag: 'v0.10.0-rc1'),
      fixture(tag: 'v0.10.0\n'),
      fixture(tag: 'v00.10.0'),
    ]) {
      expect(() => AppRelease.newerThan(bad, old), throwsFormatException);
    }
  });

  test('requires exactly one official asset with size and checksum', () {
    for (final edit in <Map<String, Object?>>[
      {'browser_download_url': 'https://github.com.evil.invalid/a.apk'},
      {
        'browser_download_url':
            'https://github.com/$releaseRepo/releases/download/v0.2.0/$releaseApk',
      },
      {'state': 'new'},
      {'name': 'other.apk'},
      {'digest': 'sha256:short'},
      {'size': maxApkSize + 1},
      {'size': 0},
    ]) {
      expect(
        () => AppRelease.newerThan(fixture(changes: edit), old),
        throwsFormatException,
      );
    }
    final duplicate = fixture();
    (duplicate['assets']! as List).add((duplicate['assets']! as List).first);
    expect(() => AppRelease.newerThan(duplicate, old), throwsFormatException);
  });

  test('checks the canonical public releases API', () async {
    final client = MockClient((request) async {
      expect(
        request.url,
        Uri.https('api.github.com', '/repos/$releaseRepo/releases/latest'),
      );
      expect(request.method, 'GET');
      expect(request.followRedirects, false);
      return http.Response(jsonEncode(fixture()), 200);
    });
    addTearDown(client.close);
    expect((await checkRelease(client, old))?.sha256, '0' * 64);
  });

  test('treats unavailable release API as a failure, not up to date', () async {
    final client = MockClient((_) async => http.Response('not found', 404));
    addTearDown(client.close);
    await expectLater(checkRelease(client, old), throwsFormatException);
  });
}
