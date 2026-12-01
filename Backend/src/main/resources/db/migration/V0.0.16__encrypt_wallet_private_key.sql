-- PRIVATE_KEY now holds "v1:" + base64(IV + AES-GCM ciphertext) instead of the 66-char hex key.
-- Rows created before this migration (plain hex keys) are not converted: delete or recreate those wallets.
-- The UNIQUE constraint goes: the ciphertext is random, so it could not detect duplicates anyway.
ALTER TABLE WALLETS DROP CONSTRAINT IF EXISTS wallets_private_key_key;
ALTER TABLE WALLETS ALTER COLUMN PRIVATE_KEY TYPE VARCHAR(255);
