import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../services/vpn_channel.dart';
import '../state/app_state.dart';
import 'country_flag.dart';
import 'format.dart';

const _cardBg = Color(0xFF1A1F38);
const _innerBg = Color(0xFF121528);
const _cyan = Color(0xFF00D2FF);
const _purple = Color(0xFF8B5CF6);
const _coralStart = Color(0xFFFF6B4A);
const _coralEnd = Color(0xFFFF4F5E);
const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// Offers to relaunch the app elevated after VPN mode failed for lack of administrator rights.
Future<void> askAdmin(BuildContext context, AppState state) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Administrator rights needed'),
      content: const Text(
        'VPN mode needs administrator rights. Restart Pani Mesh as administrator?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Restart as admin'),
        ),
      ],
    ),
  );
  if (yes == true) await state.restartAsAdmin();
}

/// Reusable animated Pani Mesh orb button used by both mobile [StatusCard]
/// and the symmetrical Windows desktop layout.
class PaniOrbButton extends StatefulWidget {
  const PaniOrbButton({
    super.key,
    required this.status,
    required this.busy,
    required this.onTap,
    this.size = 286,
  });

  final VpnStatus status;
  final bool busy;
  final VoidCallback? onTap;
  final double size;

  @override
  State<PaniOrbButton> createState() => _PaniOrbButtonState();
}

class _PaniOrbButtonState extends State<PaniOrbButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(PaniOrbButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _syncAnimation();
  }

  void _syncAnimation() {
    final status = widget.status;
    if (status == VpnStatus.disconnected) {
      if (_animController.isAnimating) _animController.stop();
      return;
    }
    final targetDuration =
        (status == VpnStatus.connecting || status == VpnStatus.disconnecting)
        ? const Duration(milliseconds: 19800)
        : const Duration(seconds: 156);
    if (_animController.duration != targetDuration) {
      final saved = _animController.value;
      _animController.duration = targetDuration;
      _animController.forward(from: saved).then((_) {
        if (mounted &&
            widget.status != VpnStatus.disconnected &&
            _animController.duration == targetDuration &&
            !_animController.isAnimating) {
          _animController.repeat();
        }
      });
    } else if (!_animController.isAnimating) {
      _animController.repeat();
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: FittedBox(
        fit: BoxFit.contain,
        child: _PowerButton(
          status: widget.status,
          animation: _animController,
          busy: widget.busy,
          onTap: widget.onTap,
        ),
      ),
    );
  }
}

class StatusCard extends StatefulWidget {
  const StatusCard({super.key});

  @override
  State<StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<StatusCard> with SingleTickerProviderStateMixin {
  Timer? _ticker;
  DateTime? _since;
  VpnStatus? _prevStatus;
  late final AnimationController _animController = AnimationController(vsync: this, duration: const Duration(seconds: 2));
  
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final status = state.status;
    if (status == VpnStatus.connected) {
      _since ??= state.connectedAt ?? DateTime.now();
      _ticker ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) {
          if (mounted) setState(() {});
        },
      );
    } else {
      _ticker?.cancel();
      _ticker = null;
      _since = null;
    }
    if (status == VpnStatus.disconnected) {
      if (_animController.isAnimating) _animController.stop();
    } else {
      final targetDuration =
          (status == VpnStatus.connecting || status == VpnStatus.disconnecting)
          ? const Duration(milliseconds: 19800)
          : const Duration(seconds: 156);
      if (_animController.duration != targetDuration) {
        final saved = _animController.value;
        _animController.duration = targetDuration;
        _animController.forward(from: saved).then((_) {
          if (mounted &&
              _prevStatus != VpnStatus.disconnected &&
              _animController.duration == targetDuration &&
              !_animController.isAnimating) {
            _animController.repeat();
          }
        });
      } else if (!_animController.isAnimating) {
        _animController.repeat();
      }
    }
    if (_prevStatus != VpnStatus.connected && status == VpnStatus.connected && state.pingMs == null && !state.pinging) { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) state.testPing(); }); }
