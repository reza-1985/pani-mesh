import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/cf_account.dart';
import '../models/settings.dart';
import '../models/theme_color.dart';
import '../services/cloudflare_api.dart';
import '../services/geo_assets.dart';
import '../services/local_proxy.dart';
import '../services/masque.dart';
import '../services/mitm_ca.dart';
import '../services/cloudflare_client.dart';
import '../services/my_ip.dart';
import '../services/net_errors.dart';
import '../services/tor_bridges.dart';
import '../services/announcements.dart';
import '../services/updates.dart';
import '../services/vpn_channel.dart';
import '../services/warp.dart';
import '../services/windows/platform.dart';
import '../services/windows/tray.dart';
import '../services/xray/models.dart';
import '../services/xray/resolver.dart';
import '../services/xray/xray_config_builder.dart';

/// The app's state. Settings live in three stores (see models/settings.dart): the profile,
/// [device] (this phone only) and secrets (the Cloudflare accounts with their tokens, UUIDs
/// and deployments, encrypted). Each deployment has its own VLESS settings.
/// A connect that the user stopped (Disconnect) before the platform had started it.
class _StartCancelled implements Exception {
  const _StartCancelled();
}

class AppState extends ChangeNotifier {
  static const _kProfile = 'profile';
  static const _kDevice = 'device';
  static const _kSecretAccounts = 'cloudflareAccounts';

  /// In the core's error when the SSH server presents a different key than the remembered one.
  static const _sshKeyChanged = 'host key changed';

  late SharedPreferences _prefs;
  final _secrets = const FlutterSecureStorage();

  /// The stored profile, without the VLESS part (that's each deployment's).
  Profile _stored = const Profile();
  Profile? _profile;

  /// How configs are built: the stored profile with the selected deployment's VLESS settings.
  Profile get profile => _profile ??= _stored.updated('vless', vless.toJson());

  DeviceSettings device = const DeviceSettings();

  /// Cloudflare accounts saved on this device, each with the deployments this install made in
  /// it (secret: tokens and UUIDs).
  List<SavedCfAccount> cfAccounts = [];

  /// Every deployment of the accounts in use: those with both Workers and Pages deployed.
  List<({SavedCfAccount account, Deployment deployment})> get deployments => [
    for (final a in cfAccounts.where((a) => a.isComplete))
      for (final d in a.deployments) (account: a, deployment: d),
  ];

  /// How [DeviceSettings.deployment] names a deployment.
  static String deploymentKey(SavedCfAccount a, Deployment d) =>
      '${a.id}/${d.type.name}';

  /// The deployment Worker mode connects to and Settings → VLESS edits (the first by default).
  ({SavedCfAccount account, Deployment deployment})? get selected {
    final all = deployments;
    return all
            .where(
              (e) =>
                  deploymentKey(e.account, e.deployment) == device.deployment,
            )
            .firstOrNull ??
        all.firstOrNull;
  }

  void selectDeployment(SavedCfAccount a, Deployment d) =>
      write('device.deployment', deploymentKey(a, d));

  /// Uses [a], with the same deployment type as now when it has one.
  void selectAccount(SavedCfAccount a) => selectDeployment(
    a,
    a.deployment(selected?.deployment.type ?? WorkerType.workers) ??
        a.deployments.first,
  );

  /// The selected deployment's VLESS settings.
  VlessSettings get vless =>
      selected?.deployment.vless ?? const VlessSettings();

  /// The selected deployment, as configs use it.
  ActiveWorker? get worker {
    final s = selected;
    if (s == null) return null;
    final d = s.deployment;
    return ActiveWorker(
      accountId: s.account.id,
      name: d.name,
      type: d.type,
      host: d.host,
      customDomain: d.customDomain,
    );
  }

  /// The selected deployment's VLESS UUID.
  String? get workerUuid => selected?.account.uuid;

  /// Default private DoH endpoints used before the DNS settings page has saved selections.
  List<String> get defaultPrivateDnsServers {
    if (profile.serverless.dnsSettings.fakeSniServers) return const [];
    final current = selected;
    final id = workerUuid;
    if (current == null || id == null) return const [];
    final customDomain = worker?.customDomain;
    return {
      for (final entry in deployments.where(
        (entry) => entry.account.id == current.account.id,
      ))
        Resolver.doh(entry.deployment.host, path: '/$id').address('doh'),
      if (customDomain != null)
        Resolver.doh(customDomain, path: '/$id').address('doh'),
    }.toList();
  }

  /// App theme colour and light/dark mode. Separate notifiers so only the theme rebuilds.
  final themeColor = ValueNotifier(ThemeColor.blue);
  final themeMode = ValueNotifier(ThemeMode.dark);

  VpnStatus status = VpnStatus.disconnected;
  String? error;
  DateTime? connectedAt;

  /// Settings changed while connected; reconnect to apply them.
  bool needsReconnect = false;

  /// What the Psiphon / Tor exit is doing (progress while connecting, or reconnecting).
  String? exitDetail;

  /// The setup wizard is installing or showing its last page: keep it on screen even
  /// though a worker now exists.
  bool setupInProgress = false;

  /// Whether the app still needs the setup wizard: never finished (installs from before the
  /// flag count as finished when they have a deployment), or showing its last page.
  bool get needsSetup =>
      setupInProgress;

  /// Marks the wizard finished and leaves it.
  void finishSetup() {
    setupInProgress = false;
    write('device.setupDone', true);
  }

  void setSetupInProgress(bool value) {
    if (setupInProgress == value) return;
    setupInProgress = value;
    notifyListeners();
  }

  int upSpeed = 0;
  int downSpeed = 0;

  /// Bytes sent/received since the current connection started.
  int totalUp = 0;
  int totalDown = 0;
  int? pingMs;
  bool pinging = false;

  /// Exit IPs seen by Cloudflare-hosted and other sites (while connected).
  MyIps? myIps;
  bool loadingIps = false;

  /// This phone's address on Wi-Fi / hotspot / USB tethering (null on mobile data only).
  String? lanIp;

  /// Workers requests in the last 24 hours for the active worker's account.
  ({int total, int worker})? usage;
  bool loadingUsage = false;
  String? usageError;

  StreamSubscription<VpnStateEvent>? _stateSub;
  Timer? _trafficTimer;
  Timer? _lanTimer;
  Timer? _masqueRecoveryTimer;
  Timer? _updateTimer;

  /// Newer GitHub release discovered automatically on startup or after connect.
  AppUpdate? availableUpdate;
  bool updateDismissed = false;
  bool updateDialogShown = false;
  bool _autoUpdateChecked = false;
  bool _autoUpdateChecking = false;

  /// Remote in-app announcement fetched from `.github/announcements.json`.
  Announcement? activeAnnouncement;
  final Set<String> _shownAnnouncements = {};
  bool _announcementsChecked = false;
  static const _kAnnouncementSeen = 'announcement_seen';
  static const _kAnnouncementAck = 'announcement_ack';
  static const _kMasqueProfiles = 'masque_network_profiles';
  static const _profileMaxFailures = 2;

  bool get isConnected => status == VpnStatus.connected;
  bool get isBusy =>
      status == VpnStatus.connecting || status == VpnStatus.disconnecting;

  // region connection type

  /// Only MASQUE is exposed as a top-level mode; Psiphon stays available as
  /// the Exit Node chained over MASQUE.
  List<ConnectionMode> get availableModes => const [ConnectionMode.masque];

  /// The chosen type, or MASQUE when the saved type is no longer exposed.
  ConnectionMode get mode {
    final chosen =
        ConnectionMode.values.asNameMap()[device.connectionType] ??
        ConnectionMode.masque;
    final available = availableModes;
    return available.contains(chosen) ? chosen : available.first;
  }

  /// Display label for MASQUE SNI, showing the resolved winner while on Auto.
  String get activeMasqueSniLabel {
    final raw = profile.masque.sni.trim();
    if (raw.isEmpty || MasqueSettings.isAuto(raw)) {
      final last = profile.masque.lastWorkingSni.trim();
      return (last.isNotEmpty && !MasqueSettings.isAuto(last))
          ? 'Auto · $last'
          : 'Auto';
    }
    return raw;
  }

  /// Only MASQUE exposes a Mode row (H2/H3/Auto).
  bool get hasModeOption => mode == ConnectionMode.masque;

  /// The current type's variant (Worker and WARP; [ConnectionVariant.normal] for the others).
  ConnectionVariant get variant {
    final name = switch (mode) {
      ConnectionMode.worker => device.workerVariant,
      ConnectionMode.warp => device.warpVariant,
      _ => null,
    };
    if (Platform.isWindows && name == ConnectionVariant.browserDialer.name) {
      return ConnectionVariant.normal;
    }
    return ConnectionVariant.values.asNameMap()[name] ??
        ConnectionVariant.normal;
  }

