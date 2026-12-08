import '../context.dart';
import '../outbounds.dart' as outbound;
import 'masque.dart';
import 'vless.dart';
import 'warp.dart';

/// The scanner VLESS outbound uses the same domain as Best Ping.
/// Uses the effective SNI, so the Auto sentinel falls back to the default.
String scannerDomain(XrayContext ctx, {required bool masque}) {
  if (masque) return ctx.effectiveMasqueSni;
  final selected = ctx.worker;
  if (selected == null) throw StateError('Deploy or select a worker first.');
  return selected.customDomain ?? selected.host;
}

/// The scanner dials the address itself, so the outbound's own sockopt would only get in its way.
Map<String, dynamic> _withoutSockopt(outbound.Outbound o) {
  final json = o.toJson();
  final stream = json['streamSettings'];
  if (stream is Map<String, dynamic>) stream.remove('sockopt');
  return json;
}

/// Builds the real outbound used by the scanner; the native bridge replaces its address.
Map<String, dynamic> scannerOutbound(
  XrayContext ctx, {
  required String protocol,
  required String mode,
  required String domain,
  required int port,
}) {
  if (protocol == 'vless') {
    if (ctx.worker == null || ctx.uuid == null) {
      throw StateError('Deploy or select a worker first.');
    }
    if (ctx.vless.ech.enabled && mode != 'fragment') {
      throw StateError('Disable VLESS ECH before scanning.');
    }
    return _withoutSockopt(
      vlessOutboundFor(
        ctx,
        'scanner',
        domain,
        port,
        domain,
        mode == 'fragment',
      ),
    );
  }
  if (protocol == 'warp') {
    return _withoutSockopt(
      warpOutbound(
        ctx,
        warpAccount(ctx),
        '127.0.0.1:$port',
        obfuscation: mode == 'noise',
      ),
    );
  }
  if (protocol != 'masque-h2' && protocol != 'masque-h3') {
    throw StateError('Unsupported scanner protocol: $protocol');
  }
  final account = ctx.masque.account;
  if (account == null) {
    throw StateError('Register a MASQUE account before scanning.');
  }
  return _withoutSockopt(
    masqueOutboundFor(
      ctx,
      account,
      '$domain:$port',
      h3: protocol == 'masque-h3',
      fragment: mode == 'fragment',
      noise: mode == 'noise',
    ),
  );
}
