import '../connection/connection_registry.dart';
import 'active_plex_identity.dart';
import 'active_profile_provider.dart';
import 'profile.dart';
import 'profile_connection_registry.dart';

/// The active profile's Plex identity together with the effective token
/// resolved by [resolveActivePlexToken].
class ActivePlexToken {
  const ActivePlexToken({required this.identity, required this.token});

  final ActivePlexIdentity identity;

  /// Effective Plex token for [identity] under the policy documented on
  /// [resolveActivePlexToken].
  final String token;
}

/// Resolve the active profile's effective Plex credential for cloud callers.
/// A virtual Home profile can only use its own parent's switched token,
/// or the owner token when its Home UUID identifies that exact account.
Future<ActivePlexToken?> resolveActivePlexToken({
  required ActiveProfileProvider activeProfile,
  required ConnectionRegistry connections,
  required ProfileConnectionRegistry profileConnections,
}) async {
  await activeProfile.initialize();
  final generation = activeProfile.committedIdentityGeneration;
  final profile = activeProfile.active;
  final identity = await resolveActivePlexIdentity(
    activeProfile: activeProfile,
    connections: connections,
    profileConnections: profileConnections,
  );
  if (identity == null || generation != activeProfile.committedIdentityGeneration) return null;
  if (profile == null) return null;
  final row = await profileConnections.get(profile.id, identity.account.id);
  if (generation != activeProfile.committedIdentityGeneration || activeProfile.activeId != profile.id) return null;

  if (profile.kind == ProfileKind.plexHome) {
    final uuid = profile.plexHomeUserUuid;
    if (identity.account.id != profile.parentConnectionId || uuid == null || uuid.isEmpty) return null;
    final isOwner = profile.plexAdmin && identity.account.id == 'plex.$uuid';
    if (row?.hasToken == true &&
        row!.userIdentifier == uuid &&
        (isOwner || row.userToken != identity.account.accountToken)) {
      return ActivePlexToken(identity: identity, token: row.userToken!);
    }
    if (!isOwner) return null;
  } else {
    if (row == null || row.userIdentifier != (identity.userUuid ?? '')) return null;
    // A local profile can also borrow a specific Home user. An explicit
    // child binding must never silently acquire the account owner's token.
    final ownerBinding = row.userIdentifier.isEmpty || identity.account.id == 'plex.${row.userIdentifier}';
    if (row.hasToken && (ownerBinding || row.userToken != identity.account.accountToken)) {
      return ActivePlexToken(identity: identity, token: row.userToken!);
    }
    if (!ownerBinding) return null;
  }
  return ActivePlexToken(identity: identity, token: identity.account.accountToken);
}
