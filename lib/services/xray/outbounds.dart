import 'stream.dart';

// Outbounds (https://xtls.github.io/en/config/outbound.html). Every protocol is a class that owns
// its `settings`; the base writes the rest of the outbound object.

/// Multiplexing of VLESS and VMESS outbounds.
class Multiplex {
  const Multiplex({this.concurrency = 8, this.xudpConcurrency = 16});

  final int concurrency;
  final int xudpConcurrency;

  Map<String, dynamic> toJson() => {
    'concurrency': concurrency,
    'xudpConcurrency': xudpConcurrency,
  };
}

abstract class Outbound {
  const Outbound({required this.tag, this.streamSettings});

  final String tag;
  final StreamSettings? streamSettings;

  String get protocol;

  Map<String, dynamic> get settings;

  Map<String, dynamic> toJson() {
    final stream = streamSettings?.toJson();
    return {
      'tag': tag,
      'protocol': protocol,
      if (settings.isNotEmpty) 'settings': settings,
      if (stream != null && stream.isNotEmpty) 'streamSettings': stream,
    };
  }
}

class Vless extends Outbound {
  const Vless({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    required this.id,
    this.encryption = 'none',
    this.flow,
    this.multiplex,
  });

  final String address;
  final int port;
  final String? id;
  final String encryption;
  final String? flow;
  final Multiplex? multiplex;

  @override
  String get protocol => 'vless';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'id': ?id,
    'encryption': encryption,
    'flow': ?flow,
    'multiplex': ?multiplex?.toJson(),
  };
}

class Vmess extends Outbound {
  const Vmess({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    required this.id,
    this.security = 'auto',
    this.multiplex,
  });

  final String address;
  final int port;
  final String? id;
  final String security;
  final Multiplex? multiplex;

  @override
  String get protocol => 'vmess';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'id': ?id,
    'security': security,
    'multiplex': ?multiplex?.toJson(),
  };
}

class Trojan extends Outbound {
  const Trojan({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    required this.password,
  });

  final String address;
  final int port;
  final String? password;

  @override
  String get protocol => 'trojan';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'password': ?password,
  };
}

class Shadowsocks extends Outbound {
  const Shadowsocks({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    required this.method,
    required this.password,
  });

  final String address;
  final int port;
  final String? method;
  final String? password;

  @override
  String get protocol => 'shadowsocks';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'method': ?method,
    'password': ?password,
  };
}

class Socks extends Outbound {
  const Socks({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    this.user,
    this.pass,
  });

  final String address;
  final int port;
  final String? user;
  final String? pass;

  @override
  String get protocol => 'socks';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'user': ?user,
    'pass': ?pass,
  };
}

class Http extends Outbound {
  const Http({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
    this.user,
    this.pass,
  });

  final String address;
  final int port;
  final String? user;
  final String? pass;

  @override
  String get protocol => 'http';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'port': port,
    'user': ?user,
    'pass': ?pass,
  };
}

/// One peer of a [WireGuard] outbound.
class Peer {
  const Peer({
    required this.endpoint,
    required this.publicKey,
    this.preSharedKey,
    this.keepAlive,
    this.allowedIPs,
  });

  final String endpoint;
  final String? publicKey;
  final String? preSharedKey;
  final int? keepAlive;
  final List<String>? allowedIPs;

  Map<String, dynamic> toJson() => {
    'endpoint': endpoint,
    'publicKey': ?publicKey,
    'preSharedKey': ?preSharedKey,
    'keepAlive': ?keepAlive,
    if (allowedIPs != null && allowedIPs!.isNotEmpty) 'allowedIPs': allowedIPs,
  };
}

/// [mtu] and [reserved] are Xray's defaults unless given; [remoteDNS] resolves names inside the
/// tunnel (IPs only).
class WireGuard extends Outbound {
  const WireGuard({
    required super.tag,
    super.streamSettings,
    required this.secretKey,
    required this.address,
    required this.peers,
    this.mtu,
    this.reserved,
    this.remoteDNS,
  });

  final String? secretKey;
  final List<String> address;
  final List<Peer> peers;
  final int? mtu;
  final List<int>? reserved;
  final List<String>? remoteDNS;

  @override
  String get protocol => 'wireguard';

  @override
  Map<String, dynamic> get settings => {
    'address': address,
    'mtu': ?mtu,
    'peers': [for (final p in peers) p.toJson()],
    'reserved': ?reserved,
    'secretKey': ?secretKey,
    if (remoteDNS != null && remoteDNS!.isNotEmpty) 'remoteDNS': remoteDNS,
  };
}

/// Hysteria 2.
class Hysteria extends Outbound {
  const Hysteria({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
  });

  final String address;
  final int port;

  @override
  String get protocol => 'hysteria';

  @override
  Map<String, dynamic> get settings => {
    'version': 2,
    'address': address,
    'port': port,
  };
}

/// A MASQUE proxy (its WARP credentials are in the MASQUE network of streamSettings).
class Masque extends Outbound {
  const Masque({
    required super.tag,
    super.streamSettings,
    required this.address,
    required this.port,
  });

  final String address;
  final int port;

  @override
  String get protocol => 'masque';

  @override
  Map<String, dynamic> get settings => {'address': address, 'port': port};
}

/// Leaves directly, or to [redirect] (host:port). [direct] writes the protocol as `direct`, the
/// alias of `freedom`.
class Freedom extends Outbound {
  const Freedom({
    required super.tag,
    super.streamSettings,
    this.redirect,
    this.direct = false,
  });

  final String? redirect;
  final bool direct;

  @override
  String get protocol => direct ? 'direct' : 'freedom';

  @override
  Map<String, dynamic> get settings => {'redirect': ?redirect};
}

/// Drops everything, answering with [responseType] (none, http). [block] writes the protocol as
/// `block`, the alias of `blackhole`.
class Blackhole extends Outbound {
  const Blackhole({required super.tag, this.responseType, this.block = false});

  final String? responseType;
  final bool block;

  @override
  String get protocol => block ? 'block' : 'blackhole';

  @override
  Map<String, dynamic> get settings => {
    if (responseType != null) 'response': {'type': responseType},
  };
}

/// Back into routing as [inboundTag].
class Loopback extends Outbound {
  const Loopback({required super.tag, required this.inboundTag});

  final String inboundTag;

  @override
  String get protocol => 'loopback';

  @override
  Map<String, dynamic> get settings => {'inboundTag': inboundTag};
}

/// One rule of a [Dns] outbound: [action] (hijack, direct, drop, reject) on queries for [domain]
/// (all queries without).
class DnsRule {
  const DnsRule(this.action, {this.domain});

  final String action;
  final List<String>? domain;

  Map<String, dynamic> toJson() => {'action': action, 'domain': ?domain};
}

/// Handles the DNS queries sent to it with [rules]; the rewrite fields send them to another DNS
/// server.
class Dns extends Outbound {
  const Dns({
    required super.tag,
    required this.rules,
    this.rewriteNetwork,
    this.rewriteAddress,
    this.rewritePort,
  });

  final List<DnsRule> rules;
  final String? rewriteNetwork;
  final String? rewriteAddress;
  final int? rewritePort;

  @override
  String get protocol => 'dns';

  @override
  Map<String, dynamic> get settings => {
    'rewriteNetwork': ?rewriteNetwork,
    'rewriteAddress': ?rewriteAddress,
    'rewritePort': ?rewritePort,
    'rules': [for (final r in rules) r.toJson()],
  };
}
