package com.dinomic.blockbet.security.wallet;

import jakarta.persistence.AttributeConverter;
import jakarta.persistence.Converter;
import org.springframework.stereotype.Component;

/** Encrypts {@code Wallet.privateKey} on write and decrypts it on read, so the rest of the code never sees ciphertext. */
@Component
@Converter
public class WalletKeyConverter implements AttributeConverter<String, String> {
    private final WalletKeyCipher cipher;

    public WalletKeyConverter(WalletKeyCipher cipher) {
        this.cipher = cipher;
    }

    @Override
    public String convertToDatabaseColumn(String plain) {
        return plain == null ? null : cipher.encrypt(plain);
    }

    @Override
    public String convertToEntityAttribute(String stored) {
        return stored == null ? null : cipher.decrypt(stored);
    }
}
