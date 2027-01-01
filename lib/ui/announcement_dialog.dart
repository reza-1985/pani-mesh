import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../services/announcements.dart';
import '../services/vpn_channel.dart';
import '../state/app_state.dart';

/// Displays a remote in-app announcement with automatic RTL layout when
/// Persian text is detected.
Future<void> showAnnouncementDialog(
  BuildContext context,
  AppState state,
  Announcement item,
) {
  final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? 'fa';
  final title = item.titleFor(locale);
  final message = item.messageFor(locale);
  final isRtl = containsPersian(title) || containsPersian(message);
  final action = item.action;

  final icon = switch (item.type) {
    'warning' => Symbols.warning_rounded,
    'urgent' => Symbols.campaign_rounded,
    _ => Symbols.notifications_active_rounded,
  };

  return showDialog<void>(
    context: context,
    barrierDismissible: item.dismissible,
    builder: (dialogContext) => PopScope(
      canPop: item.dismissible,
      child: Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: AlertDialog(
          icon: Icon(icon, size: 32, color: Theme.of(dialogContext).colorScheme.primary),
          title: Text(title, textAlign: TextAlign.center),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: SingleChildScrollView(
              child: Text(
                message,
                style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
            ),
          ),
          actions: [
            if (item.dismissible)
              TextButton(
                onPressed: () {
                  state.acknowledgeAnnouncement(item);
                  Navigator.of(dialogContext).pop();
                },
                child: Text(isRtl ? 'بستن' : 'Dismiss'),
              ),
            if (action != null && action.type == 'open_url' && action.url != null)
              FilledButton(
                onPressed: () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  final opened = await VpnChannel.openUrl(action.url!);
                  if (opened) {
                    state.acknowledgeAnnouncement(item);
                    if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                  } else {
                    await Clipboard.setData(ClipboardData(text: action.url!));
                    messenger?.showSnackBar(
                      SnackBar(
                        content: Text(isRtl ? 'لینک کپی شد.' : 'Link copied.'),
                      ),
                    );
                  }
                },
                child: Text(action.textFor(locale)),
              )
            else if (!item.dismissible)
              FilledButton(
                onPressed: () {
                  state.acknowledgeAnnouncement(item);
                  Navigator.of(dialogContext).pop();
                },
                child: Text(isRtl ? 'متوجه شدم' : 'OK'),
              ),
          ],
        ),
      ),
    ),
  );
}
