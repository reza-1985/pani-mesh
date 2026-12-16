import 'dart:math';

import '../../models/settings.dart';
import 'builds/build.dart';
import 'builds/constants.dart' as c;
import 'builds/masque.dart' as masque_build;
import 'builds/scanner.dart' as scanner;
import 'context.dart';
import 'models.dart';
import 'selection.dart' as selection;

/// Builds Xray configs from the BPB settings, mirroring BPB-Worker-Panel's
/// src/cores/xray (configs.ts, outbounds.ts, dns.ts, routing.ts) but with a
/// TUN inbound for the Android VPN and VLESS as the only protocol.
///
/// The facade: it fixes what a build reads (an [XrayContext]) and hands it to `builds/`.
class XrayConfigBuilder {
  static const httpsPorts = c.httpsPorts;
  static const probeUrl = c.probeUrl;
  static const connectivityUrl = c.connectivityUrl;
  static const fakeSniServers = c.fakeSniServers;
  static const localProxyPort = c.localProxyPort;
  static const exitUpstreamPort = c.exitUpstreamPort;
  static const exitPort = c.exitPort;
  static const sshPort = c.sshPort;
  static const exitDnsPort = c.exitDnsPort;

  final Profile profile;
  final DeviceSettings device;

  /// The worker to connect to and its VLESS UUID; null for WARP / Serverless only.
  final ActiveWorker? worker;
  final String? uuid;
  final List<String> defaultPrivateDnsServers;
  final HostResolver resolver;
  final Random _random;

  XrayConfigBuilder(
    this.profile,
    this.device, {
    this.worker,
    this.uuid,
    this.defaultPrivateDnsServers = const [],
    HostResolver? resolver,
    Random? random,
  }) : resolver = resolver ?? systemResolve,
       _random = random ?? Random();

  /// The settings and the connection type's exit, as a build reads them.
  XrayContext _context(
    ConnectionMode mode, {
    ExitNode exit = ExitNode.worker,
    bool exitType = false,
    String? masqueSni,
  }) => XrayContext(
    profile: profile,
    device: device,
    worker: worker,
    uuid: uuid,
    defaultPrivateDnsServers: defaultPrivateDnsServers,
    resolver: resolver,
    random: _random,
    mode: mode,
    exit: exit,
    exitType: exitType,
    masqueSni: masqueSni,
  );

  /// Serverless, SSH SOCKS, or a Best Ping balancer over every worker address/port (or WARP
  /// endpoint). [variant] picks Worker's and WARP's config. [masqueSni] overrides the MASQUE
  /// outbound's TLS server name for one build (auto-SNI attempts).
  Future<XrayBuild> build(
    ConnectionMode mode, {
    ConnectionVariant variant = ConnectionVariant.normal,
    String? masqueSni,
  }) => buildConnection(
    _context(
      mode,
      exit: exitFor(mode, device, profile.chains),
      exitType: mode == ConnectionMode.psiphon || mode == ConnectionMode.tor,
      masqueSni: masqueSni,
    ),
    variant,
  );

  /// Builds up to [maxEndpoints] MASQUE outbound templates (without sockopt)
  /// for parallel SNI probing, using the current transport, obfuscation variant,
  /// fingerprint, and account credentials.
  List<Map<String, dynamic>> masqueProbeOutbounds({int maxEndpoints = 2}) {
    final ctx = _context(ConnectionMode.masque);
    final account = ctx.masque.account;
    if (account == null) {
      throw StateError(
        'No MASQUE account yet. Register it in Settings → MASQUE.',
      );
    }
    final endpoints = masque_build.masqueEndpoints(ctx).take(maxEndpoints);
    final h3 = ctx.masque.transport == 'h3';
    final obfuscation = masqueVariantOf(device) == MasqueVariant.obfuscated;
    final out = <Map<String, dynamic>>[];
    for (final ep in endpoints) {
      final json = masque_build
          .masqueOutboundFor(
            ctx,
            account,
            ep,
            h3: h3,
            fragment: obfuscation && !h3,
            noise: obfuscation && h3,
            tag: 'sni-probe',
          )
          .toJson();
      final stream = json['streamSettings'];
      if (stream is Map<String, dynamic>) stream.remove('sockopt');
      out.add(json);
    }
    return out;
  }

