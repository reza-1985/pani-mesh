import 'dart:convert';

import '../xray/builds/constants.dart';

/// Builds the complete Psiphon config from the bundled psiphon_config.json plus
/// app-selected fields. The core writes it verbatim and does not modify it.
Map<String, dynamic> buildPsiphonConfig({
  required Map<String, dynamic> base,
  required String dataDir,
  required String region,
  required bool direct,
  required String clientPlatform,
  Map<String, dynamic>? extra,
}) {
  final config = <String, dynamic>{
    ...base,
    ...?extra,
    'DataRootDirectory': dataDir,
    'EgressRegion': region,
    'BpbSocksListen': '127.0.0.1:$exitPort',
    'BpbDnsListen': '127.0.0.1:$exitDnsPort',
    'ClientPlatform': clientPlatform,
  };
  if (direct) {
    config.remove('UpstreamProxyURL');
  } else {
    config['UpstreamProxyURL'] = 'socks5://127.0.0.1:$exitUpstreamPort';
    // Cap parallel Psiphon handshakes when chained over an upstream tunnel
    // (e.g. MASQUE on mobile data) so tactics' default 50-connection burst does
    // not reset the underlying tunnel.
    config['ConnectionWorkerPoolSize'] = 8;
    config['ConnectionWorkerPoolMaxSize'] = 8;
  }
  return config;
}

String encodePsiphonConfig(Map<String, dynamic> config) => jsonEncode(config);
