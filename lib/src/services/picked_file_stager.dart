import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../utils/path_rules.dart';
import 'upload_diagnostics.dart';

class StagedPickedFile {
  StagedPickedFile({required this.file, this.directory});

  final File file;
  final Directory? directory;

  Future<void> dispose() async {
    final ownedDirectory = directory;
    if (ownedDirectory != null && await ownedDirectory.exists()) {
      await ownedDirectory.delete(recursive: true);
    }
  }
}

class PickedFileFailure {
  const PickedFileFailure({required this.displayName, required this.message});

  final String displayName;
  final String message;
}

class PickedFileSource {
  PickedFileSource({
    required this.displayName,
    required this.sizeBytes,
    required this.stageCallback,
  });

  final String displayName;
  final int sizeBytes;
  final Future<StagedPickedFile> Function() stageCallback;

  Future<StagedPickedFile> stage({CancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    final copy = UploadDiagnostics.measure(UploadStage.staging, stageCallback);
    final limit = Duration(seconds: max(120, sizeBytes ~/ (256 * 1024) + 120));
    try {
      return await Future.any<StagedPickedFile>([
        copy,
        if (cancelToken != null)
          cancelToken.whenCancel.then<StagedPickedFile>((error) => throw error),
      ]).timeout(limit);
    } catch (_) {
      // The document provider may finish after its caller has stopped waiting.
      unawaited(
        copy.then<void>((staged) async {
          try {
            await staged.dispose();
          } on FileSystemException {
            // This disposable copy can be removed by normal cache cleanup.
          }
        }, onError: (Object _) {}),
      );
      rethrow;
    }
  }
}

class PickedFileBatch {
  const PickedFileBatch({required this.files, required this.failures});

  final List<PickedFileSource> files;
  final List<PickedFileFailure> failures;
}

class PickedFileStager {
  const PickedFileStager();

  static const MethodChannel _androidPicker = MethodChannel(
    'organessonium/upload_picker',
  );

