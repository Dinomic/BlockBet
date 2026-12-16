package com.dinomic.blockbet.daos;

import com.dinomic.blockbet.enums.TransactionType;
import jakarta.persistence.*;

import java.math.BigInteger;

@Entity
@Table(name = "TRANSACTION_RECEIPTS")
public class BBTransactionReceipt {
    @SequenceGenerator(name = "SEQ_TRANSACTION_RECEIPTS", sequenceName = "SEQ_TRANSACTION_RECEIPTS", allocationSize = 1)
    @GeneratedValue(strategy = GenerationType.SEQUENCE, generator = "SEQ_TRANSACTION_RECEIPTS")
    @Column(name = "TRANSACTION_RECEIPT_ID", nullable = false)
    @Id
    private Long transactionReceiptId;

    @Column(name = "TRANSACTION_TYPE", nullable = false)
    @Enumerated(EnumType.STRING)
    private TransactionType transactionType;

    @Column(name = "HASH", nullable = false)
    private String hash;

    @Column(name = "FROM_ADDRESS", nullable = false)
    private String fromAddress;

    @Column(name = "TO_ADDRESS", nullable = false)
    private String toAddress;

    @Column(name = "BLOCK_HASH")
    private String blockHash;

    @Column(name = "BLOCK_NUMBER")
    private Integer blockNumber;

    @Column(name = "GAS_USED")
    private Integer gasUsed;

    @Column(name = "EFFECTIVE_GAS_PRICE")
    /** Wei per gas. A long: a public network's gas price goes over the 2.1 gwei an int holds. */
    private Long effectiveGasPrice;

    /** null = broadcast but not confirmed yet, true = confirmed successful, false = failed. */
    @Column(name = "IS_SUCCESS")
    private Boolean isSuccess;

    @Column(name = "IDEMPOTENCY_KEY")
    private String idempotencyKey;

    /** Amount of the app's token (smallest unit), when the receipt is about a known amount; null otherwise. */
    @Column(name = "AMOUNT", precision = 78, scale = 0)
    private BigInteger amount;

    public BBTransactionReceipt() {

    }

    public BigInteger getAmount() {
        return amount;
    }

    public void setAmount(BigInteger amount) {
        this.amount = amount;
    }

    public String getIdempotencyKey() {
        return idempotencyKey;
    }

    public void setIdempotencyKey(String idempotencyKey) {
        this.idempotencyKey = idempotencyKey;
    }

    /** Marks the transfer failed and frees its idempotency key so the same transfer can be sent again. */
    public void markFailed() {
        this.isSuccess = false;
        this.idempotencyKey = null;
    }

    public Long getTransactionReceiptId() {
        return transactionReceiptId;
    }

    public void setTransactionReceiptId(Long transactionReceiptId) {
        this.transactionReceiptId = transactionReceiptId;
    }

    public TransactionType getTransactionType() {
        return transactionType;
    }

    public void setTransactionType(TransactionType transactionType) {
        this.transactionType = transactionType;
    }

    public String getHash() {
        return hash;
    }

    public void setHash(String hash) {
        this.hash = hash;
    }

    public String getFromAddress() {
        return fromAddress;
    }

    public void setFromAddress(String fromAddress) {
        this.fromAddress = fromAddress;
    }

    public String getToAddress() {
        return toAddress;
    }

    public void setToAddress(String toAddress) {
        this.toAddress = toAddress;
    }

    public String getBlockHash() {
        return blockHash;
    }

    public void setBlockHash(String blockHash) {
        this.blockHash = blockHash;
    }

    public Integer getBlockNumber() {
        return blockNumber;
    }

    public void setBlockNumber(Integer blockNumber) {
        this.blockNumber = blockNumber;
    }

    public Integer getGasUsed() {
        return gasUsed;
    }

    public void setGasUsed(Integer gasUsed) {
        this.gasUsed = gasUsed;
    }

    public Long getEffectiveGasPrice() {
        return effectiveGasPrice;
    }

    public void setEffectiveGasPrice(Long effectiveGasPrice) {
        this.effectiveGasPrice = effectiveGasPrice;
    }

    /** From a node's receipt value; one that does not fit a long is stored as the maximum instead of wrapping. */
    public void setEffectiveGasPrice(BigInteger effectiveGasPrice) {
        this.effectiveGasPrice = effectiveGasPrice == null ? null
            : effectiveGasPrice.bitLength() < 64 ? effectiveGasPrice.longValue() : Long.MAX_VALUE;
    }

    public Boolean getSuccess() {
        return isSuccess;
    }

    public void setSuccess(Boolean success) {
        isSuccess = success;
    }
}
