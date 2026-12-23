package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import org.junit.jupiter.api.Test;
import org.web3j.crypto.Credentials;
import org.web3j.crypto.RawTransaction;
import org.web3j.crypto.SignedRawTransaction;
import org.web3j.crypto.TransactionDecoder;
import org.web3j.crypto.transaction.type.Transaction1559;
import org.web3j.crypto.transaction.type.TransactionType;
import org.web3j.utils.Convert;

import java.math.BigInteger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class GasFeesTest {
    private static final BigInteger GAS_LIMIT = BigInteger.valueOf(100_000);

    private static BigInteger gwei(long amount) {
        return Convert.toWei(String.valueOf(amount), Convert.Unit.GWEI).toBigInteger();
    }

    @Test
    void capIsTwiceTheBaseFeePlusTheTip() {
        GasFees.Fees fees = GasFees.compute(gwei(10), gwei(2));

        assertEquals(gwei(2), fees.maxPriorityFeePerGas());
        assertEquals(gwei(22), fees.maxFeePerGas());
    }

    @Test
    void tipIsAtLeastOneGwei() {
        assertEquals(gwei(1), GasFees.compute(gwei(10), BigInteger.ONE).maxPriorityFeePerGas());
        assertEquals(gwei(1), GasFees.compute(gwei(10), null).maxPriorityFeePerGas());
        assertEquals(gwei(21), GasFees.compute(gwei(10), null).maxFeePerGas());
    }

    @Test
    void keepsTheFullCapWhenTheBalanceCoversIt() {
        GasFees.Fees fees = GasFees.compute(gwei(10), gwei(1));
        // 100k gas × 21 gwei = 0.0021 ETH
        GasFees.Fees fitted = GasFees.fitBalance(fees, GAS_LIMIT, Convert.toWei("0.005", Convert.Unit.ETHER).toBigInteger());

        assertSame(fees, fitted);
    }

    @Test
    void lowersTheCapToWhatASmallBalanceCovers() {
        // 2 × 30 + 1 = 61 gwei × 100k gas = 0.0061 ETH, more than the 0.005 ETH a new wallet gets
        GasFees.Fees fees = GasFees.compute(gwei(30), gwei(1));
        GasFees.Fees fitted = GasFees.fitBalance(fees, GAS_LIMIT, Convert.toWei("0.005", Convert.Unit.ETHER).toBigInteger());

        assertEquals(gwei(50), fitted.maxFeePerGas());
        assertEquals(gwei(1), fitted.maxPriorityFeePerGas());
        assertTrue(fitted.maxCost(GAS_LIMIT).compareTo(Convert.toWei("0.005", Convert.Unit.ETHER).toBigInteger()) <= 0);
    }

    @Test
    void refusesWhenTheBalanceCannotCoverTheCurrentBaseFee() {
        // base 30 + tip 1 = 31 gwei × 100k gas = 0.0031 ETH needed now
        GasFees.Fees fees = GasFees.compute(gwei(30), gwei(1));

        BlockBetException e = assertThrows(BlockBetException.class, () -> GasFees.fitBalance(fees, GAS_LIMIT,
            Convert.toWei("0.003", Convert.Unit.ETHER).toBigInteger()));

        assertSame(BlockBetError.INSUFFICIENT_BALANCE, e.getError());
        assertTrue(e.getMessage().contains("at least 0.0031 ETH"), e.getMessage());
        assertTrue(e.getMessage().contains("has 0.003 ETH"), e.getMessage());
    }

    @Test
    void signsAnEip1559TransactionForTheChain() throws Exception {
        Credentials signer = Credentials.create("0x4c0883a69102937d6231471b5dbb6204fe5129617082792ae468d01a3f362318");
        GasFees.Fees fees = GasFees.compute(gwei(10), gwei(2));

        String hex = GasFees.sign(signer, 11155111L, BigInteger.valueOf(3), GAS_LIMIT,
            "0x000000000000000000000000000000000000dead", BigInteger.ZERO, "0x", fees);

        RawTransaction decoded = TransactionDecoder.decode(hex);
        assertEquals(TransactionType.EIP1559, decoded.getType());
        Transaction1559 tx = assertInstanceOf(Transaction1559.class, decoded.getTransaction());
        assertEquals(11155111L, tx.getChainId());
        assertEquals(BigInteger.valueOf(3), tx.getNonce());
        assertEquals(gwei(22), tx.getMaxFeePerGas());
        assertEquals(gwei(2), tx.getMaxPriorityFeePerGas());
        assertEquals(signer.getAddress(), ((SignedRawTransaction) decoded).getFrom());
    }
}
