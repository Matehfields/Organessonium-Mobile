import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../storage/secure_encryption_key_store.dart';
import 'custom_encryption_key_manager.dart';
import 'encryption_key_resolver.dart';
import 'metadata_codec.dart';

/// Uses the same secure custom master key as file encryption. The wire envelope
/// never contains a password, key ID, recovery file or platform storage data.
MetadataCodec createMetadataCodec({
  required String Function() writeKeyMode,
  CustomEncryptionKeyManager? customKeyManager,
}) {
  final manager =
      customKeyManager ??
      CustomEncryptionKeyManager(keyStore: SecureEncryptionKeyStore());
  SecretKeyData takeKey(Uint8List bytes) {
    try {
      return SecretKeyData(
        Uint8List.fromList(bytes),
        overwriteWhenDestroyed: true,
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  return MetadataCodec(
    writeKeyMode: writeKeyMode,
    masterKeyResolver: (mode) async {
      if (mode == 'standard') {
        return StandardMasterKeyProvider.instance.loadMasterKey();
      }
      return takeKey(await manager.resolveActiveKey());
    },
    historicalKeys: () async* {
      final active = await manager.activeKeyId();
      for (final id in await manager.listKeyIds()) {
        if (id == active) continue;
        try {
          yield takeKey(await manager.resolveKey(id));
        } on EncryptionKeyNotFoundException {
          // The key may have been removed since listing the secure store.
        }
      }
    },
  );
}
