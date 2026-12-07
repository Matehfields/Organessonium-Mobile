# Gallery backup

The Android gallery backup is opt-in. Media, progress notifications, background,
charging, and boot-related options are disabled by default; `Wi-Fi only` is
enabled by default. The progress-notification switch is directly below
`Choose albums` in the synchronization screen. Existing saved choices remain
in effect.

## Flow

1. `AppPermissionService` requests MediaStore access only after an explicit
   action in the backup screen. The explanation is accepted on first activation
   and its acceptance is persisted, including after disabling backup. Setting
   changes, album selection and manual sync do not repeat that explanation.
   Android permission requests remain conditional on the permissions granted.
2. `MediaScannerService` reads `photo_manager` assets in pages of 100 and uses
   MediaStore IDs for lightweight deduplication.
   `MediaStoreService` excludes albums below Android's `Download/Organessonium/`
   tree, including nested folders, from both the album picker and scanning.
   This applies when all albums or explicit album IDs are selected. Previously
   queued items from that tree are marked `skipped` before upload. Downloaded
   files remain available to the system gallery; the exclusion is local to backup.
3. `BackupQueueRepository` persists discovered items in SQLite.
4. The queue looks up device folders in the local metadata cache and the
   synchronized-root serial. It reads the root history if the device is missing
   from both. Deduplication uses the device-folder serial and cached metadata to
   select entries of the same byte length, then compares SHA-256 against their
   current Discord metadata. It can fetch a published serial directly when it
   is absent locally. The device folder's message history is not scanned before
   uploads.
5. The queue reuses or creates a typed device folder directly below the
   reserved `synchronized` root. Files are uploaded directly under that folder;
   album selection remains local and is not materialized as a remote folder.
6. `BackupQueueService` checks connectivity, Wi-Fi, charging, pause, album, and
   media-type constraints before scanning and processing the queue. The UI
   distinguishes `Aguardando rede` from `Aguardando Wi-Fi`. Foreground pause,
   sign-out and connectivity loss cancel the current run; an interrupted item
   remains queued without consuming a retry.
7. `UploadService` uses the manual upload protocol. Uploads send the original before generating the thumbnail and
   optional 480p preview. New small files can share one physical message while
   keeping independent metadata, encryption and queue records.
   Completed payload posts are archived. An archived folder metadata post is
   unarchived on Discord error 50083 before retrying publication.
8. `BackgroundSyncService` schedules Android WorkManager only when background
   sync is enabled and cancels both periodic and one-off work on pause or
   sign-out. A background run rechecks the active bot and backup settings while
   scanning and processing so it cannot save stale settings after a session
   change. Interrupted queue entries return to `queued` on the next run.
9. When a batch finishes, the foreground or background worker reconciles the
   serials for the device folder and `synchronized` root, including on partial
   background runs. The backup archives the affected metadata posts when the
   queue drains.
10. The resulting remote association is `synchronized` -> device folder ->
   uploaded files. The device folder uses `deviceType` and the persisted device
   name; its `folderId` is the identity used by the synchronized devices view.

## Activity and controls

The overview card shows `Enviando position/total` and the active file name,
without thumbnail, 480p or chunk stages. Queue persistence after each file also
refreshes the sent, pending and failed counters. The cloud icon follows enabled,
paused, scanning, uploading and network states immediately.

The expand action opens a lazy grid with uploads in progress first and all
waiting files below them. The sent, pending and failed counters open the same
card grid with a status filter. Foreground progress updates the corresponding
SQLite item in the display without duplicating its card.
Each card has an icon and name at the top, a large centered progress circle,
percentage and file size, and the current upload stage. Thumbnail generation,
480p video generation, part upload, preview upload and metadata publication
remain visible in this detailed screen. Discord retry deadlines replace that
circle with a yellow clock and remaining seconds. Preparation remains at 0%
without a spinning upload indicator. After source validation, 480p generation
uses the measured Media3 export progress as part of the total upload percentage;
encryption and sending continue on that same non-decreasing scale. Foreground
cards read only the in-memory active collection, without loading the entire
SQLite queue. Background activity queries only records marked uploading.
Stages, progress and retry deadlines update visible cards without rewriting
the queue on every callback. The overview continues to show only the active
file name and aggregate position.

Disabling automatic backup cancels its active requests and scheduled work,
waits for the foreground run to stop, then clears the local queue, counters and
last scan time. Album choices, media options and disclosure acceptance remain.
Reactivation scans again and checks the device-folder metadata to skip files
already uploaded. Pause preserves the queue instead of clearing it.

Sign-out clears the local gallery queue, selected albums, enabled state and
last scan time before a different bot configuration can be used. Acceptance of
the one-time backup explanation remains on the device. The gallery progress
notification is removed when a run stops, on the next startup if it was left
orphaned, and when Android finishes the app task; transfer foreground progress
is also stopped when the task is removed. Android expires stale gallery
progress notifications after five minutes without an update.

See [`device_synchronization.md`](device_synchronization.md) for the shared
synchronized-folder contract.

## Android limitations

WorkManager execution time is controlled by Android and the device vendor.
Progress notifications improve visibility but do not guarantee that a vendor
will keep a long upload alive. The battery and app-settings shortcuts are
therefore optional and shown only inside the advanced backup settings.

The boot receiver cancels the periodic work after reboot when `start on boot`
is disabled. When it is enabled, WorkManager restores its persisted schedule.

Video uploads generate a 200x200 first-frame thumbnail and may generate the
optional 480p derivative through Android Media3 when preview transcoding is
enabled.

## Transporte e recuperação de payloads

A fila utiliza o mesmo UploadService e transporte multi-attachment dos uploads manuais. Chunks cifrados de até 20 MiB compartilham mensagens após o primeiro post unitário, e os metadados publicam `chunkRefs`. Cada mídia possui um checkpoint local estável por pasta de dispositivo e ID do MediaStore; retries conservam fileId, contexto de cifra e chunks confirmados. A checagem de arquivos já enviados continua antes do upload, e os seriais continuam sendo publicados ao concluir o lote da sincronização. Uma prévia 480p incompleta pode ser regenerada sem reenviar o original confirmado. Os IDs técnicos de anexos persistem no checkpoint, sem chaves de conteúdo.
