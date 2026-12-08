import '../../../models/settings.dart' show RuleGroup;
import '../context.dart';
import '../geo_assets.dart';

/// The geo lists the profile's routing presets turn on: block, then bypass, then sanction bypass.
/// Computed once per build and handed to dns and routing.
List<GeoAsset> geoAssetsFor(XrayContext ctx) {
  final r = ctx.profile.routing;
  List<GeoAsset> on(RuleGroup group, Map<String, GeoAsset> assets) => [
    for (final e in assets.entries)
      if (group.isOn(e.key)) e.value,
  ];
  return [
    ...on(r.block, blockAssets),
    ...on(r.bypass, bypassAssets),
    ...on(r.sanctionBypass, sanctionAssets),
  ];
}
