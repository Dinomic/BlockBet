package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.IBlockBetConstant;
import com.dinomic.blockbet.config.BlockchainProperties;
import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.BBTransactionReceipt;
import com.dinomic.blockbet.daos.Wallet;
import com.dinomic.blockbet.enums.TransactionType;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IBBTransactionReceiptRepo;
import com.dinomic.blockbet.repositories.IWalletRepo;
import com.dinomic.blockbet.services.IBlockchainService;
import com.dinomic.blockbet.services.ITokenService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.web3j.abi.FunctionEncoder;
import org.web3j.abi.TypeReference;
import org.web3j.abi.datatypes.Address;
import org.web3j.abi.datatypes.Bool;
import org.web3j.abi.datatypes.Function;
import org.web3j.abi.datatypes.generated.Uint256;
import org.web3j.crypto.Credentials;
import org.web3j.crypto.Hash;
import org.web3j.crypto.Keys;
import org.web3j.crypto.RawTransaction;
import org.web3j.crypto.TransactionEncoder;
import org.web3j.protocol.Web3j;
import org.web3j.protocol.core.DefaultBlockParameterName;
import org.web3j.protocol.core.methods.request.Transaction;
import org.web3j.protocol.core.methods.response.EthEstimateGas;
import org.web3j.protocol.core.methods.response.EthGetBalance;
import org.web3j.protocol.core.methods.response.EthSendTransaction;
import org.web3j.protocol.core.methods.response.TransactionReceipt;
import org.web3j.tx.response.PollingTransactionReceiptProcessor;
import org.web3j.utils.Convert;
import org.web3j.utils.Numeric;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

@Service
public class BlockchainService implements IBlockchainService {
    private static final Logger log = LoggerFactory.getLogger(BlockchainService.class);
    private static final long RECEIPT_POLL_MS = 1000;
    private static final int RECEIPT_POLL_ATTEMPTS = 60;

    @Autowired
    BlockchainProperties blockchainProperties;

    @Autowired
    Web3j web3j;

    @Autowired
    IWalletRepo walletRepo;

    @Autowired
    IBBTransactionReceiptRepo transactionReceiptRepo;

    @Autowired
    TransferReceiptRecorder receiptRecorder;

    @Autowired
    MainAccountLock mainAccountLock;

    @Autowired
    ITokenService tokenService;

    @Override
    @Transactional
    public Wallet createWallet(Account account) throws Exception {

        Wallet result = new Wallet();

        if (account == null) {
            throw new Exception("Account cannot be null");
        }

        // No keystore file: the key lives only in WALLETS.PRIVATE_KEY, encrypted by WalletKeyConverter.
        Credentials credentials = Credentials.create(Keys.createEcKeyPair());

        result.setAddress(credentials.getAddress().toLowerCase());
        result.setPublicKey(IBlockBetConstant.HEX_PREFIX + credentials.getEcKeyPair().getPublicKey().toString(16));
        result.setPrivateKey(IBlockBetConstant.HEX_PREFIX + credentials.getEcKeyPair().getPrivateKey().toString(16));
        result.setAccount(account);

        return walletRepo.save(result);
    }

    private record Funding(String hash, TransactionType type, BigInteger amount) {
    }

    /**
     * Sends the starter tokens ({@code blockchain.faucet.token-amount}) from mainAccount to a new wallet and, when
     * {@code withGas}, also {@code blockchain.faucet.eth-amount} ETH so the wallet can pay its own fees.
     *
     * <p>Both transactions get consecutive nonces of mainAccount under the nonce lock and are broadcast together,
     * then both receipts are awaited, so funding takes about one block instead of two.
     *
     * <p>Never throws and runs outside any caller transaction: the wallet is already saved, and a funding failure
     * must not roll it back (its key would be lost along with whatever did arrive). Each receipt row, failed ones
     * included, is saved on its own; the result says what arrived.
     */
    @Override
    public FundingResult fundNewWallet(String toAddress, boolean withGas) {
        String recipient = toAddress.toLowerCase();
        List<Funding> sent;
        try {
            sent = sendFunding(recipient, withGas);
        } catch (RuntimeException e) {
            log.error("Nothing was sent to fund the new wallet {}", recipient, e);
            return new FundingResult(false, withGas, false);
        }

        boolean tokens = false;
        boolean gas = false;
        for (Funding funding : sent) {
            boolean ok = confirmFunding(funding, recipient);
            if (funding.type() == TransactionType.FUNDING) {
                tokens = ok;
            } else {
                gas = ok;
            }
        }
        return new FundingResult(tokens, withGas, gas);
    }

