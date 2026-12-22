package com.dinomic.blockbet.services.impl;

import blockbet.openapi.model.AccountRolesResponse;
import blockbet.openapi.model.GrantBookieRequest;
import blockbet.openapi.model.TxHashResponse;
import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.Authority;
import com.dinomic.blockbet.daos.Bet;
import com.dinomic.blockbet.enums.AccountRole;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IAccountRepo;
import com.dinomic.blockbet.services.IBetContractService;
import com.dinomic.blockbet.enums.BettingAction;
import com.dinomic.blockbet.services.IBetService;
import com.dinomic.blockbet.services.IBettingLogService;
import com.dinomic.blockbet.services.IInternalService;
import org.apache.commons.lang3.StringUtils;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigInteger;
import java.util.Set;

/**
 * What the internal team does: refund bets (the contract only accepts refundExpired from the internal account)
 * and grant roles.
 */
@Service
public class InternalService implements IInternalService {
    private static final Logger log = LoggerFactory.getLogger(InternalService.class);

    @Autowired
    IAccountRepo accountRepo;

    @Autowired
    IBetContractService betContractService;

    @Autowired
    IBetService betService;

    @Autowired
    IBettingLogService bettingLogService;

    @Override
    @Transactional
    public TxHashResponse handleInternalBetsBetIdRefundPostRequest(BigInteger betId) {
        Bet bet = betService.findBet(betId);

        String txHash = betContractService.refundExpired(bet.getContract(), bet.getChainBetId());
        bet.setCaution(false);
        // no account: the internal team has no authentication of its own yet
        bettingLogService.record(BettingAction.BET_REFUNDED, bet.getBetId(), null, null, null, null, txHash, null);

        TxHashResponse response = new TxHashResponse();
        response.setTxHash(txHash);
        return response;
    }

    @Override
    @Transactional
    public AccountRolesResponse handleInternalAccountsBookiePostRequest(GrantBookieRequest request) {
        if (request == null || StringUtils.isBlank(request.getEmail())) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "Email is required");
        }
        Account found = accountRepo.findByEmail(request.getEmail().trim())
                .orElseThrow(() -> new BlockBetException(BlockBetError.ACCOUNT_NOT_FOUND, "No account with this email"));
        // row lock: two grants at the same moment would otherwise both pass the check and hit the unique constraint
        Account account = accountRepo.findByIdForUpdate(found.getAccountId())
                .orElseThrow(() -> new BlockBetException(BlockBetError.ACCOUNT_NOT_FOUND, "No account with this email"));

        Set<Authority> authorities = account.getAuthorities();
        if (!hasRole(authorities, AccountRole.ROLE_BETTOR)) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "This account is not a bettor");
        }
        if (hasRole(authorities, AccountRole.ROLE_BOOKIE)) {
            throw new BlockBetException(BlockBetError.ROLE_ALREADY_GRANTED, "This account is already a bookie");
        }

        // saved with the account (cascade ALL on Account.authorities)
        authorities.add(new Authority(account, AccountRole.ROLE_BOOKIE));
        // no account of the caller: the internal team has no authentication of its own yet
        log.info("Granted ROLE_BOOKIE to account {}", account.getAccountId());

        AccountRolesResponse response = new AccountRolesResponse();
        response.setAccountId(BigInteger.valueOf(account.getAccountId()));
        response.setEmail(account.getEmail());
        response.setRoles(authorities.stream().map(authority -> authority.getName().name()).sorted().toList());
        return response;
    }

    private static boolean hasRole(Set<Authority> authorities, AccountRole role) {
        return authorities != null && authorities.stream().anyMatch(authority -> authority.getName() == role);
    }
}
