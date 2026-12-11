import 'dart:io';

/// A recorder-owned draft and the persistent path used by the sent message.
class VoiceRecordingTarget {
  const VoiceRecordingTarget({
    required this.draftPath,
    required this.persistentPath,
  });

  /// The recorder writes here until [VoiceMessageFiles.completeRecording].
  final String draftPath;

  /// The completed recording is stored here and passed to the transfer engine.
  final String persistentPath;
}

/// Owns outgoing voice recordings below the app's persistent data directory.
///
/// On iOS, `LittleLawEngine.dataDir` is the Application Support directory. This
/// class deliberately does not use the system temporary directory or the app's
/// TTL-cleaned `tmp` directory. It is pure Dart so its filesystem contract can
/// be tested without Flutter plugins.
class VoiceMessageFiles {
  VoiceMessageFiles(String dataDir) : _dataDir = Directory(dataDir).absolute;

  final Directory _dataDir;
  var _serial = 0;

  static const _draftSuffix = '.recording.m4a';

  /// Persistent outgoing voice directory; sent files here have no TTL.
  Directory get persistentDirectory => Directory(
    '${_dataDir.path}${Platform.pathSeparator}voice'
    '${Platform.pathSeparator}outgoing',
  );

  /// Creates a unique recording target inside persistent app storage.
  Future<VoiceRecordingTarget> createRecordingTarget() async {
    final dir = persistentDirectory;
    await dir.create(recursive: true);
    await _deleteAbandonedDrafts(dir);

    while (true) {
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final stem = 'voice_${timestamp}_${_serial++}';
      final persistent = File('${dir.path}${Platform.pathSeparator}$stem.m4a');
      final draft = File(
        '${dir.path}${Platform.pathSeparator}$stem$_draftSuffix',
      );
      final part = File('${persistent.path}.part');
      if (!draft.existsSync() &&
          !persistent.existsSync() &&
          !part.existsSync()) {
        return VoiceRecordingTarget(
          draftPath: draft.path,
          persistentPath: persistent.path,
        );
      }
    }
  }

  /// Finalizes a completed recording and returns the only path safe to send.
  ///
  /// The record plugin normally returns [target.draftPath]. Falling back to the
  /// draft also handles an interruption where `stop()` returns null but the
  /// recorder did finish the file. A different reported path is copied into
  /// app-owned storage before the external recording is removed.
  Future<String> completeRecording(
    VoiceRecordingTarget target,
    String? reportedPath,
  ) async {
    final persistent = File(target.persistentPath);
    if (await _isValidRecording(persistent)) return persistent.path;

    final draft = File(target.draftPath);
    var source = reportedPath == null || reportedPath.isEmpty
        ? draft
        : File(reportedPath);
    if (!await _isValidRecording(source) &&
        !_samePath(source.path, draft.path)) {
      source = draft;
    }
    if (!await _isValidRecording(source)) {
      throw StateError('Voice recording is missing or empty');
    }

    if (_samePath(source.path, draft.path)) {
      // Draft and destination share a directory, so rename is atomic and no
      // sendable metadata can ever point at a half-written recording.
      await source.rename(persistent.path);
    } else {
      await _copyToNewFile(source, persistent);
      try {
        await source.delete();
      } catch (_) {
        // The persistent copy is complete; a plugin-owned leftover is harmless.
      }
    }
    if (!await _isValidRecording(persistent)) {
      throw StateError('Voice recording was not persisted');
    }
    return persistent.path;
  }

  /// Resolves a local outgoing message to an existing persistent recording.
  ///
  /// Existing legacy/tmp files are copied (never moved) so another message that
  /// references the same path cannot be broken. If an old absolute app-container
  /// path is stale after iOS container relocation, the stable generated basename
  /// is looked up in [persistentDirectory]. Returns null when no valid file can
  /// be recovered.
  Future<String?> resolveOutgoingPath(String? storedPath) async {
    if (storedPath == null || storedPath.isEmpty) return null;
    final name = _baseName(storedPath);
    if (name == null) return null;

    final source = File(storedPath);
    if (await _isValidRecording(source)) {
      if (_isPersistent(source.path)) return source.absolute.path;
      return _migrateLegacyFile(source, name);
    }

    final candidate = File(
      '${persistentDirectory.path}${Platform.pathSeparator}$name',
    );
    if (await _isValidRecording(candidate)) return candidate.absolute.path;
    return null;
  }

