import 'dart:io';

// streamSettings (https://xtls.github.io/en/config/transport.html): how an outbound or inbound
// carries its traffic: the network (transport method), its security, the socket options and the
// final masks.

/// streamSettings (https://xtls.github.io/en/config/transport.html): how an outbound or inbound
/// carries its traffic. Nothing set means no streamSettings at all.
class StreamSettings {
  const StreamSettings({
    this.network,
    this.security,
    this.sockopt,
    this.finalmask,
  });

  final Network? network;
  final Security? security;
  final Sockopt? sockopt;
  final FinalMask? finalmask;

  Map<String, dynamic> toJson() {
    final network = this.network;
    final security = this.security;
    final sockopt = this.sockopt?.toJson();
    final networkSettings = network?.toJson();
    return {
      if (network != null) 'network': network.name,
      if (network?.key != null) network!.key!: networkSettings,
      if (security != null) 'security': security.name,
      if (security?.key != null) security!.key!: security.toJson(),
      if (sockopt != null && sockopt.isNotEmpty) 'sockopt': sockopt,
      if (finalmask != null) 'finalmask': finalmask!.toJson(),
    };
  }
}

// Transport methods (https://xtls.github.io/en/config/transports/): the `network` of
// streamSettings and the settings object that belongs to it.

abstract class Network {
  const Network();

  /// The `network` value.
  String get name;

  /// The key of the settings object (`wsSettings`), if the network has settings.
  String? get key => null;

  Map<String, dynamic> toJson() => const {};
}

/// RAW (tcp). [name] is the network as the chain proxy's link spells it (`raw` or `tcp`);
/// with [httpHeader] the request header carries [hosts] and [paths].
class Raw extends Network {
  const Raw({
    this.name = 'raw',
    this.httpHeader = false,
    this.hosts,
    this.paths = const ['/'],
  });

  @override
  final String name;
  final bool httpHeader;
  final List<String>? hosts;
  final List<String> paths;

  @override
  String get key => 'rawSettings';

  @override
  Map<String, dynamic> toJson() => {
    'header': httpHeader
        ? {
            'type': 'http',
            'request': {
              'headers': {
                'Host': hosts,
                'Accept-Encoding': ['gzip, deflate'],
                'Connection': ['keep-alive'],
                'Pragma': 'no-cache',
              },
              'path': paths,
              'method': 'GET',
              'version': '1.1',
            },
          }
        : {'type': 'none'},
  };
}

/// WebSocket.
class Ws extends Network {
  const Ws({this.host, required this.path});

  final String? host;
  final String path;

  @override
  String get name => 'ws';

  @override
  String get key => 'wsSettings';

  @override
  Map<String, dynamic> toJson() => {'host': ?host, 'path': path};
}

class HttpUpgrade extends Network {
  const HttpUpgrade({this.host, required this.path});

  final String? host;
  final String path;

  @override
  String get name => 'httpupgrade';

  @override
  String get key => 'httpupgradeSettings';

  @override
  Map<String, dynamic> toJson() => {'host': ?host, 'path': path};
}

class Grpc extends Network {
  const Grpc({this.authority, this.multiMode = false, this.serviceName});

  final String? authority;
  final bool multiMode;
  final String? serviceName;

  @override
  String get name => 'grpc';

  @override
  String get key => 'grpcSettings';

  @override
  Map<String, dynamic> toJson() => {
    'authority': ?authority,
    'multiMode': multiMode,
    'serviceName': ?serviceName,
  };
}

/// XHTTP; [mode] is auto, packet-up, stream-up or stream-one.
class Xhttp extends Network {
  const Xhttp({this.host, required this.path, this.mode = 'auto'});

  final String? host;
  final String path;
  final String mode;

  @override
  String get name => 'xhttp';

  @override
  String get key => 'xhttpSettings';

  @override
  Map<String, dynamic> toJson() => {'host': ?host, 'path': path, 'mode': mode};
}

/// Hysteria 2 over QUIC.
class Hysteria extends Network {
  const Hysteria({this.auth});

  final String? auth;

  @override
  String get name => 'hysteria';

  @override
  String get key => 'hysteriaSettings';

  @override
  Map<String, dynamic> toJson() => {'version': 2, 'auth': ?auth};
}

/// MASQUE with WARP's credentials.
class Masque extends Network {
  const Masque({
    required this.privateKey,
    required this.publicKey,
    required this.address,
  });

  final String? privateKey;
  final String? publicKey;
  final List<String> address;

  @override
  String get name => 'masque';