  /// Builds parallel MASQUE probe candidates covering BOTH the new H3 + STUN
  /// obfuscation path (`:1701` / `:4500`) and the standard H2 paths, so Auto-SNI
  /// automatically picks whichever transport + SNI connects on the active ISP.
  List<
    ({
      Map<String, dynamic> outbound,
      String transport,
      MasqueVariant variant,
    })
  >
  masqueAutoProbeCandidates({int maxPerMode = 2}) {
    final ctx = _context(ConnectionMode.masque);
    final account = ctx.masque.account;
    if (account == null) {
      throw StateError(
        'No MASQUE account yet. Register it in Settings → MASQUE.',
      );
    }
    final allEndpoints = ctx.masque.endpoints.where(ctx.allowedAddress).toList();
    if (allEndpoints.isEmpty) {
      throw StateError(
        ctx.masque.endpoints.isEmpty
            ? 'Add at least one MASQUE endpoint in settings.'
            : 'All MASQUE endpoints are IPv6: enable IPv6 or add an IPv4 endpoint.',
      );
    }

    final h3Endpoints = <String>[
      ...allEndpoints.where((e) => e.endsWith(':1701') || e.endsWith(':4500')),
      ...masque_build.defaultH3MasqueEndpoints,
    ].toSet().take(maxPerMode).toList();

    final h2Endpoints = allEndpoints
        .where((e) => !e.endsWith(':1701') && !e.endsWith(':4500'))
        .take(maxPerMode)
        .toList();
    if (h2Endpoints.isEmpty) {
      h2Endpoints.addAll(allEndpoints.take(maxPerMode));
    }

    final out =
        <
          ({
            Map<String, dynamic> outbound,
            String transport,
            MasqueVariant variant,
          })
        >[];
    final seen = <String>{};

    void addMode(
      String transport,
      MasqueVariant variant,
      List<String> endpoints,
    ) {
      final h3 = transport == 'h3';
      final obfuscated = variant == MasqueVariant.obfuscated;
      for (final ep in endpoints) {
        final key = '$transport|${variant.name}|$ep';
        if (!seen.add(key)) continue;
        final json = masque_build
            .masqueOutboundFor(
              ctx,
              account,
              ep,
              h3: h3,
              fragment: obfuscated && !h3,
              noise: obfuscated && h3,
              tag: 'sni-probe',
            )
            .toJson();
        final stream = json['streamSettings'];
        if (stream is Map<String, dynamic>) stream.remove('sockopt');
        out.add((outbound: json, transport: transport, variant: variant));
      }
    }

    // Race H3 + STUN obfuscation alongside H2 (both normal and fragment)
    // so whichever method passes the ISP's firewall wins automatically.
    addMode('h3', MasqueVariant.obfuscated, h3Endpoints);
    addMode('h2', MasqueVariant.normal, h2Endpoints);
    addMode('h2', MasqueVariant.obfuscated, h2Endpoints);
    return out;
  }

  /// The scanner VLESS outbound uses the same domain as Best Ping.
  String scannerDomain({required bool masque}) =>
      scanner.scannerDomain(_context(ConnectionMode.worker), masque: masque);

  /// Builds the real outbound used by the scanner; the native bridge replaces its address.
  Map<String, dynamic> scannerOutbound({
    required String protocol,
    required String mode,
    required String domain,
    required int port,
  }) => scanner.scannerOutbound(
    _context(ConnectionMode.worker),
    protocol: protocol,
    mode: mode,
    domain: domain,
    port: port,
  );

  /// The exit node used with [mode] (chosen per connection type); see `selection.dart`.
  static ExitNode exitFor(
    ConnectionMode mode,
    DeviceSettings device,
    List<ChainProxy> chains,
  ) => selection.exitFor(mode, device, chains);

  static List<ChainProxy> chainsFor(
    ConnectionMode mode,
    List<ChainProxy> chains,
  ) => selection.chainsFor(mode, chains);

  static ChainProxy? chainFor(
    ConnectionMode mode,
    DeviceSettings device,
    List<ChainProxy> chains,
  ) => selection.chainFor(mode, device, chains);

  static Map<String, dynamic>? psiphonConfigFor(
    ConnectionMode mode,
    DeviceSettings device,
  ) => selection.psiphonConfigFor(mode, device);

  static MasqueVariant masqueVariantOf(DeviceSettings device) =>
      selection.masqueVariantOf(device);

  static ServerlessMode serverlessModeOf(DeviceSettings device) =>
      selection.serverlessModeOf(device);

  /// Exit name shown in the notification.
  static String exitLabel(ExitNode node) => selection.exitLabel(node);

  /// Resolves [host] with the system resolver; returns an empty list on failure.
  static Future<List<String>> systemResolve(
    String host, {
    required bool ipv6,
  }) => resolveWithSystem(host, ipv6: ipv6);
}
