package com.dinomic.blockbet.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "blockchain")
public record BlockchainProperties(
    NetworkProperties network,
    MainAccountProperties mainAccount,
    TokenProperties token
) {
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