  /// Proxy modes use the local SOCKS/HTTP proxy without a device-wide VPN tunnel.
  bool get proxyMode => device.appMode != AppMode.vpn;

  /// Windows: also sets the system proxy while connected.
  bool get systemProxyMode => device.appMode == AppMode.systemProxy;

  void setMode(ConnectionMode value) =>
      write('device.connection.type', value.name);

  /// Switches the current type's (Worker / WARP) variant.
  void setVariant(ConnectionVariant value) {
    if (!mode.hasVariants) return;
    write('device.connection.${mode.name}Variant', value.name);
  }

  MasqueVariant get masqueVariant => XrayConfigBuilder.masqueVariantOf(device);

  void setMasqueVariant(MasqueVariant value) =>
      write('device.connection.masqueVariant', value.name);

  ServerlessMode get serverlessMode =>
      XrayConfigBuilder.serverlessModeOf(device);

  void setServerlessMode(ServerlessMode value) =>
      write('device.connection.serverlessMode', value.name);

  /// Domain Fronting's CA files (bpb-cert.crt / .key) are on this device.
  Future<bool> hasMitmCa() => VpnChannel.mitmCaExists();

  /// Creates Domain Fronting's CA on first use, then opens Android's CA install. Returns where
  /// bpb-cert.crt was saved (Android 11+), or null.
  Future<String?> installMitmCa() async {
    if (!await VpnChannel.mitmCaExists()) {
      await VpnChannel.saveMitmCa(await Isolate.run(MitmCa.generate));
    }
    return VpnChannel.installMitmCa();
  }

  void setAppMode(AppMode value) => write('device.appMode', value.name);

  /// The exit node in use with the current type (only Default or Psiphon are exposed).
  ExitNode get exitNode {
    final raw = XrayConfigBuilder.exitFor(mode, device, profile.chains);
    return raw == ExitNode.psiphon ? ExitNode.psiphon : ExitNode.worker;
  }

  void setExitNode(ExitNode value) =>
      write('device.exit.nodes.${mode.name}', value.name);

  /// The chain proxies the current type can carry, and the one it exits through.
  List<ChainProxy> get usableChains =>
      XrayConfigBuilder.chainsFor(mode, profile.chains);
  ChainProxy? get exitChain =>
      XrayConfigBuilder.chainFor(mode, device, profile.chains);

  void setExitChain(ChainProxy chain) =>
      write('device.exit.chains.${mode.name}', chain.id);

  /// Adds chain proxies (Settings → Chain proxies).
  void addChains(List<ChainProxy> chains) => write('chains', [
    for (final c in [...profile.chains, ...chains]) c.toJson(),
  ]);

  void deleteChain(ChainProxy chain) => write('chains', [
    for (final c in profile.chains)
      if (c.id != chain.id) c.toJson(),
  ]);

  void setChainMultiplex(ChainProxy chain, bool enabled) => write('chains', [
    for (final c in profile.chains)
      (c.id == chain.id ? c.copyWith(multiplex: enabled) : c).toJson(),
  ]);

  /// [region]: an exitRegions code, or empty for the fastest (any region).
  void setExitRegion(String region) => write('device.exit.region', region);

  /// Tor type: a torBridges name.
  void setTorBridge(String bridge) =>
      write('device.connection.torBridge', bridge);

  void setThemeColor(ThemeColor value) =>
      write('device.theme.color', value.name);

  void setThemeMode(ThemeMode value) => write('device.theme.mode', value.name);

  // endregion

  // region configs

  XrayConfigBuilder get builder => XrayConfigBuilder(
    profile,
    device,
    isWindows: Platform.isWindows,
    worker: worker,
    uuid: workerUuid,
    defaultPrivateDnsServers: defaultPrivateDnsServers,
  );

  /// Builds the config used for both display and connection startup.
  /// [masqueSni] overrides the MASQUE outbound's TLS server name for one
  /// build (auto-SNI attempts).
  Future<XrayBuild> buildConfig({String? masqueSni, String? masqueEndpoint}) =>
      builder.build(
        mode,
        variant: variant,
        masqueSni: masqueSni,
        masqueEndpoint: masqueEndpoint,
      );

  // endregion

  // region init

