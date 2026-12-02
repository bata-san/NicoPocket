import 'dart:io';
import 'package:http/io_client.dart';
import 'package:nicopocket/nico_api.dart';

Future<void> main() async {
  final client = IOClient(
    HttpClient()..findProxy = HttpClient.findProxyFromEnvironment,
  );
  try {
    final page = await NicoApi(client).search('初音ミク', Sort.popular, 0);
    if (page.videos.isEmpty || page.total < page.videos.length) {
      throw StateError('公開APIから有効な検索結果が返りませんでした。');
    }
    stdout.writeln(
      '${page.videos.length}件 / ${page.total}件: ${page.videos.first.id} ${page.videos.first.title}',
    );
  } finally {
    client.close();
  }
}
