import 'dart:async';

import 'package:flutter/material.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../connection/connection.dart';
import '../../connection/connection_registry.dart';
import '../../exceptions/media_server_exceptions.dart';
import '../../focus/card_focus_scope.dart';
import '../../focus/focusable_button.dart';
import '../../focus/focusable_text_field.dart';
import '../../focus/focusable_wrapper.dart';
import '../../i18n/strings.g.dart';
import '../../media/media_browser_dialect.dart';
import '../../mixins/controller_disposer_mixin.dart';
import '../../profiles/active_profile_binder.dart';
import '../../profiles/active_profile_provider.dart';
import '../../profiles/profile.dart';
import '../../profiles/profile_connection.dart';
import '../../services/jellyfin_auth_header.dart';
import '../../services/jellyfin_auth_service.dart';
import '../../services/jellyfin_endpoint_discovery.dart';
import '../../services/jellyfin_lan_discovery_service.dart';
import '../../profiles/profile_connection_registry.dart';
import '../../utils/dialogs.dart';
import '../../theme/mono_tokens.dart';
import '../../theme/settings_presentation.dart';
import '../../utils/app_logger.dart';
import '../../utils/snackbar_helper.dart';
import '../../utils/device_identity.dart';
import '../../utils/platform_detector.dart';
import '../../widgets/focused_scroll_scaffold.dart';
import '../../widgets/loading_indicator_box.dart';
import '../../widgets/quick_connect_code_panel.dart';
import '../profile/profile_switch_screen.dart';
import 'async_form_state_mixin.dart';
import 'connection_persistence.dart';
import 'quick_connect_flow_mixin.dart';
import '../../widgets/press_feedback.dart';

@visibleForTesting
Future<String> resolveJellyfinClientVersion({Future<PackageInfo> Function()? packageInfoLoader}) async {
  const fallbackVersion = '1.0';
  try {
    final packageInfo = await (packageInfoLoader == null ? PackageInfo.fromPlatform() : packageInfoLoader());
    final version = packageInfo.version.trim();
    if (version.isNotEmpty) return version;
    appLogger.w('Package version is empty; using Jellyfin client version $fallbackVersion');
  } catch (error, stackTrace) {
    appLogger.w(
      'Failed to resolve package version; using Jellyfin client version $fallbackVersion',
      error: error,
      stackTrace: stackTrace,
    );
  }
  return fallbackVersion;
}

@visibleForTesting
bool shouldCreateLocalJellyfinProfile({
  required Profile? targetProfile,
  required Profile? activeProfile,
  required bool hasProfiles,
}) {
  return targetProfile == null && activeProfile == null && !hasProfiles;
}

@visibleForTesting
bool shouldPromptForJellyfinProfileSelection({
  required Profile? targetProfile,
  required Profile? activeProfile,
  required bool hasProfiles,
}) {
  return targetProfile == null && activeProfile == null && hasProfiles;
}

/// Three-step form to add a Jellyfin or Emby server:
///   1. Probe URL candidates (`/System/Info/Public`).
///   2. Username + password (`/Users/AuthenticateByName`) or Quick Connect
///      when supported by the selected [dialect].
///   3. Persist via [ConnectionRegistry] and create a [ProfileConnection]
///      row binding the server to [targetProfile] (or the active profile,
///      if not provided). When the target *is* the active profile we also
///      register the client with the manager so libraries refresh
///      immediately; otherwise the binder picks it up on the next switch.
class AddJellyfinScreen extends StatefulWidget {
  /// When set, the new MediaBrowser connection is bound to this profile via a
  /// [ProfileConnection] row. When null, falls back to the currently active
  /// profile (typical for the global Connections screen entry point).
  final Profile? targetProfile;
  final MediaBrowserDialect dialect;
  final JellyfinConnection? knownServer;
  final String? reauthConnectionId;
  final FutureOr<JellyfinConnectionAuthService> Function()? _authServiceFactory;
  final FutureOr<List<DiscoveredJellyfinServer>> Function()? _localDiscoveryFactory;

  const AddJellyfinScreen({
    super.key,
    this.targetProfile,
    this.dialect = MediaBrowserDialect.jellyfin,
    this.knownServer,
    this.reauthConnectionId,
    @visibleForTesting this._authServiceFactory,
    @visibleForTesting this._localDiscoveryFactory,
  });

  @override
  State<AddJellyfinScreen> createState() => _AddJellyfinScreenState();
}

