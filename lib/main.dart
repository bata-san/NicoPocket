import 'dart:async';
import 'dart:convert';

// Keep the Flutter SDK Material export compatible with older SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'native_watch.dart';
import 'nico_api.dart';
import 'update_button.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NicoPocket());
}

class NicoPocket extends StatelessWidget {
  const NicoPocket({super.key, this.api});
  final NicoApi? api;
  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff535a70),
        brightness: b,
      ),
    );
    return MaterialApp(
      title: 'NicoPocket',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: Home(api: api),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key, this.api});
  final NicoApi? api;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  static const links = MethodChannel('nicopocket/links');
  final query = TextEditingController();
  final prefs = SharedPreferencesAsync();
  late final http.Client? _client = widget.api == null ? http.Client() : null;
  late final NicoApi api = widget.api ?? NicoApi(_client!);
  final videos = <Video>[];
  List<Video> favorites = [], history = [];
  final Map<String, Future<void>> _writes = {};
  bool loading = false, more = false, tags = false, libraryReady = false;
  String? error;
  String active = '';
  int tab = 0, offset = 0, serial = 0;
  Sort sort = Sort.popular;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
    links.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String && mounted) {
        _openLink(call.arguments as String);
      }
    });
    unawaited(_initialLink());
  }

  Future<void> _initialLink() async {
    try {
      final link = await links.invokeMethod<String>('takeInitial');
      if (mounted && link != null) _openLink(link);
    } on MissingPluginException {
      // Host widget tests do not register the Android channel.
    } on PlatformException {
      // A failed share should not prevent opening the app.
    }
  }

  void _openLink(String link) {
    final urls = RegExp(r'https://[^\s<>]+').allMatches(link);
    final candidates = [link, ...urls.map((m) => m[0]!)];
    final id = candidates.map(videoId).whereType<String>().firstOrNull;
    if (id != null) unawaited(open(Video(id, id)));
  }

  Future<void> _read() async {
    try {
      Future<List<Video>> read(String key) async {
        final rows = await prefs.getStringList(key) ?? [];
        final valid = <Video>[];
        for (final row in rows) {
          try {
            valid.add(Video.fromJson(jsonDecode(row) as Map<String, dynamic>));
          } on FormatException {
            continue;
          } on TypeError {
            continue;
          }
        }
        return valid;
      }

      final data = await Future.wait([read('favorites'), read('history')]);
      if (!mounted) return;
      setState(() {
        favorites = data[0];
        history = [
          ...history,
          ...data[1].where((v) => !history.any((h) => h.id == v.id)),
        ].take(100).toList();
        libraryReady = true;
      });
      if (history.isNotEmpty) _persist('history', history);
    } catch (_) {
      if (mounted) _notify('端末の保存データを読み込めませんでした。');
    }
  }

  void _notify(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _persist(String key, List<Video> list) {
    final snapshot = list.map((v) => jsonEncode(v.toJson())).toList();
    _writes[key] = (_writes[key] ?? Future<void>.value()).then((_) async {
      try {
        await prefs.setStringList(key, snapshot);
      } catch (_) {
        if (mounted) _notify('端末への保存に失敗しました。');
      }
    });
  }

  void toggle(Video video) {
    if (!libraryReady) {
      _notify('保存データの準備ができていません。');
      return;
    }
    setState(() {
      if (favorites.any((v) => v.id == video.id)) {
        favorites.removeWhere((v) => v.id == video.id);
      } else {
        favorites.insert(0, video);
      }
    });
    _persist('favorites', favorites);
  }

  Future<void> open(Video video) async {
    setState(() {
      history = [
        video,
        ...history.where((v) => v.id != video.id),
      ].take(100).toList();
    });
    if (libraryReady) _persist('history', history);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NativeWatch(
          video: video,
          official: (_) => Watch(video: video),
        ),
      ),
    );
  }

  Future<void> submit(String value) async {
    final s = value.trim();
    if (s.isEmpty) return;
    FocusScope.of(context).unfocus();
    final id = videoId(s);
    if (id != null) {
      await open(Video(id, id));
      return;
    }
    if (Uri.tryParse(s)?.hasScheme ?? false) {
      _notify('ニコニコ動画のHTTPSリンクか動画IDを入力してください。');
      return;
    }
    await search(s);
  }

  Future<void> search(String q, {bool append = false}) async {
    if (append && (loading || !more)) return;
    final token = ++serial;
    final requested = append ? offset : 0;
    setState(() {
      active = q;
      loading = true;
      error = null;
      if (!append) {
        videos.clear();
        offset = 0;
        more = false;
      }
    });
    try {
      final result = await api.search(q, sort, requested, tags: tags);
      if (!mounted || token != serial) return;
      setState(() {
        final known = videos.map((v) => v.id).toSet();
        videos.addAll(result.videos.where((v) => known.add(v.id)));
        offset = requested + NicoApi.limit;
        more = offset < result.total && offset <= 100000;
      });
    } on Object catch (e) {
      if (mounted && token == serial) {
        setState(
          () => error = e is NicoError
              ? e.message
              : '検索に接続できませんでした。通信状況を確認して再試行してください。',
        );
      }
    } finally {
      if (mounted && token == serial) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    links.setMethodCallHandler(null);
    query.dispose();
    _client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(['NicoPocket', 'あとで見る', '開いた動画'][tab]),
        actions: [
          const UpdateButton(),
          if (tab == 0)
            IconButton(
              tooltip: '公式サイト',
              onPressed: () =>
                  openExternal(context, Uri.https('www.nicovideo.jp')),
              icon: const Icon(Icons.open_in_new),
            ),
          if (tab == 2 && libraryReady && history.isNotEmpty)
            IconButton(
              tooltip: '履歴を消去',
              icon: const Icon(Icons.delete_outline),
              onPressed: _clearHistory,
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (value) => setState(() => tab = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: '検索'),
          NavigationDestination(
            icon: Icon(Icons.bookmark_outline),
            label: 'あとで見る',
          ),
          NavigationDestination(icon: Icon(Icons.history), label: '履歴'),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: IndexedStack(
              index: tab,
              children: [
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: SearchBar(
                        hintText: 'キーワード・動画ID・URL',
                        controller: query,
                        textInputAction: TextInputAction.search,
                        onSubmitted: submit,
                        leading: const Icon(Icons.search),
                        trailing: [
                          IconButton(
                            tooltip: '検索する',
                            onPressed: () => submit(query.text),
                            icon: const Icon(Icons.arrow_forward),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          FilterChip(
                            label: const Text('タグ完全一致'),
                            selected: tags,
                            onSelected: (value) {
                              setState(() => tags = value);
                              if (active.isNotEmpty) unawaited(search(active));
                            },
                          ),
                          const Spacer(),
                          DropdownButton<Sort>(
                            value: sort,
                            items: Sort.values
                                .map(
                                  (s) => DropdownMenuItem(
                                    value: s,
                                    child: Text(s.label),
                                  ),
                                )
                                .toList(),
                            onChanged: (s) {
                              if (s == null || s == sort) return;
                              setState(() => sort = s);
                              if (active.isNotEmpty) unawaited(search(active));
                            },
                          ),
                        ],
                      ),
                    ),
                    if (loading) const LinearProgressIndicator(),
                    Expanded(child: _searchResults()),
                  ],
                ),
                _list(
                  favorites,
                  const Center(child: Text('保存した動画がここに表示されます。')),
                ),
                _list(history, const Center(child: Text('開いた動画がここに表示されます。'))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchResults() {
    if (videos.isEmpty && error == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            loading
                ? '検索中…'
                : active.isEmpty
                ? '動画を検索するか、ニコニコ動画のリンクを開いてください。'
                : '該当する動画はありません。',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return _list(
      videos,
      null,
      footer: error != null
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(error!, textAlign: TextAlign.center),
                  TextButton(
                    onPressed: () => search(active, append: videos.isNotEmpty),
                    child: const Text('再試行'),
                  ),
                ],
              ),
            )
          : (more && !loading
                ? TextButton(
                    onPressed: () => search(active, append: true),
                    child: const Text('もっと見る'),
                  )
                : null),
    );
  }

  Widget _list(List<Video> rows, Widget? empty, {Widget? footer}) {
    if (rows.isEmpty && empty != null) return empty;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      itemCount: rows.length + (footer == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (index == rows.length) return footer!;
        final video = rows[index],
            saved = favorites.any((v) => v.id == rows[index].id);
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Card(
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.only(left: 8, right: 4),
              leading: SizedBox(
                width: 78,
                height: 46,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: video.thumbnail == null
                      ? const Icon(Icons.ondemand_video)
                      : Image.network(
                          video.thumbnail!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.ondemand_video),
                        ),
                ),
              ),
              title: Text(
                video.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                video.seconds == 0
                    ? video.id
                    : '${video.seconds ~/ 60}:${(video.seconds % 60).toString().padLeft(2, '0')}  ·  再生 ${video.views}  ·  💬 ${video.comments}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => open(video),
              trailing: IconButton(
                tooltip: saved ? 'あとで見るから外す' : 'あとで見るに追加',
                onPressed: () => toggle(video),
                icon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _clearHistory() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('端末の履歴を消去しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('消去'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    setState(() => history = []);
    _persist('history', history);
  }
}

Future<void> openExternal(BuildContext context, Uri uri) async {
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on PlatformException {
    // Android may not have an app for this scheme.
  } on MissingPluginException {
    // Host tests do not register the external launcher.
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('ブラウザを開けませんでした。')));
  }
}

class Watch extends StatefulWidget {
  const Watch({super.key, required this.video});
  final Video video;
  @override
  State<Watch> createState() => _WatchState();
}

class _WatchState extends State<Watch> {
  late final WebViewController controller;
  bool loading = true, failed = false;

  bool _playerUrl(Uri? url) =>
      url != null &&
      url.scheme == 'https' &&
      url.host == 'embed.nicovideo.jp' &&
      url.userInfo.isEmpty &&
      (!url.hasPort || url.port == 443) &&
      <String>{
        '/watch/${widget.video.id}',
        '/play/${widget.video.id}',
      }.contains(url.path);

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                loading = true;
                failed = false;
              });
            }
          },
          onPageFinished: (_) {
            if (mounted) setState(() => loading = false);
          },
          onWebResourceError: (err) {
            if (err.isForMainFrame == true && mounted) {
              setState(() {
                loading = false;
                failed = true;
              });
            }
          },
          onHttpError: (err) {
            if (_playerUrl(err.request?.uri) && mounted) {
              setState(() {
                loading = false;
                failed = true;
              });
            }
          },
          onNavigationRequest: (request) {
            if (!request.isMainFrame) return NavigationDecision.navigate;
            if (_playerUrl(Uri.tryParse(request.url))) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );
    unawaited(_loadPlayer());
  }

  Future<void> _loadPlayer() async {
    try {
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        // The official watch page hands a play tap over to /play/<id>.
        await platform.setMediaPlaybackRequiresUserGesture(false);
      }
      if (mounted) await controller.loadRequest(widget.video.embed);
    } on PlatformException {
      if (mounted) {
        setState(() {
          loading = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.video.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '公式ページで開く',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => openExternal(context, widget.video.watch),
          ),
          IconButton(
            tooltip: '公式URLをコピー',
            icon: const Icon(Icons.link),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: widget.video.watch.toString()),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('URLをコピーしました')));
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, limits) {
            final player = Stack(
              children: [
                WebViewWidget(controller: controller),
                if (loading)
                  const Align(
                    alignment: Alignment.topCenter,
                    child: LinearProgressIndicator(),
                  ),
                if (failed)
                  Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: FilledButton.icon(
                      onPressed: _loadPlayer,
                      icon: const Icon(Icons.refresh),
                      label: const Text('再読み込み'),
                    ),
                  ),
              ],
            );
            if (limits.maxHeight < 400) return player;
            return ListView(
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: player),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.video.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '流れるコメントは公式プレーヤーの表示設定を使います。ログインや埋め込み不可の動画は公式ページで開いてください。',
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () =>
                            openExternal(context, widget.video.watch),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('公式ページで開く'),
                      ),
                      if (widget.video.description.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          widget.video.description.replaceAll(
                            RegExp(r'<[^>]*>'),
                            '',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
