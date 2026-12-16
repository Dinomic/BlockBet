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
import org.web3j.crypto.RawTransaction;
import org.web3j.crypto.TransactionEncoder;
import org.web3j.crypto.Keys;
import org.web3j.protocol.Web3j;
import org.web3j.protocol.core.DefaultBlockParameterName;
import org.web3j.protocol.core.methods.request.Transaction;
import org.web3j.protocol.core.methods.response.EthEstimateGas;
import org.web3j.protocol.core.methods.response.EthGetBalance;
import org.web3j.protocol.core.methods.response.EthSendTransaction;
import org.web3j.protocol.core.methods.response.TransactionReceipt;
import org.web3j.tx.RawTransactionManager;
import org.web3j.tx.Transfer;
import org.web3j.tx.response.PollingTransactionReceiptProcessor;
import org.web3j.utils.Numeric;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.math.BigInteger;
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

    /**
     * Sends the starter tokens ({@code blockchain.faucet.token-amount}) from mainAccount to a new wallet. The wallet
     * gets no ETH: mainAccount pays the network fee of this transfer, and of what the wallet does later.
     */
    @Override
    @Transactional
    public void transferTokenFromFaucet(String toAddress) {
        ITokenService.TokenInfo token = tokenService.info();
        BigInteger amount = blockchainProperties.faucet().tokenAmount()
            .movePointRight(token.decimals()).toBigInteger();
        String recipient = toAddress.toLowerCase();

        TransactionReceipt transactionReceipt;
        try {
            Credentials faucetCredentials = Credentials.create(blockchainProperties.mainAccount().privateKey());
            RawTransactionManager txManager = new RawTransactionManager(
                web3j, faucetCredentials, blockchainProperties.network().chainId());
            BigInteger gasPrice = web3j.ethGasPrice().send().getGasPrice();

            String data = FunctionEncoder.encode(new Function("transfer",
                List.of(new Address(recipient), new Uint256(amount)), List.of(new TypeReference<Bool>() {
                })));

            // Estimating also catches a transfer that would revert (mainAccount short of tokens) before any fee is paid.
            EthEstimateGas estimate = web3j.ethEstimateGas(Transaction.createFunctionCallTransaction(
                faucetCredentials.getAddress(), null, null, null, token.address(), data)).send();
            if (estimate.hasError()) {
                throw new IllegalStateException("The token transfer would fail: " + estimate.getError().getMessage()
                    + " (does mainAccount hold " + token.symbol() + " and ETH for the fee?)");
            }
            BigInteger gasLimit = estimate.getAmountUsed().multiply(BigInteger.valueOf(12)).divide(BigInteger.TEN);

            // Only the nonce read + broadcast is serialized (see MainAccountLock), so concurrent faucet calls
            // get consecutive nonces and are mined in the same block instead of one block each.
            EthSendTransaction sent = mainAccountLock.withNonce(() -> {
                try {
                    return txManager.sendTransaction(gasPrice, gasLimit, token.address(), data, BigInteger.ZERO);
                } catch (IOException e) {
                    throw new UncheckedIOException(e);
                }
            });
            if (sent.hasError()) {
                throw new IllegalStateException("Node rejected the faucet transfer: " + sent.getError().getMessage());
            }

            transactionReceipt = new PollingTransactionReceiptProcessor(web3j, RECEIPT_POLL_MS, RECEIPT_POLL_ATTEMPTS)
                .waitForTransactionReceipt(sent.getTransactionHash());
        } catch (Exception e) {
            log.error("Faucet transfer to {} failed", toAddress, e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Error funding wallet from faucet");
        }

        if (!transactionReceipt.isStatusOK()) {
            log.error("Faucet tx {} to {} was mined but reverted", transactionReceipt.getTransactionHash(), toAddress);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Error funding wallet from faucet");
        }

        try {
            BBTransactionReceipt funding = transactionReceiptConvert(transactionReceipt, TransactionType.FUNDING, Boolean.TRUE);
            // The transaction goes to the token contract; the wallet that received the tokens is the real recipient.
            funding.setToAddress(recipient);
            funding.setAmount(amount);
            transactionReceiptRepo.save(funding);
        } catch (RuntimeException e) {
            // Funds are already on chain; keep the hash in the log so the record can be rebuilt manually.
            log.error("Faucet tx {} to {} succeeded on chain but its receipt could not be saved",
                transactionReceipt.getTransactionHash(), toAddress, e);
            throw e;
        }
    }

    private BBTransactionReceipt transactionReceiptConvert(TransactionReceipt receipt, TransactionType type, Boolean isSuccess) {
        BBTransactionReceipt result = new BBTransactionReceipt();

        result.setTransactionType(type);
        result.setHash(receipt.getTransactionHash());
        result.setFromAddress(TransactionType.FUNDING.equals(type) ?  IBlockBetConstant.INTERNAL_ACCOUNT : receipt.getFrom());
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
     * The transaction is signed locally first so its hash is known up front, and its record is
     * committed in its own transaction <b>before</b> it is broadcast (see {@link TransferReceiptRecorder}).
     * So a transfer can never exist on chain without a record, even if the caller's transaction later
     * fails to commit. The record starts as "pending"; {@link com.dinomic.blockbet.jobs.TransferReceiptTracker} confirms it.
     *
     * <p>Callers must serialize transfers per wallet (the service row-locks the wallet): the nonce is read
     * from the node, so two concurrent transfers from one wallet would otherwise reuse it.
     */
    @Override
    public String transferEth(Wallet from, String toAddress, BigInteger weiAmount, String idempotencyKey) {
        String signedHex;
        String txHash;
        try {
            BigInteger nonce = web3j.ethGetTransactionCount(
                from.getAddress(), DefaultBlockParameterName.PENDING).send().getTransactionCount();
            BigInteger gasPrice = web3j.ethGasPrice().send().getGasPrice();

            // Fail early with a clear message: the wallet must cover the amount plus the network fee.
            BigInteger fee = gasPrice.multiply(Transfer.GAS_LIMIT);
            if (getWalletBalance(from.getAddress()).compareTo(weiAmount.add(fee)) < 0) {
                throw new BlockBetException(BlockBetError.INSUFFICIENT_BALANCE,
                    "Insufficient balance: the wallet must cover the amount plus the network fee");
            }

            RawTransaction rawTransaction = RawTransaction.createEtherTransaction(
                nonce, gasPrice, Transfer.GAS_LIMIT, toAddress, weiAmount);

            Credentials credentials = Credentials.create(from.getPrivateKey());
            byte[] signedMessage = TransactionEncoder.signMessage(
                rawTransaction, blockchainProperties.network().chainId(), credentials);
            signedHex = Numeric.toHexString(signedMessage);
            txHash = Hash.sha3(signedHex);
        } catch (BlockBetException e) {
            throw e;
        } catch (Exception e) {
            log.error("Error preparing transfer from {} to {}", from.getAddress(), toAddress, e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Error transferring tokens");
        }

        // Durable first: if this fails nothing has been sent.
        receiptRecorder.recordPending(txHash, from.getAddress(), toAddress, weiAmount, idempotencyKey);

        try {
            EthSendTransaction sent = web3j.ethSendRawTransaction(signedHex).send();
            if (sent.hasError()) {
                // Rejected by the node: it is not on chain, so the record is failed and the key freed.
                log.warn("Transfer {} rejected by the node: {}", txHash, sent.getError().getMessage());
                receiptRecorder.markFailed(txHash);
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "The network rejected the transfer");
            }
        } catch (IOException e) {
            // Unknown whether the node received it. The record stays pending: a retry with the same
            // idempotency key checks the chain (transactionExists) instead of sending twice.
            log.error("Could not reach the node to broadcast {}", txHash, e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                "Could not reach the blockchain node. Check your balances, then retry the transfer");
        }

        return txHash;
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
