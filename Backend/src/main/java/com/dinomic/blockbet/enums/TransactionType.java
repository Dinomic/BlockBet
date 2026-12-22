package com.dinomic.blockbet.enums;

public enum TransactionType {
    /** Starter tokens mainAccount sent to a new wallet. */
    FUNDING,
    /** Starter ETH (for gas) mainAccount sent to a new wallet; its AMOUNT is in wei, not in the token. */
    GAS_FUNDING,
    TOKEN_TRANSFER,
    /** The part of a bet's pool paid to the internal account when the bet was resolved. */
    BET_INTERNAL_PAYOUT,
    /** What a winner received from the contract when they claimed their share of a resolved bet. */
    BET_PAYOUT,
    /** The stake a bettor sent to the contract when placing a bet. */
    BET_STAKE,
    /** The stake a bettor took back (claim) from a bet the internal team refunded. */
    BET_REFUND;
}
