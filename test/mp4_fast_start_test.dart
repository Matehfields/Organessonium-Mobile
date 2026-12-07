import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/mp4_fast_start.dart';
import 'package:organessonium/src/models/persistent_transfer_state.dart';

void main() {
  test(
    'tail moov is relocated, stco/co64 offsets repaired and original bytes preserved',
    () async {
      final dir = await Directory.systemTemp.createTemp('mp4_test_');
      try {
        for (final wide in [false, true]) {
          final ftyp = _box('ftyp', List.filled(8, 0));
          final mdat = _box('mdat', List.generate(128, (i) => i));
          final offsets = ByteData(8 + (wide ? 8 : 4))..setUint32(4, 1);
          if (wide) {
            offsets.setUint64(8, ftyp.length + 8);
          } else {
            offsets.setUint32(8, ftyp.length + 8);
          }
          final moov = _box(
            'moov',
            _box(
              'trak',
              _box(
                'mdia',
                _box(
                  'minf',
                  _box(
                    'stbl',
                    _box(wide ? 'co64' : 'stco', offsets.buffer.asUint8List()),
                  ),
                ),
              ),
            ),
          );
          final original = Uint8List.fromList([...ftyp, ...mdat, ...moov]);
          final file = await File(
            '${dir.path}/$wide.mp4',
          ).writeAsBytes(original);
          final prepared = await Mp4FastStart.prepare(file, temporaryRoot: dir);
          expect(prepared.applied, isTrue);
          final result = await prepared.file.readAsBytes();
          expect(result.length, original.length);
          expect(
            String.fromCharCodes(
              result.sublist(ftyp.length + 4, ftyp.length + 8),
            ),
            'moov',
          );
          expect(result.sublist(ftyp.length + moov.length), mdat);
          final at = ftyp.length + 6 * 8 + 8;
          final updated = wide
              ? ByteData.sublistView(result).getUint64(at)
              : ByteData.sublistView(result).getUint32(at);
          expect(updated, ftyp.length + moov.length + 8);
          expect(await file.readAsBytes(), original);
          final directory = prepared.temporary!;
          await prepared.dispose();
          expect(await directory.exists(), isFalse);
        }
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'unsupported, faststart and cancelled input never replace the original',
    () async {
      final dir = await Directory.systemTemp.createTemp('mp4_test_');
      try {
        final unsupported = await File('${dir.path}/unsupported.mp4')
            .writeAsBytes([
              ..._box('ftyp', [0, 0, 0, 0]),
              ..._box('mdat', [1, 2]),
              ..._box('moov', _box('mvex', [])),
            ]);
        final fallback = await Mp4FastStart.prepare(
          unsupported,
          temporaryRoot: dir,
        );
        expect(fallback.file.path, unsupported.path);
        expect(fallback.applied, isFalse);
        final token = CancelToken()..cancel();
        await expectLater(
          Mp4FastStart.prepare(
            unsupported,
            cancelToken: token,
            temporaryRoot: dir,
          ),
          throwsA(isA<DioException>()),
        );
        expect((await dir.list().toList()).whereType<Directory>(), isEmpty);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'checkpoint records faststart without replacing the original source path',
    () {
      final state = PersistentTransferState.upload(
        transferId: 't',
        sourcePath: '/original.mp4',
        fileName: 'original.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 20,
        targetFolderId: 'root',
      ).copyWith(fastStartApplied: true);
      final restored = PersistentTransferState.fromJson(state.toJson());
      expect(restored.fastStartApplied, isTrue);
      expect(restored.sourcePath, '/original.mp4');
      expect(
        PersistentTransferState.fromJson(
          {...state.toJson()}..remove('fastStartApplied'),
        ).fastStartApplied,
        isFalse,
      );
    },
  );
}

Uint8List _box(String type, List<int> bytes) => Uint8List.fromList([
  ...(ByteData(4)..setUint32(0, bytes.length + 8)).buffer.asUint8List(),
  ...type.codeUnits,
  ...bytes,
]);
