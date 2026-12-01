package com.dinomic.blockbet.security.wallet;

import org.apache.commons.lang3.StringUtils;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import software.amazon.awssdk.core.SdkBytes;
import software.amazon.awssdk.services.kms.KmsClient;
import software.amazon.awssdk.services.kms.model.DecryptRequest;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;

/**
 * Encrypts wallet private keys with AES-256-GCM before they reach the database.
 * <p>
 * Stored format: {@code v1:} + base64(12-byte IV + ciphertext + tag). The AES key is loaded once at
 * startup, either decrypted by AWS KMS from {@code wrappedKey}, or taken from {@code localKey} (dev only),
 * so reading a wallet costs no KMS call.
 */
@Component
public class WalletKeyCipher {
    private static final Logger log = LoggerFactory.getLogger(WalletKeyCipher.class);

    static final String PREFIX = "v1:";
    private static final int IV_BYTES = 12;
    private static final int TAG_BITS = 128;

    private final SecretKeySpec key;
    private final SecureRandom random = new SecureRandom();

    public WalletKeyCipher(WalletEncryptionProperties properties) {
        byte[] raw;
        if (StringUtils.isNotBlank(properties.wrappedKey())) {
            raw = unwrapWithKms(properties.wrappedKey().trim());
        } else if (StringUtils.isNotBlank(properties.localKey())) {
            log.warn("Wallet keys are encrypted with a LOCAL key: use blockbet.wallet-encryption.wrapped-key (KMS) outside development");
            raw = Base64.getDecoder().decode(properties.localKey().trim());
        } else {
            throw new IllegalStateException(
                "No wallet encryption key: set blockbet.wallet-encryption.wrapped-key (KMS) or, for development, local-key");
        }
        if (raw.length != 32) {
            throw new IllegalStateException("The wallet encryption key must be 32 bytes, got " + raw.length);
        }
        this.key = new SecretKeySpec(raw, "AES");
        Arrays.fill(raw, (byte) 0);
    }

    private static byte[] unwrapWithKms(String wrappedKeyBase64) {
        try (KmsClient kms = KmsClient.create()) {
            return kms.decrypt(DecryptRequest.builder()
                    .ciphertextBlob(SdkBytes.fromByteArray(Base64.getDecoder().decode(wrappedKeyBase64)))
                    .build())
                .plaintext().asByteArray();
        }
    }

    public String encrypt(String plain) {
        try {
            byte[] iv = new byte[IV_BYTES];
            random.nextBytes(iv);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, key, new GCMParameterSpec(TAG_BITS, iv));
            byte[] encrypted = cipher.doFinal(plain.getBytes(StandardCharsets.UTF_8));

            byte[] out = new byte[IV_BYTES + encrypted.length];
            System.arraycopy(iv, 0, out, 0, IV_BYTES);
            System.arraycopy(encrypted, 0, out, IV_BYTES, encrypted.length);
            return PREFIX + Base64.getEncoder().encodeToString(out);
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException("Could not encrypt the wallet key", e);
        }
    }

    public String decrypt(String stored) {
        if (!stored.startsWith(PREFIX)) {
            throw new IllegalStateException("Unknown wallet key format");
        }
        try {
            byte[] in = Base64.getDecoder().decode(stored.substring(PREFIX.length()));
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BITS, in, 0, IV_BYTES));
            return new String(cipher.doFinal(in, IV_BYTES, in.length - IV_BYTES), StandardCharsets.UTF_8);
        } catch (GeneralSecurityException e) {
            // Wrong key or tampered data. Never put the value in the message.
            throw new IllegalStateException("Could not decrypt the wallet key (wrong encryption key?)", e);
        }
    }
}
