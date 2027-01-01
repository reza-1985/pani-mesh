import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'updates.dart';

/// Remote notice entry served from `.github/announcements.json`, matching
/// Pani VPN's schema (bilingual FA/EN text, optional `open_url` action,
/// platform/version targeting, and `once`/`per_launch`/`until_acknowledged`).
class AnnouncementAction {
  final String type;
  final Map<String, String> label;
  final String? url;

  const AnnouncementAction({
    required this.type,
    required this.label,
    this.url,
  });

  String textFor(String language) => _translated(label, language);

  static AnnouncementAction? fromJson(Object? value) {
    if (value is! Map) return null;
    final label = _translations(value['label']);
    if (label.isEmpty) return null;
    final type = value['type'];
    final url = value['url'];
    if (type == 'open_url' && url is String) {
      final uri = Uri.tryParse(url);
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        return AnnouncementAction(type: 'open_url', label: label, url: url);
      }
    }
    return null;
  }
}

class Announcement {
  final String id;
  final int revision;
  final bool enabled;
  final String type;
  final int priority;
  final bool dismissible;
  final String mode;
  final Map<String, String> title;
  final Map<String, String> message;
  final List<String> platforms;
  final String? minAppVersion;
  final String? maxAppVersion;
  final DateTime? startsAt;
  final DateTime? expiresAt;
  final AnnouncementAction? action;

  const Announcement({
    required this.id,
    required this.revision,
    required this.enabled,
    required this.type,
    required this.priority,
    required this.dismissible,
    required this.mode,
    required this.title,
    required this.message,
    required this.platforms,
    this.minAppVersion,
    this.maxAppVersion,
    this.startsAt,
    this.expiresAt,
    this.action,
  });

  String get key => '$id:$revision';

  String titleFor(String language) => _translated(title, language);
  String messageFor(String language) => _translated(message, language);

  bool isEligible({
    required String os,
    required String version,
    required DateTime now,
  }) {
    if (!enabled) return false;
    if (startsAt != null && now.isBefore(startsAt!)) return false;
    if (expiresAt != null && !now.isBefore(expiresAt!)) return false;
    if (platforms.isNotEmpty && !platforms.contains(os)) return false;
    if (minAppVersion != null && compareVersions(minAppVersion!, version) > 0) {
      return false;
    }
    if (maxAppVersion != null && compareVersions(version, maxAppVersion!) > 0) {
      return false;
    }
    return true;
  }

  static Announcement? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.trim().isEmpty) return null;
    final revisionRaw = value['revision'] ?? 1;
    if (revisionRaw is! int || revisionRaw < 1) return null;
    final title = _translations(value['title']);
    final message = _translations(value['message']);
    if (title.isEmpty || message.isEmpty) return null;

    final display = value['display'];
    final mode = display is Map && display['mode'] is String
        ? display['mode'] as String
        : 'once';
    if (!const {'once', 'per_launch', 'until_acknowledged'}.contains(mode)) {
      return null;
    }

    DateTime? parseTime(Object? raw) =>
        raw is String ? DateTime.tryParse(raw) : null;
    final startsAt = parseTime(value['starts_at']);
    final expiresAt = parseTime(value['expires_at']);
    if ((value['starts_at'] != null && startsAt == null) ||
        (value['expires_at'] != null && expiresAt == null) ||
        (startsAt != null && expiresAt != null && !startsAt.isBefore(expiresAt))) {
      return null;
    }

    final platforms = value['platforms'] is List
        ? (value['platforms'] as List).whereType<String>().toList()
        : const <String>[];

    return Announcement(
      id: id.trim(),
      revision: revisionRaw,
      enabled: value['enabled'] == true,
      type: value['type'] is String ? value['type'] as String : 'info',
      priority: value['priority'] is int ? value['priority'] as int : 0,
      dismissible: value['dismissible'] != false,
      mode: mode,
      title: title,
      message: message,
      platforms: platforms,
      minAppVersion: value['min_app_version'] is String
          ? value['min_app_version'] as String
          : null,
      maxAppVersion: value['max_app_version'] is String
          ? value['max_app_version'] as String
          : null,
      startsAt: startsAt,
      expiresAt: expiresAt,
      action: AnnouncementAction.fromJson(value['action']),
    );
  }
}

class AnnouncementFetcher {
  static const manifestUrl =
      'https://raw.githubusercontent.com/reza-1985/pani-mesh/main/.github/announcements.json';

  final http.Client client;
  const AnnouncementFetcher(this.client);

  Future<List<Announcement>> fetch() async {
    final res = await client
        .get(Uri.parse(manifestUrl), headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return const [];
    final decoded = jsonDecode(res.body);
    final rawList = decoded is Map
        ? decoded['announcements']
        : (decoded is List ? decoded : null);
    if (rawList is! List) return const [];
    final seen = <String>{};
    final out = <Announcement>[];
    for (final entry in rawList) {
      final item = Announcement.fromJson(entry);
      if (item != null && seen.add(item.id)) out.add(item);
    }
    return out;
  }
}

Map<String, String> _translations(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final e in value.entries)
      if (e.key is String &&
          e.value is String &&
          (e.value as String).trim().isNotEmpty)
        e.key as String: e.value as String,
  };
}

String _translated(Map<String, String> values, String language) {
  final norm = language.replaceAll('-', '_');
  return values[norm] ??
      values[language.split(RegExp('[-_]')).first] ??
      values['fa'] ??
      values['en'] ??
      values.values.firstOrNull ??
      '';
}

bool containsPersian(String text) =>
    RegExp(r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]')
        .hasMatch(text);
