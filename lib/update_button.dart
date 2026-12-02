import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'app_update.dart';

class UpdateButton extends StatefulWidget {
  const UpdateButton({super.key});

  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  static const _channel = MethodChannel('nicopocket/update');
  AppRelease? _release;
  bool _checking = false, _installing = false;
  String? _version;

  @override
  void initState() {
    super.initState();
    unawaited(_check(showResult: false));
  }

  void _notify(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _check({required bool showResult}) async {
    if (_checking || _installing) return;
    setState(() => _checking = true);
    http.Client? client;
    try {
      final value = await _channel.invokeMethod<String>('version');
      final current = AppVersion.parse(value ?? '');
      if (!mounted || current == null) return;
      _version = value;
      client = http.Client();
      final release = await checkRelease(client, current);
      if (!mounted) return;
      setState(() => _release = release);
      if (showResult && release != null) {
        await _offer(release);
      } else if (showResult) {
        _notify('最新版を使っています（v$_version）。');
      }
    } on Object {
      if (showResult) _notify('更新を確認できませんでした。通信状況を確認してください。');
    } finally {
      client?.close();
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _offer(AppRelease release) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('${release.tag} に更新'),
        content: Text(
          '現在のバージョン: v$_version\n'
          'ダウンロード: ${(release.size / (1024 * 1024)).toStringAsFixed(1)} MB\n\n'
          'ダウンロード後、Androidの画面でインストールを確認します。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('あとで'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('ダウンロード'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => _installing = true);
    try {
      final state = await _channel.invokeMethod<String>('downloadAndInstall', {
        'tag': release.tag,
        'sha256': release.sha256,
        'size': release.size,
      });
      if (state == 'allowSource') {
        _notify('設定で「この提供元のアプリを許可」をオンにしたあと、もう一度更新を押してください。');
      }
    } on PlatformException catch (e) {
      _notify(
        e.code == 'identity'
            ? '署名またはバージョンが一致しないため更新を中止しました。'
            : '更新ファイルを取得できませんでした。時間をおいて再試行してください。',
      );
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    return IconButton(
      tooltip: release == null ? 'アップデートを確認' : '新しいバージョン: ${release.tag}',
      onPressed: _installing || _checking
          ? null
          : release == null
          ? () => unawaited(_check(showResult: true))
          : () => unawaited(_offer(release)),
      icon: _installing
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Badge(
              isLabelVisible: release != null,
              child: const Icon(Icons.system_update),
            ),
    );
  }
}
