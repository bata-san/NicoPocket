import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nicopocket/main.dart';
import 'package:nicopocket/nico_api.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

http.Response results(String id, String title, {int total = 1}) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'meta': {'status': 200, 'totalCount': total},
          'data': [
            {'contentId': id, 'title': title, 'lengthSeconds': 64},
          ],
        }),
      ),
      200,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );

  testWidgets('shows a search result, pages, and deduplicates repeated IDs', (
    tester,
  ) async {
    final calls = <String>[];
    final api = NicoApi(
      MockClient((request) async {
        final offset = request.url.queryParameters['_offset']!;
        calls.add(offset);
        return results('sm9', 'テスト動画', total: 31);
      }),
    );
    await tester.pumpWidget(NicoPocket(api: api));
    await tester.enterText(find.byType(SearchBar), 'テスト');
    await tester.tap(find.byTooltip('検索する'));
    await tester.pumpAndSettle();
    expect(find.text('テスト動画'), findsOneWidget);
    await tester.tap(find.text('もっと見る'));
    await tester.pumpAndSettle();
    expect(calls, ['0', '24']);
    expect(find.text('テスト動画'), findsOneWidget);
    expect(find.text('もっと見る'), findsNothing);
  });

  testWidgets('a delayed previous response cannot replace newer results', (
    tester,
  ) async {
    final older = Completer<http.Response>();
    final api = NicoApi(
      MockClient(
        (req) async => req.url.queryParameters['q'] == '旧'
            ? older.future
            : results('sm10', '新しい結果'),
      ),
    );
    await tester.pumpWidget(NicoPocket(api: api));
    await tester.enterText(find.byType(SearchBar), '旧');
    await tester.tap(find.byTooltip('検索する'));
    await tester.pump();
    await tester.enterText(find.byType(SearchBar), '新');
    await tester.tap(find.byTooltip('検索する'));
    await tester.pumpAndSettle();
    older.complete(results('sm9', '古い結果'));
    await tester.pumpAndSettle();
    expect(find.text('新しい結果'), findsOneWidget);
    expect(find.text('古い結果'), findsNothing);
  });

  testWidgets('an API error is actionable and retries the same search', (
    tester,
  ) async {
    var count = 0;
    final api = NicoApi(
      MockClient((_) async {
        return ++count == 1 ? http.Response('', 503) : results('sm9', '復旧');
      }),
    );
    await tester.pumpWidget(NicoPocket(api: api));
    await tester.enterText(find.byType(SearchBar), '歌');
    await tester.tap(find.byTooltip('検索する'));
    await tester.pumpAndSettle();
    expect(find.text('再試行'), findsOneWidget);
    await tester.tap(find.text('再試行'));
    await tester.pumpAndSettle();
    expect(find.text('復旧'), findsOneWidget);
    expect(count, 2);
  });

  testWidgets('bookmark is restored after a widget restart', (tester) async {
    final api = NicoApi(MockClient((_) async => results('sm9', '保存する動画')));
    await tester.pumpWidget(NicoPocket(api: api));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), '保存');
    await tester.tap(find.byTooltip('検索する'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('あとで見るに追加'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(NicoPocket(api: api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('あとで見る'));
    await tester.pumpAndSettle();
    expect(find.text('保存する動画'), findsOneWidget);
    await tester.tap(find.byTooltip('あとで見るから外す'));
    await tester.pumpAndSettle();
    expect(find.text('保存する動画'), findsNothing);
  });
}
