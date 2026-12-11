import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/voice_message_files.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('voice_message_files_test_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'finalizes a draft in persistent storage and resolves it after restart',
    () async {
      final files = VoiceMessageFiles(root.path);
      final target = await files.createRecordingTarget();
      final payload = [0, 1, 2, 3, 255];

      expect(target.draftPath, startsWith(files.persistentDirectory.path));
      expect(target.draftPath, endsWith('.recording.m4a'));
      expect(target.persistentPath, endsWith('.m4a'));
      expect(
        target.persistentPath.substring(root.absolute.path.length),
        isNot(
          contains('${Platform.pathSeparator}tmp${Platform.pathSeparator}'),
        ),
      );
      await File(target.draftPath).writeAsBytes(payload, flush: true);

      // A null stop() result is safe when the draft was completed by the plugin.
      final sentPath = await files.completeRecording(target, null);

      expect(sentPath, target.persistentPath);
      expect(await File(target.draftPath).exists(), isFalse);
      expect(await File(sentPath).readAsBytes(), payload);

      final afterRestart = VoiceMessageFiles(root.path);
      expect(
        await afterRestart.resolveOutgoingPath(sentPath),
        File(sentPath).absolute.path,
      );
    },
  );

  test('copies a recorder-reported external path before removing it', () async {
    final files = VoiceMessageFiles(root.path);
    final target = await files.createRecordingTarget();
    final external = File('${root.path}${Platform.pathSeparator}recorder.m4a');
    final payload = List<int>.generate(2048, (index) => index % 251);
    await external.writeAsBytes(payload, flush: true);

    final sentPath = await files.completeRecording(target, external.path);

    expect(sentPath, target.persistentPath);
    expect(await File(sentPath).readAsBytes(), payload);
    expect(await external.exists(), isFalse);
    expect(await File(target.draftPath).exists(), isFalse);
  });

  test(
    'resolves a stable basename when an old app-container path is stale',
    () async {
      final files = VoiceMessageFiles(root.path);
      final target = await files.createRecordingTarget();
      await File(target.draftPath).writeAsString('voice-data', flush: true);
      final sentPath = await files.completeRecording(target, target.draftPath);
      final name = sentPath.replaceAll('\\', '/').split('/').last;
      final stalePath =
          '${root.path}${Platform.pathSeparator}old-container'
          '${Platform.pathSeparator}$name';
      expect(await File(stalePath).exists(), isFalse);

      final afterRestart = VoiceMessageFiles(root.path);
      final resolved = await afterRestart.resolveOutgoingPath(stalePath);

      expect(resolved, File(sentPath).absolute.path);
      expect(await File(resolved!).readAsString(), 'voice-data');
    },
  );

  test(
    'migrates a legacy tmp recording without removing the old source',
    () async {
      final legacy = File(
        '${root.path}${Platform.pathSeparator}tmp'
        '${Platform.pathSeparator}voice_123.m4a',
      );
      await legacy.parent.create(recursive: true);
      await legacy.writeAsString('legacy-voice', flush: true);
      final files = VoiceMessageFiles(root.path);

      final resolved = await files.resolveOutgoingPath(legacy.path);

      expect(resolved, isNotNull);
      expect(resolved, startsWith(files.persistentDirectory.path));
      expect(resolved, isNot(legacy.path));
      expect(await File(resolved!).readAsString(), 'legacy-voice');
      expect(await legacy.readAsString(), 'legacy-voice');
      expect(await files.resolveOutgoingPath(resolved), resolved);
    },
  );

  test('legacy migration never overwrites a different recording', () async {
    final files = VoiceMessageFiles(root.path);
    await files.persistentDirectory.create(recursive: true);
    final existing = File(
      '${files.persistentDirectory.path}${Platform.pathSeparator}voice_123.m4a',
    );
    await existing.writeAsString('existing', flush: true);
    final legacy = File(
      '${root.path}${Platform.pathSeparator}tmp'
      '${Platform.pathSeparator}voice_123.m4a',
    );
    await legacy.parent.create(recursive: true);
    await legacy.writeAsString('different', flush: true);

    final resolved = await files.resolveOutgoingPath(legacy.path);

    expect(resolved, isNotNull);
    expect(resolved, isNot(existing.path));
    expect(await File(resolved!).readAsString(), 'different');
    expect(await existing.readAsString(), 'existing');
  });

  test('stale-draft cleanup never expires a sent recording', () async {
    final files = VoiceMessageFiles(root.path);
    final sentTarget = await files.createRecordingTarget();
    await File(sentTarget.draftPath).writeAsString('sent-voice', flush: true);
    final sentPath = await files.completeRecording(
      sentTarget,
      sentTarget.draftPath,
    );
    final staleTarget = await files.createRecordingTarget();
    await File(staleTarget.draftPath).writeAsString('stale-draft', flush: true);
    final old = DateTime.now().subtract(const Duration(hours: 49));
    await File(sentPath).setLastModified(old);
    await File(staleTarget.draftPath).setLastModified(old);

    await files.createRecordingTarget();

    expect(await File(sentPath).readAsString(), 'sent-voice');
    expect(await File(staleTarget.draftPath).exists(), isFalse);
  });

  test('discard removes drafts and failed copies', () async {
    final files = VoiceMessageFiles(root.path);
    final target = await files.createRecordingTarget();
    await File(target.draftPath).writeAsString('draft');
    await File('${target.persistentPath}.part').writeAsString('partial');

    files.discard(target);

    expect(await File(target.draftPath).exists(), isFalse);
    expect(await File(target.persistentPath).exists(), isFalse);
    expect(await File('${target.persistentPath}.part').exists(), isFalse);
    expect(await files.resolveOutgoingPath(target.persistentPath), isNull);
  });
}