    /**
     * Estimates and broadcasts the funding transactions; returns those that reached the node. Throws only when
     * nothing was sent. If the ETH part cannot be estimated or is rejected, the tokens are still sent.
     */
    private List<Funding> sendFunding(String recipient, boolean withGas) {
        ITokenService.TokenInfo token = tokenService.info();
        BlockchainProperties.FaucetProperties faucet = blockchainProperties.faucet();
        BigInteger tokenAmount = faucet.tokenAmount().movePointRight(token.decimals()).toBigInteger();
        BigInteger ethAmount = Convert.toWei(faucet.ethAmount(), Convert.Unit.ETHER).toBigInteger();
        Credentials main = Credentials.create(blockchainProperties.mainAccount().privateKey());
        long chainId = blockchainProperties.network().chainId();
        String tokenData = encodeTransfer(recipient, tokenAmount);

        BigInteger gasPrice;
        BigInteger tokenGasLimit;
        BigInteger ethGasLimit = null;
        try {
            gasPrice = web3j.ethGasPrice().send().getGasPrice();
            // Estimating also catches a transfer that would revert (mainAccount short of tokens) before any fee is paid.
            EthEstimateGas estimate = web3j.ethEstimateGas(Transaction.createFunctionCallTransaction(
                main.getAddress(), null, null, null, token.address(), tokenData)).send();
            if (estimate.hasError()) {
                throw new IllegalStateException("The faucet token transfer would fail: "
                    + estimate.getError().getMessage() + " (does mainAccount hold " + token.symbol() + "?)");
            }
            tokenGasLimit = withMargin(estimate.getAmountUsed());

            // Not a fixed 21000: the network may charge more for a value transfer to a brand-new account, and a
            // limit that is too low makes the transfer revert (out of gas) while the fee is still paid.
            if (withGas) {
                EthEstimateGas ethEstimate = web3j.ethEstimateGas(Transaction.createEtherTransaction(
                    main.getAddress(), null, null, null, recipient, ethAmount)).send();
                if (ethEstimate.hasError()) {
                    log.error("The faucet ETH transfer to {} would fail, sending tokens only: {} "
                        + "(does mainAccount hold enough ETH?)", recipient, ethEstimate.getError().getMessage());
                } else {
                    ethGasLimit = withMargin(ethEstimate.getAmountUsed());
                }
            }
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }

        BigInteger finalEthGasLimit = ethGasLimit;
        return mainAccountLock.withNonce(() -> {
            List<Funding> result = new ArrayList<>();
            try {
                BigInteger nonce = web3j.ethGetTransactionCount(
                    main.getAddress(), DefaultBlockParameterName.PENDING).send().getTransactionCount();
                // If this one is rejected nothing was sent: the exception reaches fundNewWallet.
                result.add(new Funding(broadcast(sign(main, chainId, nonce, gasPrice, tokenGasLimit,
                    token.address(), BigInteger.ZERO, tokenData)), TransactionType.FUNDING, tokenAmount));
                if (finalEthGasLimit != null) {
                    result.add(new Funding(broadcast(sign(main, chainId, nonce.add(BigInteger.ONE), gasPrice,
                        finalEthGasLimit, recipient, ethAmount, "")), TransactionType.GAS_FUNDING, ethAmount));
                }
            } catch (IOException e) {
                if (result.isEmpty()) {
                    throw new UncheckedIOException(e);
                }
                log.error("Could not send the faucet ETH to {}, tokens were sent ({})", recipient,
                    result.getFirst().hash(), e);
            } catch (BlockBetException e) {
                if (result.isEmpty()) {
                    throw e;
                }
                log.error("The faucet ETH to {} was rejected, tokens were sent ({})", recipient, result.getFirst().hash());
            }
            return result;
        });
    }

