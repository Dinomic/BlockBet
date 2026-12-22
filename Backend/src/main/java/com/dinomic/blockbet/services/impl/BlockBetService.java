package com.dinomic.blockbet.services.impl;

import blockbet.openapi.model.*;
import com.dinomic.blockbet.IBlockBetConstant;
import com.dinomic.blockbet.config.BlockchainProperties;
import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.BBTransactionReceipt;
import com.dinomic.blockbet.daos.Bet;
import com.dinomic.blockbet.repositories.IBetParticipantRepo;
import com.dinomic.blockbet.repositories.IBetRepo;
import com.dinomic.blockbet.services.IBetContractService;
import com.dinomic.blockbet.services.IBetService;
import com.dinomic.blockbet.repositories.IAccountRepo;
import com.dinomic.blockbet.repositories.IBBTransactionReceiptRepo;
import com.dinomic.blockbet.daos.Wallet;
import com.dinomic.blockbet.mappers.GeneralMapper;
import com.dinomic.blockbet.services.IAccountService;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IBBTransactionReceiptRepo;
import com.dinomic.blockbet.repositories.IWalletRepo;
import com.dinomic.blockbet.services.IBlockBetService;
import com.dinomic.blockbet.services.IBlockchainService;
import com.dinomic.blockbet.services.ITokenService;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;

import java.math.BigDecimal;
import java.math.BigInteger;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

@Service
public class BlockBetService implements IBlockBetService {

    @Autowired
    IAccountService accountService;

    @Autowired
    IBlockchainService blockchainService;

    @Autowired
    ITokenService tokenService;

    @Autowired
    BlockchainProperties blockchainProperties;

    @Autowired
    PlatformTransactionManager transactionManager;

    @Autowired
    IWalletRepo walletRepo;

    @Autowired
    IAccountRepo accountRepo;

    @Autowired
    IBBTransactionReceiptRepo receiptRepo;

    @Autowired
    TransferReceiptRecorder receiptRecorder;

    @Autowired
    IBetRepo betRepo;

    @Autowired
    IBetContractService betContractService;

    @Autowired
    IBetService betService;

    @Autowired
    IBetParticipantRepo participantRepo;

    private static final int MAX_BETS_PAGE_SIZE = 50;

    @Override
    @Transactional(readOnly = true)
    public InfosGetResponse handleInfosGetRequest(Account account) {
        return GeneralMapper.INSTANCE.accountToInfosGetResponse(
            accountService.getAccountByAccountId(account.getAccountId()));
    }

    @Override
    @Transactional
    public InfosGetResponse handleInfosPutRequest(Account account, InfosPutRequest request) {
        Account updated = accountService.updateAccountInfo(
            account.getAccountId(),
            request.getDisplayName(),
            request.getAvatarUrl(),
            request.getPhone(),
            request.getAddress(),
            request.getNationality(),
            request.getDateOfBirth(),
            GeneralMapper.INSTANCE.toGender(request.getGender()));

        return GeneralMapper.INSTANCE.accountToInfosGetResponse(updated);
    }

    private record NewWallet(Wallet wallet, long walletsBefore) {
    }

