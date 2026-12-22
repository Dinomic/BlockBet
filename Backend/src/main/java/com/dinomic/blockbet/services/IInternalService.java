package com.dinomic.blockbet.services;

import blockbet.openapi.model.AccountRolesResponse;
import blockbet.openapi.model.GrantBookieRequest;
import blockbet.openapi.model.TxHashResponse;
import jakarta.validation.constraints.NotNull;

import java.math.BigInteger;

/** Handles the /internal/** endpoints. */
public interface IInternalService {
    TxHashResponse handleInternalBetsBetIdRefundPostRequest(@NotNull BigInteger betId);

    /** Adds ROLE_BOOKIE to a bettor account; the account keeps ROLE_BETTOR. */
    AccountRolesResponse handleInternalAccountsBookiePostRequest(@NotNull GrantBookieRequest request);
}
