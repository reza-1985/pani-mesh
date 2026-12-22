import 'dns.dart';
import 'inbounds.dart';
import 'outbounds.dart' show Outbound;
import 'routing.dart';

// The top level of an Xray config (https://xtls.github.io/en/config/): only the objects this app
// writes.

class Config {
  const Config({
    required this.log,
    required this.dns,
    required this.routing,
    required this.policy,
    required this.inbounds,
    required this.outbounds,
    this.burstObservatory,
  });

  final Log log;
  final Dns dns;
  final Routing routing;
  final Policy policy;
  final List<Inbound> inbounds;
  final List<Outbound> outbounds;
  final BurstObservatory? burstObservatory;

  Map<String, dynamic> toJson() => {
    'log': log.toJson(),
    'dns': dns.toJson(),
    'inbounds': [for (final i in inbounds) i.toJson()],
    'outbounds': [for (final o in outbounds) o.toJson()],
    'routing': routing.toJson(),
    'burstObservatory': ?burstObservatory?.toJson(),
    'policy': policy.toJson(),
    'stats': const Stats().toJson(),
  };
}

class Log {
  const Log(this.loglevel, {this.dnsLog});

  final String loglevel;
  final bool? dnsLog;

  Map<String, dynamic> toJson() => {'loglevel': loglevel, 'dnsLog': ?dnsLog};
}

/// The timeouts of one user level.
class Level {
  const Level({this.handshake, this.uplinkOnly, this.downlinkOnly});

  final int? handshake;
  final int? uplinkOnly;
  final int? downlinkOnly;

  Map<String, dynamic> toJson() => {
    'handshake': ?handshake,
    'uplinkOnly': ?uplinkOnly,
    'downlinkOnly': ?downlinkOnly,
  };
}

/// The per-level [levels] and the traffic counters of every outbound the app reads
/// (TrafficMeter.kt).
class Policy {
  const Policy({required this.levels});

  final Map<int, Level> levels;

  Map<String, dynamic> toJson() => {
    'levels': {for (final e in levels.entries) '${e.key}': e.value.toJson()},
    'system': {'statsOutboundUplink': true, 'statsOutboundDownlink': true},
  };
}

/// Enables the traffic counters.
class Stats {
  const Stats();

  Map<String, dynamic> toJson() => {};
}

/// Burst observatory instead of BPB's observatory: each outbound tagged [subjectSelector] is
/// pinged once per interval at a random moment (no burst of simultaneous handshakes), and
/// leastPing picks the lowest average of the last [PingConfig.sampling] pings rather than one probe.
class BurstObservatory {
  const BurstObservatory({
    required this.subjectSelector,
    required this.pingConfig,
  });

  final String subjectSelector;
  final PingConfig pingConfig;

  Map<String, dynamic> toJson() => {
    'subjectSelector': [subjectSelector],
    'pingConfig': pingConfig.toJson(),
  };
}

/// [connectivity] is checked directly when a ping to [destination] fails, so a dropped phone
/// network doesn't mark every outbound dead.
class PingConfig {
  const PingConfig({
    required this.destination,
    this.connectivity,
    required this.interval,
    required this.sampling,
    this.timeout = '5s',
  });

  final String destination;
  final String? connectivity;
  final String interval;
  final int sampling;
  final String timeout;

  Map<String, dynamic> toJson() => {
    'destination': destination,
    if (connectivity != null) 'connectivity': connectivity,
    'interval': interval,
    'sampling': sampling,
    'timeout': timeout,
  };
}
