import 'dart:convert';
import 'dart:io';

import 'package:nicopocket/native_watch_api.dart';

String fixture({bool private = false, String userType = 'all'}) {
  const id = 'sm9';
  final model = {
    'meta': {'status': 200},
    'data': {
      'response': {
        r'$watchV4': {
          'data': {
            'video': {
              'id': id,
              'title': '日本語 & "引用" &ldquo;',
              'permission': {
                'isPrivate': private,
                'isDeleted': false,
                'isAuthenticationRequired': false,
                'isCreatorSupportOnly': false,
                'isEmbedPlayerAllowed': true,
                'rating': {'isAdult': false},
              },
            },
            'payment': {'watchableUserType': userType},
          },
        },
      },
    },
  };
  final content = const HtmlEscape().convert(jsonEncode(model));
  return '<meta content="$content" name="server-response">';
}

void check(bool expression, String label) {
  if (!expression) throw StateError(label);
}

Future<void> main(List<String> args) async {
  check(
    (parseWatchPage(fixture(), 'sm9')['video'] as Map)['title'] ==
        '日本語 & "引用" &ldquo;',
    'decode one layer of HTML entities',
  );
  for (final (html, supplied) in [
    (fixture(private: true), 'sm9'),
    (fixture(userType: 'premium'), 'sm9'),
    (fixture(), 'sm10'),
    ('<meta name="other">', 'sm9'),
  ]) {
    try {
      parseWatchPage(html, supplied);
    } on FormatException {
      continue;
    }
    throw StateError('Accepted ineligible page');
  }
  final comments = parsePublicComments({
    'data': {
      'threads': [
        {
          'comments': [
            {
              'id': 'b',
              'vposMs': 200,
              'body': '次',
              'commands': ['shita'],
            },
            {
              'id': 'a',
              'vposMs': 100,
              'body': '先',
              'commands': ['ue', 'big', 'red'],
            },
            {'id': 'a', 'vposMs': 100, 'body': '重複'},
            {'vposMs': -1, 'body': 'invalid'},
            {'vposMs': 10, 'body': '\n\t\r'},
            {'vposMs': 10, 'body': 'blocked', 'score': -1001},
          ],
        },
      ],
    },
  });
  check(comments.length == 2, 'invalid and duplicate comments are dropped');
  check(
    comments.first['ms'] == 100 &&
        comments.first['place'] == 1 &&
        comments.first['font'] == 2 &&
        comments.first['color'] == 0xff5258 &&
        comments.last['place'] == 2,
    'comment times, placement, size and color',
  );
  stdout.writeln('Native watch parser and timed comment fixtures passed.');
  if (!args.contains('--live')) return;

  final client = HttpClient()
    ..findProxy = ((uri) => HttpClient.findProxyFromEnvironment(uri));
  final api = GuestWatchApi(client: client);
  try {
    final result = await api.open('sm9');
    Future<List<int>> fetch(Uri uri, {int? limit}) async {
      check(
        uri.scheme == 'https' &&
            (uri.host == result.uri.host ||
                uri.host == 'asset.domand.nicovideo.jp') &&
            uri.port == 443,
        'unexpected HLS child host',
      );
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      if (result.cookie != null && uri.host == result.uri.host) {
        request.headers.set('Cookie', result.cookie!);
      }
      if (limit != null) request.headers.set('Range', 'bytes=0-${limit - 1}');
      final response = await request.close();
      check(
        response.statusCode == 200 || response.statusCode == 206,
        'HLS response',
      );
      final data = <int>[];
      await for (final chunk in response) {
        data.addAll(chunk);
        if (limit != null && data.length >= limit) break;
        check(data.length < (1 << 20), 'unexpectedly large HLS response');
      }
      return data;
    }

    final root = utf8.decode(await fetch(result.uri));
    check(
      root.startsWith('#EXTM3U') && root.contains('#EXT-X-STREAM-INF'),
      'expected master manifest',
    );
    final variant = LineSplitter.split(
      root,
    ).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'));
    final childUri = result.uri.resolve(variant);
    final child = utf8.decode(await fetch(childUri));
    check(
      child.startsWith('#EXTM3U') && child.contains('#EXTINF'),
      'expected media manifest',
    );
    final segment = LineSplitter.split(
      child,
    ).firstWhere((l) => l.isNotEmpty && !l.startsWith('#'));
    check(
      (await fetch(childUri.resolve(segment), limit: 64)).isNotEmpty,
      'media segment accessible',
    );
    final entries = await result.comments;
    check(entries != null && entries.isNotEmpty, 'expected guest comments');
    stdout.writeln(
      'sm9: master, media playlist, media bytes, and ${entries!.length} timed comments passed.',
    );
  } finally {
    api.close();
  }
}
