import 'dart:convert';

import 'package:http/http.dart' as http;

final _id = RegExp(r'^(?:(?:sm|nm|so)\d{1,12}|\d{1,12})$');
String? videoId(String value) {
  final s = value.trim();
  if (_id.hasMatch(s)) return s;
  final u = Uri.tryParse(s);
  if (u == null ||
      u.scheme != 'https' ||
      u.userInfo.isNotEmpty ||
      (u.hasPort && u.port != 443)) {
    return null;
  }
  final p = u.pathSegments;
  final id = switch ((u.host, p)) {
    (
      'www.nicovideo.jp' || 'nicovideo.jp' || 'embed.nicovideo.jp',
      ['watch', final id],
    ) =>
      id,
    ('nico.ms', [final id]) => id,
    _ => '',
  };
  return _id.hasMatch(id) ? id : null;
}

class Video {
  final String id, title, description;
  final String? thumbnail;
  final int seconds, views, comments;
  const Video(
    this.id,
    this.title, {
    this.description = '',
    this.thumbnail,
    this.seconds = 0,
    this.views = 0,
    this.comments = 0,
  });
  factory Video.fromJson(Map<String, dynamic> m) {
    final id = m['contentId'];
    if (id is! String || !_id.hasMatch(id)) throw const FormatException('動画ID');
    final raw = m['thumbnailUrl'];
    final u = raw is String ? Uri.tryParse(raw) : null;
    final valid =
        u != null &&
        u.scheme == 'https' &&
        u.userInfo.isEmpty &&
        (!u.hasPort || u.port == 443) &&
        (u.host == 'nicovideo.jp' ||
            u.host.endsWith('.nicovideo.jp') ||
            u.host == 'nimg.jp' ||
            u.host.endsWith('.nimg.jp'));
    int count(String key) => m[key] is int ? m[key] as int : 0;
    return Video(
      id,
      m['title'] is String ? m['title'] as String : id,
      description: m['description'] is String ? m['description'] as String : '',
      thumbnail: valid ? raw as String : null,
      seconds: count('lengthSeconds'),
      views: count('viewCounter'),
      comments: count('commentCounter'),
    );
  }
  Map<String, Object?> toJson() => {
    'contentId': id,
    'title': title,
    'description': description,
    'thumbnailUrl': thumbnail,
    'lengthSeconds': seconds,
    'viewCounter': views,
    'commentCounter': comments,
  };
  Uri get watch => Uri.https('www.nicovideo.jp', '/watch/$id');
  Uri get embed =>
      Uri.https('embed.nicovideo.jp', '/watch/$id', {'autoplay': '0'});
}

enum Sort {
  recent('新着順', '-startTime'),
  popular('再生数順', '-viewCounter'),
  comments('コメント数順', '-commentCounter');

  const Sort(this.label, this.query);
  final String label, query;
}

class SearchPage {
  final List<Video> videos;
  final int total;
  const SearchPage(this.videos, this.total);
}

class NicoError implements Exception {
  const NicoError(this.message);
  final String message;
  @override
  String toString() => message;
}

class NicoApi {
  final http.Client client;
  NicoApi(this.client);
  static const limit = 24;
  Future<SearchPage> search(
    String query,
    Sort sort,
    int offset, {
    bool tags = false,
  }) async {
    if (query.trim().isEmpty || offset < 0 || offset > 100000) {
      throw const NicoError('検索条件を確認してください。');
    }
    final uri = Uri.https(
      'snapshot.search.nicovideo.jp',
      '/api/v2/snapshot/video/contents/search',
      {
        'q': query.trim(),
        'targets': tags ? 'tagsExact' : 'title,description,tags',
        'fields':
            'contentId,title,description,thumbnailUrl,lengthSeconds,viewCounter,commentCounter',
        '_sort': sort.query,
        '_offset': '$offset',
        '_limit': '$limit',
        '_context': 'NicoPocket',
      },
    );
    final res = await client
        .get(
          uri,
          headers: {
            'User-Agent': 'NicoPocket/0.1',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 429 || res.statusCode == 503) {
      throw const NicoError('検索サービスが混み合っています。少し待ってから再試行してください。');
    }
    if (res.statusCode != 200) {
      throw NicoError('検索に失敗しました（HTTP ${res.statusCode}）。');
    }
    final obj = jsonDecode(utf8.decode(res.bodyBytes));
    if (obj is! Map<String, dynamic> ||
        obj['meta'] is! Map ||
        obj['data'] is! List) {
      throw const NicoError('検索結果を読み取れませんでした。');
    }
    final meta = obj['meta'] as Map;
    final total = meta['totalCount'];
    if (meta['status'] != 200 || total is! int) {
      throw const NicoError('検索サービスからエラーが返りました。');
    }
    final videos = <Video>[];
    for (final item in obj['data'] as List) {
      if (item is Map<String, dynamic>) {
        try {
          videos.add(Video.fromJson(item));
        } on FormatException {
          continue;
        }
      }
    }
    return SearchPage(videos, total);
  }
}
