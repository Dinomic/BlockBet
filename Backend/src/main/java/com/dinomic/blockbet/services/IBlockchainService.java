package com.dinomic.blockbet.services;

import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.Wallet;
import jakarta.validation.constraints.NotNull;

import java.math.BigInteger;
import java.util.List;
import java.util.Map;

public interface IBlockchainService {

    Wallet createWallet(Account account) throws Exception;

    /**
     * What a new wallet received.
     *
     * @param tokens       the starter tokens arrived
     * @param gasRequested the wallet was due starter ETH
     * @param gas          the starter ETH arrived
     */
    record FundingResult(boolean tokens, boolean gasRequested, boolean gas) {
        public boolean complete() {
            return tokens && (gas || !gasRequested);
        }
    }

    /**
     * Gives a new wallet its starter tokens from mainAccount and, when {@code withGas}, starter ETH to pay its own
     * network fees. Waits until they are mined. Never throws: a failure is logged and shows in the result, so the
     * caller can keep the (already saved) wallet.
     */
    FundingResult fundNewWallet(String address, boolean withGas);

    Map<String, BigInteger> getWalletBalances(@NotNull List<String> walletAddresses);

    /** ETH balance in wei (what the wallet can spend on network fees). */
    BigInteger getWalletBalance(@NotNull String walletAddress);

    /**
     * Moves tokens out of a wallet and returns the transaction hash. The wallet signs and pays the fee with its own
     * ETH (INSUFFICIENT_BALANCE when it has too little). A durable record is written before the broadcast;
     * {@code idempotencyKey} is stored with it.
     */
    String transferToken(Wallet fromWallet, @NotNull String toAddress, BigInteger amount, @NotNull String idempotencyKey);

    /** Whether the node knows this transaction (pending or mined). */
    boolean transactionExists(@NotNull String txHash);
}
