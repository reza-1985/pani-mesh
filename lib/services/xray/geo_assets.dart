enum GeoDns { none, local, antiSanction }

class GeoAsset {
  final String geosite;
  final String? geoip;
  final GeoDns dns;
  final bool isBlock;

  const GeoAsset(
    this.geosite, {
    this.geoip,
    this.dns = GeoDns.none,
    this.isBlock = false,
  });
}

/// Tags from Chocolate4U/Iran-v2ray-rules (the bundled geosite.dat / geoip.dat), as in
/// BPB's sing-box and Clash rules: its own `ir` and `nsfw` lists, and `category-ads-all`
/// already includes Iranian ads. Keyed by the routing preset names in the profile.
const bypassAssets = {
  'iran': GeoAsset('geosite:ir', geoip: 'geoip:ir', dns: GeoDns.local),
  'china': GeoAsset('geosite:cn', geoip: 'geoip:cn', dns: GeoDns.local),
  'russia': GeoAsset(
    'geosite:category-ru',
    geoip: 'geoip:ru',
    dns: GeoDns.local,
  ),
};

const sanctionAssets = {
  'openAi': GeoAsset('geosite:openai', dns: GeoDns.antiSanction),
  'googleAi': GeoAsset('geosite:google-deepmind', dns: GeoDns.antiSanction),
  'microsoft': GeoAsset('geosite:microsoft', dns: GeoDns.antiSanction),
  'oracle': GeoAsset('geosite:oracle', dns: GeoDns.antiSanction),
  'docker': GeoAsset('geosite:docker', dns: GeoDns.antiSanction),
  'adobe': GeoAsset('geosite:adobe', dns: GeoDns.antiSanction),
  'epicGames': GeoAsset('geosite:epicgames', dns: GeoDns.antiSanction),
  'intel': GeoAsset('geosite:intel', dns: GeoDns.antiSanction),
  'amd': GeoAsset('geosite:amd', dns: GeoDns.antiSanction),
  'nvidia': GeoAsset('geosite:nvidia', dns: GeoDns.antiSanction),
  'asus': GeoAsset('geosite:asus', dns: GeoDns.antiSanction),
  'hp': GeoAsset('geosite:hp', dns: GeoDns.antiSanction),
  'lenovo': GeoAsset('geosite:lenovo', dns: GeoDns.antiSanction),
};

// 'quic' is a block preset too, but it's a UDP 443 rule rather than a geo list.
const blockAssets = {
  'ads': GeoAsset('geosite:category-ads-all', isBlock: true),
  'porn': GeoAsset('geosite:nsfw', isBlock: true),
  'malware': GeoAsset('geosite:malware', geoip: 'geoip:malware', isBlock: true),
  'phishing': GeoAsset(
    'geosite:phishing',
    geoip: 'geoip:phishing',
    isBlock: true,
  ),
  'cryptominers': GeoAsset('geosite:cryptominers', isBlock: true),
};
