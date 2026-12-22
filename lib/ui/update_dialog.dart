import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../services/local_proxy.dart';
import '../services/updates.dart';
import '../services/vpn_channel.dart';
import '../state/app_state.dart';

/// Shows the update dialog for [update], supporting direct in-app APK download
/// with a progress bar and Android package installation when available, with
/// graceful fallback to opening the APK/release URL in the browser.
Future<void> showUpdateDialog(
  BuildContext context,
  AppState state,
  AppUpdate update,
) => showDialog<void>(
  context: context,
  barrierDismissible: true,
  builder: (_) => _UpdateDialog(state: state, update: update),
);

class _UpdateDialog extends StatefulWidget {
  final AppState state;
  final AppUpdate update;
  const _UpdateDialog({required this.state, required this.update});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  double? _progress;
  String? _downloadedPath;
  String? _error;

  Future<void> _openInBrowser() async {
    final url = widget.update.apkUrl ?? widget.update.pageUrl;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (mounted) Navigator.of(context).pop();
    if (!await VpnChannel.openUrl(url)) {
      await Clipboard.setData(ClipboardData(text: url));
      messenger?.showSnackBar(
        const SnackBar(content: Text('Link copied. Open it in your browser.')),
      );
    }
  }

  Future<void> _install(String path) async {
    try {
      if (Platform.isWindows) {
        if (path.endsWith('.exe')) {
          await Process.start(path, const [], mode: ProcessStartMode.detached);
        } else {
          await Process.start('explorer.exe', ['/select,', path]);
        }
        return;
      }
      final launched = await VpnChannel.installApk(path);
      if (!launched && mounted) {
        await _openInBrowser();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Install failed: $e');
      }
    }
  }

  Future<void> _download() async {
    final downloadUrl = widget.update.downloadUrl ?? widget.update.apkUrl;
    if (downloadUrl == null) {
      await _openInBrowser();
      return;
    }

    if (Platform.isWindows) {
      if (!downloadUrl.endsWith('.exe') && !downloadUrl.endsWith('.zip')) {
        await _openInBrowser();
        return;
      }
      final tmpDir = Directory.systemTemp;
      final safeVersion = widget.update.version.replaceAll(
        RegExp(r'[^0-9A-Za-z._-]'),
        '_',
      );
      final ext = downloadUrl.endsWith('.exe') ? 'exe' : 'zip';
      final file = File(
        '${tmpDir.path}${Platform.pathSeparator}pani-mesh-$safeVersion.$ext',
      );
      setState(() {
        _downloading = true;
        _progress = null;
        _error = null;
      });
      try {
        await downloadUpdateApk(
          downloadUrl,
          file,
          proxyPort: widget.state.isConnected ? LocalProxy.port : null,
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _progress = 1.0;
          _downloadedPath = file.path;
        });
        await _install(file.path);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _error = e is UpdateException ? e.message : '$e';
        });
      }
      return;
    }

    final cacheDir = await VpnChannel.updateCacheDir();
    if (!mounted) return;
    if (cacheDir == null || cacheDir.isEmpty) {
      await _openInBrowser();
      return;
    }

    setState(() {
      _downloading = true;
      _progress = null;
      _error = null;
    });

    final safeVersion = widget.update.version.replaceAll(
      RegExp(r'[^0-9A-Za-z._-]'),
      '_',
    );
    final file = File('$cacheDir/pani-mesh-$safeVersion.apk');
    try {
      await downloadUpdateApk(
        downloadUrl,
        file,
        proxyPort: widget.state.isConnected ? LocalProxy.port : null,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = 1.0;
        _downloadedPath = file.path;
      });
      await _install(file.path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = e is UpdateException ? e.message : '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cleanedNotes = cleanUpdateNotes(widget.update.notes);
    final pct = _progress != null ? '${(_progress! * 100).round()}%' : '';

    return PopScope(
      canPop: !_downloading,
      child: AlertDialog(
        title: Text('Pani Mesh ${widget.update.version} is available'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: SingleChildScrollView(
                child: cleanedNotes.isEmpty
                    ? const Text('No release notes.')
                    : MarkdownBody(
                        data: cleanedNotes,
                        blockSyntaxes: [_OmitHtmlTableSyntax()],
                        imageBuilder: (uri, title, alt) {
                          final description = alt?.isNotEmpty == true
                              ? alt!
                              : 'Image';
                          if (uri.scheme != 'https' && uri.scheme != 'http') {
                            return Text('$description (image unavailable)');
                          }
                          final imageUri = uri.host == 'img.shields.io'
                              ? uri.replace(
                                  host: 'raster.shields.io',
                                  path: uri.path.replaceFirst(
                                    RegExp(r'\.svg$'),
                                    '',
                                  ),
                                )
                              : uri;
                          return Image.network(
                            imageUri.toString(),
                            semanticLabel: description,
                            errorBuilder: (context, error, stackTrace) =>
                                Text('$description (image unavailable)'),
                          );
                        },
                      ),
              ),
            ),
            if (_downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                pct.isEmpty
                    ? 'Downloading update…'
                    : 'Downloading update… $pct',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!_downloading)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Later'),
            ),
          if (_error != null && !_downloading)
            TextButton(
              onPressed: _openInBrowser,
              child: const Text('Browser'),
            ),
          if (_downloadedPath != null && !_downloading)
            FilledButton(
              onPressed: () => _install(_downloadedPath!),
              child: const Text('Install'),
            )
          else
            FilledButton(
              onPressed: _downloading ? null : _download,
              child: Text(
                _downloading
                    ? (pct.isEmpty ? 'Downloading…' : 'Downloading… $pct')
                    : 'Download',
              ),
            ),
        ],
      ),
    );
  }
}

class _OmitHtmlTableSyntax extends md.BlockSyntax {
  static final _start = RegExp(r'^ {0,3}<table(?:\s|>)', caseSensitive: false);
  static final _end = RegExp(r'</table\s*>', caseSensitive: false);

  @override
  RegExp get pattern => _start;

  @override
  bool canParse(md.BlockParser parser) {
    if (!super.canParse(parser)) return false;
    for (var offset = 0; ; offset++) {
      final line = parser.peek(offset);
      if (line == null) return false;
      if (_end.hasMatch(line.content)) return true;
    }
  }

  @override
  md.Node? parse(md.BlockParser parser) {
    while (!parser.isDone) {
      final isLast = _end.hasMatch(parser.current.content);
      parser.advance();
      if (isLast) break;
    }
    return md.Text('');
  }
}
