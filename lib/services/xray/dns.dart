// DNS (https://xtls.github.io/en/config/dns.html).

/// One entry of [Dns.servers]. With nothing but an [address] it is written as the plain address
/// (e.g. `fakedns`, `https+local://…`), otherwise as an object.
class Server {
  const Server(
    this.address, {
    this.port,
    this.domains,
    this.expectIPs,
    this.skipFallback,
    this.finalQuery,
    this.timeoutMs,
    this.tag,
  });

  final String address;
  final int? port;
  final List<String>? domains;
  final List<String>? expectIPs;
  final bool? skipFallback;
  final bool? finalQuery;
  final int? timeoutMs;
  final String? tag;

  Object toJson() {
    final server = {
      'port': ?port,
      'domains': ?domains,
      'expectIPs': ?expectIPs,
      'skipFallback': ?skipFallback,
      'finalQuery': ?finalQuery,
      'timeoutMs': ?timeoutMs,
      'tag': ?tag,
    };
    return server.isEmpty ? address : {'address': address, ...server};
  }
}

/// [hosts] map a name to IPs or `#3` (refuse); [useSystemHosts] reads the OS hosts file and
/// [serveStale] answers from expired cache while it refreshes.
class Dns {
  const Dns({
    this.hosts,
    required this.servers,
    required this.queryStrategy,
    this.enableParallelQuery = false,
    this.useSystemHosts = false,
    this.serveStale = false,
    this.tag,
  });

  final Map<String, Object>? hosts;
  final List<Server> servers;
  final String queryStrategy;
  final bool enableParallelQuery;
  final bool useSystemHosts;
  final bool serveStale;
  final String? tag;

  Map<String, dynamic> toJson() => {
    if (hosts != null && hosts!.isNotEmpty) 'hosts': hosts,
    'servers': [for (final s in servers) s.toJson()],
    'queryStrategy': queryStrategy,
    if (enableParallelQuery) 'enableParallelQuery': true,
    if (useSystemHosts) 'useSystemHosts': true,
    if (serveStale) 'serveStale': true,
    'tag': ?tag,
  };
}
