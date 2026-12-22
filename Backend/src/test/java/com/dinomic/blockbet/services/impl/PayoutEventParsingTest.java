package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.services.IBetContractService.ResolvedBet;
import org.junit.jupiter.api.Test;
import org.web3j.abi.EventEncoder;
import org.web3j.abi.FunctionEncoder;
import org.web3j.abi.TypeReference;
import org.web3j.abi.datatypes.Address;
import org.web3j.abi.datatypes.Event;
import org.web3j.abi.datatypes.generated.Uint256;
import org.web3j.abi.datatypes.generated.Uint8;
import org.web3j.protocol.core.methods.response.Log;
import org.web3j.protocol.core.methods.response.TransactionReceipt;
import org.web3j.utils.Numeric;

import java.math.BigInteger;
import java.util.Arrays;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;

/** The InternalPayout and BetResolved events of BlockBetSimplePool.sol, as BetContractService reads a resolve receipt. */
class PayoutEventParsingTest {
    private static final String CONTRACT = "0x1111111111111111111111111111111111111111";
    private static final String INTERNAL = "0x9999999999999999999999999999999999999999";

    private static final Event BET_RESOLVED = new Event("BetResolved", Arrays.asList(
        new TypeReference<Uint256>(true) {
        },
        new TypeReference<Uint8>() {
        },
        new TypeReference<Uint256>() {
        },
        new TypeReference<Uint256>() {
        }));

    private static final Event INTERNAL_PAYOUT = new Event("InternalPayout", Arrays.asList(
        new TypeReference<Uint256>(true) {
        },
        new TypeReference<Address>(true) {
        },
        new TypeReference<Uint256>() {
        }));

    private static String betIdTopic() {
        return Numeric.toHexStringWithPrefixZeroPadded(BigInteger.ONE, 64);
    }

    private static Log resolvedLog(String contract, int winner, long payoutEach, long winners) {
        Log log = new Log();
        log.setAddress(contract);
        log.setTopics(List.of(EventEncoder.encode(BET_RESOLVED), betIdTopic()));
        log.setData("0x" + FunctionEncoder.encodeConstructor(List.of(new Uint8(winner),
            new Uint256(BigInteger.valueOf(payoutEach)), new Uint256(BigInteger.valueOf(winners)))));
        return log;
    }

    private static Log internalLog(String contract, long amount) {
        Log log = new Log();
        log.setAddress(contract);
        log.setTopics(List.of(EventEncoder.encode(INTERNAL_PAYOUT), betIdTopic(),
            Numeric.toHexStringWithPrefixZeroPadded(Numeric.toBigInt(INTERNAL), 64)));
        log.setData(Numeric.toHexStringWithPrefixZeroPadded(BigInteger.valueOf(amount), 64));
        return log;
    }

    private static TransactionReceipt receipt(Log... logs) {
        TransactionReceipt receipt = new TransactionReceipt();
        receipt.setLogs(List.of(logs));
        return receipt;
    }

    @Test
    void readsWhatEachWinnerCanClaimAndTheRemainder() {
        // 7 bettors x 10 = 70, 3 winners: 23 each, 1 left for the internal account
        ResolvedBet resolved = BetContractService.parseResolved(
            receipt(internalLog(CONTRACT, 1), resolvedLog(CONTRACT, 2, 23, 3)), CONTRACT);

        assertEquals(BigInteger.valueOf(23), resolved.payoutEach());
        assertEquals(BigInteger.valueOf(3), resolved.winners());
        assertEquals(BigInteger.ONE, resolved.internalPayout());
    }

    @Test
    void nobodyWonMeansTheWholePoolGoesToTheInternalAccount() {
        ResolvedBet resolved = BetContractService.parseResolved(
            receipt(internalLog(CONTRACT, 70), resolvedLog(CONTRACT, 1, 0, 0)), CONTRACT);

        assertEquals(BigInteger.ZERO, resolved.payoutEach());
        assertEquals(BigInteger.ZERO, resolved.winners());
        assertEquals(BigInteger.valueOf(70), resolved.internalPayout());
    }

    @Test
    void ignoresEventsOfOtherContracts() {
        String other = "0x2222222222222222222222222222222222222222";
        ResolvedBet resolved = BetContractService.parseResolved(
            receipt(internalLog(other, 5), resolvedLog(other, 1, 9, 1)), CONTRACT);

        assertEquals(BigInteger.ZERO, resolved.payoutEach());
        assertEquals(BigInteger.ZERO, resolved.internalPayout());
    }
}
