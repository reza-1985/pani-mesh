import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A newer release on GitHub (see [UpdateChecker]).
class AppUpdate {
  final String version;

  /// The release notes in Markdown.
  final String notes;

  /// The release page.
  final String pageUrl;

  /// Matching release download (APK or Windows archive), or null if none is published.
  final String? downloadUrl;

  /// Backward-compatible Android name used by existing callers.
  final String? apkUrl;

  const AppUpdate({
    required this.version,
    required this.notes,
    required this.pageUrl,
    String? downloadUrl,
    String? apkUrl,
  }) : downloadUrl = downloadUrl ?? apkUrl,
       apkUrl = apkUrl ?? downloadUrl;
}

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// Checks the repository's latest release (drafts and pre-releases aren't "latest") against
/// the installed version. Android releases carry APKs per ABI; Windows releases carry a
/// architecture-specific Windows ZIP archives.
class UpdateChecker {
  static const repository = 'reza-1985/pani-mesh';
  static const _latest =
      'https://api.github.com/repos/$repository/releases/latest';

  final http.Client client;
  const UpdateChecker(this.client);

  /// The newer release, or null when [installed] is the latest. [abis]: the phone's, preferred
  /// first. Windows passes `windows-x64` or `windows-arm64`.
  Future<AppUpdate?> check({
    required String installed,
    required List<String> abis,
  }) async {
    final http.Response res;
    try {
      res = await client
          .get(
            Uri.parse(_latest),
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw UpdateException("Can't reach GitHub: $e");
    }
    if (res.statusCode == 404) {
      throw const UpdateException(
        'GitHub returned 404. The repository may be private or have no published release; update status is unknown.',
      );
    }
    if (res.statusCode != 200) {
      throw UpdateException('GitHub answered HTTP ${res.statusCode}');
    }
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      throw const UpdateException('Unexpected answer from GitHub');
    }
    final version = '${json['tag_name'] ?? ''}'.replaceFirst(RegExp('^v'), '');
    if (compareVersions(version, installed) <= 0) return null;
    final assets = (json['assets'] as List? ?? const []).whereType<Map>();
    String? downloadUrl;
    for (final abi in abis) {
      final suffixes = abi.startsWith('windows-')
          ? ['-$abi-setup.exe', '-$abi.zip']
          : ['-$abi.apk'];
      for (final suffix in suffixes) {
        downloadUrl = assets
            .where((a) => '${a['name']}'.endsWith(suffix))
            .map((a) => '${a['browser_download_url']}')
            .firstOrNull;
        if (downloadUrl != null) break;
      }
      if (downloadUrl != null) break;
    }
    return AppUpdate(
      version: version,
      notes: '${json['body'] ?? ''}'.trim(),
      pageUrl:
          '${json['html_url'] ?? 'https://github.com/$repository/releases'}',
      downloadUrl: downloadUrl,
    );
  }
}

/// Compares "X.Y.Z" versions numerically (missing or non-numeric parts count as 0); anything
/// after a "+" or "-" (build number, pre-release) is ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[+-]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// Strips GitHub RTL wrapper tags (`<div dir="rtl">` / `</div>`) so Flutter's
/// Markdown renderer displays clean text without raw HTML lines.
String cleanUpdateNotes(String raw) => raw
    .replaceAll(RegExp(r'^\s*<div\s+dir="rtl"\s*>\s*$', multiLine: true), '')
    .replaceAll(RegExp(r'^\s*</div>\s*$', multiLine: true), '')
    .trim();

/// Downloads an update APK from [url] to [file], reporting 0..1 progress (null
/// while content-length is unknown). Routes through `127.0.0.1:[proxyPort]`
/// when the VPN tunnel is active. Leaves no partial file behind on failure.
Future<void> downloadUpdateApk(
  String url,
  File file, {
  void Function(double? progress)? onProgress,
  int? proxyPort,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..findProxy = (_) =>
        proxyPort == null ? 'DIRECT' : 'PROXY 127.0.0.1:$proxyPort; DIRECT';
  final part = File('${file.path}.part');
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.followRedirects = true;
    req.maxRedirects = 8;
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != HttpStatus.ok) {
      throw UpdateException('Download failed (HTTP ${res.statusCode})');
    }
    final total = res.contentLength;
    var received = 0;
    var lastReported = -1.0;
    if (total <= 0) onProgress?.call(null);
    await part.parent.create(recursive: true);
    final sink = part.openWrite();
    try {
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final p = (received / total).clamp(0.0, 1.0);
          if (p - lastReported >= 0.01 || p >= 1.0) {
            lastReported = p;
            onProgress?.call(p);
          }
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (await file.exists()) await file.delete();
    await part.rename(file.path);
  } catch (e) {
    if (await part.exists()) {
      try {
        await part.delete();
      } catch (_) {}
    }
    if (e is UpdateException) rethrow;
    throw UpdateException('Download failed: $e');
  } finally {
    client.close(force: true);
  }
}