class _AddJellyfinScreenState extends State<AddJellyfinScreen>
    with AsyncFormStateMixin, QuickConnectFlowMixin, ControllerDisposerMixin {
  late final _urlController = createTextEditingController();
  late final _usernameController = createTextEditingController();
  late final _passwordController = createTextEditingController();
  final _urlFocus = FocusNode(debugLabel: 'AddJellyfin:Url');
  final _findServerFocus = FocusNode(debugLabel: 'AddJellyfin:FindServer');
  final _changeServerFocus = FocusNode(debugLabel: 'AddJellyfin:ChangeServer');
  final _usernameFocus = FocusNode(debugLabel: 'AddJellyfin:Username');
  // Owned so the username field can advance focus on Enter; mobile keyboards
  // act on `textInputAction: next` automatically but TV remotes / hardware
  // keyboards need the explicit `onFieldSubmitted` handler below.
  final _passwordFocus = FocusNode(debugLabel: 'AddJellyfin:Password');
  final _signInFocus = FocusNode(debugLabel: 'AddJellyfin:SignIn');
  final _quickConnectFocus = FocusNode(debugLabel: 'AddJellyfin:QuickConnect');
  final _cancelQuickConnectFocus = FocusNode(debugLabel: 'AddJellyfin:CancelQuickConnect');
  final _discoveredServerFocusNodes = <String, FocusNode>{};
  final _formKey = GlobalKey<FormState>();

  JellyfinServerInfo? _serverInfo;
  JellyfinEndpointRaceResult? _serverEndpoint;
  List<DiscoveredJellyfinServer> _localServers = const [];
  bool _isDiscoveringLocalServers = true;
  bool _quickConnectEnabled = false;
  String? _quickConnectAccount;
  int _localDiscoveryAttemptId = 0;

  @override
  void initState() {
    super.initState();
    final known = widget.knownServer;
    if (known != null) {
      _urlController.text = known.baseUrls.join('\n');
      if (widget.reauthConnectionId == known.id) _usernameController.text = known.userName;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_probe());
      });
    }
    unawaited(_discoverLocalServers());
  }

  @override
  void dispose() {
    // Short-circuit any in-flight Quick Connect poll so it doesn't try to
    // setState after the widget is gone.
    endQuickConnectFlow();
    _urlFocus.dispose();
    _findServerFocus.dispose();
    _changeServerFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    _signInFocus.dispose();
    _quickConnectFocus.dispose();
    _cancelQuickConnectFocus.dispose();
    for (final node in _discoveredServerFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _discoverLocalServers() async {
    final attemptId = ++_localDiscoveryAttemptId;
    try {
      List<Connection> existingConnections = const <Connection>[];
      try {
        existingConnections = await context.read<ConnectionRegistry>().list();
      } on ProviderNotFoundException {
        // No ConnectionRegistry in the tree (tests / isolated subtrees).
      }
      final existing = existingConnections
          .whereType<JellyfinConnection>()
          .where((c) => c.dialect == widget.dialect)
          .map(
            (c) => DiscoveredJellyfinServer(
              address: c.baseUrl,
              id: c.serverMachineId,
              name: c.serverName,
              dialect: c.dialect,
            ),
          );

      final factory = widget._localDiscoveryFactory;
      final lanServers = factory != null
          ? await factory()
          : await JellyfinLanDiscoveryService().discover(
              dialect: widget.dialect,
              responseWindow: const Duration(milliseconds: 1300),
            );
      if (!mounted || attemptId != _localDiscoveryAttemptId) return;

      // Deduplicate by machine ID
      final combined = [...existing, ...lanServers];
      final seen = <String>{};
      final servers = JellyfinLanDiscoveryService.sortDiscoveredServers(combined.where((s) => seen.add(s.id)));
      setState(() {
        _localServers = servers;
        _isDiscoveringLocalServers = false;
        _syncDiscoveredServerFocusNodes(servers);
      });
    } catch (e, st) {
      appLogger.w('Add ${widget.dialect.productName} local discovery failed', error: e, stackTrace: st);
      if (!mounted || attemptId != _localDiscoveryAttemptId) return;
      setState(() => _isDiscoveringLocalServers = false);
    }
  }

  void _syncDiscoveredServerFocusNodes(List<DiscoveredJellyfinServer> servers) {
    for (final server in servers) {
      _discoveredServerFocusNodes.putIfAbsent(
        server.id,
        () => FocusNode(debugLabel: 'AddJellyfin:Discovered:${server.id}'),
      );
    }
  }

  void _clearResolvedServer() {
    _serverEndpoint = null;
    _serverInfo = null;
    _quickConnectEnabled = false;
  }

  Future<void> _useDiscoveredServer(DiscoveredJellyfinServer server) async {
    if (busy) return;
    setState(() {
      _urlController.text = server.address;
      _clearResolvedServer();
    });
    await _probe();
  }

  Future<void> _probe() async {
    final input = JellyfinEndpointDiscovery.buildUserInputCandidates(_enteredUrls(), dialect: widget.dialect);
    if (input.probeBaseUrls.isEmpty) {
      setErrorText(t.addServer.enterMediaBrowserUrlError(product: widget.dialect.productName));
      return;
    }
    final autoStartQuickConnect = await runAsync<bool>(
      () async {
        final auth = await _buildAuthService();
        final endpoint = await auth.raceEndpoints(
          input.probeBaseUrls,
          expectedMachineId: widget.knownServer?.serverMachineId,
          baseUrlsToPersist: input.explicitBaseUrls,
          baseUrlValidationGroups: input.validationBaseUrlGroups,
        );
        final serverDialect = endpoint.serverInfo.dialect ?? widget.dialect;
        if (widget.knownServer != null && serverDialect != widget.knownServer!.dialect) {
          throw MediaServerUrlException('Unexpected server dialect', display: t.routes.identityMismatch);
        }
        final qcEnabled = widget.dialect.supportsQuickConnect && serverDialect.supportsQuickConnect
            ? await auth.isQuickConnectEnabled(endpoint.activeBaseUrl)
            : false;
        if (!mounted) return false;
        setState(() {
          _serverEndpoint = endpoint;
          _serverInfo = endpoint.serverInfo;
          _quickConnectEnabled = qcEnabled;
          _urlController.text = endpoint.baseUrls.join('\n');
        });
        // On TV, typing a username/password with a remote is misery — auto-jump
        // to Quick Connect when the server supports it. Mirrors the
        // PlatformDetector.isTV() default in add_plex_account_screen.dart.
        final autoStart = qcEnabled && PlatformDetector.isTV();
        if (!autoStart) requestFocusAfterFrame(_usernameFocus);
        return autoStart;
      },
      errorMapper: (e) =>
          e is MediaServerUrlException ? e.display ?? e.message : t.addServer.couldNotReachServer(error: e.toString()),
    );
    if (mounted && errorText != null) {
      showErrorSnackBar(
        context,
        errorText!,
        actionLabel: t.common.retry,
        onAction: () {
          if (mounted && !busy) unawaited(_probe());
        },
      );
    }
    // Sequenced after the probe's runAsync so busy stays set straight through
    // /QuickConnect/Initiate. Started from inside the probe body, the probe's
    // `finally` cleared busy mid-initiate, re-enabling the form — the focus
    // fallback from the removed tile/button then landed on the URL field and
    // auto-opened the TV keyboard over the Quick Connect panel.
    if (autoStartQuickConnect == true && mounted) await _startQuickConnect();
  }

  Future<void> _signIn() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final info = _serverInfo;
    final endpoint = _serverEndpoint;
    if (info == null || endpoint == null) {
      await _probe();
      return;
    }
    await runAsync<void>(
      () async {
        final auth = await _buildAuthService();
        if (!mounted) return;
        final registry = context.read<ConnectionRegistry?>();
        final username = _usernameController.text;
        final password = _passwordController.text;
        Future<JellyfinConnection> signIn(String deviceId) => auth.authenticateByName(
          baseUrl: endpoint.activeBaseUrl,
          baseUrls: endpoint.baseUrls,
          username: username,
          password: password,
          deviceId: deviceId,
          serverInfo: info,
        );
        final first = await signIn(const Uuid().v4());
        final connection = await _retainKnownDevice(first, registry, auth, signIn);
        if (!mounted) return;
        await _persistAndExit(connection);
      },
      errorMapper: (e) {
        if (e is MediaBrowserSignInConflict) return t.connections.signInAgain;
        if (e is MediaServerAuthException) return e.display ?? e.message;
        appLogger.e('Add ${widget.dialect.productName} failed', error: e);
        return t.addServer.signInFailed(error: e.toString());
      },
    );
    if (mounted && errorText != null) {
      showErrorSnackBar(
        context,
        errorText!,
        actionLabel: t.common.retry,
        onAction: () {
          if (mounted && !busy) unawaited(_signIn());
        },
      );
    }
  }

  Future<void> _startQuickConnect() async {
    final info = _serverInfo;
    final endpoint = _serverEndpoint;
    if (info == null || endpoint == null) return;
    if (!widget.dialect.supportsQuickConnect || !(info.dialect ?? widget.dialect).supportsQuickConnect) return;
    final attemptId = beginQuickConnectAttempt();
    await runAsync<void>(
      () async {
        final auth = await _buildAuthService();
        if (!mounted) return;
        final registry = context.read<ConnectionRegistry?>();
        _quickConnectAccount = null;
        Future<JellyfinConnection> authorize(String deviceId) async {
          if (!isCurrentQuickConnectAttempt(attemptId)) {
            throw StateError('Quick Connect attempt ended');
          }
          final initiation = await auth.initiateQuickConnect(baseUrl: endpoint.activeBaseUrl, deviceId: deviceId);
          if (!isCurrentQuickConnectAttempt(attemptId)) {
            throw StateError('Quick Connect attempt ended');
          }
          showQuickConnectCode(initiation.code);
          requestFocusAfterFrame(_cancelQuickConnectFocus);
          setBusy(false);
          final result = await auth.authenticateByQuickConnect(
            baseUrl: endpoint.activeBaseUrl,
            baseUrls: endpoint.baseUrls,
            secret: initiation.secret,
            deviceId: deviceId,
            serverInfo: info,
            shouldCancel: () => quickConnectAborted(attemptId),
          );
          if (result == null) {
            throw MediaServerAuthException('Quick Connect expired', display: t.auth.quickConnectExpired);
          }
          return result;
        }

        final connection = await authorize(const Uuid().v4());
        if (!isCurrentQuickConnectAttempt(attemptId)) return;
        final resolved = await _retainKnownDevice(connection, registry, auth, (savedDevice) {
          // Jellyfin issues the token when the code is approved. Exchanging
          // the same secret twice would return the first device's token.
          _quickConnectAccount = connection.userName;
          return authorize(savedDevice);
        });
        if (isCurrentQuickConnectAttempt(attemptId)) await _persistAndExit(resolved);
      },
      errorMapper: (e) {
        if (e is MediaBrowserSignInConflict) return t.connections.signInAgain;
        if (e is MediaServerAuthException) return e.display ?? e.message;
        appLogger.e('Jellyfin Quick Connect failed', error: e);
        return t.addServer.quickConnectFailed(error: e.toString());
      },
      shouldApplyState: () => isCurrentQuickConnectAttempt(attemptId),
    );
    // Clear the QC panel after any error so the form re-shows.
    if (isCurrentQuickConnectAttempt(attemptId) && errorText != null && quickConnectCode != null) {
      hideQuickConnectCode();
    }
  }

  Future<({JellyfinConnection connection, JellyfinConnection? replacingSharedDeviceOf})> _retainKnownDevice(
    JellyfinConnection first,
    ConnectionRegistry? registry,
    JellyfinConnectionAuthService auth,
    Future<JellyfinConnection> Function(String deviceId) renew,
  ) async {
    final originalId = widget.reauthConnectionId;
    Connection? saved;
    if (originalId != null && originalId != first.id) {
      final original = await registry?.get(originalId);
      if (original is JellyfinConnection &&
          original.accountScopeId == first.accountScopeId &&
          original.dialect == first.dialect) {
        saved = original;
      }
    }
    saved ??= await registry?.get(first.id);
    if (saved == null) {
      // Early databases used the bare machine id for their first account.
      // Preserve that row (and its profile bindings) when it is this user.
      final legacy = await registry?.get(first.serverMachineId);
      if (legacy is! JellyfinConnection ||
          legacy.dialect != first.dialect ||
          legacy.accountScopeId != first.accountScopeId) {
        return (connection: first, replacingSharedDeviceOf: null);
      }
      saved = legacy;
    }
    if (saved is! JellyfinConnection ||
        saved.dialect != first.dialect ||
        saved.accountScopeId != first.accountScopeId) {
      await auth.closeProvisionalSession(first);
      throw MediaServerAuthException('Conflicting server identity', display: t.routes.identityMismatch);
    }
    final provisional = first.copyWith(id: saved.id);
    if (saved.deviceId == first.deviceId || saved.deviceId.trim().isEmpty) {
      return (connection: provisional, replacingSharedDeviceOf: null);
    }
    // Older installations sent the installation id for every user. Reusing
    // it here could revoke a sibling's token even after proving this user.
    final savedDevice = saved.deviceId;
    final sharedDevice = (await registry!.list()).whereType<JellyfinConnection>().any(
      (other) =>
          other.serverMachineId == first.serverMachineId &&
          other.dialect == first.dialect &&
          other.userId != first.userId &&
          other.deviceId == savedDevice,
    );
    if (sharedDevice) return (connection: provisional, replacingSharedDeviceOf: saved);
    if (saved.accessToken != first.accessToken) await auth.closeProvisionalSession(first);
    final renewed = await renew(saved.deviceId);
    if (renewed.id != first.id || renewed.dialect != first.dialect) {
      await auth.closeProvisionalSession(renewed);
      throw MediaServerAuthException(
        'Authenticated account changed',
        display: t.connections.accountChangedDuringRenewal,
      );
    }
    return (connection: renewed.copyWith(id: saved.id), replacingSharedDeviceOf: null);
  }

  void _focusFirstDiscoveredServerOrFind() {
    if (_localServers.isEmpty) {
      _findServerFocus.requestFocus();
      return;
    }
    _discoveredServerFocusNodes[_localServers.first.id]?.requestFocus();
  }

  void _focusLastDiscoveredServerOrUrl() {
    if (_localServers.isEmpty) {
      _urlFocus.requestFocus();
      return;
    }
    _discoveredServerFocusNodes[_localServers.last.id]?.requestFocus();
  }

  List<String> _enteredUrls() => JellyfinEndpointDiscovery.parseUserEnteredUrls(_urlController.text);

  /// Shared persistence path for both username/password and Quick Connect:
  /// atomically provision the optional first-run profile, connection, and
  /// ownership row, then bind and pop only after durable success.
  Future<void> _persistAndExit(
    ({JellyfinConnection connection, JellyfinConnection? replacingSharedDeviceOf}) signIn,
  ) async {
    if (!mounted) return;
    final connection = signIn.connection;
    final activeProvider = context.read<ActiveProfileProvider>();
    await activeProvider.initialize();
    if (!mounted) return;
    final targetProfile = widget.targetProfile;
    var boundProfile = targetProfile ?? activeProvider.active;
    if (shouldPromptForJellyfinProfileSelection(
      targetProfile: targetProfile,
      activeProfile: activeProvider.active,
      hasProfiles: activeProvider.profiles.isNotEmpty,
    )) {
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push<bool>(MaterialPageRoute(builder: (_) => const ProfileSwitchScreen(requireSelection: true)));
      if (!mounted) return;
      boundProfile = activeProvider.active;
      if (boundProfile == null) {
        setErrorText(t.messages.noProfilesAvailable);
        return;
      }
    }

    Profile? firstRunProfile;
    if (shouldCreateLocalJellyfinProfile(
      targetProfile: targetProfile,
      activeProfile: boundProfile,
      hasProfiles: activeProvider.profiles.isNotEmpty,
    )) {
      final now = DateTime.now();
      firstRunProfile = Profile.local(
        id: 'local-${const Uuid().v4()}',
        displayName: connection.userName.isNotEmpty ? connection.userName : connection.serverName,
        sortOrder: now.millisecondsSinceEpoch,
        createdAt: now,
      );
      boundProfile = firstRunProfile;
    }

    final bindProfile = boundProfile;
    if (bindProfile == null) {
      setErrorText(t.messages.noProfilesAvailable);
      return;
    }

    final joins = context.read<ProfileConnectionRegistry>();
    final previous = await joins.get(bindProfile.id, connection.id);
    if (!mounted) return;
    await persistAndBindConnection(
      context: context,
      connection: connection,
      bindToProfile: ProfileConnection(
        profileId: bindProfile.id,
        connectionId: connection.id,
        userToken: connection.accessToken,
        userIdentifier: connection.userId,
        tokenAcquiredAt: DateTime.now(),
      ),
      firstRunProfile: firstRunProfile,
      replacingSharedDeviceOf: signIn.replacingSharedDeviceOf,
    );

    final boundToActive = bindProfile.id == activeProvider.activeId;
    if (!mounted) return;
    final binder = context.read<ActiveProfileBinder>();
    final binding = await joins.get(bindProfile.id, connection.id);
    if (!mounted) return;
    final addedAnother =
        previous == null || (widget.reauthConnectionId != null && widget.reauthConnectionId != connection.id);
    if (addedAnother && binding != null && !binding.isSelectedForServer && firstRunProfile == null) {
      final switchNow = await showConfirmDialog(
        context,
        title: t.connections.accountAdded,
        message: t.connections.switchAfterSignIn(server: connection.serverName, user: connection.userName),
        confirmText: t.connections.useForBrowsing,
        cancelText: t.connections.keepBrowsingAccount,
      );
      if (switchNow) {
        await binder.selectMediaBrowserAccount(bindProfile.id, connection.id);
      } else if (boundToActive) {
        await binder.rebindIfActive(bindProfile.id);
      }
    } else if (boundToActive) {
      await binder.rebindIfActive(bindProfile.id);
    }

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<JellyfinConnectionAuthService> _buildAuthService() async {
    final authServiceFactory = widget._authServiceFactory;
    if (authServiceFactory != null) return await authServiceFactory();
    final clientVersion = await resolveJellyfinClientVersion();
    final identity = await DeviceIdentityService.resolve();
    return JellyfinConnectionAuthService(
      clientName: jellyfinClientName(identity),
      clientVersion: clientVersion,
      deviceName: jellyfinDeviceName(identity),
      dialect: widget.dialect,
    );
  }

  String get _title {
    if (widget.reauthConnectionId != null) return t.connections.signInAgain;
    if (widget.knownServer != null) return t.connections.anotherUser;
    return t.addServer.addMediaBrowserTitle(product: widget.dialect.productName);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (PlatformDetector.isTV()) return _buildTvScaffold(context, theme);
    return FocusedScrollScaffold(
      title: Text(_title),
      slivers: [
        if (widget.dialect.supportsQuickConnect && quickConnectCode != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: .fromLTRB(24, 24, 24, 24 + MediaQuery.paddingOf(context).bottom),
              child: Center(
                child: QuickConnectCodePanel(
                  code: quickConnectCode!,
                  instructions: _quickConnectAccount == null
                      ? null
                      : t.connections.confirmExistingDevice(user: _quickConnectAccount!),
                  cancelFocusNode: _cancelQuickConnectFocus,
                  onCancel: cancelQuickConnect,
                  errorText: errorText,
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverToBoxAdapter(
              child: Form(
                key: _formKey,
                child: Column(crossAxisAlignment: .stretch, children: _buildBodyChildren(theme)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTvScaffold(BuildContext context, ThemeData theme) {
    final quickConnectVisible = widget.dialect.supportsQuickConnect && quickConnectCode != null;
    return FocusedScrollScaffold(
      title: Text(_title),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(64, 30, 64, 48),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: quickConnectVisible
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: QuickConnectCodePanel(
                          code: quickConnectCode!,
                          instructions: _quickConnectAccount == null
                              ? null
                              : t.connections.confirmExistingDevice(user: _quickConnectAccount!),
                          cancelFocusNode: _cancelQuickConnectFocus,
                          onCancel: cancelQuickConnect,
                          errorText: errorText,
                        ),
                      )
                    : _buildTvForm(context, theme),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTvForm(BuildContext context, ThemeData theme) {
    final resolved = _serverInfo != null;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t.addServer.serverUrls,
                      style: theme.textTheme.titleMedium?.copyWith(fontSize: 21, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    FocusableTextFormField(
                      controller: _urlController,
                      focusNode: _urlFocus,
                      tvTextInputPresentation: TvTextInputPresentation.platform,
                      autofocus: true,
                      tvTextInputAutoOpenBehavior: deferredUrlFieldAutoOpen,
                      keyboardType: TextInputType.url,
                      minLines: 1,
                      maxLines: 2,
                      autocorrect: false,
                      enableSuggestions: false,
                      enabled: !busy,
                      onChanged: (_) {
                        if (_serverInfo == null && _serverEndpoint == null && !_quickConnectEnabled) return;
                        setState(_clearResolvedServer);
                      },
                      onNavigateDown: _serverInfo == null
                          ? _focusFirstDiscoveredServerOrFind
                          : () => _changeServerFocus.requestFocus(),
                      textInputAction: TextInputAction.go,
                      onFieldSubmitted: busy ? null : (_) => _probe(),
                      decoration: InputDecoration(
                        hintText: widget.dialect.exampleBaseUrl,
                        helperText: _serverInfo == null ? t.addServer.serverUrlsHelper : null,
                        prefixIcon: const AppIcon(Symbols.link_rounded, fill: 1),
                      ),
                      validator: (_) => _enteredUrls().isEmpty ? t.addServer.required : null,
                    ),
                    if (!resolved) ...[
                      const SizedBox(height: 22),
                      _buildTvPrimaryAction(
                        focusNode: _findServerFocus,
                        label: t.addServer.findServer,
                        icon: Symbols.travel_explore_rounded,
                        busy: busy,
                        onPressed: _probe,
                        onNavigateUp: _focusLastDiscoveredServerOrUrl,
                      ),
                      const SizedBox(height: 20),
                      ..._buildTvLocalDiscovery(context, theme),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 56),
              Expanded(
                flex: 4,
                child: Container(
                  padding: const EdgeInsets.all(26),
                  decoration: BoxDecoration(
                    color: SettingsPresentation.surface(context),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: SettingsPresentation.outline(context)),
                  ),
                  child: resolved
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildTvResolvedServerHeader(theme),
                            const SizedBox(height: 22),
                            FocusableTextFormField(
                              controller: _usernameController,
                              focusNode: _usernameFocus,
                              autocorrect: false,
                              enableSuggestions: false,
                              enabled: !busy,
                              onNavigateUp: () => _changeServerFocus.requestFocus(),
                              textInputAction: TextInputAction.next,
                              onFieldSubmitted: busy ? null : (_) => _passwordFocus.requestFocus(),
                              decoration: InputDecoration(
                                labelText: t.addServer.username,
                                prefixIcon: const AppIcon(Symbols.person_rounded, fill: 1),
                              ),
                              validator: (v) => v == null || v.trim().isEmpty ? t.addServer.required : null,
                            ),
                            const SizedBox(height: 14),
                            FocusableTextFormField(
                              controller: _passwordController,
                              focusNode: _passwordFocus,
                              obscureText: true,
                              enabled: !busy,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: busy ? null : (_) => _signIn(),
                              decoration: InputDecoration(
                                labelText: t.addServer.password,
                                prefixIcon: const AppIcon(Symbols.lock_rounded, fill: 1),
                              ),
                            ),
                            const SizedBox(height: 18),
                            _buildTvPrimaryAction(
                              focusNode: _signInFocus,
                              label: t.addServer.signIn,
                              icon: Symbols.login_rounded,
                              busy: busy,
                              onPressed: _signIn,
                            ),
                            if (widget.dialect.supportsQuickConnect && _quickConnectEnabled) ...[
                              const SizedBox(height: 14),
                              FocusableButton(
                                focusNode: _quickConnectFocus,
                                useBackgroundFocus: true,
                                onPressed: busy ? null : _startQuickConnect,
                                child: OutlinedButton.icon(
                                  onPressed: busy ? null : _startQuickConnect,
                                  icon: const AppIcon(Symbols.tap_and_play_rounded, fill: 1),
                                  label: Text(t.auth.useQuickConnect),
                                ),
                              ),
                            ],
                            ...buildInlineError(theme),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppIcon(Symbols.dns_rounded, size: 42, fill: 1),
                            const SizedBox(height: 18),
                            Text(
                              widget.dialect.productName,
                              style: theme.textTheme.headlineSmall?.copyWith(fontSize: 28, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              t.addServer.serverUrlsHelper,
                              style: SettingsPresentation.description(context).copyWith(fontSize: 16, height: 1.55),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              '${t.addServer.serverUrls}: ${widget.dialect.exampleBaseUrl}',
                              style: SettingsPresentation.value(context).copyWith(fontSize: 15),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTvPrimaryAction({
    required FocusNode focusNode,
    required String label,
    required IconData icon,
    required bool busy,
    required VoidCallback? onPressed,
    VoidCallback? onNavigateUp,
  }) {
    return FocusableButton(
      focusNode: focusNode,
      useBackgroundFocus: true,
      dimWhenUnfocused: false,
      onNavigateUp: onNavigateUp,
      onPressed: busy ? null : onPressed,
      child: SizedBox(
        height: 62,
        child: FilledButton.icon(
          onPressed: busy ? null : onPressed,
          icon: busy ? const LoadingIndicatorBox() : AppIcon(icon, fill: 1, size: 24),
          label: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  Widget _buildTvResolvedServerHeader(ThemeData theme) {
    return Row(
      children: [
        const AppIcon(Symbols.cloud_done_rounded, fill: 1, size: 30),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _serverInfo!.serverName,
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                '${widget.dialect.productName} ${_serverInfo!.version}',
                style: SettingsPresentation.description(context).copyWith(fontSize: 14),
              ),
            ],
          ),
        ),
        FocusableButton(
          focusNode: _changeServerFocus,
          useBackgroundFocus: true,
          onNavigateUp: () => _urlFocus.requestFocus(),
          onNavigateDown: () => _usernameFocus.requestFocus(),
          onPressed: busy ? null : () => setState(_clearResolvedServer),
          child: TextButton(
            onPressed: busy ? null : () => setState(_clearResolvedServer),
            child: Text(t.addServer.change),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildTvLocalDiscovery(BuildContext context, ThemeData theme) {
    if (_isDiscoveringLocalServers) {
      return [
        Row(
          children: [
            const LoadingIndicatorBox(size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                t.addServer.searchingLocalMediaBrowserServers(product: widget.dialect.productName),
                style: SettingsPresentation.description(context).copyWith(fontSize: 16),
              ),
            ),
          ],
        ),
      ];
    }
    if (_localServers.isEmpty) return const [];
    return [
      Text(
        t.addServer.localMediaBrowserServers(product: widget.dialect.productName),
        style: SettingsPresentation.section(context).copyWith(fontSize: 15),
      ),
      const SizedBox(height: 12),
      for (final (i, server) in _localServers.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        _DiscoveredJellyfinServerTile(
          server: server,
          borderRadius: BorderRadius.circular(16),
          focusNode: _discoveredServerFocusNodes[server.id],
          onNavigateUp: () {
            final index = _localServers.indexOf(server);
            if (index <= 0) {
              _urlFocus.requestFocus();
              return;
            }
            _discoveredServerFocusNodes[_localServers[index - 1].id]?.requestFocus();
          },
          onNavigateDown: () {
            final index = _localServers.indexOf(server);
            if (index < 0 || index == _localServers.length - 1) {
              _findServerFocus.requestFocus();
              return;
            }
            _discoveredServerFocusNodes[_localServers[index + 1].id]?.requestFocus();
          },
          onTap: busy ? null : () => unawaited(_useDiscoveredServer(server)),
        ),
      ],
    ];
  }

  List<Widget> _buildBodyChildren(ThemeData theme) {
    return [
      FocusableTextFormField(
        controller: _urlController,
        focusNode: _urlFocus,
        // Native on every TV: on Apple TV `automatic` would route this
        // wrap-to-4-lines field to the Flutter overlay, but it is logically
        // single-line URL input the system keyboard handles (#1051, #1079).
        tvTextInputPresentation: TvTextInputPresentation.platform,
        autofocus: true,
        tvTextInputAutoOpenBehavior: deferredUrlFieldAutoOpen,
        keyboardType: TextInputType.url,
        minLines: 1,
        maxLines: 4,
        autocorrect: false,
        enableSuggestions: false,
        enabled: !busy,
        onChanged: (_) {
          if (_serverInfo == null && _serverEndpoint == null && !_quickConnectEnabled) return;
          setState(() {
            _clearResolvedServer();
          });
        },
        onNavigateDown: _serverInfo == null
            ? _focusFirstDiscoveredServerOrFind
            : () => _changeServerFocus.requestFocus(),
        textInputAction: TextInputAction.go,
        onFieldSubmitted: busy ? null : (_) => _probe(),
        decoration: InputDecoration(
          labelText: t.addServer.serverUrls,
          // URL example — intentionally not localized.
          hintText: widget.dialect.exampleBaseUrl,
          helperText: _serverInfo == null ? t.addServer.serverUrlsHelper : null,
          prefixIcon: const AppIcon(Symbols.link_rounded, fill: 1),
        ),
        validator: (_) => _enteredUrls().isEmpty ? t.addServer.required : null,
      ),
      if (_serverInfo == null) ...[
        ..._buildLocalDiscoverySection(theme),
        const SizedBox(height: 16),
        FocusableButton(
          focusNode: _findServerFocus,
          useBackgroundFocus: true,
          onNavigateUp: _focusLastDiscoveredServerOrUrl,
          onPressed: busy ? null : _probe,
          child: FilledButton.icon(
            onPressed: busy ? null : _probe,
            icon: busy ? const LoadingIndicatorBox() : const AppIcon(Symbols.travel_explore_rounded, fill: 1),
            label: Text(t.addServer.findServer),
          ),
        ),
      ] else ...[
        const SizedBox(height: 16),
        _buildServerCard(theme),
        const SizedBox(height: 16),
        FocusableTextFormField(
          controller: _usernameController,
          focusNode: _usernameFocus,
          autocorrect: false,
          enableSuggestions: false,
          enabled: !busy,
          onNavigateUp: () => _changeServerFocus.requestFocus(),
          textInputAction: TextInputAction.next,
          onFieldSubmitted: busy ? null : (_) => _passwordFocus.requestFocus(),
          decoration: InputDecoration(
            labelText: t.addServer.username,
            prefixIcon: const AppIcon(Symbols.person_rounded, fill: 1),
          ),
          validator: (v) => v == null || v.trim().isEmpty ? t.addServer.required : null,
        ),
        const SizedBox(height: 12),
        FocusableTextFormField(
          controller: _passwordController,
          focusNode: _passwordFocus,
          obscureText: true,
          enabled: !busy,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: busy ? null : (_) => _signIn(),
          decoration: InputDecoration(
            labelText: t.addServer.password,
            prefixIcon: const AppIcon(Symbols.lock_rounded, fill: 1),
          ),
          // Empty passwords are valid on some MediaBrowser servers, so don't
          // require a value.
        ),
        const SizedBox(height: 16),
        FocusableButton(
          focusNode: _signInFocus,
          useBackgroundFocus: true,
          onPressed: busy ? null : _signIn,
          child: FilledButton.icon(
            onPressed: busy ? null : _signIn,
            icon: busy ? const LoadingIndicatorBox() : const AppIcon(Symbols.login_rounded, fill: 1),
            label: Text(t.addServer.signIn),
          ),
        ),
        if (widget.dialect.supportsQuickConnect && _quickConnectEnabled) ...[
          const SizedBox(height: 12),
          FocusableButton(
            focusNode: _quickConnectFocus,
            useBackgroundFocus: true,
            onPressed: busy ? null : _startQuickConnect,
            child: OutlinedButton.icon(
              onPressed: busy ? null : _startQuickConnect,
              icon: const AppIcon(Symbols.tap_and_play_rounded, fill: 1),
              label: Text(t.auth.useQuickConnect),
            ),
          ),
        ],
      ],
      ...buildInlineError(theme),
    ];
  }

  Widget _buildServerCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(tokens(context).radiusMd),
      ),
      child: Row(
        children: [
          const AppIcon(Symbols.cloud_done_rounded, fill: 1),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(_serverInfo!.serverName, style: theme.textTheme.titleSmall),
                Text(
                  '${widget.dialect.productName} ${_serverInfo!.version}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.7)),
                ),
              ],
            ),
          ),
          FocusableButton(
            focusNode: _changeServerFocus,
            useBackgroundFocus: true,
            onNavigateUp: () => _urlFocus.requestFocus(),
            onNavigateDown: () => _usernameFocus.requestFocus(),
            onPressed: busy
                ? null
                : () => setState(() {
                    _clearResolvedServer();
                  }),
            child: TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      _clearResolvedServer();
                    }),
              child: Text(t.addServer.change),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildLocalDiscoverySection(ThemeData theme) {
    if (_isDiscoveringLocalServers) {
      return [
        const SizedBox(height: 16),
        Row(
          children: [
            const LoadingIndicatorBox(size: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                t.addServer.searchingLocalMediaBrowserServers(product: widget.dialect.productName),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.7)),
              ),
            ),
          ],
        ),
      ];
    }

    if (_localServers.isEmpty) return const [];
    final tokensRef = tokens(context);
    return [
      const SizedBox(height: 16),
      Text(
        t.addServer.localMediaBrowserServers(product: widget.dialect.productName),
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: 8),
      for (final (i, server) in _localServers.indexed) ...[
        if (i > 0) SizedBox(height: tokensRef.groupGap),
        _DiscoveredJellyfinServerTile(
          server: server,
          borderRadius: groupItemRadii(context, i, _localServers.length),
          focusNode: _discoveredServerFocusNodes[server.id],
          onNavigateUp: () {
            final index = _localServers.indexOf(server);
            if (index <= 0) {
              _urlFocus.requestFocus();
              return;
            }
            _discoveredServerFocusNodes[_localServers[index - 1].id]?.requestFocus();
          },
          onNavigateDown: () {
            final index = _localServers.indexOf(server);
            if (index < 0 || index == _localServers.length - 1) {
              _findServerFocus.requestFocus();
              return;
            }
            _discoveredServerFocusNodes[_localServers[index + 1].id]?.requestFocus();
          },
          onTap: busy ? null : () => unawaited(_useDiscoveredServer(server)),
        ),
      ],
      const SizedBox(height: 8),
    ];
  }
}

class _DiscoveredJellyfinServerTile extends StatelessWidget {
  final DiscoveredJellyfinServer server;
  final BorderRadius borderRadius;
  final FocusNode? focusNode;
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateDown;
  final VoidCallback? onTap;

  const _DiscoveredJellyfinServerTile({
    required this.server,
    required this.borderRadius,
    required this.focusNode,
    required this.onNavigateUp,
    required this.onNavigateDown,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FocusableWrapper(
      focusNode: focusNode,
      disableScale: true,
      // Border drawn by CardFocusBorder so it paints over the opaque Material.
      delegateFocusBorder: true,
      descendantsAreFocusable: false,
      onSelect: onTap,
      onNavigateUp: onNavigateUp,
      onNavigateDown: onNavigateDown,
      child: CardFocusBorder(
        borderRadii: borderRadius,
        strokeAlign: BorderSide.strokeAlignInside,
        child: Material(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: borderRadius,
          child: PressFeedbackInkWell(
            onTap: onTap,
            borderRadius: borderRadius,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const AppIcon(Symbols.dns_rounded, fill: 1),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      mainAxisSize: .min,
                      children: [
                        Text(server.name, style: theme.textTheme.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          server.address,
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  const AppIcon(Symbols.chevron_right_rounded, fill: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