    /**
     * The wallet is saved and committed <b>before</b> any funding is sent, so a funding failure never rolls it back
     * (that lost the key along with tokens that had already arrived). Funding runs outside a transaction; the
     * response says whether it completed.
     */
    @Override
    public WalletPostResponse handleWalletPostRequest(Account account){
        NewWallet created = new TransactionTemplate(transactionManager).execute(status -> {
            // Lock the account row first so concurrent requests cannot both pass the limit check.
            Account lockedAccount = accountRepo.findByIdForUpdate(account.getAccountId()).orElseThrow(() ->
                new BlockBetException(BlockBetError.UNAUTHORIZED, "Account not found"));

            long existingWallets = walletRepo.countByAccount(lockedAccount);
            if (existingWallets >= IBlockBetConstant.MAX_WALLETS_PER_ACCOUNT) {
                throw new BlockBetException(BlockBetError.WALLET_LIMIT_REACHED,
                    "You can have at most " + IBlockBetConstant.MAX_WALLETS_PER_ACCOUNT + " wallets per account");
            }

            try {
                return new NewWallet(blockchainService.createWallet(lockedAccount), existingWallets);
            } catch (BlockBetException e) {
                throw e;
            } catch (Exception e) {
                throw new RuntimeException(e);
            }
        });

        Wallet newWallet = created.wallet();
        WalletPostResponse response = new WalletPostResponse();
        response.setAddress(newWallet.getAddress());
        response.setPublicKey(newWallet.getPublicKey());

        // Only the first wallets of an account get ETH for gas, so creating wallets is not a way to collect ETH.
        boolean withGas = created.walletsBefore() < blockchainProperties.faucet().ethWalletsPerAccount();
        IBlockchainService.FundingResult funding = blockchainService.fundNewWallet(newWallet.getAddress(), withGas);

        response.setFunded(funding.complete());
        response.setGasFunded(funding.gas());
        if (!funding.complete()) {
            response.setFundingError(fundingMessage(funding));
        }
        return response;
    }

    private static String fundingMessage(IBlockchainService.FundingResult funding) {
        if (!funding.tokens() && funding.gasRequested() && !funding.gas()) {
            return "The wallet was created, but its starter tokens and ETH for fees could not be sent";
        }
        if (!funding.tokens()) {
            return "The wallet was created, but its starter tokens could not be sent";
        }
        return "The wallet was created, but its ETH for network fees could not be sent";
    }

    @Override
    @Transactional(readOnly = true)
    public WalletsGetResponse handleWalletsGetRequest(Account account) {
        WalletsGetResponse response = new WalletsGetResponse();

        List<Wallet> accountWallets = walletRepo.findAllByAccount(account);

        // `balance` is the app's token; `gasBalance` is the ETH (wei) the wallet has left to pay its network fees.
        ITokenService.TokenInfo token = tokenService.info();
        response.setTokenSymbol(token.symbol());
        response.setTokenDecimals(BigInteger.valueOf(token.decimals()));

        for (Wallet wallet : accountWallets) {
            blockbet.openapi.model.Wallet responseWallet = new blockbet.openapi.model.Wallet();

            responseWallet.setAddress(wallet.getAddress());
            responseWallet.setPublicKey(wallet.getPublicKey());
            responseWallet.setBalance(new BigDecimal(tokenService.balanceOf(wallet.getAddress())));
            responseWallet.setGasBalance(new BigDecimal(blockchainService.getWalletBalance(wallet.getAddress())));

            response.addWalletsItem(responseWallet);
        }

        return response;
    }

    private static final Pattern ADDRESS_PATTERN = Pattern.compile("^0x[0-9a-fA-F]{40}$");
    private static final Pattern IDEMPOTENCY_KEY_PATTERN = Pattern.compile("^[A-Za-z0-9_-]{1,64}$");

