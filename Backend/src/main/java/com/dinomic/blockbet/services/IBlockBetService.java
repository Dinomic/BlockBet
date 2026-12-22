package com.dinomic.blockbet.services;

import blockbet.openapi.model.*;
import com.dinomic.blockbet.daos.Account;
import jakarta.validation.constraints.NotNull;

import java.math.BigInteger;

public interface IBlockBetService {
    InfosGetResponse handleInfosGetRequest(@NotNull Account account);

    InfosGetResponse handleInfosPutRequest(@NotNull Account account, @NotNull InfosPutRequest request);

    WalletPostResponse handleWalletPostRequest(@NotNull Account account);

    WalletsGetResponse handleWalletsGetRequest(@NotNull Account account);

    TransferTokensPutResponse handleTransferTokensPutRequest(@NotNull Account account, @NotNull TransferTokensPutRequest request);

    ReceiptsGetResponse handleReceiptsGetRequest(@NotNull Account account, @NotNull BigInteger offset, @NotNull BigInteger limit);

    BetsGetResponse handleBetsGetRequest(@NotNull BigInteger offset, @NotNull BigInteger limit);

    /** The bet, plus the caller's own part in it (their wallet, option, what they can claim). */
    BetResponse handleBetsBetIdGetRequest(@NotNull Account account, @NotNull BigInteger betId);
}
