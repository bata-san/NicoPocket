import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'release_metadata.dart';
export 'release_metadata.dart';

Future<AppRelease?> checkRelease(http.Client client, AppVersion current) async {
  final request = http.Request(
    'GET',
    Uri.https('api.github.com', '/repos/$releaseRepo/releases/latest'),
  )..followRedirects = false;
  request.headers.addAll({
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'NicoPocket Android',
  });
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    await response.stream.listen((_) {}).cancel();
    throw const FormatException('GitHub release not available');
  }
  const limit = 1024 * 1024;
  final bytes = await response.stream
      .fold<List<int>>([], (bytes, chunk) {
        if (bytes.length + chunk.length > limit) {
          throw const FormatException('Release metadata too large');
        }
        return bytes..addAll(chunk);
      })
      .timeout(const Duration(seconds: 10));
  return AppRelease.newerThan(jsonDecode(utf8.decode(bytes)), current);
}
