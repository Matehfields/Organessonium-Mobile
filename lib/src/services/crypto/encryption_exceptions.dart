import '../../models/app_failure.dart';

class EncryptionException implements Exception, LocalizableFailure {
  const EncryptionException(this.message, {this.failure});

  final String message;
  @override
  final AppFailure? failure;

  @override
  String toString() => '$runtimeType: $message';
}

class EncryptionFormatException extends EncryptionException {
  const EncryptionFormatException(super.message, {super.failure});
}

class EncryptionAuthenticationException extends EncryptionException {
  const EncryptionAuthenticationException(super.message, {super.failure});
}

class EncryptionKeyException extends EncryptionException {
  const EncryptionKeyException(super.message, {super.failure});
}

class EncryptionSizeException extends EncryptionException {
  const EncryptionSizeException(super.message);
}

class AuthenticatedContentSizeMismatchException extends EncryptionException {
  const AuthenticatedContentSizeMismatchException({
    required String message,
    required this.recoveredPath,
    required this.expectedBytes,
    required this.actualBytes,
  }) : super(message);

  final String recoveredPath;
  final int expectedBytes;
  final int actualBytes;
}
