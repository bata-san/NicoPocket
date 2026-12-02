import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const _web = 'www.nicovideo.jp';
const _api = 'nvapi.nicovideo.jp';
const _cdn = 'delivery.domand.nicovideo.jp';
const _comments = 'public.nvcomment.nicovideo.jp';
const _site = 'https://www.nicovideo.jp';
const _headers = {'X-Frontend-Id': '6', 'X-Frontend-Version': '0'};
const _timeout = Duration(seconds: 15);
final _safeCookie = RegExp(r'^[A-Za-z0-9._~%+=/-]{1,4096}$');
final _videoId = RegExp(r'^(?:(?:sm|nm|so)?[0-9]{1,12})$');

Map<String, dynamic> _object(Object? val) =>
    val is Map<String, dynamic> ? val : const {};
List<dynamic> _list(Object? val) => val is List ? val : const [];

bool _isHost(Uri? uri, String host) =>
    uri != null &&
    uri.scheme == 'https' &&
    uri.host == host &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    uri.fragment.isEmpty;
String _token(Object? val) {
  if (val is String &&
      val.isNotEmpty &&
      val.length <= 8192 &&
      !val.contains(RegExp(r'[\x00-\x20\x7f]'))) {
    return val;
  }
  throw const FormatException('Missing playback token');
}

String _entity(Match match) {
  final key = match[1]!;
  return switch (key) {
    'quot' => '"',
    'amp' => '&',
    'apos' => "'",
    'lt' => '<',
    'gt' => '>',
    _ => (() {
      final hex = key.startsWith('#x') || key.startsWith('#X');
      final code = int.tryParse(
        key.substring(hex ? 2 : 1),
        radix: hex ? 16 : 10,
      );
      return code == null || code <= 0 || code > 0x10ffff
          ? match[0]!
          : String.fromCharCode(code);
    })(),
  };
}