_prevStatus = status;
  }

  @override
  void dispose() {
    _ticker?.cancel();
_animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final status = state.status;
    final busy = state.isBusy;
    final connected = status == VpnStatus.connected;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    final durationText = connected && _since != null
        ? formatDuration(DateTime.now().difference(_since!))
        : '--:--:--';

    // When disconnected, show the local ISP IP/ISP instead of the exit IPs.
    final ips = state.myIps;
    final showLocal = !connected && ips?.hasLocal == true;
    final myIp = showLocal ? ips?.local : ips?.other;
    final isp = showLocal ? ips?.local?.isp : ips?.other?.isp;

    final cardColor = isDark ? _cardBg : theme.colorScheme.surfaceContainerLow;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: borderColor),
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 24,
                  offset: const Offset(0, 12),
                ),
              ]
            : null,
      ),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: Column(
        children: [
          _PowerButton(
            status: status,
            animation: _animController,
            busy: busy,
            onTap: status == VpnStatus.disconnecting ? null : state.toggle, // busy ? null : state.toggle,
          ),
          if (status == VpnStatus.connecting && state.exitDetail != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _purple.withValues(alpha: 0.45),
                  width: 0.9,
                ),
              ),
              child: Text(
                state.exitDetail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.92)
                      : theme.colorScheme.onSurface,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          _Metrics(
            durationText: durationText,
            connected: connected,
            pinging: state.pinging,
            pingMs: state.pingMs,
            onPing: state.testPing,
            myIp: myIp,
            workerIp: ips?.cloudflare,
            isp: isp,
            lanIp: state.lanIp,
            lanSharing: state.device.lanSharing,
          ),
        ],
      ),
    );
  }
}

class _PowerButton extends StatelessWidget {
  const _PowerButton({
    required this.status,
    required this.busy,
required this.animation,
    required this.onTap,
  });

  final VpnStatus status;
  final bool busy;
final Animation<double> animation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    final (Color primary, Color secondary, String label) = switch (status) {
      VpnStatus.connected => (_coralStart, _coralEnd, 'CONNECTED'),
      VpnStatus.connecting => (_purple, const Color(0xFF6D28D9), 'CONNECTING'),
      VpnStatus.disconnecting => (
        _purple,
        const Color(0xFF6D28D9),
        'DISCONNECTING',
      ),
      VpnStatus.disconnected => (_cyan, _purple, 'TAP TO CONNECT'),
    };

    final innerColor = isDark ? _innerBg : theme.colorScheme.surface;
    final labelColor = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : theme.colorScheme.onSurface;