  Future<void> init() async {
    if (Platform.isWindows) {
      try {
        await VpnChannel.recoverSystemProxy();
      } catch (error) {
        debugPrint('Could not restore the previous Windows proxy: $error');
      }
    }
    _prefs = await SharedPreferences.getInstance();
    _stored = Profile.fromJson(_decodeMap(_prefs.getString(_kProfile)))
        .updated('vless', null);
    device = DeviceSettings.fromJson(_decodeMap(_prefs.getString(_kDevice)));
    if (_prefs.containsKey('configOverrides')) {
      await _prefs.remove('configOverrides');
    }

    try {
      final accounts = await _secrets.read(key: _kSecretAccounts);
      if (accounts != null) {
        cfAccounts = (jsonDecode(accounts) as List)
            .whereType<Map>()
            .map((e) => SavedCfAccount.fromJson(Map<String, dynamic>.from(e)))
            .whereType<SavedCfAccount>()
            .toList();
      }
    } catch (_) {
      // Unreadable secrets (e.g. restored from another device): set up again.
    }
    _applyDeviceSideEffects();

    _stateSub = VpnChannel.states.listen(_onVpnState);
    CloudflareClient.tunnelPort = () => isConnected ? LocalProxy.port : null;
    notifyListeners();
    _redeployDue();
    unawaited(refreshUsage());
    // The first lookup of the exit / local IPs; later ones follow the connection state and
    // network changes.
    unawaited(refreshMyIps());
    unawaited(refreshLocalIps(refreshIps: false));
    _lanTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => refreshLocalIps(),
    );
    _updateTimer = Timer(
      const Duration(seconds: 5),
      () {
        unawaited(checkForUpdateSilently());
        unawaited(checkAnnouncementsSilently());
      },
    );
  }

  static Map<String, dynamic> _decodeMap(String? raw) {
    if (raw == null) return {};
    try {
      final v = jsonDecode(raw);
      return v is Map ? Map<String, dynamic>.from(v) : {};
    } catch (_) {
      return {};
    }
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _trafficTimer?.cancel();
    _lanTimer?.cancel();
    _masqueRecoveryTimer?.cancel();
    _updateTimer?.cancel();
    super.dispose();
  }

  // endregion

  // region reading and writing settings

  /// A setting by path: "device.…" reads [device], anything else [profile]
  /// (e.g. "vless.ech.enabled", the selected deployment's).
  Object? read(String path) => path.startsWith('device.')
      ? readPath(device.toJson(), path.substring(7))
      : readPath(profile.toJson(), path);

  String readString(String path) => '${read(path) ?? ''}';

  bool readBool(String path) => read(path) == true;

  int readInt(String path) => (read(path) as num?)?.toInt() ?? 0;

  List<String> readList(String path) =>
      (read(path) as List? ?? const []).map((e) => '$e').toList();

  /// Sets a setting by path (see [read]). Empty strings mean "not set".
  void write(String path, Object? value) {
    if (value is String && value.trim().isEmpty) value = null;
    if (path.startsWith('device.')) {
      _setDevice(
        device.updated(path.substring(7), value),
        reconnect: !path.startsWith('device.theme.'),
      );
    } else if (path.startsWith('vless.')) {
      _setVless(
        VlessSettings.parse(
          writePath(vless.toJson(), path.substring(6), value),
        ),
      );
    } else {
      _setProfile(profile.updated(path, value));
    }
  }

  /// Stores [value]; its VLESS part goes to the selected deployment.
  void _setProfile(Profile value) {
    _stored = value.updated('vless', null);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
    _markChangedWhileConnected();
    if (jsonEncode(value.vless.toJson()) != jsonEncode(vless.toJson())) {
      _setVless(value.vless);
    }
    notifyListeners();
  }

  /// Saves the selected deployment's VLESS settings. A new proxy IPs list or fallback website
  /// (its ENV) is deployed right away.
  void _setVless(VlessSettings value) {
    final s = selected;
    if (s == null) return;
    final old = s.deployment.vless;
    final envChanged =
        jsonEncode(old.proxyIps) != jsonEncode(value.proxyIps) ||
        old.fallbackUrl != value.fallbackUrl;
    _putDeployment(
      s.account,
      s.deployment.copyWith(vless: value, pending: envChanged ? true : null),
    );
    _markChangedWhileConnected();
    notifyListeners();
    if (envChanged) unawaited(redeploy(s.account, s.deployment.type));
  }

  void _setDevice(DeviceSettings value, {bool reconnect = true}) {
    device = value;
    _profile = null;
    _prefs.setString(_kDevice, jsonEncode(device.toSparseJson()));
    _applyDeviceSideEffects();
    if (reconnect) _markChangedWhileConnected();
    notifyListeners();
  }

  void _applyDeviceSideEffects() {
    LocalProxy.credentials = device.lanAuth;
    themeColor.value =
        ThemeColor.values.asNameMap()[device.themeColor] ?? ThemeColor.blue;
    themeMode.value =
        ThemeMode.values.asNameMap()[device.themeMode] ?? ThemeMode.dark;
  }

  /// Defaults everywhere except the private parts and the configured clean IPs and endpoints.
  void resetSettings() {
    final current = profile;
    _setProfile(
      current
          .keepingPrivate(const Profile())
          .updated('vless.cleanIps', current.vless.cleanIps)
          .updated('warp.endpoints', current.warp.endpoints)
          .updated('masque.endpoints', current.masque.endpoints),
    );
  }

  void _markChangedWhileConnected() {
    if (status != VpnStatus.disconnected) needsReconnect = true;
  }

  // endregion

  // region settings file

  static const _settingsFileFormat = 'bpb-settings';

  /// A settings file to share: the profile (VLESS: the selected deployment's) without the
  /// private parts.
  String exportSettingsFile() => const JsonEncoder.withIndent('  ').convert({
    'format': _settingsFileFormat,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'profile': profile.toExportJson(),
  });

  /// Applies a file from [exportSettingsFile] (its VLESS settings to the selected deployment);
  /// the private parts and device settings stay. Throws [FormatException] if [text] isn't a
  /// settings file.
  void importSettingsFile(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw const FormatException("This file isn't valid JSON.");
    }
    if (data is! Map ||
        data['format'] != _settingsFileFormat ||
        data['profile'] is! Map) {
      throw const FormatException("This isn't a BPB settings file.");
    }
    final imported = Profile.fromJson(
      Map<String, dynamic>.from(data['profile'] as Map),
    );
    _setProfile(profile.keepingPrivate(imported));
  }

  // endregion

  // region VPN

  void _onVpnState(VpnStateEvent event) {
    final wasConnected = status == VpnStatus.connected;
    final sameSession = connectedAt != null && connectedAt == event.connectedAt;
    status = event.status;
    error = event.error;
    connectedAt = event.connectedAt;
    exitDetail = (_autoSniRunning && _autoSniDetail != null)
        ? _autoSniDetail
        : event.detail;
    if (error != null &&
        error!.contains(_sshKeyChanged) &&
        profile.ssh.hostKey.isNotEmpty) {
      // The server presented another key (rebuilt or replaced): forget the old one, so the next
      // connection trusts the new key.
      _storeSshHostKey(null);
      error =
          "The SSH server's key changed. Connect again to trust the new key.";
    }
    if (status == VpnStatus.connected) {
      _masqueRecoveryTimer?.cancel();
      _masqueRecoveryTimer = null;
      _startTrafficTimer();
      if (!wasConnected && !sameSession) {
        needsReconnect = false;
        totalUp = totalDown = 0;
        if (mode == ConnectionMode.ssh) unawaited(_rememberSshHostKey());
        unawaited(refreshMyIps());
        unawaited(refreshUsage());
        _redeployDue(); // The API may only be reachable through the tunnel.
        if (!_autoUpdateChecked && !_autoUpdateChecking) {
          unawaited(checkForUpdateSilently());
        }
      } else if (!wasConnected) {
        // Connected again after a check (a network change): the exit IPs may be different now,
        // so they are looked up again (the lookup in flight, if any, is dropped).
        unawaited(refreshMyIps());
      }
    } else {
      _trafficTimer?.cancel();
      upSpeed = downSpeed = 0;
      if (status == VpnStatus.disconnected) {
        _masqueRecoveryTimer?.cancel();
        _masqueRecoveryTimer = null;
        pingMs = null;
        needsReconnect = false;
        unawaited(refreshMyIps()); // Fetch local ISP IP when disconnected
      } else if (status == VpnStatus.connecting &&
          connectedAt != null &&
          event.detail == 'Failed · Retrying…' &&
          mode == ConnectionMode.masque &&
          profile.masque.autoSni &&
          !_autoSniRunning &&
          !_autoSniCancelled) {
        // Active MASQUE session lost connectivity (e.g. Wi-Fi <-> Mobile switch
        // where the old SNI is blocked on the new ISP). Give transient handoffs
        // a brief grace window, then automatically search for a working SNI.
        _scheduleMasqueRecovery();
      }
    }
    notifyListeners();
  }

  /// Stores the SSH server's key, or forgets it with null. Not a setting the user changed, so it
  /// doesn't flag "reconnect needed" like [write] does.
  void _storeSshHostKey(String? key) {
    _stored = _stored.updated('ssh.hostKey', key);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
  }

  /// After connecting through SSH: remembers the server's key if none is remembered yet, so later
  /// connections only trust that server. The user never sees or edits it.
  Future<void> _rememberSshHostKey() async {
    if (profile.ssh.hostKey.isNotEmpty) return;
    try {
      final key = await VpnChannel.sshHostKey();
      if (key.isNotEmpty && profile.ssh.hostKey.isEmpty) _storeSshHostKey(key);
    } catch (_) {
      // The core is stopping; the next connection remembers it.
    }
  }

  void _startTrafficTimer() {
    _trafficTimer?.cancel();
    _trafficTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        final t = await VpnChannel.traffic();
        upSpeed = t.up;
        downSpeed = t.down;
        totalUp = t.totalUp;
        totalDown = t.totalDown;
        notifyListeners();
      } catch (_) {
        // Core stopping; ignore.
      }
    });
  }

  Future<void> toggle() =>
      status == VpnStatus.disconnected ? connect() : disconnect();

  /// Bumped by every connect and by [disconnect]: a start that finds it changed was stopped by
  /// the user while it was still preparing (permission, config), and must not connect.
  int _attempt = 0;

  Future<void> connect() async {
    if (isBusy || _autoSniRunning) return;
    final attempt = ++_attempt;
    error = null;
    needsAdmin = false;
    // Windows VPN mode needs administrator rights: ask before showing any progress.
    if (Platform.isWindows &&
        !proxyMode &&
        !await WindowsPlatform.isAdministrator()) {
      if (attempt != _attempt) return;
      error = AdminRequired().message;
      needsAdmin = true;
      notifyListeners();
      return;
    }
    if (attempt != _attempt) return;
    status = VpnStatus.connecting;
    notifyListeners();
    try {
      if (!await VpnChannel.prepare(vpn: !proxyMode)) {
        throw StateError('VPN permission denied');
      }
      if (attempt != _attempt) throw const _StartCancelled();
      // First WARP / MASQUE connection: register the account, which also gives its endpoints.
      final warp = profile.warp, masque = profile.masque;
      if (mode.isWarp && (warp.account == null || warp.endpoints.isEmpty)) {
        await renewWarpAccount();
      }
      if (mode == ConnectionMode.masque &&
          (masque.account == null || masque.endpoints.isEmpty)) {
        await renewMasqueAccount();
      }
      if (mode == ConnectionMode.serverless &&
          serverlessMode == ServerlessMode.domainFronting &&
          !await VpnChannel.mitmCaExists()) {
        throw StateError(
          'Install the MITM certificate first: Settings → Serverless.',
        );
      }
      final current = selected;
      if (mode == ConnectionMode.worker &&
          current != null &&
          current.deployment.version < CloudflareApi.minWorkerVersion) {
        if (isDeploying(current.account, current.deployment)) {
          throw StateError(
            'Worker is updating. Wait for the update to finish.',
          );
        }
        final err =
            deployErrors[deploymentKey(current.account, current.deployment)];
        throw StateError(
          err != null
              ? 'Worker update failed ($err). Update it first: Settings → Cloudflare accounts.'
              : 'Update the worker first: Settings → Cloudflare accounts.',
        );
      }
      if (mode == ConnectionMode.masque && masque.autoSni) {
        await _connectMasqueWithAutoSni(attempt);
      } else {
        await _start(attempt);
      }
    } on _StartCancelled {
      // Nothing was started, so no state event will come: the button goes back by itself.
      status = VpnStatus.disconnected;
      notifyListeners();
    } catch (e) {
      status = VpnStatus.disconnected;
      error = e is StateError ? e.message : '$e';
      needsAdmin = e is AdminRequired;
      notifyListeners();
    }
  }

  /// Set by [disconnect] so an auto-SNI run in progress stops instead of
  /// moving on to the next candidate.
  bool _autoSniCancelled = false;

  /// True while [_connectMasqueWithAutoSni] is actively probing/connecting.
  bool _autoSniRunning = false;

  /// Status line shown in the UI during auto-SNI probing, preserved across
  /// native state events while [_autoSniRunning] is true.
  String? _autoSniDetail;

  /// True when the last connect failed only because Windows VPN mode needs administrator rights.
  bool needsAdmin = false;

  /// Relaunches the app elevated and quits this copy. False when the user declined the UAC prompt.
  Future<bool> restartAsAdmin() async {
    if (!await WindowsPlatform.startElevated()) return false;
    try {
      await disconnect();
    } catch (_) {
      // Quit anyway.
    }
    await WindowsTray.quit();
    exit(0);
  }

  void _setAutoSniDetail(String? text) {
    _autoSniDetail = text;
    exitDetail = text;
    notifyListeners();
  }

  void _scheduleMasqueRecovery() {
    if (_masqueRecoveryTimer != null) return;
    _masqueRecoveryTimer = Timer(const Duration(seconds: 3), () {
      _masqueRecoveryTimer = null;
      if (status == VpnStatus.connecting &&
          connectedAt != null &&
          mode == ConnectionMode.masque &&
          profile.masque.autoSni &&
          !_autoSniRunning &&
          !_autoSniCancelled) {
        unawaited(_recoverMasqueOnNetworkChange());
      }
    });
  }

  /// Automatically recovers a live MASQUE session that stopped passing traffic
  /// after a network switch (e.g. Wi-Fi <-> cellular) by probing for a working
  /// SNI on the new network and reconnecting.
  Future<void> _recoverMasqueOnNetworkChange() async {
    if (_autoSniRunning) return;
    _autoSniRunning = true;
    _autoSniCancelled = false;
    final failedSni = MasqueSettings.isAuto(profile.masque.sni)
        ? profile.masque.lastWorkingSni
        : profile.masque.sni;
    try {
      _setAutoSniDetail('Network changed · Finding SNI…');
      await VpnChannel.stop();
      await _waitForStatus(VpnStatus.disconnected, const Duration(seconds: 5));
      if (_autoSniCancelled) return;
      status = VpnStatus.connecting;
      notifyListeners();
      await _runMasqueAutoSni(skipSni: failedSni);
    } catch (e) {
      status = VpnStatus.disconnected;
      error = e is StateError ? e.message : '$e';
      exitDetail = null;
      notifyListeners();
    } finally {
      _autoSniRunning = false;
      _autoSniDetail = null;
    }
  }

  /// MASQUE with auto-SNI: probes candidate SNIs in parallel batches through a
  /// temporary headless Xray instance (no TUN flicker) across all 30 presets,
  /// then starts the VPN once with the first SNI that passes a real HTTP 204
  /// check.
  Future<void> _connectMasqueWithAutoSni(int attempt) async {
    if (_autoSniRunning) return;
    _autoSniRunning = true;
    _autoSniCancelled = false;
    try {
      await _runMasqueAutoSni(attempt: attempt);
    } finally {
      _autoSniRunning = false;
      _autoSniDetail = null;
    }
  }

  /// Builds ordered unique endpoint pools for MASQUE Auto-SNI:
  /// 1. primary: `lastWorkingEndpoint` + user's configured endpoints
  /// 2. fallback: diverse Cloudflare MASQUE endpoints across other `/24`s & ports
  ({List<String> primary, List<String> fallback}) _masqueEndpointPools(
    MasqueSettings masque,
  ) {
    final primary = <String>[];
    final seen = <String>{};
    void addUnique(List<String> target, String ep) {
      final v = ep.trim();
      if (v.isEmpty || !seen.add(v)) return;
      target.add(v);
    }

    if (masque.lastWorkingEndpoint.trim().isNotEmpty) {
      addUnique(primary, masque.lastWorkingEndpoint);
    }
    for (final ep in masque.endpoints) {
      addUnique(primary, ep);
    }

    final fallback = <String>[];
    for (final ep in MasqueSettings.fallbackEndpoints) {
      addUnique(fallback, ep);
    }
    return (primary: primary, fallback: fallback);
  }

  /// Reads all saved per-network MASQUE profiles from SharedPreferences.
  Map<String, Map<String, dynamic>> _readNetworkProfiles() {
    final raw = _prefs.getString(_kMasqueProfiles);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is Map)
            e.key as String: Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  void _saveNetworkProfile(
    String key, {
    required String sni,
    required String endpoint,
    required String transport,
    required MasqueVariant variant,
  }) {
    if (key.isEmpty || sni.isEmpty || endpoint.isEmpty) return;
    final profiles = _readNetworkProfiles();
    profiles[key] = {
      'sni': sni,
      'endpoint': endpoint,
      'transport': transport,
      'variant': variant.name,
      'failCount': 0,
      'updated': DateTime.now().toIso8601String(),
    };
    _prefs.setString(_kMasqueProfiles, jsonEncode(profiles));
  }

  void _recordNetworkProfileFailure(String key) {
    if (key.isEmpty) return;
    final profiles = _readNetworkProfiles();
    final existing = profiles[key];
    if (existing == null) return;
    final fails = ((existing['failCount'] as num?)?.toInt() ?? 0) + 1;
    if (fails >= _profileMaxFailures) {
      profiles.remove(key);
    } else {
      existing['failCount'] = fails;
      profiles[key] = existing;
    }
    _prefs.setString(_kMasqueProfiles, jsonEncode(profiles));
  }

  Future<void> _runMasqueAutoSni({int? attempt, String? skipSni}) async {
    final masque = profile.masque;
    final isAuto = MasqueSettings.isAuto(masque.sni);
    final networkKey = await VpnChannel.underlyingNetwork();
    final netProfile = networkKey.isNotEmpty
        ? _readNetworkProfiles()[networkKey]
        : null;
    final netSni = (netProfile?['sni'] as String?)?.trim() ?? '';
    final netEp = (netProfile?['endpoint'] as String?)?.trim() ?? '';
    final netTransport = (netProfile?['transport'] as String?)?.trim() ?? '';
    final netVariantName = (netProfile?['variant'] as String?)?.trim() ?? '';
    final hasNetProfile =
        netSni.isNotEmpty &&
        netEp.isNotEmpty &&
        (netTransport == 'h2' || netTransport == 'h3');
    final preferH3 = networkKey.startsWith('cell:');

    // Respect explicit user choice first; on Auto, prioritize this network's
    // saved winning SNI, then global lastWorkingSni.
    final candidates = MasqueSettings.sniCandidates(
      first: isAuto
          ? (hasNetProfile ? netSni : masque.lastWorkingSni)
          : masque.sni,
      current: isAuto ? masque.lastWorkingSni : netSni,
    );
    if (skipSni != null && skipSni.isNotEmpty && candidates.remove(skipSni)) {
      candidates.add(skipSni);
    }
    if (candidates.isEmpty) {
      status = VpnStatus.disconnected;
      error = 'No MASQUE SNI candidates configured';
      exitDetail = null;
      notifyListeners();
      return;
    }

    final pools = _masqueEndpointPools(masque);
    final savedVariant = XrayConfigBuilder.masqueVariantOf(device);
    final fastTransport = hasNetProfile ? netTransport : masque.transport;
    final fastVariant = hasNetProfile
        ? (MasqueVariant.values.asNameMap()[netVariantName] ?? savedVariant)
        : savedVariant;
    final lastEp = hasNetProfile ? netEp : masque.lastWorkingEndpoint.trim();
    final lastSni = isAuto
        ? (hasNetProfile ? netSni : masque.lastWorkingSni.trim())
        : masque.sni.trim();
    final canFastPath =
        lastEp.isNotEmpty &&
        lastSni.isNotEmpty &&
        lastSni != MasqueSettings.sniAuto &&
        (skipSni == null || skipSni.isEmpty || skipSni != lastSni);
    final fastCandidates = canFastPath
        ? builder
              .masqueAutoProbeCandidates(
                maxPerMode: 1,
                endpointsOverride: [lastEp],
              )
              .where(
                (c) =>
                    c.transport == fastTransport && c.variant == fastVariant,
              )
              .toList()
        : const <
            ({
              Map<String, dynamic> outbound,
              String transport,
              MasqueVariant variant,
              String endpoint,
            })
          >[];

    List<
      ({
        Map<String, dynamic> outbound,
        String transport,
        MasqueVariant variant,
        String endpoint,
      })
    >
    orderByNetwork(
      List<
        ({
          Map<String, dynamic> outbound,
          String transport,
          MasqueVariant variant,
          String endpoint,
        })
      >
      list,
    ) {
      final preferred = preferH3 ? 'h3' : 'h2';
      final first = list.where((c) => c.transport == preferred).toList();
      final rest = list.where((c) => c.transport != preferred).toList();
      return [...first, ...rest];
    }

    final primaryCandidates = pools.primary.isNotEmpty
        ? orderByNetwork(
            builder.masqueAutoProbeCandidates(
              maxPerMode: 4,
              endpointsOverride: pools.primary,
            ),
          )
        : const <
            ({
              Map<String, dynamic> outbound,
              String transport,
              MasqueVariant variant,
              String endpoint,
            })
          >[];
    final fallbackFirst = pools.fallback.take(6).toList();
    final fallbackRest = pools.fallback.skip(6).toList();
    final fallbackFirstCandidates = fallbackFirst.isNotEmpty
        ? orderByNetwork(
            builder.masqueAutoProbeCandidates(
              maxPerMode: fallbackFirst.length,
              endpointsOverride: fallbackFirst,
            ),
          )
        : const <
            ({
              Map<String, dynamic> outbound,
              String transport,
              MasqueVariant variant,
              String endpoint,
            })
          >[];
    final fallbackRestCandidates = fallbackRest.isNotEmpty
        ? orderByNetwork(
            builder.masqueAutoProbeCandidates(
              maxPerMode: fallbackRest.length,
              endpointsOverride: fallbackRest,
            ),
          )
        : const <
            ({
              Map<String, dynamic> outbound,
              String transport,
              MasqueVariant variant,
              String endpoint,
            })
          >[];
    final combinedEndpoints = [...pools.primary, ...pools.fallback];
    final combinedCandidates = orderByNetwork(
      builder.masqueAutoProbeCandidates(
        maxPerMode: 6,
        endpointsOverride: combinedEndpoints,
      ),
    );

    // On Windows VPN (TUN) mode, creating the Wintun interface and waiting for
    // routes/connectivity check takes several seconds longer than Android or proxy mode.
    final connectTimeout = Platform.isWindows && !proxyMode
        ? const Duration(seconds: 20)
        : const Duration(seconds: 6);

    final fastCount = candidates.length < 2 ? candidates.length : 2;
    final rescueCount = candidates.length < 4 ? candidates.length : 4;
    final passes = <({
      String label,
      List<String> snis,
      List<
        ({
          Map<String, dynamic> outbound,
          String transport,
          MasqueVariant variant,
          String endpoint,
        })
      >
      probeCandidates,
      int timeoutMs,
    })>[
      if (fastCandidates.isNotEmpty)
        (
          label: 'Fast',
          snis: [lastSni],
          probeCandidates: fastCandidates,
          timeoutMs: 4500,
        ),
      if (fallbackFirstCandidates.isNotEmpty)
        (
          label: 'PattNG',
          snis: candidates.sublist(0, rescueCount),
          probeCandidates: fallbackFirstCandidates,
          timeoutMs: 5500,
        ),
      if (primaryCandidates.isNotEmpty)
        (
          label: 'SNI',
          snis: candidates.sublist(0, fastCount),
          probeCandidates: primaryCandidates,
          timeoutMs: 5000,
        ),
      if (fallbackRestCandidates.isNotEmpty)
        (
          label: 'Fallback',
          snis: candidates.sublist(0, rescueCount),
          probeCandidates: fallbackRestCandidates,
          timeoutMs: 5500,
        ),
      (
        label: 'Deep',
        snis: candidates.sublist(
          primaryCandidates.isNotEmpty ? fastCount : 0,
        ),
        probeCandidates: combinedCandidates,
        timeoutMs: 6000,
      ),
    ];

    String? lastError;
    for (final pass in passes) {
      if (pass.snis.isEmpty || pass.probeCandidates.isEmpty) continue;
      final probeOutbounds = [for (final c in pass.probeCandidates) c.outbound];
      // Probe up to 3 SNIs in parallel per batch (except single-SNI Fast pass)
      // so weak/blocked names do not stall the user for minutes.
      final batchSize = pass.snis.length <= 1 ? 1 : 3;
      final total = pass.snis.length;
      for (var i = 0; i < total; i += batchSize) {
        if (_autoSniCancelled) return;
        final end = (i + batchSize < total) ? i + batchSize : total;
        final batch = pass.snis.sublist(i, end);
        _setAutoSniDetail(
          batch.length == 1
              ? '${pass.label} ${i + 1}/$total · ${batch.first}'
              : '${pass.label} ${i + 1}-$end/$total · ${batch.first}…',
        );

        final ({
          bool ok,
          String? sni,
          int? outboundIndex,
          int? latencyMs,
          bool cancelled,
          String? error,
        })
        probe;
        try {
          probe = await VpnChannel.probeMasqueSni(
            outbounds: probeOutbounds,
            snis: batch,
            probeUrl: XrayConfigBuilder.probeUrl,
            timeoutMs: pass.timeoutMs,
          );
        } catch (e) {
          lastError = e is StateError ? e.message : '$e';
          continue;
        }

        if (_autoSniCancelled || probe.cancelled) return;
        if (!probe.ok || probe.sni == null || probe.sni!.isEmpty) {
          if (pass.label == 'Fast' && hasNetProfile) {
            _recordNetworkProfileFailure(networkKey);
          }
          if (probe.error != null && probe.error!.isNotEmpty) {
            lastError = probe.error;
          }
          continue;
        }

        final winner = probe.sni!;
        final idx = probe.outboundIndex ?? 0;
        String? winningEndpoint;
        String winningTransport = masque.transport;
        MasqueVariant winningVariant = savedVariant;
        if (idx >= 0 && idx < pass.probeCandidates.length) {
          final chosen = pass.probeCandidates[idx];
          winningEndpoint = chosen.endpoint;
          winningTransport = chosen.transport;
          winningVariant = chosen.variant;
          _storeWinningMasqueMode(chosen.transport, chosen.variant);
        }
        _setAutoSniDetail('Connecting · $winner');
        try {
          await _start(
            attempt ?? _attempt,
            masqueSni: winner,
            masqueEndpoint: winningEndpoint,
          );
        } on _StartCancelled {
          return;
        } catch (e) {
          lastError = e is StateError ? e.message : '$e';
          continue;
        }

        if (await _waitForConnect(connectTimeout)) {
          _storeWinningSni(winner);
          if (winningEndpoint != null && winningEndpoint.isNotEmpty) {
            _storeWinningEndpoint(winningEndpoint);
            if (networkKey.isNotEmpty) {
              _saveNetworkProfile(
                networkKey,
                sni: winner,
                endpoint: winningEndpoint,
                transport: winningTransport,
                variant: winningVariant,
              );
            }
          }
          _autoSniDetail = null;
          exitDetail = null;
          notifyListeners();
          return;
        }
        if (pass.label == 'Fast' && hasNetProfile) {
          _recordNetworkProfileFailure(networkKey);
        }
        if (_autoSniCancelled) return;
        lastError = error ?? 'Connection failed';
        if (status != VpnStatus.disconnected) {
          await VpnChannel.stop();
          await _waitForStatus(
            VpnStatus.disconnected,
            const Duration(seconds: 5),
          );
        }
        if (_autoSniCancelled) return;
        status = VpnStatus.connecting;
      }
    }

    status = VpnStatus.disconnected;
    error = lastError ?? 'Could not connect with any SNI or endpoint';
    _autoSniDetail = null;
    exitDetail = null;
    notifyListeners();
  }

  /// Waits until the connection reports connected (true) or disconnected
  /// (false), or [timeout] passes (false: still connecting).
  Future<bool> _waitForConnect(Duration timeout) async {
    final stopAt = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(stopAt)) {
      if (_autoSniCancelled) return false;
      if (status == VpnStatus.connected) return true;
      if (status == VpnStatus.disconnected) return false;
      await Future.delayed(const Duration(milliseconds: 250));
    }
    return status == VpnStatus.connected;
  }

  /// Waits until [status] becomes [wanted], or [timeout] passes.
  Future<void> _waitForStatus(VpnStatus wanted, Duration timeout) async {
    final stopAt = DateTime.now().add(timeout);
    while (status != wanted && DateTime.now().isBefore(stopAt)) {
      await Future.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Quietly stores the winning MASQUE transport (`h2`/`h3`) and variant
  /// (`normal`/`obfuscated`) from Auto-SNI without flagging `needsReconnect`.
  void _storeWinningMasqueMode(String transport, MasqueVariant variant) {
    if (transport != profile.masque.transport) {
      _stored = _stored.updated('masque.transport', transport);
      _profile = null;
      _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
    }
    if (variant.name != device.masqueVariant) {
      device = device.updated('connection.masqueVariant', variant.name);
      _profile = null;
      _prefs.setString(_kDevice, jsonEncode(device.toSparseJson()));
    }
  }

  /// Remembers the winning SNI from Auto-SNI without overwriting `masque.sni`
  /// when the user chose Auto, so the chip can show `Auto · <winner>`.
  void _storeWinningSni(String sni) {
    if (sni == profile.masque.lastWorkingSni) return;
    _stored = _stored.updated('masque.lastWorkingSni', sni);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
    notifyListeners();
  }

  /// Remembers the last working MASQUE endpoint (`host:port`) silently so the
  /// next connect tries it immediately alongside the user's own endpoints.
  void _storeWinningEndpoint(String endpoint) {
    if (endpoint == profile.masque.lastWorkingEndpoint) return;
    _stored = _stored.updated('masque.lastWorkingEndpoint', endpoint);
    _profile = null;
    _prefs.setString(_kProfile, jsonEncode(_stored.toSparseJson()));
  }

  Future<void> disconnect() async {
    _attempt++; // a connect that is still preparing is cancelled
    _autoSniCancelled = true;
    _masqueRecoveryTimer?.cancel();
    _masqueRecoveryTimer = null;
    if (_autoSniRunning) {
      await VpnChannel.cancelSniProbe();
      if (status == VpnStatus.connecting) {
        status = VpnStatus.disconnected;
        _autoSniDetail = null;
        exitDetail = null;
        notifyListeners();
      }
    }
    await VpnChannel.stop();
  }

  Future<void> reconnect() async {
    _masqueRecoveryTimer?.cancel();
    _masqueRecoveryTimer = null;
    if (status == VpnStatus.disconnected) return connect();
    error = null;
    needsAdmin = false;
    final attempt = _attempt;
    if (mode == ConnectionMode.masque && profile.masque.autoSni) {
      _autoSniCancelled = true;
      if (_autoSniRunning) await VpnChannel.cancelSniProbe();
      await VpnChannel.stop();
      await _waitForStatus(VpnStatus.disconnected, const Duration(seconds: 5));
      status = VpnStatus.disconnected;
      return connect();
    }
    try {
      // Switching from Proxy to VPN mode needs the VPN permission (administrator rights on
      // Windows).
      if (!await VpnChannel.prepare(vpn: !proxyMode)) {
        error = 'VPN permission denied';
        notifyListeners();
        return;
      }
      // Starting again replaces the running session in the service.
      needsReconnect = false;
      await _start(attempt);
    } on _StartCancelled {
      // Disconnect was pressed meanwhile: it stops the running session itself.
    } catch (e) {
      error = e is StateError ? e.message : '$e';
      needsAdmin = e is AdminRequired;
      notifyListeners();
    }
  }

  Future<void> _start(
    int attempt, {
    String? masqueSni,
    String? masqueEndpoint,
  }) async {
    final build = await buildConfig(
      masqueSni: masqueSni,
      masqueEndpoint: masqueEndpoint,
    );
    if (attempt != _attempt) throw const _StartCancelled();
    // The Psiphon / Tor types connect directly. As an exit, Psiphon / Tor run only when the
    // config has their upstream inbound.
    final exitType = switch (mode) {
      ConnectionMode.psiphon => ExitNode.psiphon,
      ConnectionMode.tor => ExitNode.tor,
      _ => null,
    };
    final inbounds = (build.config['inbounds'] as List?) ?? const [];
    bool hasInbound(String tag) =>
        inbounds.any((i) => i is Map && i['tag'] == tag);
    final dnsMode =
        mode == ConnectionMode.serverless &&
        serverlessMode == ServerlessMode.dns;
    // SSH is the connection; a selected Tor / Psiphon exit runs through its Xray inbound.
    final exit = dnsMode
        ? null
        : exitType?.name ??
              const [
                'psiphon',
                'tor',
              ].where((name) => hasInbound('$name-in')).firstOrNull;
    // The Psiphon / Tor types are already named after their exit.
    final exitInRemark = exit != null && exitType == null;
    final config = {
      ...build.config,
      'bpbProbeOutboundTag': build.probeOutboundTag,
    };
    await VpnChannel.start(
      config: config,
      // Shown after the app name in the notification header: "BPB · Fragment · Psiphon".
      remark: [
        mode.label,
        if (exitInRemark)
          XrayConfigBuilder.exitLabel(ExitNode.values.byName(exit)),
        if (proxyMode) 'Proxy',
      ].join(' · '),
      perAppMode: Platform.isWindows ? 'off' : device.perAppMode.name,
      apps: Platform.isWindows ? const [] : device.perAppApps,
      mtu: device.mtu,
      // Append-HTTP-proxy is removed from the VPN options.
      appendHttpProxy: false,
      proxyOnly: proxyMode,
      systemProxy: systemProxyMode,
      exit: exit,
      exitDirect: exitType != null,
      exitRegion: dnsMode ? '' : device.exitRegion,
      torBridge: mode == ConnectionMode.tor ? device.torBridge : null,
      torCustomBridges: profile.tor.bridges,
      psiphonConfig: exit == 'psiphon'
          ? XrayConfigBuilder.psiphonConfigFor(mode, device)
          : null,
      sshConfig: mode == ConnectionMode.ssh
          ? jsonEncode(profile.ssh.toJson())
          : null,
      browserDialer:
          mode == ConnectionMode.worker &&
          variant == ConnectionVariant.browserDialer,
      verifyConnection: mode.verifiesConnection,
    );
    // Disconnect was pressed while the platform was starting (its stop found nothing to stop
    // yet): stop what has just been started.
    if (attempt != _attempt) await VpnChannel.stop();
  }

  bool renewingWarp = false;

  /// Registers a fresh WARP account.
  Future<void> renewWarpAccount() async {
    if (renewingWarp) return;
    renewingWarp = true;
    notifyListeners();
    try {
      final reg = await const WarpRegistrar().register();
      write('warp.account', reg.account.toJson());
      // Its endpoints: the v4 / v6 addresses Cloudflare offered, on each port (Best Ping picks).
      write('warp.endpoints', reg.endpoints);
    } on WarpException catch (e) {
      throw e.network ? NetworkStateError(e.message) : StateError(e.message);
    } finally {
      renewingWarp = false;
      notifyListeners();
    }
  }

  bool renewingMasque = false;

  /// Registers a fresh WARP account enrolled for MASQUE, like [renewWarpAccount].
  Future<void> renewMasqueAccount() async {
    if (renewingMasque) return;
    renewingMasque = true;
    notifyListeners();
    try {
      final reg = await const MasqueRegistrar().register();
      write('masque.account', reg.account.toJson());
      write('masque.endpoints', reg.endpoints);
    } on MasqueException catch (e) {
      throw e.network ? NetworkStateError(e.message) : StateError(e.message);
    } finally {
      renewingMasque = false;
      notifyListeners();
    }
  }

  /// Checks GitHub for a newer release: through the tunnel when connected (release downloads
  /// may be slow or blocked otherwise). Null when this is the latest.
  Future<AppUpdate?> checkForUpdate() async {
    final info = await VpnChannel.appInfo();
    final client = proxiedClient(isConnected ? LocalProxy.port : null);
    try {
      final update = await UpdateChecker(client)
          .check(installed: info.version, abis: info.abis);
      _autoUpdateChecked = true;
      if (update != null && availableUpdate?.version != update.version) {
        availableUpdate = update;
        updateDismissed = false;
        notifyListeners();
      } else if (update == null && availableUpdate != null) {
        availableUpdate = null;
        notifyListeners();
      }
      return update;
    } on UpdateException catch (e) {
      throw StateError(e.message);
    } finally {
      client.close();
    }
  }

  /// Background startup / post-connect update check. Fails silently on network
  /// errors so it can retry automatically once the VPN tunnel connects.
  Future<void> checkForUpdateSilently() async {
    if (_autoUpdateChecked || _autoUpdateChecking) return;
    _autoUpdateChecking = true;
    try {
      await checkForUpdate();
    } catch (_) {
      // Unreachable before VPN connects; retry once connected.
    } finally {
      _autoUpdateChecking = false;
    }
  }

  void dismissUpdate() {
    if (updateDismissed) return;
    updateDismissed = true;
    notifyListeners();
  }

  void markUpdateDialogShown() {
    updateDialogShown = true;
  }

  /// Fetches remote announcements quietly and surfaces the highest-priority
  /// eligible notice once per launch/revision.
  Future<void> checkAnnouncementsSilently() async {
    if (_announcementsChecked) return;
    _announcementsChecked = true;
    final client = proxiedClient(isConnected ? LocalProxy.port : null);
    try {
      final info = await VpnChannel.appInfo();
      final items = await AnnouncementFetcher(client).fetch();
      final seen = _decodeIntMap(_prefs.getString(_kAnnouncementSeen));
      final ack = _decodeIntMap(_prefs.getString(_kAnnouncementAck));
      final now = DateTime.now();
      final eligible = items
          .where(
            (a) =>
                a.isEligible(
                  os: Platform.operatingSystem,
                  version: info.version,
                  now: now,
                ) &&
                !_shownAnnouncements.contains(a.key) &&
                switch (a.mode) {
                  'once' => seen[a.id] != a.revision,
                  'until_acknowledged' => ack[a.id] != a.revision,
                  _ => true,
                },
          )
          .toList()
        ..sort((a, b) {
          final p = b.priority.compareTo(a.priority);
          return p != 0 ? p : a.id.compareTo(b.id);
        });
      if (eligible.isNotEmpty) {
        activeAnnouncement = eligible.first;
        notifyListeners();
      }
    } catch (_) {
      _announcementsChecked = false;
    } finally {
      client.close();
    }
  }

  void markAnnouncementPresented(Announcement item) {
    _shownAnnouncements.add(item.key);
    if (activeAnnouncement?.key == item.key) {
      activeAnnouncement = null;
    }
    if (item.mode == 'once') {
      final seen = _decodeIntMap(_prefs.getString(_kAnnouncementSeen));
      seen[item.id] = item.revision;
      _prefs.setString(_kAnnouncementSeen, jsonEncode(seen));
    }
  }

  void acknowledgeAnnouncement(Announcement item) {
    markAnnouncementPresented(item);
    if (item.mode == 'until_acknowledged') {
      final ack = _decodeIntMap(_prefs.getString(_kAnnouncementAck));
      ack[item.id] = item.revision;
      _prefs.setString(_kAnnouncementAck, jsonEncode(ack));
    }
    notifyListeners();
  }

  static Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  /// Replaces Xray's geo files with the latest Iran-v2ray-rules release's, through the tunnel
  /// when connected (like [checkForUpdate]). A running connection uses them once it reconnects.
  Future<void> updateGeoAssets() async {
    final client = proxiedClient(isConnected ? LocalProxy.port : null);
    try {
      await VpnChannel.saveGeoAssets(
        await GeoAssetsDownloader(client).download(),
      );
    } on GeoAssetsException catch (e) {
      throw StateError(e.message);
    } on PlatformException catch (e) {
      throw StateError(e.message ?? "Couldn't save the geo assets");
    } finally {
      client.close();
    }
  }

  /// Gets bridges of [transports] from Tor Project (Moat). Goes through the tunnel when
  /// connected, since bridges.torproject.org is often filtered.
  Future<List<String>> fetchTorBridges(List<String> transports) async {
    try {
      return await TorBridgeFetcher(
        proxyPort: isConnected ? LocalProxy.port : null,
      ).fetch(transports);
    } on TorBridgesException catch (e) {
      throw StateError(
        isConnected
            ? e.message
            : '${e.message}. Connect first, then try again.',
      );
    }
  }

  /// Adds [lines] to the custom bridges, skipping ones already there; returns how many were added.
  int installTorBridges(List<String> lines) {
    final current = profile.tor.bridges;
    final added = lines.where((l) => !current.contains(l)).toSet().toList();
    if (added.isNotEmpty) write('tor.bridges', [...current, ...added]);
    return added.length;
  }

  /// Adds scan results to the selected protocol's existing endpoint setting.
  int installScannedIPs(
    List<String> ips, {
    required String protocol,
    required int port,
  }) {
    final path = switch (protocol) {
      'vless' => 'vless.cleanIps',
      'warp' => 'warp.endpoints',
      'masque' => 'masque.endpoints',
      _ => throw ArgumentError.value(protocol, 'protocol'),
    };
    final current = readList(path);
    final values = ips.map((ip) {
      if (protocol == 'vless') return ip;
      return ip.contains(':') ? '[$ip]:$port' : '$ip:$port';
    });
    final added = values
        .where((value) => !current.contains(value))
        .toSet()
        .toList();
    if (added.isNotEmpty) write(path, [...current, ...added]);
    return added.length;
  }

  Future<void> testPing() async {
    if (!isConnected || pinging) return;
    pinging = true;
    notifyListeners();
    try {
      pingMs = await VpnChannel.measureDelay();
    } catch (_) {
      pingMs = -1;
    }
    pinging = false;
    notifyListeners();
  }

  /// Looks up the exit IPs (tunnel when connected, local ISP when disconnected). The latest
  /// call wins: an older lookup still in flight (another mode or network) is dropped.
  int _ipsRequest = 0;

  Future<void> refreshMyIps() async {
    final request = ++_ipsRequest;
    final connected = isConnected;
    loadingIps = true;
    notifyListeners();
    MyIps? result;
    try {
      result = await fetchMyIps(connected: connected);
    } finally {
      if (request == _ipsRequest) {
        if (result != null) myIps = result;
        loadingIps = false;
        notifyListeners();
      }
    }
  }

  /// The exit IPs are being looked up, or are about to be (the connection is changing): the
  /// home page shows … instead of the previous ones.
  bool get waitingForIps => loadingIps || isBusy;

  /// The LAN and local ISP address can change (Wi-Fi switch, hotspot on/off), so it's re-checked often.
  /// [refreshIps] false: don't look up the IPs when the address changed (the first check at
  /// startup, which has its own lookup).
  Future<void> refreshLocalIps({bool refreshIps = true}) async {
    final ip = await lanIPv4();
    if (ip != lanIp) {
      lanIp = ip;
      notifyListeners();
      // Only when really disconnected: while the connection is checking itself after this very
      // network change (connecting), a lookup would run as "disconnected" and replace the
      // tunnel IPs with the local one.
      if (refreshIps && status == VpnStatus.disconnected) {
        unawaited(refreshMyIps()); // Refresh local IP on network change
      }
    }
  }

  // endregion

  // region Cloudflare API access

  /// Runs [action] with the API (routing and fallbacks are [CloudflareClient]'s).
  Future<T> _withApi<T>(
    String token,
    Future<T> Function(CloudflareApi api) action,
  ) async {
    final api = CloudflareApi(token);
    try {
      return await action(api);
    } finally {
      api.close();
    }
  }

  /// [_withApi], with Cloudflare's errors as [StateError]s for the UI.
  Future<T> _cf<T>(
    String token,
    Future<T> Function(CloudflareApi api) action,
  ) async {
    try {
      return await _withApi(token, action);
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    }
  }

  // endregion

  // region deployments

  final _deploying = <String>{};
  final _deployAgain = <String>{};

  /// Why a deployment's last redeploy failed, by [deploymentKey].
  final deployErrors = <String, String>{};

  bool isDeploying(SavedCfAccount a, Deployment d) =>
      _deploying.contains(deploymentKey(a, d));

  /// A newer worker script than [d]'s is bundled.
  static bool updateAvailable(Deployment d) =>
      d.version < CloudflareApi.workerVersion;

  ({SavedCfAccount account, Deployment deployment})? _find(
    String accountId,
    WorkerType type,
  ) {
    final a = cfAccounts.where((a) => a.id == accountId).firstOrNull;
    final d = a?.deployment(type);
    return a == null || d == null ? null : (account: a, deployment: d);
  }

  /// Replaces [d] (by type) in [account] and saves.
  void _putDeployment(SavedCfAccount account, Deployment d) {
    final current = cfAccounts.where((a) => a.id == account.id).firstOrNull;
    if (current == null) return;
    unawaited(
      _saveAccounts([
        for (final a in cfAccounts)
          a.id == account.id ? current.withDeployment(d) : a,
      ]),
    );
  }

  /// Deploys the bundled script with the deployment's current ENV (also the script update).
  /// One at a time per deployment: a change while one runs deploys again after it.
  Future<void> redeploy(SavedCfAccount account, WorkerType type) async {
    final key = '${account.id}/${type.name}';
    if (!_deploying.add(key)) {
      _deployAgain.add(key);
      return;
    }
    deployErrors.remove(key);
    notifyListeners();
    try {
      do {
        _deployAgain.remove(key);
        final e = _find(account.id, type);
        if (e == null) break;
        final d = e.deployment;
        final env = CloudflareApi.encodeEnv(
          uuid: e.account.uuid,
          proxyIps: d.vless.proxyIps,
          fallbackUrl: d.vless.fallbackUrl ?? '',
        );
        final host = await _withApi(
          e.account.token,
          (api) => type == WorkerType.pages
              ? api.deployPages(e.account.id, d.name, env, create: false)
              : api.deployWorker(e.account.id, d.name, env),
        );
        final now = _find(account.id, type);
        if (now != null) {
          _putDeployment(
            now.account,
            now.deployment.copyWith(
              host: host,
              version: CloudflareApi.workerVersion,
              pending: _deployAgain.contains(key),
            ),
          );
        }
      } while (_deployAgain.contains(key));
    } catch (e) {
      _deployAgain.remove(key);
      deployErrors[key] = e is CloudflareException
          ? e.message
          : isNetworkError(e)
          ? "Can't reach Cloudflare."
          : '$e';
    } finally {
      _deploying.remove(key);
      notifyListeners();
    }
  }

  /// Redeploys what's due: changes that didn't deploy, and scripts older than
  /// [CloudflareApi.minWorkerVersion] (e.g. the app installed again after a long while).
  void _redeployDue() {
    for (final e in deployments) {
      final d = e.deployment;
      if (d.pending || d.version < CloudflareApi.minWorkerVersion) {
        unawaited(redeploy(e.account, d.type));
      }
    }
  }

  // endregion

  // region usage

  /// Refreshes the 24-hour Workers request usage for the selected deployment's account.
  Future<void> refreshUsage() async {
    final s = selected, w = worker;
    if (s == null || w == null || loadingUsage) return;
    loadingUsage = true;
    usageError = null;
    notifyListeners();
    try {
      // Pages Functions are reported under the project name, like Workers scripts.
      usage = await _withApi(
        s.account.token,
        (api) => api.workerUsage(w.accountId, w.name),
      );
    } catch (e) {
      usageError = e is CloudflareException
          ? e.message
          : 'Could not load usage';
    } finally {
      loadingUsage = false;
      notifyListeners();
    }
  }

  // endregion

  // region worker

  /// Waits for the selected deployment to come online: a WebSocket handshake, as a VPN client
  /// would start one. New workers.dev / pages.dev hosts take a little while to go live.
  /// Returns false if it's still unreachable (~2 minutes).
  Future<bool> waitForWorkerOnline() async {
    final w = worker;
    if (w == null) return false;
    for (var i = 0; i < 40; i++) {
      try {
        final socket = await WebSocket.connect('wss://${w.host}/')
            .timeout(const Duration(seconds: 10));
        await socket.close();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
    return false;
  }

  ({SavedCfAccount account, Deployment deployment}) _manageable() =>
      selected ??
      (throw StateError('No VPN worker yet. Add a Cloudflare account first.'));

  /// Routes [hostname] to the selected deployment in Cloudflare (replacing its previous one).
  Future<void> setCustomDomain(String hostname) async {
    final s = _manageable();
    final w = worker!;
    if (hostname == w.customDomain) return;
    await _cf(s.account.token, (api) async {
      if (w.customDomain != null) {
        await api.detachCustomDomain(w, w.customDomain!);
      }
      await api.attachCustomDomain(w, hostname);
    });
    _putDeployment(
      s.account,
      s.deployment.copyWith(customDomain: () => hostname),
    );
    _markChangedWhileConnected();
  }

  /// Detaches the selected deployment's custom domain in Cloudflare.
  Future<void> removeCustomDomain() async {
    final s = _manageable();
    final w = worker!;
    final domain = w.customDomain;
    if (domain == null) return;
    await _cf(s.account.token, (api) => api.detachCustomDomain(w, domain));
    _putDeployment(s.account, s.deployment.copyWith(customDomain: () => null));
    _markChangedWhileConnected();
  }

  // endregion

  // region Cloudflare accounts

  Future<void> _saveAccounts(List<SavedCfAccount> accounts) async {
    cfAccounts = accounts;
    _profile = null;
    notifyListeners();
    await _secrets.write(
      key: _kSecretAccounts,
      value: jsonEncode(cfAccounts.map((a) => a.toJson()).toList()),
    );
  }

  /// Checks [token]; returns it cleaned up, its user's email and the accounts it can access.
  Future<({String token, String email, List<CfAccount> accounts})> checkCfToken(
    String token,
  ) async {
    final CloudflareApi api;
    try {
      api = CloudflareApi(token);
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    }
    try {
      final accounts = await api.accounts();
      if (accounts.isEmpty) {
        throw StateError('This token has no account access');
      }
      return (
        token: api.token,
        email: await api.userEmail(),
        accounts: accounts,
      );
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    } finally {
      api.close();
    }
  }

  /// Deploys a fresh [type] worker in [accountId] with [uuid] in its ENV; nothing is saved (see
  /// [addCfAccount]). Through Network failures throw [NetworkStateError].
  Future<Deployment> deployFresh({
    required String token,
    required String accountId,
    required WorkerType type,
    required String uuid,
  }) async {
    final env = CloudflareApi.encodeEnv(
      uuid: uuid,
      proxyIps: const [],
      fallbackUrl: '',
    );
    final api = CloudflareApi(token);
    try {
      final name = await api.freeName(accountId, type);
      final host = type == WorkerType.pages
          ? await api.deployPages(accountId, name, env, create: true)
          : await api.deployWorker(accountId, name, env);
      return Deployment(
        type: type,
        name: name,
        host: host,
        version: CloudflareApi.workerVersion,
      );
    } on CloudflareException catch (e) {
      throw StateError(e.message);
    } catch (e) {
      if (isNetworkError(e)) {
        throw NetworkStateError("Can't reach Cloudflare: $e");
      }
      rethrow;
    } finally {
      api.close();
    }
  }

  /// Saves [account] once its Workers and Pages are both deployed, and selects it unless a usable
  /// deployment already is. Adding an account again replaces it: its earlier workers are deleted
  /// from Cloudflare (best effort).
  Future<void> addCfAccount({
    required String token,
    required String email,
    required CfAccount account,
    required String uuid,
    required List<Deployment> deployments,
  }) async {
    final earlier = cfAccounts.where((a) => a.id == account.id).firstOrNull;
    if (earlier != null) {
      await _deleteDeployments(earlier).catchError((_) {});
    }
    final saved = SavedCfAccount(
      id: account.id,
      name: account.name,
      token: token,
      email: email,
      uuid: uuid,
      deployments: [...deployments]
        ..sort((a, b) => a.type.index.compareTo(b.type.index)),
    );
    final wasUsable = selected != null && selected!.account.id != account.id;
    await _saveAccounts([
      ...cfAccounts.where((a) => a.id != account.id),
      saved,
    ]);
    if (!wasUsable) selectDeployment(saved, saved.deployments.first);
  }

  /// Deletes [deployments] of [accountId] from Cloudflare, custom domains first (see
  /// CloudflareApi.deleteDeployment). The setup wizard uses it for a half-deployed account it
  /// skips.
  Future<void> deleteFresh({
    required String token,
    required String accountId,
    required List<Deployment> deployments,
  }) async {
    final api = CloudflareApi(token);
    try {
      for (final d in deployments) {
        await api.deleteDeployment(
          ActiveWorker(
            accountId: accountId,
            name: d.name,
            type: d.type,
            host: d.host,
            customDomain: d.customDomain,
          ),
        );
      }
    } finally {
      api.close();
    }
  }

  Future<void> _deleteDeployments(SavedCfAccount account) =>
      _cf(account.token, (api) async {
        for (final d in account.deployments) {
          await api.deleteDeployment(
            ActiveWorker(
              accountId: account.id,
              name: d.name,
              type: d.type,
              host: d.host,
              customDomain: d.customDomain,
            ),
          );
        }
      });

  /// Removes the account: its custom domains and workers from Cloudflare, then the account from
  /// this device. With [cleanUp] false (Cloudflare couldn't be reached or refused), only the
  /// latter. Network failures throw [NetworkStateError].
  Future<void> removeCfAccount(
    SavedCfAccount account, {
    bool cleanUp = true,
  }) async {
    if (selected?.account.id == account.id &&
        status != VpnStatus.disconnected) {
      await disconnect();
    }
    if (cleanUp) {
      try {
        await _deleteDeployments(account);
      } on StateError {
        rethrow;
      } catch (e) {
        if (isNetworkError(e)) {
          throw NetworkStateError("Can't reach Cloudflare: $e");
        }
        rethrow;
      }
    }
    await _saveAccounts(cfAccounts.where((a) => a.id != account.id).toList());
  }

  // endregion
}

/// Makes [AppState] available to the widget tree.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Access without subscribing to rebuilds (for callbacks).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
