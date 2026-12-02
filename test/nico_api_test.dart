import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nicopocket/nico_api.dart';

void main() {
  test('accepts real watch URLs and rejects lookalikes', () {
    expect(videoId(' https://www.nicovideo.jp/watch/sm9?from=1 '), 'sm9');
    expect(videoId('https://nico.ms/sm9'), 'sm9');
    expect(videoId('https://embed.nicovideo.jp/watch/so123'), 'so123');
    expect(videoId('nm42'), 'nm42');
    expect(videoId('https://www.nicovideo.jp.evil.test/watch/sm9'), isNull);
    expect(videoId('https://evil.test@www.nicovideo.jp/watch/sm9'), isNull);
    expect(videoId('https://www.nicovideo.jp:8080/watch/sm9'), isNull);
    expect(videoId('https://nico.ms/sm9/more'), isNull);
    expect(videoId('javascript:alert(1)'), isNull);
  });

  test('encodes Japanese search, paging and expected fields', () async {
    final api = NicoApi(
      MockClient((req) async {
        expect(req.url.host, 'snapshot.search.nicovideo.jp');
        expect(req.url.queryParameters['q'], '初音ミク');
        expect(req.url.queryParameters['targets'], 'tagsExact');
        expect(req.url.queryParameters['_sort'], '-commentCounter');
        expect(req.url.queryParameters['_offset'], '24');
        expect(req.headers['user-agent'], 'NicoPocket/0.1');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'meta': {'status': 200, 'totalCount': 42},
              'data': [
                {
                  'contentId': 'sm9',
                  'title': '日本語',
                  'thumbnailUrl': 'https://nicovideo.cdn.nimg.jp/1',
                },
                {
                  'contentId': 'sm123',
                  'thumbnailUrl': 'http://example.org/img',
                },
                {'contentId': 'bad/path'},
              ],
            }),
          ),
          200,
        );
      }),
    );
    final page = await api.search('初音ミク', Sort.comments, 24, tags: true);
    expect(page.total, 42);
    expect(page.videos.map((v) => v.id), ['sm9', 'sm123']);
    expect(page.videos[0].title, '日本語');
    expect(page.videos[0].thumbnail, isNotNull);
    expect(page.videos[1].thumbnail, isNull);
  });

  test('handles throttling, malformed envelopes and invalid offsets', () async {
    final busy = NicoApi(MockClient((_) async => http.Response('', 429)));
    await expectLater(
      busy.search('a', Sort.recent, 0),
      throwsA(isA<NicoError>()),
    );
    final malformed = NicoApi(
      MockClient((_) async => http.Response('{"data":[]}', 200)),
    );
    await expectLater(
      malformed.search('a', Sort.recent, 0),
      throwsA(isA<NicoError>()),
    );
    await expectLater(
      busy.search('a', Sort.recent, 100001),
      throwsA(isA<NicoError>()),
    );
  });

  test('stored video round trips and player endpoints stay official', () {
    final v = Video.fromJson(
      const Video('sm9', '題名', views: 3, seconds: 88).toJson(),
    );
    expect(v.title, '題名');
    expect(v.views, 3);
    expect(v.seconds, 88);
    expect(v.watch.toString(), 'https://www.nicovideo.jp/watch/sm9');
    expect(v.embed.host, 'embed.nicovideo.jp');
  });
}