    return Semantics(
      button: true,
      label: status == VpnStatus.disconnected ? 'Connect' : 'Disconnect',
      child: SizedBox(
        width: 286,
        height: 286,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: const Size(286, 286),
                isComplex: true,
                willChange: busy || status == VpnStatus.connected,
                painter: _MeshRingPainter(
                  animation: animation,
                  primary: primary,
                  secondary: secondary,
                  tertiary: status == VpnStatus.disconnected
                      ? _coralStart
                      : secondary,
                  connected: status == VpnStatus.connected,
                  active: busy,
                ),
              ),
            ),
            RepaintBoundary(
              child: Container(
                width: 146,
                height: 146,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFF00D2FF),
                      Color(0xFF8B5CF6),
                      Color(0xFFFF6B4A),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: primary.withValues(
                        alpha: status == VpnStatus.connected ? 0.56 : 0.26,
                      ),
                      blurRadius: status == VpnStatus.connected ? 30 : 28,
                      spreadRadius: status == VpnStatus.connected ? 4 : 2,
                    ),
                    BoxShadow(
                      color: secondary.withValues(alpha: 0.28),
                      blurRadius: 36,
                      spreadRadius: 1,
                    ),
                    if (status == VpnStatus.connected)
                      BoxShadow(
                        color: primary.withValues(alpha: 0.34),
                        blurRadius: 52,
                        spreadRadius: 6,
                      ),
                  ],
                ),
                child: Material(
                  color: innerColor,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onTap,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: status == VpnStatus.connected
                            ? const RadialGradient(
                                colors: [
                                  Color(0x45FFA56E),
                                  Color(0x2E8B5CF6),
                                  Color(0xFF1B1469),
                                ],
                                stops: [0.0, 0.55, 1.0],
                              )
                            : null,
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: isDark ? 0.08 : 0.2,
                          ),
                        ),
                      ),
                      child: ClipOval(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            AnimatedOpacity(
                              duration: const Duration(milliseconds: 400),
                              opacity: status == VpnStatus.connected
                                  ? 0.96
                                  : (status == VpnStatus.connecting ||
                                            status == VpnStatus.disconnecting
                                        ? 0.24
                                        : 0.11),
                              child: AnimatedScale(
                                duration: const Duration(milliseconds: 450),
                                scale: status == VpnStatus.connected
                                    ? 1.04
                                    : 0.96,
                                child: Image.asset(
                                  'assets/icons/pani_face_only.png',
                                  width: 120,
                                  height: 120,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            AnimatedOpacity(
                              opacity: status == VpnStatus.connected ? 0.0 : 1.0,
                              duration: const Duration(milliseconds: 450),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Symbols.power_settings_new_rounded,
                                    size: 46,
                                    shadows: status == VpnStatus.connected
                                        ? const [
                                            Shadow(
                                              color: Color(0xCC000000),
                                              blurRadius: 10,
                                            ),
                                          ]
                                        : null,
                                    color: primary,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    label,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: labelColor,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.3,
                                      shadows: status == VpnStatus.connected
                                          ? const [
                                              Shadow(
                                                color: Color(0xCC000000),
                                                blurRadius: 8,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                  if (status == VpnStatus.connecting) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      'TAP TO CANCEL',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: labelColor.withValues(alpha: 0.7),
                                        fontSize: 9,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MeshRingPainter extends CustomPainter {
  _MeshRingPainter({
    required this.animation,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.active,
    required this.connected,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final bool active;
  final bool connected;

  static const int _n = 12;
  static const _palette = [
    Color(0xFF00D2FF),
    Color(0xFF8B5CF6),
    Color(0xFFFF6B4A),
  ];

  // Precomputed once instead of allocating colors and trig constants every frame.
  static final List<Color> _nodeColors = List<Color>.generate(_n, (i) {
    final t = (i / _n) * 3.0;
    if (t < 1.0) return Color.lerp(_palette[0], _palette[1], t)!;
    if (t < 2.0) return Color.lerp(_palette[1], _palette[2], t - 1.0)!;
    return Color.lerp(_palette[2], _palette[0], t - 2.0)!;
  }, growable: false);

  static final List<double> _baseAngles = List<double>.generate(
    _n,
    (i) => (i / _n) * 2 * math.pi - math.pi / 2,
    growable: false,
  );
  static final List<double> _jitterA = List<double>.generate(
    _n,
    (i) => math.sin(i * 2.3 + 0.7) * 0.12,
    growable: false,
  );
  static final List<double> _jitterR = List<double>.generate(
    _n,
    (i) => math.cos(i * 1.7 + 0.4) * 0.014,
    growable: false,
  );

  // Reusable Paint objects and node coordinate buffers to avoid GC churn.
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _linePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _nodePaint = Paint()..style = PaintingStyle.fill;

  final List<Offset> _edgeNodes = List<Offset>.filled(_n, Offset.zero);
  final List<Offset> _ring1Nodes = List<Offset>.filled(_n, Offset.zero);
  final List<Offset> _ring2Nodes = List<Offset>.filled(_n, Offset.zero);
  final List<Offset> _ring3Nodes = List<Offset>.filled(_n, Offset.zero);
  final List<Offset> _outerDotNodes = List<Offset>.filled(_n, Offset.zero);

  @override
  void paint(Canvas canvas, Size size) {
    final progress = animation.value;
    final center = Offset(size.width / 2, size.height / 2);
    final w = size.width;
    final rEdge = w * 0.265;
    final r1 = w * 0.328;
    final r2 = w * 0.405;
    final r3 = w * 0.468;
    final rOuter = r3 * 1.03;
    final intensity = connected ? 1.0 : (active ? 0.85 : 0.62);
    final rot1 = (!active && !connected) ? 0.0 : progress * 6 * math.pi;
    final rot2 = (!active && !connected) ? 0.0 : -progress * 4 * math.pi;
    final pulse = (!active && !connected)
        ? 0.45
        : (active
              ? 0.5 + 0.5 * math.sin(progress * 2 * math.pi * 16)
              : 0.7 + 0.3 * math.sin(progress * 2 * math.pi * 55));

    const a1Off = math.pi / _n;
    const a3Off = math.pi / (_n * 1.5);
    for (int i = 0; i < _n; i++) {
      final baseA = _baseAngles[i] + rot1;
      final a1 = baseA + a1Off;
      final a2 = _baseAngles[i] + rot2 + _jitterA[i];
      final a3 = baseA + a3Off;
      final rr2 = r2 + _jitterR[i] * w;
      _edgeNodes[i] = Offset(
        center.dx + rEdge * math.cos(baseA),
        center.dy + rEdge * math.sin(baseA),
      );
      _ring1Nodes[i] = Offset(
        center.dx + r1 * math.cos(a1),
        center.dy + r1 * math.sin(a1),
      );
      _ring2Nodes[i] = Offset(
        center.dx + rr2 * math.cos(a2),
        center.dy + rr2 * math.sin(a2),
      );
      _ring3Nodes[i] = Offset(
        center.dx + r3 * math.cos(a3),
        center.dy + r3 * math.sin(a3),
      );
      _outerDotNodes[i] = Offset(
        center.dx + rOuter * math.cos(baseA),
        center.dy + rOuter * math.sin(baseA),
      );
    }

    _ringPaint
      ..strokeWidth = 3.2
      ..color = _palette[0].withValues(alpha: (0.16 + 0.08 * pulse) * intensity);
    canvas.drawCircle(center, r1, _ringPaint);
    _ringPaint
      ..strokeWidth = 1.0
      ..color = _palette[0].withValues(alpha: (0.48 + 0.14 * pulse) * intensity);
    canvas.drawCircle(center, r1, _ringPaint);

    // Draw mesh lines without allocating 108 per-segment gradient shaders per frame.
    final faintAlpha = (0.28 + 0.10 * pulse) * intensity;
    final boldAlpha = (0.62 + 0.18 * pulse) * intensity;
    for (int i = 0; i < _n; i++) {
      final next = (i + 1) % _n;
      final prev = (i + _n - 1) % _n;
      final c = _nodeColors[i];
      final faintColor = c.withValues(alpha: faintAlpha);
      final boldColor = c.withValues(alpha: boldAlpha);

      _linePaint
        ..strokeWidth = 0.85
        ..color = faintColor;
      canvas.drawLine(_ring1Nodes[i], _ring1Nodes[next], _linePaint);
      canvas.drawLine(_edgeNodes[i], _ring1Nodes[i], _linePaint);
      canvas.drawLine(_edgeNodes[i], _ring1Nodes[prev], _linePaint);
      canvas.drawLine(_ring1Nodes[i], _ring2Nodes[i], _linePaint);
      canvas.drawLine(_ring1Nodes[i], _ring2Nodes[next], _linePaint);
      canvas.drawLine(_ring2Nodes[next], _ring3Nodes[i], _linePaint);

      _linePaint
        ..strokeWidth = 1.35
        ..color = boldColor;
      canvas.drawLine(_ring2Nodes[i], _ring2Nodes[next], _linePaint);
      canvas.drawLine(_ring3Nodes[i], _ring3Nodes[next], _linePaint);
      canvas.drawLine(_ring2Nodes[i], _ring3Nodes[i], _linePaint);
    }

    // Soft concentric translucent halos instead of 48 per-node radial gradient shaders.
    void drawNode(Offset pos, Color color, double radius, double alpha) {
      final a = alpha * intensity;
      _nodePaint.color = color.withValues(alpha: a * 0.18);
      canvas.drawCircle(pos, radius * 2.3, _nodePaint);
      _nodePaint.color = color.withValues(alpha: a * 0.34);
      canvas.drawCircle(pos, radius * 1.45, _nodePaint);
      _nodePaint.color = color.withValues(alpha: a);
      canvas.drawCircle(pos, radius, _nodePaint);
    }

    final outerNodeAlpha = 0.90 + 0.10 * pulse;
    for (int i = 0; i < _n; i++) {
      final c = _nodeColors[i];
      drawNode(_ring3Nodes[i], c, 2.8, outerNodeAlpha);
      drawNode(_ring2Nodes[i], c, 2.2, 0.72);
      drawNode(_ring1Nodes[i], c, 1.7, 0.55);
      drawNode(_outerDotNodes[i], c, 1.3, 0.65);
    }
  }

  @override
  bool shouldRepaint(_MeshRingPainter oldDelegate) =>
      oldDelegate.animation != animation ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.tertiary != tertiary ||
      oldDelegate.active != active ||
      oldDelegate.connected != connected;
}

class _Metrics extends StatelessWidget {
  const _Metrics({
    required this.durationText,
    required this.connected,
    required this.pinging,
    required this.pingMs,
    required this.onPing,
    required this.myIp,
    required this.workerIp,
    required this.isp,
    required this.lanIp,
    required this.lanSharing,
  });

  final String durationText;
  final bool connected;
  final bool pinging;
  final int? pingMs;
  final Future<void> Function() onPing;
  final ({String? countryCode, String ip, String? isp})? myIp;
  final ({String? countryCode, String ip, String? isp})? workerIp;
  final String? isp;
  final String? lanIp;
  final bool lanSharing;

  @override
  Widget build(BuildContext context) {
    final pingText = pinging
        ? '...'
        : pingMs == null
            ? '--'
            : '${pingMs}ms';

    final twoIps = workerIp != null && workerIp?.ip != myIp?.ip;
    // With LAN sharing on, other devices use this phone's LAN IP with port
    // 10808 for the SOCKS/HTTP proxy.
    final proxy = lanIp != null && lanSharing ? '$lanIp:10808' : 'Disabled';
    final proxyText = lanIp == null ? '--' : proxy;
    final proxyCopy = lanIp != null && lanSharing ? proxy : lanIp;

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _Metric(
                label: 'Duration',
                value: durationText,
                tabular: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Metric(
                label: 'Ping',
                value: pingText,
                tabular: true,
                trailing: connected
                    ? _PingButton(pinging: pinging, onTap: onPing)
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _Metric(
                label: 'My IP',
                value: _formatIp(myIp),
                copyValue: myIp?.ip,
                leading: myIp?.countryCode?.isNotEmpty == true
                    ? CountryFlag(countryCode: myIp!.countryCode!)
                    : null,
                tabular: true,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Metric(
                label: 'ISP',
                value: isp ?? '--',
                copyValue: isp,
                tabular: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _Metric(
                label: 'Share proxy',
                value: proxyText,
                copyValue: proxyCopy,
                tabular: true,
              ),
            ),
            if (twoIps) ...[
              const SizedBox(width: 10),
              Expanded(
                child: _Metric(
                  label: 'Worker IP',
                  value: _formatIp(workerIp),
                  copyValue: workerIp?.ip,
                  leading: workerIp?.countryCode?.isNotEmpty == true
                      ? CountryFlag(countryCode: workerIp!.countryCode!)
                      : null,
                  tabular: true,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  static String _formatIp(({String? countryCode, String ip, String? isp})? info) {
    return info?.ip ?? '--';
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.copyValue,
    this.leading,
    this.trailing,
    this.tabular = false,
  });

  final String label;
  final String value;
  final String? copyValue;
  final Widget? leading;
  final Widget? trailing;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final bg = isDark
        ? _innerBg.withValues(alpha: 0.72)
        : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.4);

    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.55)
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (tabular
                          ? theme.textTheme.bodyMedium?.merge(_tabular)
                          : theme.textTheme.bodyMedium)
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );

    if (copyValue == null || copyValue!.isEmpty) return content;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: copyValue!));
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Copied $copyValue'),
              duration: const Duration(seconds: 2),
            ),
          );
        },
        child: content,
      ),
    );
  }
}

class _PingButton extends StatelessWidget {
  const _PingButton({required this.pinging, required this.onTap});

  final bool pinging;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: pinging ? null : onTap,
      tooltip: 'Test ping',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      icon: pinging
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Symbols.speed_rounded, size: 18, color: _cyan),
    );
  }
}

