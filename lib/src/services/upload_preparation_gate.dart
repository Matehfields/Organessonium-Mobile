import 'package:dio/dio.dart';

import 'transfer_concurrency_gate.dart';

class UploadPreparationGate {
  UploadPreparationGate._();

  static final _gate = TransferConcurrencyGate(maxConcurrent: 1);

  static Future<T> run<T>(
    Future<T> Function() operation, {
    CancelToken? cancelToken,
  }) => _gate.run(operation, cancelToken: cancelToken);
}