  @override
  String get key => 'masqueSettings';

  @override
  Map<String, dynamic> toJson() => {
    'warp': {
      'privateKey': ?privateKey,
      'publicKey': ?publicKey,
      'address': address,
    },
  };
}

/// A network this app doesn't model (a chain proxy link's `type`): only its name is written, so
/// Xray uses the network's defaults.
class OtherNetwork extends Network {
  const OtherNetwork(this.name);

  @override
  final String name;
}

// Transport security (https://xtls.github.io/en/config/transport.html): the `security` of
// streamSettings and the settings object that belongs to it.

abstract class Security {
  const Security();

  /// The `security` value.
  String get name;

  /// The key of the settings object (`tlsSettings`), if the security has settings.
  String? get key => null;

  Map<String, dynamic> toJson() => const {};
}

/// A security this app doesn't model (a chain proxy link's `security`, such as `none`): only its
/// name is written.
class OtherSecurity extends Security {
  const OtherSecurity(this.name);

  @override
  final String name;
}

/// Cipher suites of the `unsafe` fingerprint: the widest set, so older middleboxes still pass.
const unsafeCipherSuites =
    'TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256:TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384:TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384:TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256:TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256:TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256:TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256:TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA:TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA:TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA256:TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA256';

/// `cloudflare-ech.com+udp://IP` for an IP (an IPv6 one in brackets), or the DoH URL as given
/// (BPB's buildTlsSettings): the `echConfigList` for [echDns].
String echConfigListFor(String echDns) {
  final ip = InternetAddress.tryParse(echDns);
  final server = switch (ip?.type) {
    InternetAddressType.IPv4 => 'udp://$echDns',
    InternetAddressType.IPv6 => 'udp://[$echDns]',
    _ => echDns,
  };
  return 'cloudflare-ech.com+$server';
}

/// One certificate of a TLS server ([usage] `issue`: the certificate that signs the ones it
/// generates).
class Certificate {
  const Certificate({
    required this.usage,
    required this.certificateFile,
    required this.keyFile,
  });

  final String usage;
  final String certificateFile;
  final String keyFile;

  Map<String, dynamic> toJson() => {
    'usage': usage,
    'certificateFile': certificateFile,
    'keyFile': keyFile,
  };
}

class Tls extends Security {
  const Tls({
    this.serverName,
    this.fingerprint,
    this.alpn,
    this.cipherSuites,
    this.echConfigList,
    this.echSockopt,
    this.pinnedPeerCertSha256,
    this.verifyPeerCertByName,
    this.certificates,
  });

  final String? serverName;
  final String? fingerprint;
  final List<String>? alpn;
  final String? cipherSuites;
  final String? echConfigList;

  /// The socket options of the ECH config lookup.
  final Sockopt? echSockopt;
  final String? pinnedPeerCertSha256;
  final String? verifyPeerCertByName;
  final List<Certificate>? certificates;

  @override
  String get name => 'tls';

  @override
  String get key => 'tlsSettings';

  @override
  Map<String, dynamic> toJson() => {
    'serverName': ?serverName,
    'fingerprint': ?fingerprint,
    'alpn': ?alpn,
    'cipherSuites': ?cipherSuites,
    'echConfigList': ?echConfigList,
    'echSockopt': ?echSockopt?.toJson(),
    'pinnedPeerCertSha256': ?pinnedPeerCertSha256,
    'verifyPeerCertByName': ?verifyPeerCertByName,
    if (certificates != null)
      'certificates': [for (final c in certificates!) c.toJson()],
  };
}

class Reality extends Security {
  const Reality({
    this.serverName,
    this.fingerprint,
    this.publicKey,
    this.shortId,
    this.spiderX,
  });

  final String? serverName;
  final String? fingerprint;
  final String? publicKey;
  final String? shortId;
  final String? spiderX;

  @override
  String get name => 'reality';

  @override
  String get key => 'realitySettings';

  @override
  Map<String, dynamic> toJson() => {
    'serverName': ?serverName,
    'fingerprint': ?fingerprint,
    'publicKey': ?publicKey,
    'shortId': ?shortId,
    'spiderX': ?spiderX,
    'show': false,
  };
}

// FinalMask (https://xtls.github.io/en/config/transport.html): the masks applied to the final
// TCP / UDP traffic of an outbound, in streamSettings.finalmask.

class FinalMask {
  const FinalMask({this.tcp, this.udp});

  final List<TcpMask>? tcp;
  final List<UdpMask>? udp;

