import 'dart:io' show Directory, File, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'database_exception.dart';
import 'database_schema.dart';

/// Singleton SQLite database manager backed by `sqflite`.
///
/// Supports injecting a custom [DatabaseFactory] (for example,
/// `databaseFactoryFfi`) and custom `databasePath` (for example,
/// [inMemoryDatabasePath]) for isolated unit testing.
class AppDatabase {
  /// Creates an [AppDatabase] instance.
  ///
  /// Production code should typically use [AppDatabase.instance] or
  /// [appDatabaseProvider].
  AppDatabase({
    DatabaseFactory? databaseFactory,
    String? databasePath,
    bool singleInstance = true,
  })  : _databaseFactory = databaseFactory,
        _databasePath = databasePath,
        _singleInstance = singleInstance;

  /// Convenience factory for isolated unit tests using a custom
  /// [DatabaseFactory] such as `databaseFactoryFfi`.
  factory AppDatabase.forTesting({
    required DatabaseFactory databaseFactory,
    String path = inMemoryDatabasePath,
    bool singleInstance = false,
  }) {
    return AppDatabase(
      databaseFactory: databaseFactory,
      databasePath: path,
      singleInstance: singleInstance,
    );
  }

  /// Shared application-wide database singleton.
  static final AppDatabase instance = AppDatabase();

  final DatabaseFactory? _databaseFactory;
  final String? _databasePath;
  final bool _singleInstance;

  Database? _database;
  Future<Database>? _databaseFuture;
  int _openEpoch = 0;

  /// Returns the open SQLite [Database], lazily initializing it on first use.
  ///
  /// Concurrent calls share the same in-flight initialization [Future] so
  /// `openDatabase` is not invoked redundantly during startup races.
  Future<Database> get database {
    final Database? existing = _database;
    if (existing != null && existing.isOpen) {
      return Future<Database>.value(existing);
    }
    if (existing != null) {
      _database = null;
    }

    final Future<Database>? inFlight = _databaseFuture;
    if (inFlight != null) {
      return inFlight;
    }

    final int epoch = _openEpoch;
    final Future<Database> future = _initDatabase(epoch);
    _databaseFuture = future;
    return future;
  }

  /// Executes [action] atomically inside a SQLite transaction.
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    try {
      final Database db = await database;
      return await db.transaction<T>(action, exclusive: exclusive);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Database transaction failed.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Closes the database connection if it is currently open or opening.
  Future<void> close() async {
    _openEpoch++;
    final Future<Database>? inFlight = _databaseFuture;
    final Database? current = _database;
    _databaseFuture = null;
    _database = null;

    Database? dbToClose = current;
    if (dbToClose == null && inFlight != null) {
      try {
        dbToClose = await inFlight;
      } on AppDatabaseException {
        // Initialization failed; there is no open handle to close.
        return;
      }
    }

    if (dbToClose == null || !dbToClose.isOpen) {
      return;
    }

    try {
      await dbToClose.close();
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to close local database.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Closes and deletes the database file so the next [database] access starts
  /// with a clean schema.
  Future<void> resetDatabase() async {
    await close();

    try {
      final String path = await _resolveDatabasePath();
      if (path == inMemoryDatabasePath) {
        return;
      }

      final DatabaseFactory? customFactory = _databaseFactory;
      if (customFactory != null) {
        await customFactory.deleteDatabase(path);
      } else {
        await deleteDatabase(path);
      }
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to reset local database.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<Database> _initDatabase(int epoch) async {
    try {
      final String path = await _resolveDatabasePath();
      final Database db = await _openDatabaseAtPath(path);
      if (epoch == _openEpoch) {
        _database = db;
      }
      return db;
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to initialize local database.',
        cause: error,
        stackTrace: stackTrace,
      );
    } finally {
      if (epoch == _openEpoch) {
        _databaseFuture = null;
      }
    }
  }

  Future<String> _resolveDatabasePath() async {
    final String? customPath = _databasePath;
    if (customPath != null) {
      return customPath;
    }

    final DatabaseFactory? customFactory = _databaseFactory;
    if (customFactory != null) {
      final String databasesDirectory = await customFactory.getDatabasesPath();
      return p.join(databasesDirectory, DatabaseSchema.databaseName);
    }

    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      final Directory supportDir = await getApplicationSupportDirectory();
      final Directory dbDir = Directory(p.join(supportDir.path, 'databases'));
      if (!await dbDir.exists()) {
        await dbDir.create(recursive: true);
      }
      final String targetPath = p.join(dbDir.path, DatabaseSchema.databaseName);
      await _migrateLegacyDesktopDatabaseIfNeeded(targetPath);
      return targetPath;
    }

    final String databasesDirectory = await getDatabasesPath();
    return p.join(databasesDirectory, DatabaseSchema.databaseName);
  }

  Future<void> _migrateLegacyDesktopDatabaseIfNeeded(String targetPath) async {
    try {
      final File targetFile = File(targetPath);
      if (await targetFile.exists()) {
        return;
      }
      final String legacyDir = await getDatabasesPath();
      final String legacyPath = p.join(legacyDir, DatabaseSchema.databaseName);
      if (p.equals(legacyPath, targetPath)) {
        return;
      }
      final File legacyFile = File(legacyPath);
      if (!await legacyFile.exists()) {
        return;
      }
      await legacyFile.copy(targetPath);
      for (final String suffix in const <String>['-wal', '-shm']) {
        final File sidecar = File('$legacyPath$suffix');
        if (await sidecar.exists()) {
          await sidecar.copy('$targetPath$suffix');
        }
      }
    } catch (_) {
      // Best-effort migration: if copying fails, fall back cleanly to creating
      // a fresh database at the stable desktop application support path.
    }
  }

  Future<Database> _openDatabaseAtPath(String path) async {
    final DatabaseFactory? customFactory = _databaseFactory;
    if (customFactory != null) {
      return customFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: DatabaseSchema.databaseVersion,
          onConfigure: _onConfigure,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
          singleInstance: _singleInstance,
        ),
      );
    }

    return openDatabase(
      path,
      version: DatabaseSchema.databaseVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      singleInstance: _singleInstance,
    );
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    try {
      // `rawQuery` avoids Android API failures where `PRAGMA journal_mode = WAL`
      // returns a row and causes `db.execute` to throw.
      await db.rawQuery('PRAGMA journal_mode = WAL');
    } on Exception {
      // Non-fatal: continue with SQLite's default journal mode where WAL is
      // unsupported (such as specific Android builds or in-memory databases).
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await DatabaseMigrations.onCreate(db, version);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await DatabaseMigrations.migrate(db, oldVersion, newVersion);
  }
}

/// Riverpod provider exposing the shared [AppDatabase] singleton.
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>(
  (ref) => AppDatabase.instance,
);
