import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/transfer_task.dart';
import 'package:organessonium/src/services/transfer_notification_summary.dart';

void main() {
  test('is inactive when there is no ongoing transfer', () {
    final summary = TransferNotificationSummary.fromSession([
      _task(status: TransferStatus.done, progress: 1),
    ]);

    expect(summary.active, isFalse);
  });

  test('uses an indeterminate state while transfers are preparing', () {
    final summary = TransferNotificationSummary.fromSession([
      _task(status: TransferStatus.queued, progress: 0),
      _task(status: TransferStatus.active, progress: 0),
    ]);

    expect(summary.active, isTrue);
    expect(summary.indeterminate, isTrue);
    expect(summary.percent, 0);
  });

  test('aggregates progress from simultaneous transfers', () {
    final summary = TransferNotificationSummary.fromSession([
      _task(status: TransferStatus.active, progress: 0.25),
      _task(status: TransferStatus.active, progress: 0.75),
    ]);

    expect(summary.active, isTrue);
    expect(summary.indeterminate, isFalse);
    expect(summary.percent, 50);
  });

  test('keeps completed work in the current session total', () {
    final summary = TransferNotificationSummary.fromSession([
      _task(status: TransferStatus.done, progress: 1),
      _task(status: TransferStatus.active, progress: 0.5),
    ]);

    expect(summary.percent, 75);
  });
}

TransferTask _task({required TransferStatus status, required double progress}) {
  return TransferTask(
    id: '${status.name}-$progress',
    title: 'private-file-name.jpg',
    direction: TransferDirection.upload,
    status: status,
    progress: progress,
    message: 'internal stage details',
    createdAt: DateTime(2026),
  );
}