  Map<String, dynamic> toJson() => {
    if (tcp != null) 'tcp': [for (final m in tcp!) m.toJson()],
    if (udp != null) 'udp': [for (final m in udp!) m.toJson()],
  };
}

abstract class TcpMask {
  const TcpMask();

  String get type;

  Map<String, dynamic> get settings;

  Map<String, dynamic> toJson() => {'type': type, 'settings': settings};
}

abstract class UdpMask {
  const UdpMask();

  String get type;

  Map<String, dynamic> get settings;

  Map<String, dynamic> toJson() => {'type': type, 'settings': settings};
}

/// Splits the first [packets] of the TCP stream (`tlshello`, `1-3`) into pieces of [lengths]
/// bytes sent every [delays] ms (all as Xray's `min-max` ranges); [maxSplit] caps the pieces.
class Fragment extends TcpMask {
  const Fragment({
    required this.packets,
    required this.lengths,
    required this.delays,
    this.maxSplit,
  });

  final String packets;
  final List<String> lengths;
  final List<String> delays;
  final String? maxSplit;

  @override
  String get type => 'fragment';

  @override
  Map<String, dynamic> get settings => {
    'packets': packets,
    'lengths': lengths,
    'delays': delays,
    'maxSplit': ?maxSplit,
  };
}

/// One packet of a [Noise] mask: a random one of [rand] bytes, or the [packet] of [type].
class NoisePacket {
  const NoisePacket({
    this.type,
    this.packet,
    this.rand,
    this.randRange,
    required this.delay,
  });

  final String? type;
  final Object? packet;
  final String? rand;
  final String? randRange;
  final String delay;

  Map<String, dynamic> toJson() => {
    'type': ?type,
    'packet': ?packet,
    'rand': ?rand,
    'randRange': ?randRange,
    'delay': delay,
  };
}

/// Sends [noise] packets before the UDP stream starts, again every [reset].
class Noise extends UdpMask {
  const Noise({required this.reset, required this.noise});

  final String reset;
  final List<NoisePacket> noise;

  @override
  String get type => 'noise';

  @override
  Map<String, dynamic> get settings => {
    'reset': reset,
    'noise': [for (final n in noise) n.toJson()],
  };
}

/// Salamander obfuscation of QUIC (Hysteria 2).
class Salamander extends UdpMask {
  const Salamander(this.password);

  final String password;

  @override
  String get type => 'salamander';

  @override
  Map<String, dynamic> get settings => {'password': password};
}

/// Port hopping over [remotePorts] (a new port and socket every 30 s by default).
class UdpHop extends UdpMask {
  const UdpHop(this.remotePorts);

  final String remotePorts;

  @override
  String get type => 'udphop';

  @override
  Map<String, dynamic> get settings => {
    'mode': 'intervalRemote,intervalLocal',
    'remotePorts': remotePorts,
  };
}

/// Happy eyeballs (RFC 8305) dialing of a sockopt.
class HappyEyeballs {
  const HappyEyeballs({
    this.prioritizeIPv6 = false,
    this.tryDelayMs = 250,
    this.interleave = 2,
    this.maxConcurrentTry = 4,
  });

  final bool prioritizeIPv6;
  final int tryDelayMs;
  final int interleave;
  final int maxConcurrentTry;

  Map<String, dynamic> toJson() => {
    'tryDelayMs': tryDelayMs,
    'prioritizeIPv6': prioritizeIPv6,
    'interleave': interleave,
    'maxConcurrentTry': maxConcurrentTry,
  };
}

/// streamSettings.sockopt (https://xtls.github.io/en/config/transport.html).
class Sockopt {
  const Sockopt({
    this.domainStrategy,
    this.dialerProxy,
    this.tcpFastOpen = false,
    this.tcpKeepAliveInterval,
    this.tcpKeepAliveIdle,
    this.happyEyeballs,
  });

  final String? domainStrategy;
  final String? dialerProxy;
  final bool tcpFastOpen;
  final int? tcpKeepAliveInterval;
  final int? tcpKeepAliveIdle;
  final HappyEyeballs? happyEyeballs;

  Map<String, dynamic> toJson() => {
    'domainStrategy': ?domainStrategy,
    'dialerProxy': ?dialerProxy,
    if (tcpFastOpen) 'tcpFastOpen': true,
    'tcpKeepAliveInterval': ?tcpKeepAliveInterval,
    'tcpKeepAliveIdle': ?tcpKeepAliveIdle,
    'happyEyeballs': ?happyEyeballs?.toJson(),
  };
}