Map<String, dynamic> parseWatchPage(String html, String id) {
  final tags = RegExp(
    r'''<meta\b(?:[^"'<>]|"[^"]*"|'[^']*')*>''',
    caseSensitive: false,
  );
  final attr = RegExp(r'''([a-zA-Z][\w:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
  for (final tag in tags.allMatches(html)) {
    final attrs = <String, String>{
      for (final a in attr.allMatches(tag[0]!))
        a[1]!.toLowerCase(): a[2] ?? a[3]!,
    };
    if (attrs['name'] != 'server-response') continue;
    final escaped = attrs['content'];
    if (escaped == null) break;
    final json = jsonDecode(
      escaped.replaceAllMapped(
        RegExp(r'&(quot|amp|apos|lt|gt|#[0-9]{1,8}|#[xX][0-9a-fA-F]{1,8});'),
        _entity,
      ),
    );
    final response = _object(json);
    if (_object(response['meta'])['status'] != 200) break;
    final versions = _object(_object(response['data'])['response']);
    final data = _object(_object(versions[r'$watchV4'])['data']);
    final video = _object(data['video']);
    final p = _object(video['permission']);
    if (video['id'] == id &&
        p['isPrivate'] == false &&
        p['isDeleted'] == false &&
        p['isAuthenticationRequired'] == false &&
        p['isCreatorSupportOnly'] == false &&
        p['isEmbedPlayerAllowed'] == true &&
        _object(p['rating'])['isAdult'] == false &&
        _object(data['payment'])['watchableUserType'] == 'all') {
      return data;
    }
    break;
  }
  throw const FormatException('No public guest playback');
}

List<Map<String, Object>> parsePublicComments(Object? source) {
  final results = <Map<String, Object>>[];
  final visited = <String>{};
  for (final thread in _list(_object(_object(source)['data'])['threads'])) {
    for (final raw in _list(_object(thread)['comments'])) {
      if (results.length >= 5000) break;
      final row = _object(raw);
      final time = row['vposMs'], body = row['body'];
      if (time is! int ||
          time < 0 ||
          time > 86400000 ||
          body is! String ||
          body.trim().isEmpty ||
          (row['score'] is int && row['score'] as int < -1000)) {
        continue;
      }
      final key = row['id'];
      if (key is String && !visited.add(key)) continue;
      final commands = _list(row['commands']).whereType<String>().toSet();
      final normalized = String.fromCharCodes(
        body.runes.where((c) => c >= 32 && c != 127).take(100),
      );
      if (normalized.trim().isEmpty) continue;
      final color = const {
        'white': 0xffffff,
        'red': 0xff5258,
        'pink': 0xffa1d3,
        'orange': 0xffaa41,
        'yellow': 0xffe464,
        'green': 0x76ed72,
        'cyan': 0x68edff,
        'blue': 0x74a1ff,
        'purple': 0xcc96ff,
        'black': 0x202024,
      };
      results.add({
        'ms': time,
        'body': normalized,
        'place': commands.contains('ue')
            ? 1
            : (commands.contains('shita') ? 2 : 0),
        'font': commands.contains('big')
            ? 2
            : (commands.contains('small') ? 0 : 1),
        'color':
            commands.map((c) => color[c]).whereType<int>().firstOrNull ??
            0xffffff,
      });
    }
  }
  results.sort((a, b) => (a['ms'] as int).compareTo(b['ms'] as int));
  return results;
}

class GuestStream {
  const GuestStream(this.uri, this.cookie, this.title, this.comments);
  final Uri uri;
  final String? cookie, title;
  final Future<List<Map<String, Object>>?> comments;

  Map<String, Object?> get arguments => {
    'uri': uri.toString(),
    'cookie': cookie,
  };
}

class GuestWatchApi {
  GuestWatchApi({HttpClient? client}) : _client = client ?? HttpClient() {
    _client.connectionTimeout = _timeout;
    _client.userAgent = 'NicoPocket/0.2 (public video player)';
  }
  final HttpClient _client;
  void close() => _client.close(force: true);

  Future<(String, List<Cookie>)> _read(
    Uri uri, {
    Map<String, String> headers = const {},
    Object? payload,
    required int limit,
  }) async {
    final req = await _client
        .openUrl(payload == null ? 'GET' : 'POST', uri)
        .timeout(_timeout);
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    if (payload != null) req.add(utf8.encode(jsonEncode(payload)));
    final result = await req.close().timeout(_timeout);
    if (result.statusCode != 200 && result.statusCode != 201) {
      req.abort();
      throw const FormatException('Public playback request unavailable');
    }
    final buf = BytesBuilder(copy: false);
    await for (final chunk in result.timeout(_timeout)) {
      if (buf.length + chunk.length > limit) {
        req.abort();
        throw const FormatException('Playback response too large');
      }
      buf.add(chunk);
    }
    return (utf8.decode(buf.takeBytes()), result.cookies);
  }

  Future<GuestStream> open(String id) async {
    if (!_videoId.hasMatch(id) || _videoId.firstMatch(id)?.end != id.length) {
      throw const FormatException('Invalid video ID');
    }
    final (html, cookies) = await _read(
      Uri.https(_web, '/watch/$id'),
      limit: 2 << 20,
    );
    final data = parseWatchPage(html, id);
    final media = _object(data['media']);
    final tracks = _object(media['contents']);
    Iterable<String> available(String key) => _list(tracks[key])
        .map(_object)
        .where((item) => item['isAvailable'] == true)
        .map((item) => item['id'])
        .whereType<String>()
        .where((id) => RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id))
        .take(16);
    final outputs = [
      for (final v in available('videos'))
        for (final a in available('audios')) [v, a],
    ];
    if (outputs.isEmpty) throw const FormatException('No public stream');
    String? cookie(List<Cookie> cookies, String name) => cookies
        .where(
          (cookie) => cookie.name == name && _safeCookie.hasMatch(cookie.value),
        )
        .map((cookie) => '${cookie.name}=${cookie.value}')
        .firstOrNull;
    final session = cookie(cookies, 'nicosid');
    final (json, accessCookies) = await _read(
      Uri.https(_api, '/v1/watch/$id/access-rights/hls', {
        'actionTrackId': _token(_object(data['client'])['watchTrackId']),
      }),
      headers: {
        ..._headers,
        'Content-Type': 'application/json',
        'X-Access-Right-Key': _token(media['accessRightKey']),
        'Origin': _site,
        'Referer': '$_site/',
        'X-Request-With': _site,
        'Cookie': ?session,
      },
      payload: {'outputs': outputs},
      limit: 1 << 20,
    );
    final url = _object(_object(jsonDecode(json))['data'])['contentUrl'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (!_isHost(uri, _cdn)) {
      throw const FormatException('Unexpected stream host');
    }
    final title = _object(data['video'])['title'];
    return GuestStream(
      uri!,
      cookie(accessCookies, 'domand_bid'),
      title is String ? title : null,
      _loadComments(_object(data['comment'])),
    );
  }

  Future<List<Map<String, Object>>?> _loadComments(
    Map<String, dynamic> data,
  ) async {
    try {
      final source = _object(data['nvComment']);
      final url = source['server'];
      final server = url is String ? Uri.tryParse(url) : null;
      if (data['isAttentionRequired'] == true || !_isHost(server, _comments)) {
        return null;
      }
      final (json, _) = await _read(
        Uri.https(_comments, '/v1/threads', {'pc': '1'}),
        headers: {
          ..._headers,
          'Content-Type': 'text/plain;charset=UTF-8',
          'Origin': _site,
          'Referer': '$_site/',
        },
        payload: {
          'params': _object(source['params']),
          'threadKey': _token(source['threadKey']),
          'additionals': {},
        },
        limit: 8 << 20,
      );
      return parsePublicComments(jsonDecode(json));
    } on Object {
      return null;
    }
  }
}
