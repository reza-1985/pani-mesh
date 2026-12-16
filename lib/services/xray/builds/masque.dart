import '../../masque.dart' show MasqueAccount;
import '../context.dart';
import '../stream.dart';
import '../models.dart';
import '../outbounds.dart' as outbound;
import '../util.dart';
import 'assemble.dart';
import 'chain.dart';
import 'masks.dart';

/// Default H3 STUN-friendly MASQUE endpoints appended when H3 is active and
/// the saved endpoint list only contains standard TCP/H2 ports.
const defaultH3MasqueEndpoints = ['162.159.198.1:1701', '162.159.198.1:4500'];

/// MASQUE's endpoints (IPv6 ones dropped with IPv6 off), as WARP's.
List<String> masqueEndpoints(XrayContext ctx) {
  final endpoints = ctx.masque.endpoints.where(ctx.allowedAddress).toList();
  if (endpoints.isEmpty) {
    throw StateError(
      ctx.masque.endpoints.isEmpty
          ? 'Add at least one MASQUE endpoint in settings.'
          : 'All MASQUE endpoints are IPv6: enable IPv6 or add an IPv4 endpoint.',
    );
  }
  if (ctx.masque.transport == 'h3') {
    final hasH3Port = endpoints.any((e) {
      final p = endpointPort(e);
      return p == 1701 || p == 4500;
    });
    if (!hasH3Port) {
      for (final ep in defaultH3MasqueEndpoints) {
        if (!endpoints.contains(ep)) endpoints.add(ep);
      }
    }
  }
  return endpoints;
}

/// Xray's masque outbound with WARP's credentials: H2 is TLS over TCP ([fragment]: fragmented
/// with the configured MASQUE fragment settings), H3 QUIC over UDP ([noise]: with the configured
/// UDP noise; it wins over [fragment]).
outbound.Masque masqueOutboundFor(
  XrayContext ctx,
  MasqueAccount account,
  String endpoint, {
  required bool h3,
  bool fragment = false,
  bool noise = false,
  String tag = 'proxy',
}) {
  final masque = ctx.masque;
  final address = endpointHost(endpoint);
  return outbound.Masque(
    tag: tag,
    address: address,
    port: endpointPort(endpoint),
    streamSettings: StreamSettings(
      network: Masque(
        privateKey: account.privateKey,
        publicKey: account.publicKey,
        address: [account.ipv4, account.ipv6],
      ),
      security: Tls(
        serverName: ctx.effectiveMasqueSni,
        alpn: [h3 ? 'h3' : 'h2'],
        fingerprint: h3 ? null : masque.tlsFingerprint,
        cipherSuites: !h3 && masque.tlsFingerprint == 'unsafe'
            ? unsafeCipherSuites
            : null,
      ),
      sockopt: isDomain(address)
          ? Sockopt(
              domainStrategy: 'UseIP',
              happyEyeballs: h3
                  ? null
                  : HappyEyeballs(prioritizeIPv6: ctx.general.preferIpv6),
            )
          : null,
      finalmask: noise
          ? FinalMask(udp: [noiseMask(masque.udpNoises, masque.udpNoiseReset)])
          : fragment
          ? FinalMask(tcp: fragmentMasks(masque.fragments))
          : null,
    ),
  );
}

/// Normal and obfuscation use every endpoint; obfuscation applies the configured H2 fragments or
/// H3 noises.
Future<XrayBuild> buildMasque(XrayContext ctx, MasqueVariant variant) {
  final account = ctx.masque.account;
  if (account == null) {
    throw StateError(
      'No MASQUE account yet. Register it in Settings → MASQUE.',
    );
  }
  final endpoints = masqueEndpoints(ctx);
  final chain = chainOutbounds(ctx);
  final h3 = ctx.masque.transport == 'h3';
  final obfuscation = variant == MasqueVariant.obfuscated;

  return assemble(
    ctx,
    outbounds: [
      ...chain,
      for (var i = 0; i < endpoints.length; i++)
        masqueOutboundFor(
          ctx,
          account,
          endpoints[i],
          h3: h3,
          fragment: obfuscation && !h3,
          noise: obfuscation && h3,
          tag: 'proxy-${i + 1}',
        ),
    ],
    isBalancer: true,
    outboundAddrs: endpoints.map(endpointHost).toList(),
  );
}
