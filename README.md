# NicoPocket for Android

ニコニコ動画の公開動画向けの非公式 Flutter クライアントです。ニコニコ・ドワンゴとは無関係です。

## 使い方

- 「検索」でキーワード、タグ完全一致、動画ID（例: `sm9`）、またはHTTPSの視聴URLを入力します。キーワード検索は再生数・投稿日時・コメント数で並び替えられます。
- 検索結果から動画を開くと、対応する公開動画はアプリ内プレーヤーで再生します。シーク、0.5〜2倍速、全画面、流れるコメントの表示切替に対応。公開条件を満たさない動画や再生エラーの場合は「公式プレーヤー」を選んでください。
- ブックマークを押すと端末内の「あとで見る」に追加されます。「履歴」はこのアプリで開いた動画の履歴であり、ニコニコの視聴履歴ではありません。
- Androidの共有メニューから、ニコニコ動画のURLをNicoPocketに送れます。

## ビルド

Flutter 3.50.1 / JDK 21 / Android SDK 36。実行にはAndroid 7.0（API 24）以上と更新済みのAndroid System WebViewを推奨します。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm64
```

署名設定を渡さない release ビルドはローカル試用向けです。GitHub 配布 APK には専用の署名鍵を使います。

## アプリ内更新

[GitHub Releases](https://github.com/bata-san/NicoPocket/releases) の安定版を起動時に確認します。新しい版を見つけると右上の更新アイコンに印が付きます。そこからダウンロードし、Android の画面でインストールを確認してください。Android 8 以上では、初回だけ「この提供元のアプリを許可」をオンにして再度更新を押します。アプリが無断でインストールすることはありません。

更新に使うのは公開の ARM64 APK のみです。ファイルのサイズ・SHA-256、パッケージ名、バージョン、現在インストール済みのアプリと同じ署名を確認します。以前の 0.1.0 試用 APK はデバッグ署名のため、正式な署名付き APK は上書きできません。初回は旧版をアンインストールして入れ直します（端末内の履歴・ブックマークは消えます）。正式配布版同士の上書き更新ではデータを引き継ぎます。

## GitHub Releases 配布（メンテナー）

1. リリース鍵を作成し、ファイルとパスワードを別々に安全にバックアップします。作成済みの場合は使い続けます。
   ```sh
   keytool -genkeypair -storetype PKCS12 -keystore nicopocket-release.p12 -alias nicopocket -keyalg RSA -keysize 3072 -validity 10000
   ```
2. GitHub Actions の Repository secrets に、PKCS#12 ファイルを Base64 にした一行を `ANDROID_RELEASE_KEYSTORE_BASE64`、そのパスワードを `ANDROID_RELEASE_KEYSTORE_PASSWORD` として登録します。鍵・Base64・パスワードはコミットしないでください。
3. `keytool -list -v -keystore nicopocket-release.p12 -alias nicopocket` で表示した証明書の SHA-256 を、コロンなしの小文字64桁にして Repository variable `ANDROID_RELEASE_CERT_SHA256` に登録します。
4. [Actions → Signed Android release](https://github.com/bata-san/NicoPocket/actions/workflows/release.yml) でブランチ `main` を選び、「Run workflow」を押します。Actions が `pubspec.yaml` からタグ名を決め、テスト・署名・検証を終えてから、ビルド対象コミットにタグを付けて APK を GitHub Releases に公開します。
5. 次のリリースでは `pubspec.yaml` のバージョンとビルド番号を両方増やします。タグを先に push して自動実行する運用も使えます。すでに公開した版のタグ・APK は差し替えず、署名鍵は使い続けてください。

## 通信・データ

- 検索は [スナップショット検索 v2](https://site.nicovideo.jp/search-api-docs/snapshot) に端末から直接送信します。検索結果には公開インデックスの更新間隔が適用されます。
- 対応する公開動画はニコニコのゲスト視聴経路でHLSを取得し、Android Media3で再生します。コメントは再生位置に同期して端末で描画します。ゲスト用セッションはメモリだけに保持し、動画・コメントをファイルに保存しません。ログイン・限定動画・年齢制限・埋め込み不可などの制限は変更しません。相手サービスの仕様が変わると自前再生が使えない場合があり、公式プレーヤーへの切替を残しています。
- 本アプリが保存するのはローカルブックマークと、直近100件の「開いた動画」のメタデータのみ。公式ページ・プレーヤー自身の通信やストレージはニコニコが管理します。
- [nicoid Re](https://github.com/chikuwadon/nicoid-re-patches) は機能・導線の参考。パッチ、元APK、コード、アイコンは使用していません。

## 未対応

公式アカウントのマイリスト・視聴履歴の同期、コメント投稿、いいね、フォロー、ランキング、ニコ生、バックグラウンド再生、PiP、Cast、DRM/会員向け再生、オフライン保存。公式アプリに表示されるすべての動画や操作を保証するものではありません。コメントの描画コマンドやフィルタは基本的なものだけ実装しています。

## 検証

- `dart run tool/live_search.dart`: 公開の検索APIで日本語検索。
- `dart tool/check_native_watch.dart`: 公開かどうかの判定、HTML属性のデコード、コメントの時刻・配置・並べ替えをテスト。
- `dart tool/check_native_watch.dart --live`: `sm9` のゲストHLSとコメントの疎通。認証情報・動画は出力しません。
- 実機では `sm9` を開き、再生、シーク後のコメント追従、全画面とコメント切替、アプリを離れたときの一時停止を確認してください。公式プレーヤーへの切替と共有からの起動も確認対象です。
