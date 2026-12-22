package com.dinomic.blockbet.services;

import java.math.BigDecimal;
import java.math.BigInteger;

/** The ERC-20 token the app uses for bets and transfers (blockchain.token.address). */
public interface ITokenService {

    /**
     * @param address  lower-case address of the token contract
     * @param symbol   as the contract reports it (for example TTT)
     * @param decimals 1 token = 10^decimals of the smallest unit; every amount in the backend is in the smallest unit
     */
    record TokenInfo(String address, String symbol, int decimals) {
    }

    /**
     * Reads the token's symbol and decimals from the chain once and keeps them.
     * Fails with BLOCKCHAIN_ERROR when the configured address is not an ERC-20 on the connected network.
     */
    TokenInfo info();

    /** balanceOf(address) in the token's smallest unit. */
    BigInteger balanceOf(String address);

    /** For messages: 1500000000000000000 with 18 decimals reads "1.5 TTT". */
    default String toDisplay(BigInteger amount) {
        TokenInfo token = info();
        return toDisplay(amount, token.decimals()) + " " + token.symbol();
    }

    static String toDisplay(BigInteger amount, int decimals) {
        return new BigDecimal(amount).movePointLeft(decimals).stripTrailingZeros().toPlainString();
    }
}