    /** Waits for a funding transaction and saves its receipt row; true when it was mined and succeeded. */
    private boolean confirmFunding(Funding funding, String recipient) {
        TransactionReceipt receipt;
        try {
            receipt = new PollingTransactionReceiptProcessor(web3j, RECEIPT_POLL_MS, RECEIPT_POLL_ATTEMPTS)
                .waitForTransactionReceipt(funding.hash());
        } catch (Exception e) {
            // It may still be mined later; the hash in the log lets the row be added by hand.
            log.error("Funding tx {} ({}) to {} was not mined in time", funding.hash(), funding.type(), recipient, e);
            return false;
        }
        if (!receipt.isStatusOK()) {
            log.error("Funding tx {} ({}) to {} was mined but reverted (gas used {})", funding.hash(), funding.type(),
                recipient, receipt.getGasUsed());
        }
        try {
            BBTransactionReceipt row = transactionReceiptConvert(receipt, funding.type(), receipt.isStatusOK());
            // A token transfer goes to the token contract; the wallet that received the tokens is the real recipient.
            row.setToAddress(recipient);
            row.setAmount(funding.amount());
            transactionReceiptRepo.save(row);
        } catch (RuntimeException e) {
            // The transaction is on chain either way; keep the hash in the log so the row can be rebuilt manually.
            log.error("Funding tx {} ({}) to {} was mined but its receipt could not be saved",
                funding.hash(), funding.type(), recipient, e);
        }
        return receipt.isStatusOK();
    }