  /// Deletes a cancelled/failed recording and any incomplete copy.
  void discard(VoiceRecordingTarget target) {
    for (final path in [
      target.draftPath,
      target.persistentPath,
      '${target.persistentPath}.part',
    ]) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {
        // Best effort; never mask the recorder/send error.
      }
    }
  }

  Future<String> _migrateLegacyFile(File source, String name) async {
    final dir = persistentDirectory;
    await dir.create(recursive: true);
    var destination = File('${dir.path}${Platform.pathSeparator}$name');
    if (await _isValidRecording(destination)) {
      if (await _sameContents(source, destination)) return destination.path;
      destination = await _unusedVariant(destination);
    }
    await _copyToNewFile(source, destination);
    return destination.path;
  }

  Future<File> _unusedVariant(File desired) async {
    final path = desired.path;
    final dot = path.lastIndexOf('.');
    final stem = dot > 0 ? path.substring(0, dot) : path;
    final extension = dot > 0 ? path.substring(dot) : '';
    for (var index = 1; index < 10000; index++) {
      final candidate = File('$stem ($index)$extension');
      if (!await candidate.exists()) return candidate;
    }
    throw StateError('No free voice recording filename');
  }

  Future<void> _copyToNewFile(File source, File destination) async {
    await destination.parent.create(recursive: true);
    final part = File('${destination.path}.part');
    try {
      if (await part.exists()) await part.delete();
      if (await destination.exists()) {
        throw StateError('Voice destination already exists');
      }
      await source.copy(part.path);
      if (!await _isValidRecording(part) ||
          await part.length() != await source.length()) {
        throw StateError('Voice recording copy is incomplete');
      }
      await part.rename(destination.path);
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<bool> _isValidRecording(File file) async {
    try {
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _sameContents(File left, File right) async {
    RandomAccessFile? a;
    RandomAccessFile? b;
    try {
      if (await left.length() != await right.length()) return false;
      a = await left.open();
      b = await right.open();
      while (true) {
        final x = await a.read(64 * 1024);
        final y = await b.read(64 * 1024);
        if (x.length != y.length) return false;
        for (var i = 0; i < x.length; i++) {
          if (x[i] != y[i]) return false;
        }
        if (x.isEmpty) return true;
      }
    } catch (_) {
      return false;
    } finally {
      await a?.close();
      await b?.close();
    }
  }

  bool _isPersistent(String path) {
    final filePath = _normalized(File(path).absolute.path);
    var root = _normalized(persistentDirectory.absolute.path);
    if (root.endsWith(Platform.pathSeparator)) {
      root = root.substring(0, root.length - 1);
    }
    return filePath.startsWith('$root${Platform.pathSeparator}');
  }

  bool _samePath(String a, String b) =>
      _normalized(File(a).absolute.path) == _normalized(File(b).absolute.path);

  String _normalized(String path) {
    final normalized = path.replaceAll('/', Platform.pathSeparator);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  String? _baseName(String path) {
    final name = path.replaceAll('\\', '/').split('/').last.trim();
    if (name.isEmpty || name == '.' || name == '..') return null;
    return name;
  }

  Future<void> _deleteAbandonedDrafts(Directory dir) async {
    final cutoff = DateTime.now().subtract(const Duration(hours: 48));
    try {
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = _baseName(entity.path) ?? '';
        if (!name.endsWith(_draftSuffix) && !name.endsWith('.m4a.part')) {
          continue;
        }
        try {
          if ((await entity.lastModified()).isBefore(cutoff)) {
            await entity.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
  }
}
