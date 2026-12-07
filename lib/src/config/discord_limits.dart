/// Discord storage limits used by the whole application.
///
/// Change this single value when the configured Discord server requires a
/// smaller attachment size.
const int discordMaxChunkSizeBytes = 20 * 1024 * 1024;

/// Payload ceilings and conservative client quotas. Route quotas are learned
/// from Discord's response headers rather than hard-coded per endpoint.
abstract final class DiscordLimits {
  static const int attachmentBytes = discordMaxChunkSizeBytes;
  static const int messageRequestBytes = 25 * 1024 * 1024;
  // Reserve room for the encrypted caption, multipart headers and boundaries.
  static const int batchedAttachmentBytes = messageRequestBytes - 64 * 1024;

  static int attachmentsThatFit(Iterable<int> sizes, int maximum) {
    var capacity = batchedAttachmentBytes;
    var count = 0;
    for (final size in sizes) {
      if (count == maximum || size > capacity) break;
      capacity -= size;
      count++;
    }
    return count;
  }

  static const int messageContentCharacters = 2000;
  static const int threadNameCharacters = 100;
  static const int messagesPerPage = 100;
  static const int attachmentsPerMessage = 10;
  static const int maxFilesPerSharedThread = 256;
  static const int dedicatedThreadThresholdBytes = 1024 * 1024 * 1024;

  static const int apiRequestsPerSecond = 50;
  static const int targetRequestsPerSecond = 45;
  static const Duration rateLimitSafety = Duration(milliseconds: 50);
  static const Duration rateLimitFallback = Duration(seconds: 1);
  static const int maxRateLimitRetries = 6;
  static const int maxTransientRetries = 6;
}