    /**
     * Ownership is proven by the authenticated account plus the wallet lookup (the server holds the key).
     * The wallet row is locked for the whole transaction, so transfers from one wallet run one at a time.
     */
    @Override
    @Transactional
    public TransferTokensPutResponse handleTransferTokensPutRequest(Account account, TransferTokensPutRequest request) {
        TransferTokensPutResponse response = new TransferTokensPutResponse();

        Wallet fromWallet = walletRepo.findByAccountAndAddressForUpdate(account, request.getFromAddress()).orElseThrow(() ->
            new BlockBetException(BlockBetError.WALLET_NOT_FOUND, "Wallet not found with associated account")
        );

        String toAddress = request.getToAddress();
        BigInteger amount = request.getAmount();
        String idempotencyKey = request.getIdempotencyKey();

        if (idempotencyKey == null || !IDEMPOTENCY_KEY_PATTERN.matcher(idempotencyKey).matches()) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST,
                "idempotencyKey must be 1-64 characters: letters, digits, '-' or '_'");
        }
        if (toAddress == null || !ADDRESS_PATTERN.matcher(toAddress).matches()) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "toAddress is not a valid wallet address");
        }
        if (amount == null || amount.signum() <= 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "amount must be greater than 0");
        }
        if (toAddress.equalsIgnoreCase(fromWallet.getAddress())) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "Cannot transfer to the same wallet");
        }
        // Addresses are stored lower-case so receipts can be matched to wallets by exact comparison.
        toAddress = toAddress.toLowerCase();

        // A retried request (same key) must not send the tokens twice.
        Optional<BBTransactionReceipt> previous =
            receiptRepo.findByFromAddressAndIdempotencyKey(fromWallet.getAddress(), idempotencyKey);
        if (previous.isPresent()) {
            BBTransactionReceipt original = previous.get();
            if (!original.getToAddress().equalsIgnoreCase(toAddress)) {
                throw new BlockBetException(BlockBetError.INVALID_REQUEST,
                    "idempotencyKey was already used for a different transfer");
            }
            // Pending but unknown to the node means the earlier broadcast never arrived: send it afresh.
            if (original.getSuccess() != null || blockchainService.transactionExists(original.getHash())) {
                response.setTxHash(original.getHash());
                return response;
            }
            receiptRecorder.markFailed(original.getHash());
        }

        response.setTxHash(blockchainService.transferToken(fromWallet, toAddress, amount, idempotencyKey));
        return response;
    }

    private static final int MAX_RECEIPTS_PAGE_SIZE = 100;

    @Override
    @Transactional(readOnly = true)
    public ReceiptsGetResponse handleReceiptsGetRequest(Account account, BigInteger offset, BigInteger limit) {
        if (offset == null || offset.signum() < 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "offset must be 0 or greater");
        }
        if (limit == null || limit.signum() <= 0 || limit.compareTo(BigInteger.valueOf(MAX_RECEIPTS_PAGE_SIZE)) > 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST,
                "limit must be between 1 and " + MAX_RECEIPTS_PAGE_SIZE);
        }

        ReceiptsGetResponse response = new ReceiptsGetResponse();
        response.setOffset(offset);
        response.setLimit(limit);
        response.setResult(new ArrayList<>());
        response.setTotal(BigInteger.ZERO);

        List<String> addresses = walletRepo.findAllByAccount(account).stream()
            .map(Wallet::getAddress)
            .collect(Collectors.toList());
        if (addresses.isEmpty()) {
            return response;
        }

        response.setTotal(BigInteger.valueOf(receiptRepo.countByAddresses(addresses)));
        for (BBTransactionReceipt r : receiptRepo.findByAddresses(addresses, offset.longValueExact(), limit.longValue())) {
            ReceiptsGetResponseEntry entry = new ReceiptsGetResponseEntry();
            entry.setHash(r.getHash());
            entry.setFromAddress(r.getFromAddress());
            entry.setToAddress(r.getToAddress());
            entry.setBlockHash(r.getBlockHash());
            entry.setBlockNumber(r.getBlockNumber() == null ? null : BigInteger.valueOf(r.getBlockNumber()));
            entry.setGasUsed(r.getGasUsed() == null ? null : BigInteger.valueOf(r.getGasUsed()));
            entry.setEffectiveGasPrice(
                r.getEffectiveGasPrice() == null ? null : BigInteger.valueOf(r.getEffectiveGasPrice()));
            entry.setTransactionType(
                ReceiptsGetResponseEntry.TransactionTypeEnum.fromValue(r.getTransactionType().name()));
            entry.setAmount(r.getAmount());
            entry.setSuccess(r.getSuccess());
            response.addResultItem(entry);
        }
        return response;
    }

    @Override
    @Transactional(readOnly = true)
    public BetResponse handleBetsBetIdGetRequest(Account account, BigInteger betId) {
        Bet bet = betService.findBet(betId);
        BetResponse response = toBetResponse(bet);
        // The caller's own part: only here, not in the list, to keep the list to two chain reads per bet.
        participantRepo.findByBetAndAccount(bet, account).ifPresent(participant -> {
            String address = participant.getWalletAddress();
            response.setMyWalletAddress(address);
            response.setMyOption(BetOption.fromValue(participant.getOption()));
            response.setClaimed(betContractService.hasClaimed(bet.getContract(), bet.getChainBetId(), address));
            response.setClaimable(betContractService.claimable(bet.getContract(), bet.getChainBetId(), address));
        });
        return response;
    }

    @Override
    @Transactional(readOnly = true)
    public BetsGetResponse handleBetsGetRequest(BigInteger offset, BigInteger limit) {
        if (offset == null || offset.signum() < 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST, "offset must be 0 or greater");
        }
        if (limit == null || limit.signum() <= 0 || limit.compareTo(BigInteger.valueOf(MAX_BETS_PAGE_SIZE)) > 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST,
                "limit must be between 1 and " + MAX_BETS_PAGE_SIZE);
        }

        BetsGetResponse response = new BetsGetResponse();
        response.setOffset(offset);
        response.setLimit(limit);
        response.setTotal(BigInteger.valueOf(betRepo.count()));
        for (Bet bet : betRepo.findPage(offset.longValueExact(), limit.longValue())) {
            response.addResultItem(toBetResponse(bet));
        }
        return response;
    }

    /** What a bet is comes from the database; its rules and money are read from the smart contract. */
    private BetResponse toBetResponse(Bet bet) {
        IBetContractService.ChainBet chain = betContractService.getBet(bet.getContract(), bet.getChainBetId());
        BetResponse response = new BetResponse();
        // from the database
        response.setBetId(BigInteger.valueOf(bet.getBetId()));
        response.setTitle(bet.getTitle());
        response.setDescription(bet.getDescription());
        response.setImageUrl(bet.getImageUrl());
        response.setContractType(bet.getContract().getContractType());
        response.setCreatedAt(bet.getCreatedAt() == null ? null
            : bet.getCreatedAt().atZone(ZoneId.systemDefault()).toOffsetDateTime());
        // from the contract
        response.setBookieAddress(chain.bookie());
        List<BetOptionInfo> options = new ArrayList<>();
        BigInteger bettors = BigInteger.ZERO;
        for (int i = 0; i < chain.optionNames().size(); i++) {
            BetOptionInfo info = new BetOptionInfo();
            info.setOption(BetOption.values()[i]);
            info.setName(chain.optionNames().get(i));
            info.setBettors(chain.counts().get(i));
            options.add(info);
            bettors = bettors.add(chain.counts().get(i));
        }
        response.setOptions(options);
        response.setStake(chain.stake());
        response.setPool(chain.stake().multiply(bettors));
        response.setPayoutEach(chain.payoutEach());
        response.setCloseTime(OffsetDateTime.ofInstant(Instant.ofEpochSecond(chain.closeTime().longValueExact()), ZoneOffset.UTC));
        response.setStatus(switch (chain.status()) {
            case OPEN -> BetStatus.OPEN;
            // CAUTION is only known to the database (see BetCautionTracker)
            case CLOSED -> bet.isCaution() ? BetStatus.CAUTION : BetStatus.CLOSED;
            case RESOLVED -> BetStatus.RESOLVED;
            case REFUNDED -> BetStatus.REFUNDED;
        });
        if (chain.status() == IBetContractService.ChainStatus.RESOLVED) {
            // the contract numbers the options from 1 (A), 0 means no winner
            response.setWinner(BetOption.values()[chain.winner().toChain() - 1]);
        }
        return response;
    }
}
