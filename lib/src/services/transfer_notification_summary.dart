import '../models/transfer_task.dart';

class TransferNotificationSummary {
  const TransferNotificationSummary._({
    required this.active,
    required this.progress,
    required this.indeterminate,
  });

  const TransferNotificationSummary.inactive()
    : this._(active: false, progress: 0, indeterminate: false);

  factory TransferNotificationSummary.fromSession(
    Iterable<TransferTask> tasks,
  ) {
    final transfers = tasks
        .where(
          (task) =>
              task.direction == TransferDirection.upload ||
              task.direction == TransferDirection.download,
        )
        .toList(growable: false);
    final ongoing = transfers.where(
      (task) =>
          task.status == TransferStatus.queued ||
          task.status == TransferStatus.active,
    );
    if (transfers.isEmpty || ongoing.isEmpty) {
      return const TransferNotificationSummary.inactive();
    }

    var total = 0.0;
    for (final task in transfers) {
      final terminal =
          task.status == TransferStatus.done ||
          task.status == TransferStatus.error ||
          task.status == TransferStatus.canceled;
      total += terminal ? 1 : task.progress.clamp(0, 1).toDouble();
    }
    return TransferNotificationSummary._(
      active: true,
      progress: (total / transfers.length).clamp(0, 1).toDouble(),
      indeterminate: ongoing.every((task) => task.progress <= 0),
    );
  }

  final bool active;
  final double progress;
  final bool indeterminate;

  int get percent => (progress * 100).round();
}
