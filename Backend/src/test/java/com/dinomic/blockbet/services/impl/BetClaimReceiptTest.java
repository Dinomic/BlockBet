package com.dinomic.blockbet.services.impl;

import blockbet.openapi.model.BetOption;
import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.BBTransactionReceipt;
import com.dinomic.blockbet.daos.Bet;
import com.dinomic.blockbet.daos.BetContract;
import com.dinomic.blockbet.daos.BetParticipant;
import com.dinomic.blockbet.daos.Wallet;
import com.dinomic.blockbet.enums.BettingAction;
import com.dinomic.blockbet.enums.TransactionType;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IAccountRepo;
import com.dinomic.blockbet.repositories.IBBTransactionReceiptRepo;
import com.dinomic.blockbet.repositories.IBetParticipantRepo;
import com.dinomic.blockbet.services.IBetContractService;
import com.dinomic.blockbet.services.IBetContractService.ChainBet;
import com.dinomic.blockbet.services.IBetContractService.ChainOption;
import com.dinomic.blockbet.services.IBetContractService.ChainStatus;
import com.dinomic.blockbet.services.IBetService;
import com.dinomic.blockbet.services.IBettingLogService;
import org.junit.jupiter.api.Test;
import org.web3j.protocol.core.methods.response.TransactionReceipt;

import java.math.BigInteger;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Claiming sends claim from the wallet that bet and records what the contract paid: BET_PAYOUT for winnings,
 * BET_REFUND for a stake taken back from a refunded bet. Nothing is sent when there is nothing to claim.
 */
class BetClaimReceiptTest {
    private static final String WALLET = "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    private static final String CONTRACT = "0x1111111111111111111111111111111111111111";
    private static final BigInteger STAKE = BigInteger.valueOf(1_000);

    private BettorService service;
    private BetContract contract;
    private Wallet wallet;

    private Account setUp(ChainStatus status) {
        service = new BettorService();
        service.betContractService = mock(IBetContractService.class);
        service.participantRepo = mock(IBetParticipantRepo.class);
        service.accountRepo = mock(IAccountRepo.class);
        service.betService = mock(IBetService.class);
        service.bettingLogService = mock(IBettingLogService.class);
        service.receiptRepo = mock(IBBTransactionReceiptRepo.class);

        Account account = mock(Account.class);
        when(account.getAccountId()).thenReturn(5L);
        when(service.accountRepo.findByIdForUpdate(5L)).thenReturn(Optional.of(account));

        contract = mock(BetContract.class);
        when(contract.getAddress()).thenReturn(CONTRACT);
        Bet bet = mock(Bet.class);
        when(bet.getContract()).thenReturn(contract);
        when(bet.getBetId()).thenReturn(9L);
        when(bet.getChainBetId()).thenReturn(3L);
        when(service.betService.findBet(any(), any())).thenReturn(bet);

        BetParticipant participant = new BetParticipant();
        participant.setWalletAddress(WALLET);
        participant.setOption("B");
        when(service.participantRepo.findByBetAndAccount(bet, account)).thenReturn(Optional.of(participant));

        wallet = mock(Wallet.class);
        when(wallet.getAddress()).thenReturn(WALLET);
        when(service.betService.lockOwnWallet(account, WALLET)).thenReturn(wallet);

        when(service.betContractService.getBet(contract, 3L)).thenReturn(new ChainBet("0xbookie",
            List.of("Arsenal", "MU"), STAKE, BigInteger.TEN, status, ChainOption.B,
            List.of(BigInteger.ONE, BigInteger.TWO), BigInteger.valueOf(1_500)));
        return account;
    }

    private void claimPays(TransactionType expectedType, BigInteger amount, String detail, ChainStatus status) {
        Account account = setUp(status);
        when(service.betContractService.claimable(contract, 3L, WALLET)).thenReturn(amount);
        TransactionReceipt mined = new TransactionReceipt();
        mined.setTransactionHash("0xclaim");
        when(service.betContractService.claim(wallet, contract, 3L)).thenReturn(mined);
        BBTransactionReceipt row = new BBTransactionReceipt();
        when(service.betService.newReceipt(expectedType, mined, CONTRACT, WALLET, amount, true)).thenReturn(row);

        assertEquals("0xclaim", service.handleBettorBetsMultipleOptionSimplePoolBetIdClaimPostRequest(
            account, BigInteger.valueOf(9)).getTxHash());
        verify(service.receiptRepo).saveAndFlush(row);
        verify(service.bettingLogService).record(BettingAction.BET_CLAIMED, 9L, 5L, WALLET, BetOption.B, amount,
            "0xclaim", detail);
    }

    @Test
    void winnerClaimRecordsABetPayout() {
        claimPays(TransactionType.BET_PAYOUT, BigInteger.valueOf(1_500), "winnings", ChainStatus.RESOLVED);
    }

    @Test
    void refundClaimRecordsABetRefund() {
        claimPays(TransactionType.BET_REFUND, STAKE, "refund", ChainStatus.REFUNDED);
    }

    @Test
    void aLosingOptionSendsNothing() {
        Account account = setUp(ChainStatus.RESOLVED);
        when(service.betContractService.claimable(contract, 3L, WALLET)).thenReturn(BigInteger.ZERO);

        BlockBetException e = assertThrows(BlockBetException.class, () ->
            service.handleBettorBetsMultipleOptionSimplePoolBetIdClaimPostRequest(account, BigInteger.valueOf(9)));
        assertEquals(BlockBetError.BET_REJECTED, e.getError());
        verify(service.betContractService, never()).claim(any(), any(), anyLong());
    }

    @Test
    void anOpenBetCannotBeClaimed() {
        Account account = setUp(ChainStatus.OPEN);

        assertThrows(BlockBetException.class, () ->
            service.handleBettorBetsMultipleOptionSimplePoolBetIdClaimPostRequest(account, BigInteger.valueOf(9)));
        verify(service.betContractService, never()).claim(any(), any(), anyLong());
    }
}
