package at.nestly.notification_gate;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class AuthorizationSecretVault {
    private static final String ALIAS = "duline.notification.authorization.v1";
    private static final int NONCE_BYTES = 12;
    private static final int SECRET_BYTES = 32;
    private static final int TAG_BITS = 128;

    private AuthorizationSecretVault() {}

    static byte[] transform(boolean seal, String id, String scope, byte[] value)
            throws GeneralSecurityException, IOException {
        if (id == null || !id.matches("auth-v1:[0-9a-f]{64}")
                || scope == null || scope.isEmpty() || scope.length() > 2048
                || value == null || value.length != (seal ? SECRET_BYTES : NONCE_BYTES + SECRET_BYTES + TAG_BITS / 8)) {
            throw new GeneralSecurityException("Invalid authorization secret input");
        }

        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        byte[] associatedData = (id + "\n" + scope).getBytes(StandardCharsets.UTF_8);
        SecretKey key = loadKey(seal);
        if (seal) {
            cipher.init(Cipher.ENCRYPT_MODE, key);
            cipher.updateAAD(associatedData);
            byte[] nonce = cipher.getIV();
            if (nonce.length != NONCE_BYTES) {
                throw new GeneralSecurityException("Invalid authorization nonce");
            }
            byte[] ciphertext = cipher.doFinal(value);
            return ByteBuffer.allocate(nonce.length + ciphertext.length).put(nonce).put(ciphertext).array();
        }

        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BITS, value, 0, NONCE_BYTES));
        cipher.updateAAD(associatedData);
        return cipher.doFinal(value, NONCE_BYTES, value.length - NONCE_BYTES);
    }

    private static synchronized SecretKey loadKey(boolean create)
            throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (store.containsAlias(ALIAS)) {
            return (SecretKey) store.getKey(ALIAS, null);
        }
        if (!create) {
            throw new GeneralSecurityException("Authorization key unavailable");
        }
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return generator.generateKey();
    }
}
