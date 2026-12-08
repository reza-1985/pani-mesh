import '../../warp.dart' show WarpAccount;
import '../context.dart';
import '../stream.dart';
import '../models.dart';
import '../outbounds.dart' as outbound;
import '../util.dart';
import 'assemble.dart';
import 'chain.dart';
import 'masks.dart';

/// The profile's WARP account; throws until one is registered.
WarpAccount warpAccount(XrayContext ctx) {
  final account = ctx.warp.account;
  if (account == null) {
    throw StateError('No WARP account yet. Register it in Settings → WARP.');
  }
  return account;
}

/// WARP endpoints, without IPv6 ones when IPv6 is off.
List<String> warpEndpoints(XrayContext ctx) {
  final endpoints = ctx.warp.endpoints.where(ctx.allowedAddress).toList();
  if (endpoints.isEmpty && ctx.warp.endpoints.isNotEmpty) {
    throw StateError(
      'All WARP endpoints are IPv6: enable IPv6 or add an IPv4 endpoint.',
    );
  }
  return endpoints;
}

/// Port of BPB's buildWarpOutbound. Obfuscation adds the profile's UDP noise (so does a domain
/// endpoint, which is how it has always been).
outbound.WireGuard warpOutbound(
  XrayContext ctx,
  WarpAccount account,
  String endpoint, {
  required bool obfuscation,
  String tag = 'proxy',
}) {
  final isDomainEndpoint = isDomain(endpointHost(endpoint));
  return outbound.WireGuard(
    tag: tag,
    secretKey: account.privateKey,
    address: ['172.16.0.2/32', account.ipv6],
    mtu: 1280,
    peers: [
      outbound.Peer(
        endpoint: endpoint,
        publicKey: account.publicKey,
        keepAlive: ctx.warp.keepAlive,
      ),
    ],
    reserved: ctx.warp.enableReservedBytes ? account.reserved : const [0, 0, 0],
    streamSettings: StreamSettings(
      sockopt: isDomainEndpoint ? const Sockopt(domainStrategy: 'UseIP') : null,
      finalmask: obfuscation || isDomainEndpoint
          ? FinalMask(
              udp: [
                noiseMask(ctx.profile.udpNoises, ctx.profile.udpNoiseReset),
              ],
            )
          : null,
    ),
  );
}

/// Port of BPB's getXrWarpConfigs, with the chain proxy (if set) dialed through WARP in place of
/// BPB's WoW.
Future<XrayBuild> buildWarp(XrayContext ctx, bool obfuscation) {
  final account = warpAccount(ctx);
  final endpoints = warpEndpoints(ctx);
  if (endpoints.isEmpty) {
    throw StateError('Add at least one WARP endpoint in settings.');
  }
  final chain = chainOutbounds(ctx);

  return assemble(
    ctx,
    outbounds: [
      ...chain,
      for (var i = 0; i < endpoints.length; i++)
        warpOutbound(
          ctx,
          account,
          endpoints[i],
          obfuscation: obfuscation,
          tag: 'proxy-${i + 1}',
        ),
    ],
    isBalancer: true,
    outboundAddrs: endpoints.map(endpointHost).toList(),
  );
}
