import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../models/settings.dart';
import '../services/vpn_channel.dart';
import '../services/xray/models.dart';
import '../state/app_state.dart';
import 'about_pani_dialog.dart';
import 'announcement_dialog.dart';
import 'chip_menu.dart';
import 'config_view_page.dart';
import 'connection_card.dart';
import 'country_flag.dart';
import 'format.dart';
import 'log_page.dart';
import 'masque_sni_picker.dart';
import 'settings_page.dart';
import 'status_card.dart';
import 'theme.dart';
import 'update_dialog.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final pendingUpdate = state.availableUpdate;
    if (pendingUpdate != null &&
        !state.updateDismissed &&
        !state.updateDialogShown) {
      state.markUpdateDialogShown();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        showUpdateDialog(context, state, pendingUpdate);
      });
    } else if (state.activeAnnouncement != null &&
        (pendingUpdate == null || state.updateDismissed)) {
      final notice = state.activeAnnouncement!;
      state.markAnnouncementPresented(notice);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        showAnnouncementDialog(context, state, notice);
      });
    }

    final width = MediaQuery.sizeOf(context).width;
    final useDesktopLayout = Platform.isWindows || width >= 720;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: useDesktopLayout ? Colors.transparent : null,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: () => showAboutPaniDialog(context),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/icons/pani_mesh_logo.png',
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Pani Mesh',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          if (!useDesktopLayout) ...[
            ChipMenu(
              values: Platform.isWindows
                  ? AppMode.values
                  : const [AppMode.vpn, AppMode.proxy],
              selected: state.device.appMode,
              label: (v) => v.label,
              onSelected: state.setAppMode,
              enabled: !state.isBusy,
            ),
            const SizedBox(width: 4),
          ],
          IconButton(
            tooltip: 'Logs',
            icon: const Icon(Symbols.bug_report_rounded),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const LogPage())),
          ),
          IconButton(
            tooltip: 'View config',
            icon: const Icon(Symbols.data_object_rounded),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ConfigViewPage())),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Symbols.settings_rounded),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          ),
          if (useDesktopLayout) const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: useDesktopLayout
            ? const _DesktopHomeBody()
            : const _MobileHomeBody(),
      ),
    );
  }
}

class _MobileHomeBody extends StatelessWidget {
  const _MobileHomeBody();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          if (state.availableUpdate != null && !state.updateDismissed)
            const _UpdateAvailableBanner(),
          if (state.needsReconnect) const _ReconnectBanner(),
          if (state.error != null && state.status == VpnStatus.disconnected)
            const _ErrorBanner(),
          const SizedBox(height: 16),
          const StatusCard(),
          const SizedBox(height: 16),
          const ConnectionCard(),
          const SizedBox(height: 16),
          const _TrafficRow(),
        ],
      ),
    );
  }
}

/// Symmetrical desktop home layout modeled after Pani VPN on Windows:
/// centered orb, compact live status pills, `Proxy | System proxy | VPN`
/// segmented capsule, MASQUE/Psiphon quick controls, and symmetrical IP +
/// Download/Upload cards at the bottom with zero vertical scroll.
class _DesktopHomeBody extends StatefulWidget {
  const _DesktopHomeBody();

  @override
  State<_DesktopHomeBody> createState() => _DesktopHomeBodyState();
}