  static void onSharedFiles(void Function()? handler) {
    if (!Platform.isAndroid) return;
    _androidPicker.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'sharedFilesAvailable') handler();
            },
    );
  }

  Future<PickedFileBatch> takeSharedFiles() async {
    if (!Platform.isAndroid) {
      return const PickedFileBatch(files: [], failures: []);
    }
    return _pickMultipleAndroid(method: 'takeSharedFiles');
  }

  Future<PickedFileBatch> pickMultiple() async {
    if (Platform.isAndroid) {
      return _pickMultipleAndroid();
    }

    final selectedFiles = await openFiles();
    final staged = <PickedFileSource>[];
    final failures = <PickedFileFailure>[];
    for (final selectedFile in selectedFiles) {
      try {
        final sizeBytes = await _knownSize(selectedFile);
        staged.add(
          PickedFileSource(
            displayName: selectedFile.name,
            sizeBytes: sizeBytes,
            stageCallback: () => stage(selectedFile),
          ),
        );
      } catch (error) {
        failures.add(
          PickedFileFailure(
            displayName: selectedFile.name,
            message: error.toString(),
          ),
        );
      }
    }
    return PickedFileBatch(files: staged, failures: failures);
  }

  Future<int> _knownSize(XFile selectedFile) async {
    final directPath = selectedFile.path.trim();
    if (directPath.isEmpty) {
      return 0;
    }
    try {
      final file = File(directPath);
      return await file.exists() ? await file.length() : 0;
    } catch (_) {
      return 0;
    }
  }

  Future<PickedFileBatch> _pickMultipleAndroid({
    String method = 'pickMultiple',
  }) async {
    final response = await _androidPicker.invokeMethod<Object?>(method);
    if (response == null) {
      return const PickedFileBatch(files: [], failures: []);
    }
    if (response is! Map) {
      throw const FormatException(
        'O seletor de arquivos retornou uma resposta inválida.',
      );
    }

    final temporaryDirectory = await getTemporaryDirectory();
    final androidPickerDirectory = Directory(
      p.join(temporaryDirectory.path, 'organessonium_picker'),
    );
    await androidPickerDirectory.create(recursive: true);
    final temporaryRoot = p.normalize(
      await androidPickerDirectory.resolveSymbolicLinks(),
    );
    final staged = <PickedFileSource>[];
    final failures = <PickedFileFailure>[
      ..._readFailures(response['failures']),
    ];
    final rawFiles = response['files'];
    if (rawFiles is List) {
      for (final rawFile in rawFiles) {
        if (rawFile is! Map) {
          failures.add(
            const PickedFileFailure(
              displayName: 'arquivo',
              message: 'O seletor retornou um descritor inválido.',
            ),
          );
          continue;
        }
        final uri = rawFile['uri']?.toString().trim() ?? '';
        final displayName = rawFile['name']?.toString().trim() ?? '';
        final mimeType = rawFile['mimeType']?.toString().trim() ?? '';
        final sizeBytes = _readSize(rawFile['sizeBytes']);
        try {
          if (uri.isEmpty) {
            throw const FormatException('URI do arquivo selecionado ausente.');
          }
          if (displayName.isEmpty) {
            throw const FormatException('Nome do arquivo selecionado ausente.');
          }
          staged.add(
            PickedFileSource(
              displayName: displayName,
              sizeBytes: sizeBytes,
              stageCallback: () => _stageAndroidFile(
                uri: uri,
                displayName: displayName,
                mimeType: mimeType,
                sizeBytes: sizeBytes,
                temporaryRoot: temporaryRoot,
              ),
            ),
          );
        } catch (error) {
          failures.add(
            PickedFileFailure(
              displayName: displayName.isNotEmpty ? displayName : 'arquivo',
              message: error.toString(),
            ),
          );
        }
      }
    }
    return PickedFileBatch(files: staged, failures: failures);
  }

  Future<StagedPickedFile> _stageAndroidFile({
    required String uri,
    required String displayName,
    required String mimeType,
    required int sizeBytes,
    required String temporaryRoot,
  }) async {
    final response = await _androidPicker.invokeMethod<Object?>('stage', {
      'uri': uri,
      'name': displayName,
      'mimeType': mimeType,
      'sizeBytes': sizeBytes,
    });
    if (response is! Map) {
      throw const FormatException(
        'O seletor não retornou o arquivo temporário.',
      );
    }
    final path = response['path']?.toString().trim() ?? '';
    final directoryPath = response['directory']?.toString().trim() ?? '';
    if (path.isEmpty || directoryPath.isEmpty) {
      throw const FormatException('Caminho temporário ausente.');
    }
    try {
      final file = File(path);
      final directory = Directory(directoryPath);
      if (!await file.exists() || !await directory.exists()) {
        throw const FileSystemException('O arquivo temporário não foi criado.');
      }
      await Directory(temporaryRoot).create(recursive: true);
      final canonicalRoot = p.normalize(
        await Directory(temporaryRoot).resolveSymbolicLinks(),
      );
      final canonicalFile = p.normalize(await file.resolveSymbolicLinks());
      final canonicalDirectory = p.normalize(
        await directory.resolveSymbolicLinks(),
      );
      if (!p.isWithin(canonicalRoot, canonicalDirectory) ||
          !p.isWithin(canonicalDirectory, canonicalFile)) {
        throw const FileSystemException(
          'O seletor retornou um caminho temporário inválido.',
        );
      }
      if (await file.length() <= 0) {
        throw const FileSystemException('O arquivo selecionado está vazio.');
      }
      return StagedPickedFile(
        file: File(canonicalFile),
        directory: Directory(canonicalDirectory),
      );
    } catch (_) {
      await _disposeOwnedAndroidDirectory(
        directoryPath,
        temporaryRoot: temporaryRoot,
      );
      rethrow;
    }
  }

  int _readSize(Object? value) {
    if (value is num && value.isFinite && value >= 0) {
      return value.toInt();
    }
    return 0;
  }

  List<PickedFileFailure> _readFailures(Object? value) {
    if (value is! List) {
      return const [];
    }
    return [
      for (final failure in value)
        if (failure is Map)
          PickedFileFailure(
            displayName:
                failure['displayName']?.toString().trim().isNotEmpty == true
                ? failure['displayName'].toString().trim()
                : 'arquivo',
            message: failure['message']?.toString().trim().isNotEmpty == true
                ? failure['message'].toString().trim()
                : 'Não foi possível ler o arquivo selecionado.',
          ),
    ];
  }

  Future<void> _disposeOwnedAndroidDirectory(
    String directoryPath, {
    required String temporaryRoot,
  }) async {
    if (directoryPath.isEmpty) {
      return;
    }
    try {
      final directory = Directory(directoryPath);
      if (!await directory.exists()) {
        return;
      }
      final canonicalDirectory = p.normalize(
        await directory.resolveSymbolicLinks(),
      );
      if (p.isWithin(temporaryRoot, canonicalDirectory)) {
        await directory.delete(recursive: true);
      }
    } catch (_) {
      // The operating system can clean an invalid staging directory.
    }
  }

  Future<StagedPickedFile> stage(XFile selectedFile) async {
    final directPath = selectedFile.path.trim();
    if (directPath.isNotEmpty) {
      try {
        final directFile = File(directPath);
        if (await directFile.exists() && await directFile.length() > 0) {
          return StagedPickedFile(file: directFile);
        }
      } catch (_) {
        // Some desktop selectors return a URI instead of a filesystem path.
      }
    }

    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp(
        'organessonium_picker_',
      );
      final cleanName = PathRules.cleanFileName(selectedFile.name);
      final target = File(p.join(directory.path, cleanName));
      final output = target.openWrite();
      try {
        await for (final chunk in selectedFile.openRead()) {
          output.add(chunk);
        }
      } finally {
        await output.close();
      }

      if (!await target.exists()) {
        throw FileSystemException(
          'Nao foi possivel materializar o arquivo selecionado.',
          target.path,
        );
      }
      if (await target.length() <= 0) {
        throw FileSystemException(
          'O arquivo selecionado esta vazio.',
          target.path,
        );
      }
      return StagedPickedFile(file: target, directory: directory);
    } catch (_) {
      if (directory != null && await directory.exists()) {
        try {
          await directory.delete(recursive: true);
        } catch (_) {
          // The operating system can clean a staging directory left behind.
        }
      }
      rethrow;
    }
  }
}
