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
     * What a new wallet receives from mainAccount. Wallets get no ETH: mainAccount pays the network fee
     * of what they do. {@code tokenAmount} is in whole tokens (1000 = 1000 TTT), not the smallest unit.
     */
    public record FaucetProperties(
        @DefaultValue("100") BigDecimal tokenAmount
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
