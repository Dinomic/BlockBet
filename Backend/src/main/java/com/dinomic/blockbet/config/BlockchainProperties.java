package com.dinomic.blockbet.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;

import java.math.BigDecimal;

@ConfigurationProperties(prefix = "blockchain")
public record BlockchainProperties(
    NetworkProperties network,
    MainAccountProperties mainAccount,
    TokenProperties token,
    @DefaultValue FaucetProperties faucet
) {
    /**
     * What a new wallet receives from mainAccount. Each wallet pays its own network fees, so the first
     * {@code ethWalletsPerAccount} wallets of an account also get {@code ethAmount} ETH for gas; later wallets get
     * tokens only (stops farming ETH by creating wallets). {@code tokenAmount} is in whole tokens (100 = 100 TTT)
     * and {@code ethAmount} in ETH (0.005), not the smallest unit.
     */
    public record FaucetProperties(
        @DefaultValue("100") BigDecimal tokenAmount,
        @DefaultValue("0.005") BigDecimal ethAmount,
        @DefaultValue("2") int ethWalletsPerAccount
    ) {
    }

    /** The ERC-20 contract used for bets and transfers (already deployed; the backend never deploys it). */
    public record TokenProperties(
        String address
    ) {
    }

    public record NetworkProperties(
        String url,
        Long chainId
    ) {
    }

    public record MainAccountProperties(
        String address,
        String privateKey
    ) {
    }
}
