import '../../models/settings.dart';
import '../chain_proxy.dart';
import 'models.dart';

// What the device settings select for a connection type: its exit node, chain proxy and variants.

/// The exit node used with [mode] (chosen per connection type): Serverless has no chain
/// proxy, the Psiphon and Tor types always exit through Psiphon / Tor, and without a chain
/// proxy [mode] can carry ([chainFor]) there's no chain exit either.
ExitNode exitFor(
  ConnectionMode mode,
  DeviceSettings device,
  List<ChainProxy> chains,
) {
  if (mode == ConnectionMode.psiphon) return ExitNode.psiphon;
  if (mode == ConnectionMode.tor) return ExitNode.tor;
  if (mode == ConnectionMode.serverless &&
      serverlessModeOf(device) == ServerlessMode.dns) {
    return ExitNode.worker;
  }
  final node = device.exitNodeFor(mode.name);
  if (mode == ConnectionMode.serverless &&
      serverlessModeOf(device) == ServerlessMode.domainFronting &&
      node == ExitNode.tor) {
    return ExitNode.worker;
  }
  if (node == ExitNode.chain &&
      (mode == ConnectionMode.serverless ||
          chainFor(mode, device, chains) == null)) {
    return ExitNode.worker;
  }
  return node;
}

/// The chain proxies a [mode] connection can carry (no WireGuard over the worker).
List<ChainProxy> chainsFor(ConnectionMode mode, List<ChainProxy> chains) => [
  for (final c in chains)
    if (ChainInfo.of(c.link)?.canChainOver(mode) ?? false) c,
];

/// The chain proxy [mode] exits through: the one chosen for it, or else the first it can carry.
ChainProxy? chainFor(
  ConnectionMode mode,
  DeviceSettings device,
  List<ChainProxy> chains,
) {
  final usable = chainsFor(mode, chains);
  final id = device.exitChains[mode.name];
  return usable.where((c) => c.id == id).firstOrNull ?? usable.firstOrNull;
}

/// Psiphon config fields for the exit process (added to the app's psiphon_config.json), or
/// null. Domain Fronting: only fronted meek, Psiphon's HTTPS-through-a-CDN protocol, the one
/// the fronting can carry. Otherwise Psiphon picks its protocols itself, from its tactics
/// (Conduit's too, where they enable it; not as an exit, which dials through an upstream proxy).
Map<String, dynamic>? psiphonConfigFor(
  ConnectionMode mode,
  DeviceSettings device,
) =>
    mode == ConnectionMode.serverless &&
        serverlessModeOf(device) == ServerlessMode.domainFronting &&
        exitFor(mode, device, const []) == ExitNode.psiphon
    ? const {
        'LimitTunnelProtocols': ['FRONTED-MEEK-OSSH'],
        'DisableTactics': true,
      }
    : null;

MasqueVariant masqueVariantOf(DeviceSettings device) =>
    MasqueVariant.values.asNameMap()[device.masqueVariant] ??
    MasqueVariant.normal;

ServerlessMode serverlessModeOf(DeviceSettings device) =>
    ServerlessMode.values.asNameMap()[device.serverlessMode] ??
    ServerlessMode.values.first;

/// Exit name shown in the notification.
String exitLabel(ExitNode node) => node == ExitNode.tor ? 'Tor' : 'Psiphon';