    /** Broadcasts a signed transaction and returns its hash; a node rejection becomes BLOCKCHAIN_ERROR. */
    private String broadcast(String signedHex) throws IOException {
        EthSendTransaction sent = web3j.ethSendRawTransaction(signedHex).send();
        if (sent.hasError()) {
            log.error("Node rejected transaction {}: {}", Hash.sha3(signedHex), sent.getError().getMessage());
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "The network rejected the transaction");
        }
        log.info("Sent transaction {}", sent.getTransactionHash());
        return sent.getTransactionHash();
    }

    private BBTransactionReceipt transactionReceiptConvert(TransactionReceipt receipt, TransactionType type, Boolean isSuccess) {
        BBTransactionReceipt result = new BBTransactionReceipt();

        result.setTransactionType(type);
        result.setHash(receipt.getTransactionHash());
        boolean funding = TransactionType.FUNDING.equals(type) || TransactionType.GAS_FUNDING.equals(type);
        result.setFromAddress(funding ? IBlockBetConstant.INTERNAL_ACCOUNT : receipt.getFrom());
        result.setToAddress(receipt.getTo());
        result.setBlockHash(receipt.getBlockHash());
        result.setBlockNumber(receipt.getBlockNumber().intValue());
        result.setGasUsed(receipt.getGasUsed().intValue());
        result.setEffectiveGasPrice(Numeric.decodeQuantity(receipt.getEffectiveGasPrice()));
        result.setSuccess(Boolean.TRUE.equals(isSuccess));

        return result;
    }


    @Override
    public Map<String, BigInteger> getWalletBalances(List<String> walletAddresses) {
        Map<String, BigInteger> result = new HashMap<>();

        for (String address : walletAddresses) {
            result.put(address, getWalletBalance(address));
        }

        return result;
    }

    @Override
    public BigInteger getWalletBalance(String walletAddress) {
        try {
            EthGetBalance ethGetBalance = web3j.ethGetBalance(walletAddress,
                DefaultBlockParameterName.LATEST).send();

            return ethGetBalance.getBalance();
        } catch (IOException e) {
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Error getting wallet balance");
        }
    }

    /**
     * Moves tokens out of a wallet with one {@code transfer(to, amount)} call that the wallet signs and pays for
     * with its own ETH.
     *
     * <p>The transaction is signed locally first so its hash is known up front, and its record is committed in its
     * own transaction <b>before</b> it is broadcast (see {@link TransferReceiptRecorder}). So a transfer can never
     * exist on chain without a record, even if the caller's transaction later fails to commit. The record starts as
     * "pending"; {@link com.dinomic.blockbet.jobs.TransferReceiptTracker} confirms it.
     *
     * <p>Callers must serialize transfers per wallet (the service row-locks the wallet). A new transfer is also refused
     * while the previous one is unconfirmed: the wallet's next nonce is only certain once that one is mined.
     */
    @Override
    public String transferToken(Wallet from, String toAddress, BigInteger amount, String idempotencyKey) {
        ITokenService.TokenInfo token = tokenService.info();
        Credentials owner = Credentials.create(from.getPrivateKey());
        long chainId = blockchainProperties.network().chainId();

        if (transactionReceiptRepo.countUnconfirmedFrom(TransactionType.TOKEN_TRANSFER, from.getAddress()) > 0) {
            throw new BlockBetException(BlockBetError.INVALID_REQUEST,
                "The previous transfer from this wallet is still being confirmed, try again in a moment");
        }
        // Fail early with a clear message instead of a reverted transaction.
        if (tokenService.balanceOf(from.getAddress()).compareTo(amount) < 0) {
            throw new BlockBetException(BlockBetError.INSUFFICIENT_BALANCE,
                "Insufficient " + token.symbol() + " balance");
        }

        String data = encodeTransfer(toAddress, amount);
        String signedHex;
        String hash;
        try {
            EthEstimateGas estimate = web3j.ethEstimateGas(Transaction.createFunctionCallTransaction(
                owner.getAddress(), null, null, null, token.address(), data)).send();
            if (estimate.hasError()) {
                log.warn("Transfer from {} to {} would fail: {}", from.getAddress(), toAddress,
                    estimate.getError().getMessage());
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "The token contract would reject this transfer");
            }
            BigInteger gasLimit = withMargin(estimate.getAmountUsed());
            BigInteger gasPrice = web3j.ethGasPrice().send().getGasPrice();

            // The wallet pays the fee itself: check it holds enough ETH, so the user gets a clear message
            // instead of a node rejection. (No automatic top-up yet.)
            BigInteger maxFee = gasLimit.multiply(gasPrice);
            BigInteger ethBalance = getWalletBalance(from.getAddress());
            if (ethBalance.compareTo(maxFee) < 0) {
                throw new BlockBetException(BlockBetError.INSUFFICIENT_BALANCE,
                    "Not enough ETH to pay the network fee: it needs up to " + toEth(maxFee)
                        + " ETH and the wallet has " + toEth(ethBalance) + " ETH");
            }

            BigInteger nonce = web3j.ethGetTransactionCount(
                owner.getAddress(), DefaultBlockParameterName.PENDING).send().getTransactionCount();
            signedHex = sign(owner, chainId, nonce, gasPrice, gasLimit, token.address(), BigInteger.ZERO, data);
            hash = Hash.sha3(signedHex);
        } catch (IOException e) {
            log.error("Could not reach the node to prepare the transfer from {}", from.getAddress(), e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Could not reach the blockchain node");
        }

        // Durable first: if this fails nothing has been sent.
        receiptRecorder.recordPending(hash, from.getAddress(), toAddress, amount, idempotencyKey);

        try {
            EthSendTransaction sent = web3j.ethSendRawTransaction(signedHex).send();
            if (sent.hasError()) {
                // Rejected by the node: it is not on chain, so the record is failed and the key freed.
                log.warn("Transfer {} rejected by the node: {}", hash, sent.getError().getMessage());
                receiptRecorder.markFailed(hash);
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "The network rejected the transfer");
            }
        } catch (IOException e) {
            // Unknown whether the node received it. The record stays pending: a retry with the same
            // idempotency key checks the chain (transactionExists) instead of sending twice.
            log.error("Could not reach the node to broadcast {}", hash, e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                "Could not reach the blockchain node. Check your balances, then retry the transfer");
        }

        log.info("Transfer {} sent: {} (smallest unit) {} from {} to {}", hash, amount, token.symbol(),
            from.getAddress(), toAddress);
        return hash;
    }

    /** ERC-20 {@code transfer(to, amount)} call data. */
    private static String encodeTransfer(String to, BigInteger amount) {
        return FunctionEncoder.encode(new Function("transfer",
            List.of(new Address(to), new Uint256(amount)), List.of(new TypeReference<Bool>() {
            })));
    }

    /** 20% above the estimate, so a small change in state between estimating and mining does not run out of gas. */
    private static BigInteger withMargin(BigInteger estimate) {
        return estimate.multiply(BigInteger.valueOf(12)).divide(BigInteger.TEN);
    }

    /** Signs a legacy transaction; returns the raw transaction as hex. */
    private static String sign(Credentials signer, long chainId, BigInteger nonce, BigInteger gasPrice,
                               BigInteger gasLimit, String to, BigInteger value, String data) {
        RawTransaction raw = RawTransaction.createTransaction(nonce, gasPrice, gasLimit, to, value, data);
        return Numeric.toHexString(TransactionEncoder.signMessage(raw, chainId, signer));
    }

    private static String toEth(BigInteger wei) {
        return Convert.fromWei(new BigDecimal(wei), Convert.Unit.ETHER).stripTrailingZeros().toPlainString();
    }

    @Override
    public boolean transactionExists(String txHash) {
        try {
            return web3j.ethGetTransactionByHash(txHash).send().getTransaction().isPresent();
        } catch (IOException e) {
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Error checking the transaction");
        }
    }
}
