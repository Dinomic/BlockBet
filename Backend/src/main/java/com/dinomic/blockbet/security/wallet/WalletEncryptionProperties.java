package com.dinomic.blockbet.security.wallet;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Where the 256-bit AES key that encrypts wallet private keys comes from. Exactly one is used:
 * <ul>
 *   <li>{@code wrappedKey}: the key encrypted by AWS KMS (base64 KMS ciphertext). Production.
 *       The backend asks KMS to decrypt it once at startup.</li>
 *   <li>{@code localKey}: the raw key in base64. Local development only.</li>
 * </ul>
 */
@ConfigurationProperties(prefix = "blockbet.wallet-encryption")
public record WalletEncryptionProperties(
    String wrappedKey,
    String localKey
) {
}
