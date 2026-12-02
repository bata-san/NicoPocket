import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'native_watch_api.dart';
import 'nico_api.dart';

class NativeWatch extends StatefulWidget {
  const NativeWatch({super.key, required this.video, required this.official});
  final Video video;
  final WidgetBuilder official;

  @override
  State<NativeWatch> createState() => _NativeWatchState();
}

class _NativeWatchState extends State<NativeWatch> with WidgetsBindingObserver {
  GuestWatchApi? _api;
  GuestStream? _stream;
  List<Map<String, Object>>? _comments;
  MethodChannel? _player;
  Timer? _poll;
  bool _loading = true, _failed = false, _commentsDone = false;
  bool _showComments = true, _full = false, _sampling = false;
  double _speed = 1, _seekTarget = 0;
  bool _drag = false;
  int _generation = 0;
  Map<String, dynamic> _status = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    final ticket = ++_generation;
    _api?.close();
    final api = _api = GuestWatchApi();
    _poll?.cancel();
    _player = null;
    setState(() {
      _stream = null;
      _status = const {};
      _comments = null;
      _commentsDone = false;
      _failed = false;
      _loading = true;
      _drag = false;
      _speed = 1;
    });
    try {
      final stream = await api.open(widget.video.id);
      if (!mounted || ticket != _generation) return;
      setState(() {
        _stream = stream;
        _loading = false;
      });
      final comments = await stream.comments;
      if (!mounted || ticket != _generation) return;
      setState(() {
        _comments = comments;
        _commentsDone = true;
      });
      if (comments != null && comments.isNotEmpty) {
        await _send('comments', comments);
      }
    } on Object {
      if (mounted && ticket == _generation) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _send(String method, [Object? data]) async {
    try {
      await _player?.invokeMethod<void>(method, data);
    } on PlatformException {
      // Platform view can already be closing after a route change.
    } on MissingPluginException {
      // View channel can be disposed between a gesture and invocation.
    }
  }

  void _created(int id, int generation) {
    if (!mounted || generation != _generation) return;
    _player = MethodChannel('nicopocket/hls/$id');
    if (_comments?.isNotEmpty ?? false) unawaited(_send('comments', _comments));
    if (!_showComments) unawaited(_send('showComments', false));
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) => _sample());
  }

  Future<void> _sample() async {
    final channel = _player;
    if (_sampling || channel == null) return;
    _sampling = true;
    try {
      final value = await channel.invokeMapMethod<String, dynamic>('status');
      if (!mounted || channel != _player || value == null) return;
      if (value['failed'] == true) {
        _poll?.cancel();
        await _send('pause');
        if (!mounted || channel != _player) return;
        _player = null;
        setState(() {
          _failed = true;
          _stream = null;
        });
      } else {
        setState(() => _status = value);
      }
    } on PlatformException {
      // The view may have been removed by a route change.
    } on MissingPluginException {
      // On initial composition the native view may not yet be ready.
    } finally {
      _sampling = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_send('pause'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _api?.close();
    super.dispose();
  }

  Future<void> _openOfficial() async {
    await _send('pause');
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: widget.official));
  }

  static String _clock(int ms) {
    final seconds = math.max(0, ms ~/ 1000);
    final minutes = (seconds ~/ 60).toString();
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final stream = _stream;
    final generation = _generation;
    final duration = _status['duration'] as int? ?? 0;
    final position = _status['position'] as int? ?? 0;
    final ready = _status['ready'] == true || _status['ended'] == true;
    final playing = _status['playing'] == true;
    final title = stream?.title ?? widget.video.title;
    return PopScope(
      canPop: !_full,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _full) setState(() => _full = false);
      },
      child: Scaffold(
        appBar: _full
            ? null
            : AppBar(
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  IconButton(
                    onPressed: _openOfficial,
                    icon: const Icon(Icons.open_in_new),
                    tooltip: '公式プレーヤーで開く',
                  ),
                ],
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final videoHeight = _full
                  ? math.max(0.0, bounds.maxHeight - 102)
                  : math.min(
                      bounds.maxWidth * 9 / 16,
                      math.max(0.0, bounds.maxHeight - 104),
                    );
              return Column(
                children: [
                  SizedBox(
                    height: videoHeight,
                    width: double.infinity,
                    child: ColoredBox(
                      color: Colors.black,
                      child: stream != null
                          ? AndroidView(
                              key: ValueKey(generation),
                              viewType: 'nicopocket/hls',
                              creationParams: stream.arguments,
                              creationParamsCodec: const StandardMessageCodec(),
                              onPlatformViewCreated: (id) =>
                                  _created(id, generation),
                            )
                          : Center(
                              child: _loading
                                  ? const CircularProgressIndicator()
                                  : Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 8,
                                        children: [
                                          FilledButton(
                                            onPressed: _load,
                                            child: const Text('再試行'),
                                          ),
                                          OutlinedButton(
                                            onPressed: _openOfficial,
                                            child: const Text('公式プレーヤー'),
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                    ),
                  ),
                  if (stream != null) ...[
                    SizedBox(
                      height: 48,
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: ready || playing
                                ? () => _send('toggle')
                                : null,
                            icon: Icon(
                              playing ? Icons.pause : Icons.play_arrow,
                            ),
                            tooltip: playing ? '一時停止' : '再生',
                          ),
                          Expanded(
                            child: Slider(
                              value: (_drag ? _seekTarget : position.toDouble())
                                  .clamp(0.0, math.max(1, duration).toDouble()),
                              max: math.max(1, duration).toDouble(),
                              onChanged: duration > 0
                                  ? (value) => setState(() {
                                      _drag = true;
                                      _seekTarget = value;
                                    })
                                  : null,
                              onChangeEnd: (value) {
                                unawaited(_send('seek', value.round()));
                                setState(() => _drag = false);
                              },
                              semanticFormatterCallback: (value) =>
                                  _clock(value.round()),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Text(
                              '${_clock(position)} / ${_clock(duration)}',
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (_status['buffering'] == true)
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8),
                              child: SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          PopupMenuButton<double>(
                            tooltip: '再生速度',
                            initialValue: _speed,
                            onSelected: (speed) {
                              setState(() => _speed = speed);
                              unawaited(_send('speed', speed));
                            },
                            itemBuilder: (_) => [
                              for (final s in [.5, .75, 1.0, 1.25, 1.5, 2.0])
                                PopupMenuItem(value: s, child: Text('$s×')),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text('$_speed×'),
                            ),
                          ),
                          IconButton(
                            tooltip: _showComments ? 'コメントを隠す' : 'コメントを表示',
                            onPressed: _comments?.isNotEmpty == true
                                ? () {
                                    setState(
                                      () => _showComments = !_showComments,
                                    );
                                    unawaited(
                                      _send('showComments', _showComments),
                                    );
                                  }
                                : null,
                            icon: Icon(
                              _showComments
                                  ? Icons.chat_bubble_outline
                                  : Icons.comments_disabled_outlined,
                            ),
                          ),
                          IconButton(
                            tooltip: _full ? '全画面を終了' : '全画面',
                            onPressed: () => setState(() => _full = !_full),
                            icon: Icon(
                              _full ? Icons.fullscreen_exit : Icons.fullscreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!_full)
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          if (_failed)
                            const Text(
                              'アプリ内で再生できませんでした。対応外の動画は公式プレーヤーを使ってください。',
                            ),
                          if (_commentsDone && _comments == null)
                            const Text('コメントを取得できませんでした。映像はそのまま再生できます。'),
                          if (_comments?.isEmpty == true)
                            const Text('表示できる公開コメントはありません。'),
                          if (widget.video.description.isNotEmpty)
                            Text(
                              widget.video.description.replaceAll(
                                RegExp(r'<[^>]*>'),
                                '',
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
