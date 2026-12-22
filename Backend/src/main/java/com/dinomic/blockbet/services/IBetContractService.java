package com.dinomic.blockbet.services;

import blockbet.openapi.model.BetContractType;
import com.dinomic.blockbet.daos.BetContract;
import com.dinomic.blockbet.daos.Wallet;

import org.web3j.protocol.core.methods.response.TransactionReceipt;

import java.math.BigInteger;
import java.util.List;

/** Talks to the bet smart contracts (src/main/resources/contracts/**, today simple/BlockBetSimplePool.sol). */
public interface IBetContractService {
    /**
     * The option number the contract uses: 1 = A, 2 = B, ... 5 = E, and 0 = none (no winner yet). It is the
     * position in this enum, so the order MUST stay NONE, A, B, C, D, E.
     */
    enum ChainOption {
        NONE, A, B, C, D, E;

        public static ChainOption fromChain(BigInteger value) {
            return values()[value.intValueExact()];
        }

        public int toChain() {
            return ordinal();
        }
    }

    /** Mirrors {@code enum Status} in BlockBetSimplePool.sol; keep the order identical to the contract. */
    enum ChainStatus {
        OPEN, CLOSED, RESOLVED, REFUNDED;

        public static ChainStatus fromChain(BigInteger value) {
            return values()[value.intValueExact()];
        }
    }

    /** Same as RESOLVE_DEADLINE in the contract: how long after the close time the bookie can still resolve. */
    long RESOLVE_DEADLINE_SECONDS = 7L * 24 * 3600;

    /**
     * The contract new bets of this type are created on. It is deployed first if the compiled code of that type
     * has no deployment yet.
     */
    BetContract currentContract(BetContractType type);

    /** Sends createBet (2 to 5 option names, stake in the token's smallest unit) and waits until it is mined. */
    CreatedBet createBet(Wallet bookie, BetContract contract, List<String> optionNames,
                         BigInteger stake, BigInteger durationSeconds);

    /**
     * Takes the stake in tokens from the wallet: if the wallet has not yet allowed the contract to take that much,
     * first sends approve(contract, max) and waits until it is mined and succeeded, then sends placeBet and waits.
     * The wallet pays the gas of both. Returns the receipt of the placeBet transaction.
     */
    TransactionReceipt placeBet(Wallet bettor, BetContract contract, long chainBetId, ChainOption option, BigInteger stake);

    /**
     * Sends resolve and waits until it is mined. Winners are not paid here, each one claims; only the remainder
     * (or the whole pool when nobody won) goes to the internal account in this transaction.
     */
    ResolvedBet resolve(Wallet bookie, BetContract contract, long chainBetId, ChainOption winner);

    /**
     * Sends refundExpired, signed by the internal account (blockchain.mainAccount), and waits until it is mined.
     * Nobody is paid by it: every bettor then claims their stake back.
     */
    String refundExpired(BetContract contract, long chainBetId);

    /** Sends claim from the wallet (which pays the gas) and waits until it is mined. */
    TransactionReceipt claim(Wallet wallet, BetContract contract, long chainBetId);

    /** What claim would pay this address now: 0 if nothing (not settled, lost, or already claimed). */
    BigInteger claimable(BetContract contract, long chainBetId, String address);

    /** Whether this address has already claimed on this bet. */
    boolean hasClaimed(BetContract contract, long chainBetId, String address);

    /** Address of the internal account, which receives the remainder of a pool / the pool of an unwon bet. */
    String internalAccountAddress();

    ChainBet getBet(BetContract contract, long chainBetId);

    /**
     * @param internalPayout tokens the contract sent to the internal account in this transaction (0 if none)
     * @param payoutEach     what each winner can claim (0 when nobody bet on the winner)
     * @param winners        number of addresses that bet on the winner
     */
    record ResolvedBet(TransactionReceipt receipt, BigInteger internalPayout, BigInteger payoutEach, BigInteger winners) {
    }

    record CreatedBet(long chainBetId, String txHash) {
    }

    /**
     * @param optionNames names of the options, the first one is option A
     * @param counts      counts.get(i) = number of wallets that bet on option i (same order as optionNames)
     * @param payoutEach  what each winner can claim, 0 until resolved
     */
    record ChainBet(String bookie, List<String> optionNames, BigInteger stake, BigInteger closeTime,
                    ChainStatus status, ChainOption winner, List<BigInteger> counts, BigInteger payoutEach) {
    }
}
