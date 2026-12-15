-- EFFECTIVE_GAS_PRICE is in wei. An INT column tops out at about 2.1 gwei, which a public network such as Sepolia
-- or mainnet goes over, so the receipt could not be saved (or a wrong value was stored). BIGINT holds up to
-- about 9.2 billion gwei.
ALTER TABLE TRANSACTION_RECEIPTS ALTER COLUMN EFFECTIVE_GAS_PRICE TYPE BIGINT;
