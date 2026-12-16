package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.config.BlockchainProperties;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.services.ITokenService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.stereotype.Service;
import org.web3j.abi.FunctionEncoder;
import org.web3j.abi.FunctionReturnDecoder;
import org.web3j.abi.TypeReference;
import org.web3j.abi.datatypes.Address;
import org.web3j.abi.datatypes.Function;
import org.web3j.abi.datatypes.Type;
import org.web3j.abi.datatypes.Utf8String;
import org.web3j.abi.datatypes.generated.Bytes32;
import org.web3j.abi.datatypes.generated.Uint256;
import org.web3j.abi.datatypes.generated.Uint8;
import org.web3j.crypto.Credentials;
import org.web3j.protocol.Web3j;
import org.web3j.protocol.core.DefaultBlockParameterName;
import org.web3j.protocol.core.methods.request.Transaction;
import org.web3j.protocol.core.methods.response.EthCall;
import org.web3j.protocol.core.methods.response.EthGetCode;

import java.io.IOException;
import java.math.BigInteger;
import java.util.List;
import java.util.regex.Pattern;

@Service
public class TokenService implements ITokenService, ApplicationRunner {
    private static final Logger log = LoggerFactory.getLogger(TokenService.class);
    private static final Pattern ADDRESS_PATTERN = Pattern.compile("^0x[0-9a-fA-F]{40}$");

    @Autowired
    BlockchainProperties blockchainProperties;

    @Autowired
    Web3j web3j;

    private volatile TokenInfo info;

    /**
     * Reads the token once at startup so a wrong address or network shows up in the log right away.
     * A failure must not stop the app (same as the bet contracts): token operations fail until it is fixed.
     */
    @Override
    public void run(ApplicationArguments args) {
        try {
            TokenInfo token = info();
            log.info("Token {} ({} decimals) at {}", token.symbol(), token.decimals(), token.address());

            String internalAccount = Credentials.create(blockchainProperties.mainAccount().privateKey())
                .getAddress().toLowerCase();
            BigInteger balance = balanceOf(internalAccount);
            log.info("Main account {} holds {} {} (smallest unit: {})", internalAccount,
                toDisplay(balance, token.decimals()), token.symbol(), balance);
        } catch (RuntimeException e) {
            log.error("The token is not available, token features are disabled until it is fixed: {}", e.getMessage());
        }
    }

    @Override
    public TokenInfo info() {
        TokenInfo cached = info;
        if (cached != null) {
            return cached;
        }
        synchronized (this) {
            if (info == null) {
                info = load();
            }
            return info;
        }
    }

    private TokenInfo load() {
        BlockchainProperties.TokenProperties token = blockchainProperties.token();
        String address = token == null ? null : token.address();
        if (address == null || !ADDRESS_PATTERN.matcher(address).matches()) {
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                "blockchain.token.address is not a valid address");
        }
        address = address.toLowerCase();

        try {
            EthGetCode code = web3j.ethGetCode(address, DefaultBlockParameterName.LATEST).send();
            if (code.hasError()) {
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Could not read the token contract");
            }
            String deployed = code.getCode();
            if (deployed == null || deployed.equals("0x") || deployed.equals("0x0")) {
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                    "No contract at " + address + " on chain " + blockchainProperties.network().chainId()
                        + ": check blockchain.token.address and the network");
            }
        } catch (IOException e) {
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Could not reach the blockchain node");
        }

        requirePermit(address);

        String symbol = (String) call(address, new Function("symbol", List.of(),
            List.of(new TypeReference<Utf8String>() {
            }))).get(0).getValue();
        BigInteger decimals = (BigInteger) call(address, new Function("decimals", List.of(),
            List.of(new TypeReference<Uint8>() {
            }))).get(0).getValue();

        return new TokenInfo(address, symbol, decimals.intValueExact());
    }

    /**
     * Wallets hold no ETH and mainAccount pays their fees, which only works with a token that accepts signed
     * approvals (EIP-2612). A plain ERC-20 answers neither call below, so a wrong address fails here at startup
     * instead of at the first bet.
     */
    private void requirePermit(String address) {
        try {
            call(address, new Function("nonces", List.of(new Address("0x0000000000000000000000000000000000000000")),
                List.of(new TypeReference<Uint256>() {
                })));
            call(address, new Function("DOMAIN_SEPARATOR", List.of(), List.of(new TypeReference<Bytes32>() {
            })));
        } catch (BlockBetException e) {
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                "The token at " + address + " does not support permit (EIP-2612): deploy a token that extends ERC20Permit");
        }
    }

    @Override
    public BigInteger balanceOf(String walletAddress) {
        String token = info().address();
        Function function = new Function("balanceOf", List.of(new Address(walletAddress)),
            List.of(new TypeReference<Uint256>() {
            }));
        return (BigInteger) call(token, function).get(0).getValue();
    }

    private List<Type> call(String to, Function function) {
        try {
            EthCall response = web3j.ethCall(
                Transaction.createEthCallTransaction(null, to, FunctionEncoder.encode(function)),
                DefaultBlockParameterName.LATEST).send();
            if (response.hasError()) {
                log.error("Node error calling {} on {}: {}", function.getName(), to, response.getError().getMessage());
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                    "The token contract rejected " + function.getName() + "(): is it an ERC-20?");
            }
            List<Type> out = FunctionReturnDecoder.decode(response.getValue(), function.getOutputParameters());
            if (out.isEmpty()) {
                throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR,
                    "The token contract did not answer " + function.getName() + "(): is it an ERC-20?");
            }
            return out;
        } catch (IOException e) {
            log.error("Could not call {} on the token", function.getName(), e);
            throw new BlockBetException(BlockBetError.BLOCKCHAIN_ERROR, "Could not reach the blockchain node");
        }
    }

    /** Only for the log: 1500000000000000000 with 18 decimals reads 1.5. */
    private static String toDisplay(BigInteger amount, int decimals) {
        return new java.math.BigDecimal(amount).movePointLeft(decimals).stripTrailingZeros().toPlainString();
    }
}
