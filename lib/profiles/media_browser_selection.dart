import '../connection/connection.dart';
import 'profile_connection.dart';

/// Resolve the public browsing slot for each machine. The fallback also
/// handles older imported bindings before their selection is backfilled.
Map<String, JellyfinConnection> selectedMediaBrowserConnections(
  String profileId,
  Iterable<ProfileConnection> bindings,
  Map<String, Connection> connections,
) {
  final choices = <String, ProfileConnection>{};
  for (final binding in bindings) {
    final connection = connections[binding.connectionId];
    if (binding.profileId != profileId ||
        connection is! JellyfinConnection ||
        binding.userIdentifier != connection.userId) {
      continue;
    }
    final previous = choices[connection.serverMachineId];
    if (previous == null || _precedes(binding, previous)) {
      choices[connection.serverMachineId] = binding;
    }
  }
  return {for (final entry in choices.entries) entry.key: connections[entry.value.connectionId]! as JellyfinConnection};
}

bool _precedes(ProfileConnection candidate, ProfileConnection other) {
  if (candidate.isSelectedForServer != other.isSelectedForServer) return candidate.isSelectedForServer;
  if (candidate.isDefault != other.isDefault) return candidate.isDefault;
  return candidate.connectionId.compareTo(other.connectionId) < 0;
}
