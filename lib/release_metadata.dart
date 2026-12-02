const releaseRepo = 'bata-san/NicoPocket';
const releaseApk = 'NicoPocket-android-arm64.apk';
const maxApkSize = 100 * 1024 * 1024;

class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);
  final int major, minor, patch;

  static AppVersion? parse(String value) {
    final match = RegExp(
      r'^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})$',
    ).firstMatch(value);
    if (match == null || match.end != value.length) return null;
    return AppVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
  }

  @override
  int compareTo(AppVersion other) {
    final a = major.compareTo(other.major);
    if (a != 0) return a;
    final b = minor.compareTo(other.minor);
    return b == 0 ? patch.compareTo(other.patch) : b;
  }
}

class AppRelease {
  const AppRelease._(this.tag, this.sha256, this.size);
  final String tag, sha256;
  final int size;

  static AppRelease? newerThan(Object? json, AppVersion current) {
    if (json is! Map || json['draft'] != false || json['prerelease'] != false) {
      throw const FormatException('Not a stable release');
    }
    final tag = json['tag_name'];
    final version = tag is String && tag.startsWith('v')
        ? AppVersion.parse(tag.substring(1))
        : null;
    if (version == null) throw const FormatException('Invalid tag');
    if (version.compareTo(current) <= 0) return null;
    final assets = json['assets'];
    if (assets is! List) throw const FormatException('Missing release assets');
    final relevant = assets.whereType<Map>().where(
      (a) => a['name'] == releaseApk,
    );
    if (relevant.length != 1) throw const FormatException('Missing APK');
    final apk = relevant.single;
    final digest = apk['digest'];
    final size = apk['size'];
    if (apk['state'] != 'uploaded' ||
        apk['browser_download_url'] !=
            'https://github.com/$releaseRepo/releases/download/$tag/$releaseApk' ||
        digest is! String ||
        digest.length != 71 ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest) ||
        size is! int ||
        size < 1 ||
        size > maxApkSize) {
      throw const FormatException('Invalid APK metadata');
    }
    return AppRelease._(tag as String, digest.substring(7), size);
  }
}