class _DesktopHomeBodyState extends State<_DesktopHomeBody> {
  Timer? _ticker;
  DateTime? _since;
  VpnStatus? _prevStatus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final status = state.status;
    if (status == VpnStatus.connected) {
      _since ??= state.connectedAt ?? DateTime.now();
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
      _since = null;
    }
    if (_prevStatus != VpnStatus.connected &&
        status == VpnStatus.connected &&
        state.pingMs == null &&
        !state.pinging) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) state.testPing();
      });
    }
    _prevStatus = status;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final connected = state.status == VpnStatus.connected;
    final durationText = connected && _since != null
        ? formatDuration(DateTime.now().difference(_since!))
        : '--:--';
    final pingText = state.pinging
        ? '…'
        : state.pingMs == null
        ? '-- ms'
        : '${state.pingMs} ms';

    final exit = state.exitNode;
    final region = state.device.exitRegion;
    final regionLabel = region.isEmpty
        ? 'Fastest'
        : exitRegions[region] ?? region;
    final modeSummary = state.mode == ConnectionMode.psiphon
        ? 'Psiphon · $regionLabel'
        : exit == ExitNode.psiphon
        ? 'MASQUE · Psiphon ($regionLabel)'
        : 'MASQUE · ${state.profile.masque.transport.toUpperCase()}';

    final ips = state.myIps;
    final showLocal = !connected && ips?.hasLocal == true;
    final displayIp = showLocal ? ips?.local : ips?.other;

    return Container(
      width: double.infinity,
      decoration: isDark
          ? const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.45),
                radius: 0.95,
                colors: [Color(0xFF231942), Color(0xFF121528)],
              ),
            )
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (state.availableUpdate != null && !state.updateDismissed)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: _UpdateAvailableBanner(),
                        ),
                      if (state.needsReconnect)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: _ReconnectBanner(),
                        ),
                      if (state.error != null &&
                          state.status == VpnStatus.disconnected)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: _ErrorBanner(),
                        ),
                      PaniOrbButton(
                        status: state.status,
                        busy: state.isBusy,
                        size: 228,
                        onTap: state.status == VpnStatus.disconnecting
                            ? null
                            : state.toggle,
                      ),
                const SizedBox(height: 10),
                if (state.status == VpnStatus.connecting &&
                    state.exitDetail != null) ...[
                  _DesktopStatusPill(
                    icon: Symbols.sync_rounded,
                    text: state.exitDetail!,
                    accent: const Color(0xFF8B5CF6),
                  ),
                  const SizedBox(height: 8),
                ],
                // 3 compact live status pills under the orb
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _DesktopStatusPill(
                      icon: Symbols.bolt_rounded,
                      text: pingText,
                      accent: const Color(0xFFFF7139),
                      onTap: connected && !state.pinging
                          ? state.testPing
                          : null,
                    ),
                    _DesktopStatusPill(
                      icon: Symbols.circle,
                      iconSize: 8,
                      text: modeSummary,
                      accent: connected
                          ? const Color(0xFF22C55E)
                          : const Color(0xFFFF7139),
                    ),
                    _DesktopStatusPill(
                      icon: Symbols.schedule_rounded,
                      text: durationText,
                      accent: const Color(0xFFB8C0D9),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Segmented Proxy | System proxy | VPN capsule
                _DesktopAppModeSegment(state: state),
                const SizedBox(height: 8),
                Text(
                  switch (state.device.appMode) {
                    AppMode.vpn => 'All Windows traffic goes through the VPN.',
                    AppMode.systemProxy =>
                      'System proxy is configured automatically while connected.',
                    AppMode.proxy =>
                      'Local SOCKS/HTTP proxy runs on 127.0.0.1:10808.',
                  },
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.58)
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                // Compact quick controls row (MASQUE mode / SNI / Exit / Region)
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (state.mode == ConnectionMode.masque) ...[
                      ChipMenu(
                        values: MasqueVariant.values,
                        selected: state.masqueVariant,
                        label: (v) =>
                            v.label(state.profile.masque.transport == 'h3'),
                        onSelected: state.setMasqueVariant,
                        enabled: !state.isBusy,
                      ),
                      _DesktopSniChip(state: state),
                      ChipMenu(
                        values: const [ExitNode.worker, ExitNode.psiphon],
                        selected: exit,
                        label: (n) =>
                            n == ExitNode.psiphon ? 'Psiphon Exit' : 'Direct',
                        onSelected: state.setExitNode,
                        enabled: !state.isBusy,
                      ),
                    ],
                    if (state.mode == ConnectionMode.psiphon ||
                        exit == ExitNode.psiphon)
                      ChipMenu(
                        values: ['', ...exitRegions.keys],
                        selected: region,
                        label: (code) => code.isEmpty
                            ? 'Fastest'
                            : exitRegions[code] ?? code,
                        leading: (code) => code.isEmpty
                            ? const SizedBox.shrink()
                            : CountryFlag(countryCode: code),
                        onSelected: state.setExitRegion,
                        enabled: !state.isBusy,
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                // Symmetrical bottom row: IP/Flag card | Download/Upload card
                Row(
                  children: [
                    Expanded(
                      child: _DesktopLocationCard(
                        title: state.mode == ConnectionMode.psiphon
                            ? 'Psiphon Exit'
                            : exit == ExitNode.psiphon
                            ? 'MASQUE · Psiphon'
                            : (showLocal ? 'Local Network' : 'MASQUE Exit'),
                        ip: displayIp?.ip ?? '--',
                        isp: displayIp?.isp,
                        countryCode: displayIp?.countryCode,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _DesktopThroughputCard(
                        downSpeed: state.downSpeed,
                        upSpeed: state.upSpeed,
                        totalDown: state.totalDown,
                        totalUp: state.totalUp,
                      ),
                    ),
                  ],
                ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopStatusPill extends StatelessWidget {
  const _DesktopStatusPill({
    required this.icon,
    required this.text,
    required this.accent,
    this.iconSize = 14,
    this.onTap,
  });

  final IconData icon;
  final String text;
  final Color accent;
  final double iconSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Theme.of(context).colorScheme.surfaceContainerHighest;
    final border = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5);

    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize, color: accent),
          const SizedBox(width: 6),
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.92)
                  : Theme.of(context).colorScheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return child;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: child,
      ),
    );
  }
}

