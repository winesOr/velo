import 'dart:async';

import 'package:flutter/foundation.dart';
import '../mixins/disposable_change_notifier_mixin.dart';
import '../services/storage_service.dart';

/// Provider for managing hidden library state across the app.
/// This ensures that when a library is hidden/unhidden in one screen,
/// all other screens are automatically updated.
class HiddenLibrariesProvider extends ChangeNotifier with DisposableChangeNotifierMixin {
  final Future<StorageService> _storage;
  // Replacement providers for the same profile may overlap while a write finishes.
  static final Map<String?, Completer<void>> _profileOperations = {};
  final String? profileId;
  Set<String> _hiddenLibraryKeys = {};
  bool _isInitialized = false;
  late final Future<void> _initFuture;

  HiddenLibrariesProvider({StorageService? storageService, this.profileId})
    : _storage = storageService == null ? StorageService.getInstance() : Future.value(storageService) {
    // Start initialization eagerly to reduce race conditions
    _initFuture = refresh();
  }

  /// Ensures the provider is initialized. Call this before accessing hidden
  /// libraries in contexts where you need the actual persisted values.
  Future<void> ensureInitialized() => _initFuture;

  /// Check if the provider has completed initialization
  bool get isInitialized => _isInitialized;

  Set<String> get hiddenLibraryKeys => Set.unmodifiable(_hiddenLibraryKeys);

  Future<void> _withProfileStorage(FutureOr<void> Function(StorageService, String?) operation) async {
    final storage = await _storage;
    final id = profileId ?? storage.getActiveProfileId();
    final scope = id == null ? null : storage.userScopeForProfileId(id);
    final previous = _profileOperations[scope];
    final turn = Completer<void>();
    _profileOperations[scope] = turn;
    try {
      if (previous != null) await previous.future;
      if (isDisposed || (profileId == null && id != storage.getActiveProfileId())) return;
      await operation(storage, id);
    } finally {
      turn.complete();
      if (identical(_profileOperations[scope], turn)) _profileOperations.remove(scope);
    }
  }

  Set<String> _read(StorageService storage, String? id) =>
      id == null ? storage.getHiddenLibraries() : storage.getHiddenLibrariesForProfile(id);

  /// Hide a library by its key
  /// Updates both in-memory state and persistent storage
  Future<void> hideLibrary(String libraryKey, {void Function()? checkCurrent}) =>
      setLibraryHidden(libraryKey, true, checkCurrent: checkCurrent);

  Future<void> unhideLibrary(String libraryKey, {void Function()? checkCurrent}) =>
      setLibraryHidden(libraryKey, false, checkCurrent: checkCurrent);

  Future<void> setLibraryHidden(String libraryKey, bool hidden, {void Function()? checkCurrent}) =>
      _withProfileStorage((storage, id) async {
        checkCurrent?.call();
        final next = _read(storage, id);
        if (hidden ? next.add(libraryKey) : next.remove(libraryKey)) {
          if (id == null) {
            await storage.saveHiddenLibraries(next);
          } else {
            await storage.saveHiddenLibrariesForProfile(id, next);
          }
          if (isDisposed || (profileId == null && id != storage.getActiveProfileId())) return;
          checkCurrent?.call();
        }
        if (!setEquals(next, _hiddenLibraryKeys)) {
          _hiddenLibraryKeys = next;
          safeNotifyListeners();
        }
      });

  /// Check if a specific library is hidden
  @visibleForTesting
  bool isLibraryHidden(String libraryKey) => _hiddenLibraryKeys.contains(libraryKey);

  /// Refresh hidden libraries from storage
  /// Useful if storage was modified outside the provider
  Future<void> refresh() => _withProfileStorage((storage, id) {
    _hiddenLibraryKeys = _read(storage, id);
    _isInitialized = true;
    safeNotifyListeners();
  });
}
