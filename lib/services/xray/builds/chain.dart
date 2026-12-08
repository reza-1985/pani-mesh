import 'dart:io';

import 'package:bpb/services/xray/util.dart';

import '../../../models/settings.dart' show ExitNode;
import '../../proxy_uri.dart';
import '../context.dart';
import '../stream.dart';
import '../outbounds.dart' as outbound;
import '../selection.dart';

/// The chain proxy as the exit, dialed through the connection's balancer: dialerProxy takes an
/// outbound, not a balancer, so it dials a loopback (exit-dialer) back into routing as
/// chain-in, which goes through the connection like psiphon-in / tor-in. Empty without one.
List<outbound.Outbound> chainOutbounds(XrayContext ctx) {
  final chain = _chainOutbound(ctx);
  if (chain == null) return const [];
  return [chain, outbound.Loopback(tag: _dialer, inboundTag: ctx.exitInbound)];
}

const _tag = 'exit';
const _dialer = 'exit-dialer';

/// The chain proxy chosen for this connection type, when it's the exit node.
outbound.Outbound? _chainOutbound(XrayContext ctx) {
  if (ctx.exit != ExitNode.chain) return null;
  final chain = chainFor(ctx.mode, ctx.device, ctx.profile.chains);
  if (chain == null) {
    throw StateError('Add a chain proxy in Settings → Chain proxies first.');
  }
  final ProxyUri p;
  try {
    p = ProxyUri.parse(chain.link);
  } on FormatException catch (e) {
    throw StateError('Invalid chain proxy ${chain.name}: ${e.message}');
  }
  if (p.protocol == 'wireguard') return _wireGuard(p);
  if (p.protocol == 'hysteria2') return _hysteria2(p);

  final type = p['type'] ?? 'raw';
  final protocol = p.protocol;
  final securityName = p['security'];
  final isDomainAddr = isDomain(p.server);
  final isUdp = protocol == 'wireguard' || protocol == 'hysteria2';
  final streamSettings = StreamSettings(
    network: _network(type, p),
    security: switch (securityName) {
      null => null,
      'tls' => Tls(
        serverName: p['sni'] ?? p.server,
        fingerprint: p['fp'],
        alpn: p['alpn']?.split(','),
        pinnedPeerCertSha256: p['pcs'] ?? p['pinSHA256'],
        verifyPeerCertByName: p['vcn'],
      ),
      'reality' => Reality(
        serverName: p['sni'],
        fingerprint: p['fp'],
        publicKey: p['pbk'],
        shortId: p['sid'],
        spiderX: p['spx'],
      ),
      _ => OtherSecurity(securityName),
    },
    sockopt: Sockopt(
      domainStrategy: isDomainAddr ? 'UseIP' : null,
      happyEyeballs: isDomainAddr && !isUdp ? HappyEyeballs() : null,
      dialerProxy: _dialer,
    ),
  );

  return switch (protocol) {
    'socks' => outbound.Socks(
      tag: _tag,
      address: p.server,
      port: p.port,
      user: p['user'],
      pass: p['pass'],
      streamSettings: streamSettings,
    ),
    'http' => outbound.Http(
      tag: _tag,
      address: p.server,
      port: p.port,
      user: p['user'],
      pass: p['pass'],
      streamSettings: streamSettings,
    ),
    'shadowsocks' => outbound.Shadowsocks(
      tag: _tag,
      address: p.server,
      port: p.port,
      method: p['method'],
      password: p['password'],
      streamSettings: streamSettings,
    ),
    'vless' => outbound.Vless(
      tag: _tag,
      address: p.server,
      port: p.port,
      id: p['uuid'],
      encryption: p['encryption'] ?? 'none',
      flow: p['flow'],
      multiplex: chain.multiplex ? const outbound.Multiplex() : null,
      streamSettings: streamSettings,
    ),
    'vmess' => outbound.Vmess(
      tag: _tag,
      address: p.server,
      port: p.port,
      id: p['uuid'],
      multiplex: chain.multiplex ? const outbound.Multiplex() : null,
      streamSettings: streamSettings,
    ),
    'trojan' => outbound.Trojan(
      tag: _tag,
      address: p.server,
      port: p.port,
      password: p['password'],
      streamSettings: streamSettings,
    ),
    _ => throw StateError('Unsupported chain proxy protocol: ${p.protocol}'),
  };
}

Network _network(String type, ProxyUri p) {
  final path = p['path'] ?? '/';
  final host = p['host'];
  return switch (type) {
    'tcp' || 'raw' => Raw(
      name: type,
      httpHeader: p['headerType'] == 'http',
      hosts: host?.split(','),
      paths: path.split(','),
    ),
    'ws' => Ws(host: host, path: path),
    'httpupgrade' => HttpUpgrade(host: host, path: path),
    'grpc' => Grpc(
      authority: p['authority'],
      multiMode: p['mode'] == 'multi',
      serviceName: p['serviceName'],
    ),
    'xhttp' => Xhttp(host: host, path: path, mode: p['mode'] ?? 'auto'),
    _ => OtherNetwork(type),
  };
}

/// A Hysteria2 chain proxy (QUIC, so over WARP / MASQUE only), dialed through the connection.
/// Port hopping (the link's mport) and salamander obfuscation go in finalmask.
outbound.Hysteria _hysteria2(ProxyUri p) {
  final obfsPassword = p['obfs'] == 'salamander' ? p['obfs-password'] : null;
  // Xray applies the UDP masks in reverse, and udphop must be the one that dials: it goes last.
  final masks = <UdpMask>[
    if (obfsPassword != null) Salamander(obfsPassword),
    if (p['mport'] case final ports?) UdpHop(ports),
  ];
  return outbound.Hysteria(
    tag: _tag,
    address: p.server,
    port: p.port,
    streamSettings: StreamSettings(
      network: Hysteria(auth: p['auth']),
      security: Tls(
        serverName: p['sni'] ?? p.server,
        pinnedPeerCertSha256: p['pcs'] ?? p['pinSHA256'],
        verifyPeerCertByName: p['vcn'],
      ),
      sockopt: const Sockopt(dialerProxy: _dialer),
      finalmask: masks.isEmpty ? null : FinalMask(udp: masks),
    ),
  );
}

/// A WireGuard chain proxy, dialed through the connection like WARP on WARP; its config's DNS
/// servers resolve names inside the tunnel (remoteDNS, IPs only).
outbound.WireGuard _wireGuard(ProxyUri p) {
  List<String> list(String? v) => [
    for (final s in (v ?? '').split(','))
      if (s.trim().isNotEmpty) s.trim(),
  ];
  final reserved = list(p['reserved']).map(int.tryParse).nonNulls.toList();
  return outbound.WireGuard(
    tag: _tag,
    secretKey: p['privateKey'],
    address: list(p['address']),
    peers: [
      outbound.Peer(
        endpoint:
            '${p.server.contains(':') ? '[${p.server}]' : p.server}:${p.port}',
        publicKey: p['publickey'],
        preSharedKey: p['presharedkey'],
        keepAlive: int.tryParse(p['keepalive'] ?? ''),
        allowedIPs: list(p['allowedips']),
      ),
    ],
    // Only the config's own: without one, Xray's default.
    mtu: int.tryParse(p['mtu'] ?? ''),
    reserved: reserved.length == 3 ? reserved : null,
    remoteDNS: list(p['dns'])
        .where((ip) => InternetAddress.tryParse(ip) != null)
        .toList(),
    streamSettings: const StreamSettings(
      sockopt: Sockopt(dialerProxy: _dialer),
    ),
  );
}
