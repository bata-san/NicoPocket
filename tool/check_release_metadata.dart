import 'dart:io';

import 'package:nicopocket/release_metadata.dart';

Map<String, Object> fake({
  String tag = 'v0.10.0',
  String? url,
  int size = 50,
}) => {
  'draft': false,
  'prerelease': false,
  'tag_name': tag,
  'assets': [
    {
      'name': releaseApk,
      'state': 'uploaded',
      'browser_download_url':
          url ??
          'https://github.com/$releaseRepo/releases/download/$tag/$releaseApk',
      'digest': 'sha256:${'c' * 64}',
      'size': size,
    },
  ],
};

void main() {
  const installed = AppVersion(0, 2, 0);
  assert(AppRelease.newerThan(fake(), installed)?.tag == 'v0.10.0');
  assert(AppRelease.newerThan(fake(tag: 'v0.2.0'), installed) == null);
  assert(AppRelease.newerThan(fake(tag: 'v0.1.9'), installed) == null);
  for (final payload in [
    fake(tag: 'v0.3.0-rc'),
    fake(url: 'https://github.com.example.invalid/app.apk'),
    fake(size: maxApkSize + 1),
    fake()..['draft'] = true,
    fake()..['prerelease'] = true,
  ]) {
    try {
      AppRelease.newerThan(payload, installed);
    } on FormatException {
      continue;
    }
    throw StateError('Accepted invalid release metadata');
  }
  stdout.writeln(
    'Release metadata: newer, same, older, malformed, foreign URL, oversized, draft, prerelease all passed',
  );
}
