import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'storage_exception.dart';

/// Contract for storing and retrieving provider API keys exclusively in
/// platform-backed secure storage.
abstract interface class SecureKeyRepository {
  /// Builds a deterministic, opaque storage key reference for [providerId].
  String buildKeyRef(String providerId);

  /// Persists [apiKey] under [keyRef] in secure storage.
  Future<void> saveApiKey({
    required String keyRef,
    required String apiKey,
  });

  /// Reads the API key stored at [keyRef], or returns `null` if absent.
  Future<String?> readApiKey(String keyRef);

  /// Returns `true` when an entry exists in secure storage for [keyRef].
  Future<bool> hasApiKey(String keyRef);

  /// Deletes the API key stored at [keyRef], if present.
  Future<void> deleteApiKey(String keyRef);

  /// Deletes all provider API key entries managed by this repository.
  Future<void> deleteAllApiKeys();
}

/// [SecureKeyRepository] implementation backed by `flutter_secure_storage`.
class FlutterSecureKeyRepository implements SecureKeyRepository {
  /// Creates a [FlutterSecureKeyRepository] backed by [storage].
  ///
  /// When [storage] is omitted, uses [defaultStorage] with encrypted shared
  /// preferences on Android and device-only keychain accessibility on iOS.
  const FlutterSecureKeyRepository({
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? defaultStorage;

  /// Prefix applied to all deterministic provider API key references.
  static const String keyPrefix = 'byok_provider_api_key_';

  /// Default platform-hardened [FlutterSecureStorage] configuration.
  static const FlutterSecureStorage defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static const String _shortMask = '••••';
  static const String _maskSeparator = '•••••';

  final FlutterSecureStorage _storage;

  /// Returns a masked representation of [apiKey] safe for UI display without
  /// ever exposing the full secret.
  ///
  /// - Empty or whitespace-only input returns an empty string.
  /// - Keys with 8 or fewer characters return `'••••'`.
  /// - Keys with 9 to 13 characters reveal 2 leading and 2 trailing characters.
  /// - Keys with 14 or more characters reveal 5 leading and 4 trailing
  ///   characters (for example, `'sk-ab•••••wxyz'`).
  static String maskApiKey(String apiKey) {
    final String trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      return '';
    }

    final List<int> codePoints = trimmed.runes.toList(growable: false);
    final int length = codePoints.length;
    if (length <= 8) {
      return _shortMask;
    }

    final int prefixLength = length >= 14 ? 5 : 2;
    final int suffixLength = length >= 14 ? 4 : 2;

    final String prefix = String.fromCharCodes(
      codePoints.sublist(0, prefixLength),
    );
    final String suffix = String.fromCharCodes(
      codePoints.sublist(length - suffixLength),
    );
    return '$prefix$_maskSeparator$suffix';
  }

  @override
  String buildKeyRef(String providerId) {
    final String normalizedProviderId = providerId.trim();
    if (normalizedProviderId.isEmpty) {
      throw ArgumentError('Provider ID must not be empty.', 'providerId');
    }
    return '$keyPrefix$normalizedProviderId';
  }

  @override
  Future<void> saveApiKey({
    required String keyRef,
    required String apiKey,
  }) async {
    final String normalizedKeyRef = _normalizeKeyRef(keyRef);
    final String normalizedApiKey = _normalizeApiKey(apiKey);

    try {
      await _storage.write(
        key: normalizedKeyRef,
        value: normalizedApiKey,
      );
    } on SecureStorageException {
      rethrow;
    } catch (error, stackTrace) {
      throw SecureStorageException(
        'Failed to save API key to secure storage.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<String?> readApiKey(String keyRef) async {
    final String normalizedKeyRef = _normalizeKeyRef(keyRef);

    try {
      final String? value = await _storage.read(key: normalizedKeyRef);
      if (value == null) {
        return null;
      }
      final String normalizedValue = value.trim();
      return normalizedValue.isEmpty ? null : normalizedValue;
    } on SecureStorageException {
      rethrow;
    } catch (error, stackTrace) {
      throw SecureStorageException(
        'Failed to read API key from secure storage.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<bool> hasApiKey(String keyRef) async {
    final String normalizedKeyRef = _normalizeKeyRef(keyRef);

    try {
      return await _storage.containsKey(key: normalizedKeyRef);
    } on SecureStorageException {
      rethrow;
    } catch (error, stackTrace) {
      throw SecureStorageException(
        'Failed to check API key existence in secure storage.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> deleteApiKey(String keyRef) async {
    final String normalizedKeyRef = _normalizeKeyRef(keyRef);

    try {
      await _storage.delete(key: normalizedKeyRef);
    } on SecureStorageException {
      rethrow;
    } catch (error, stackTrace) {
      throw SecureStorageException(
        'Failed to delete API key from secure storage.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> deleteAllApiKeys() async {
    try {
      final Map<String, String> allEntries = await _storage.readAll();
      final List<String> matchingKeys = allEntries.keys
          .where((String key) => key.startsWith(keyPrefix))
          .toList(growable: false);

      for (final String key in matchingKeys) {
        await _storage.delete(key: key);
      }
    } on SecureStorageException {
      rethrow;
    } catch (error, stackTrace) {
      throw SecureStorageException(
        'Failed to delete stored API keys from secure storage.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  String _normalizeKeyRef(String keyRef) {
    final String normalized = keyRef.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('Key reference must not be empty.', 'keyRef');
    }
    return normalized;
  }

  String _normalizeApiKey(String apiKey) {
    final String normalized = apiKey.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('API key must not be empty.', 'apiKey');
    }
    return normalized;
  }
}

/// Riverpod provider exposing the configured [FlutterSecureStorage] instance.
final Provider<FlutterSecureStorage> flutterSecureStorageProvider =
    Provider<FlutterSecureStorage>(
  (ref) => FlutterSecureKeyRepository.defaultStorage,
);

/// Riverpod provider exposing the [SecureKeyRepository] implementation.
final Provider<SecureKeyRepository> secureKeyRepositoryProvider =
    Provider<SecureKeyRepository>(
  (ref) => FlutterSecureKeyRepository(
    storage: ref.watch(flutterSecureStorageProvider),
  ),
);