class _DesktopAppModeSegment extends StatelessWidget {
  const _DesktopAppModeSegment({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final modes = Platform.isWindows
        ? const [AppMode.proxy, AppMode.systemProxy, AppMode.vpn]
        : const [AppMode.proxy, AppMode.vpn];

    IconData iconFor(AppMode mode) => switch (mode) {
      AppMode.proxy => Symbols.code_rounded,
      AppMode.systemProxy => Symbols.laptop_windows_rounded,
      AppMode.vpn => Symbols.vpn_lock_rounded,
    };

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in modes)
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: state.isBusy ? null : () => state.setAppMode(m),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: state.device.appMode == m
                        ? const LinearGradient(
                            colors: [Color(0xFF8B5CF6), Color(0xFFFF7139)],
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                          )
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        iconFor(m),
                        size: 16,
                        color: state.device.appMode == m
                            ? Colors.white
                            : (isDark
                                  ? Colors.white.withValues(alpha: 0.68)
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        m.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: state.device.appMode == m
                              ? Colors.white
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.72)
                                    : Theme.of(context).colorScheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DesktopSniChip extends StatelessWidget {
  const _DesktopSniChip({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = !state.isBusy;
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: enabled ? () => showMasqueSniPicker(context, state) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.host_rounded,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  state.activeMasqueSniLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
              ),
              Icon(
                Symbols.expand_more_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopLocationCard extends StatelessWidget {
  const _DesktopLocationCard({
    required this.title,
    required this.ip,
    this.isp,
    this.countryCode,
  });

  final String title;
  final String ip;
  final String? isp;
  final String? countryCode;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final cardBg = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : theme.colorScheme.surfaceContainerLow;
    final border = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: ip == '--'
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: ip));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Copied $ip'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              if (countryCode != null && countryCode!.isNotEmpty)
                CountryFlag(countryCode: countryCode!, width: 32, height: 22)
              else
                Icon(
                  Symbols.public_rounded,
                  size: 26,
                  color: theme.colorScheme.primary,
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.58)
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ip,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (isp != null && isp!.isNotEmpty)
                      Text(
                        isp!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.48)
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopThroughputCard extends StatelessWidget {
  const _DesktopThroughputCard({
    required this.downSpeed,
    required this.upSpeed,
    required this.totalDown,
    required this.totalUp,
  });

  final int downSpeed;
  final int upSpeed;
  final int totalDown;
  final int totalUp;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final cardBg = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : theme.colorScheme.surfaceContainerLow;
    final border = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    Widget stat(IconData icon, String label, int rate, int total, Color color) {
      return Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(color: color),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${formatBytes(rate)}/s',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              'Total ${formatBytes(total)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.48)
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(minHeight: 84),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          stat(
            Symbols.arrow_downward_rounded,
            'Download',
            downSpeed,
            totalDown,
            const Color(0xFF8B5CF6),
          ),
          const SizedBox(width: 12),
          stat(
            Symbols.arrow_upward_rounded,
            'Upload',
            upSpeed,
            totalUp,
            const Color(0xFFFF7139),
          ),
        ],
      ),
    );
  }
}

class _UpdateAvailableBanner extends StatelessWidget {
  const _UpdateAvailableBanner();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final update = state.availableUpdate;
    if (update == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.primary.withValues(alpha: 0.45),
          width: 0.9,
        ),
      ),
      color: scheme.surfaceContainer,
      elevation: 0,
      child: ListTile(
        leading: Icon(Symbols.system_update_rounded, color: scheme.primary),
        title: Text('Pani Mesh ${update.version} available'),
        subtitle: const Text('Tap to download and install.'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.tonal(
              onPressed: () => showUpdateDialog(context, state, update),
              child: const Text('Update'),
            ),
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Symbols.close_rounded, size: 18),
              onPressed: state.dismissUpdate,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReconnectBanner extends StatelessWidget {
  const _ReconnectBanner();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
          width: 0.75,
        ),
      ),
      color: scheme.surfaceContainer,
      elevation: 0,
      child: ListTile(
        leading: Icon(Symbols.sync_rounded, color: scheme.primary),
        title: const Text('Settings changed'),
        subtitle: const Text('Reconnect to apply them.'),
        trailing: FilledButton.tonal(
          onPressed: () async {
            await state.reconnect();
            if (context.mounted && state.needsAdmin) askAdmin(context, state);
          },
          child: const Text('Apply'),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final msg = state.error;
    if (msg == null || msg.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.error.withValues(alpha: 0.6),
          width: 0.9,
        ),
      ),
      color: scheme.errorContainer.withValues(alpha: 0.35),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Symbols.error_outline_rounded, color: scheme.error, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                msg,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrafficRow extends StatelessWidget {
  const _TrafficRow();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: _TrafficCard(
              icon: Symbols.arrow_downward_rounded,
              rate: state.downSpeed,
              total: state.totalDown,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _TrafficCard(
              icon: Symbols.arrow_upward_rounded,
              rate: state.upSpeed,
              total: state.totalUp,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrafficCard extends StatelessWidget {
  final IconData icon;
  final int rate;
  final int total;
  const _TrafficCard({
    required this.icon,
    required this.rate,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      shape: roundedShape(
        kCardRadius,
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
          width: 0.75,
        ),
      ),
      color: scheme.surfaceContainer,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              spacing: 6,
              children: [
                Icon(icon, size: 18, weight: 600, color: muted),
                Text(
                  '${formatBytes(rate)}/s',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Text(
              'Total ${formatBytes(total)}',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProtocolSelectorCard extends StatelessWidget {
  const _ProtocolSelectorCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final modes = state.availableModes;
    final selected = state.mode;
    final busy = state.isBusy;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final cardColor = isDark
        ? const Color(0xFF1A1F38)
        : theme.colorScheme.surfaceContainerLow;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'CONNECTION MODE',
            style: theme.textTheme.labelSmall?.copyWith(
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.65)
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < modes.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _ProtocolChip(
                    label: modes[i].label,
                    selected: modes[i] == selected,
                    onTap: busy ? null : () => state.setMode(modes[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProtocolChip extends StatelessWidget {
  const _ProtocolChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: selected
                ? const LinearGradient(
                    colors: [Color(0xFF00D2FF), Color(0xFF8B5CF6)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: selected
                ? null
                : (isDark
                      ? const Color(0xFF121528)
                      : theme.colorScheme.surfaceContainerHighest),
            border: selected
                ? null
                : Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.5,
                          ),
                  ),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: selected
                  ? Colors.white
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.78)
                        : theme.colorScheme.onSurface),
            ),
          ),
        ),
      ),
    );
  }
}
