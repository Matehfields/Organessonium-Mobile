import 'organessonium_file.dart';

enum TransferDirection { upload, download, delete, move, rename }

enum TransferStatus { queued, active, done, error, canceled }

class TransferTask {
  const TransferTask({
    required this.id,
    required this.title,
    required this.direction,
    required this.status,
    required this.progress,
    required this.message,
    required this.createdAt,
    this.sizeBytes = 0,
    this.transferredBytes = 0,
    this.resultFile,
    this.retryAt,
  });

  final String id;
  final String title;
  final TransferDirection direction;
  final TransferStatus status;
  final double progress;
  final String message;
  final DateTime createdAt;
  final int sizeBytes;
  final int transferredBytes;
  final OrganessoniumFile? resultFile;
  final DateTime? retryAt;

  TransferTask copyWith({
    String? title,
    TransferDirection? direction,
    TransferStatus? status,
    double? progress,
    String? message,
    int? sizeBytes,
    int? transferredBytes,
    OrganessoniumFile? resultFile,
    DateTime? retryAt,
    bool clearRetry = false,
  }) {
    return TransferTask(
      id: id,
      title: title ?? this.title,
      direction: direction ?? this.direction,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      message: message ?? this.message,
      createdAt: createdAt,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      resultFile: resultFile ?? this.resultFile,
      retryAt: clearRetry ? null : retryAt ?? this.retryAt,
    );
  }

  static TransferTask create({
    required String id,
    required String title,
    required TransferDirection direction,
    int sizeBytes = 0,
    OrganessoniumFile? resultFile,
  }) {
    return TransferTask(
      id: id,
      title: title,
      direction: direction,
      status: TransferStatus.queued,
      progress: 0,
      message: 'Na fila',
      createdAt: DateTime.now(),
      sizeBytes: sizeBytes,
      resultFile: resultFile,
    );
  }
}
