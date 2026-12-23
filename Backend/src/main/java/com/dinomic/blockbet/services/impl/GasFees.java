package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Component;
import org.web3j.crypto.Credentials;
import org.web3j.crypto.RawTransaction;
import org.web3j.crypto.TransactionEncoder;
import org.web3j.protocol.Web3j;
import org.web3j.protocol.core.DefaultBlockParameterName;
import org.web3j.protocol.core.methods.response.EthBlock;
import org.web3j.protocol.core.methods.response.EthMaxPriorityFeePerGas;
import org.web3j.utils.Convert;
import org.web3j.utils.Numeric;

import java.io.IOException;
import java.math.BigDecimal;
import java.math.BigInteger;

/**
 * Fees of the EIP-1559 transactions the backend signs (wallets and mainAccount alike).
 *
 * <p>A legacy transaction priced at {@code eth_gasPrice} has almost no headroom: when the base fee goes up before it
 * is mined (up to 12.5% a block), it waits in the node's pool and the 60 s receipt wait gives up. Here the cap is
 * {@code 2 × baseFee + tip}, which survives about six full blocks in a row (1.125^6 ≈ 2). The sender only pays the
 * base fee of the block that mines it plus the tip; the unused part of the cap is never charged.
 */
@Component
public class GasFees {
    /** Lowest tip sent: on Sepolia a tip close to zero can leave a transaction unpicked. */
    static final BigInteger MIN_PRIORITY_FEE = Convert.toWei("1", Convert.Unit.GWEI).toBigInteger();

    @Autowired
    Web3j web3j;

    /** Per-gas fees of one transaction, in wei. */
    public record Fees(BigInteger baseFee, BigInteger maxPriorityFeePerGas, BigInteger maxFeePerGas) {
        /** The most the transaction can cost: what the node wants the sender to hold. */
        public BigInteger maxCost(BigInteger gasLimit) {
            return gasLimit.multiply(maxFeePerGas);
        }
    }

    /** Fees from the latest block's base fee and the node's suggested tip. */
    public Fees current() throws IOException {
        EthBlock.Block latest = web3j.ethGetBlockByNumber(DefaultBlockParameterName.LATEST, false).send().getBlock();
        if (latest == null || latest.getBaseFeePerGasRaw() == null) {
            throw new IOException("The node did not return the base fee of the latest block");
        }
        EthMaxPriorityFeePerGas tip = web3j.ethMaxPriorityFeePerGas().send();
        return compute(latest.getBaseFeePerGas(), tip.hasError() ? null : tip.getMaxPriorityFeePerGas());
    }

    /** Tip = the suggested one, at least {@link #MIN_PRIORITY_FEE}; cap = 2 × baseFee + tip. */
    static Fees compute(BigInteger baseFee, BigInteger suggestedTip) {
        BigInteger tip = suggestedTip == null ? MIN_PRIORITY_FEE : suggestedTip.max(MIN_PRIORITY_FEE);
        return new Fees(baseFee, tip, baseFee.shiftLeft(1).add(tip));
    }

    /**
     * For a wallet paying its own fees: the node refuses a transaction unless the sender holds
     * {@code gasLimit × maxFeePerGas}, so with a small balance the cap is lowered to what the balance covers.
     * Refused (INSUFFICIENT_BALANCE) when even {@code baseFee + tip} is not covered: such a transaction could not
     * be mined now and would only wait in the pool.
     */
    static Fees fitBalance(Fees fees, BigInteger gasLimit, BigInteger balance) {
        if (balance.compareTo(fees.maxCost(gasLimit)) >= 0) {
            return fees;
        }
        BigInteger affordable = balance.divide(gasLimit);
        BigInteger minimum = fees.baseFee().add(fees.maxPriorityFeePerGas());
        if (affordable.compareTo(minimum) < 0) {
            throw new BlockBetException(BlockBetError.INSUFFICIENT_BALANCE,
                "Not enough ETH to pay the network fee: it needs at least " + toEth(gasLimit.multiply(minimum))
                    + " ETH right now and the wallet has " + toEth(balance) + " ETH");
        }
        return new Fees(fees.baseFee(), fees.maxPriorityFeePerGas(), affordable);
    }

    /** Signs an EIP-1559 transaction; returns the raw transaction as hex. */
    static String sign(Credentials signer, long chainId, BigInteger nonce, BigInteger gasLimit, String to,
                       BigInteger value, String data, Fees fees) {
        RawTransaction raw = RawTransaction.createTransaction(chainId, nonce, gasLimit, to, value, data,
            fees.maxPriorityFeePerGas(), fees.maxFeePerGas());
        return Numeric.toHexString(TransactionEncoder.signMessage(raw, signer));
    }

    static String toEth(BigInteger wei) {
        return Convert.fromWei(new BigDecimal(wei), Convert.Unit.ETHER).stripTrailingZeros().toPlainString();
    }

    static String toGwei(BigInteger wei) {
        return Convert.fromWei(new BigDecimal(wei), Convert.Unit.GWEI).stripTrailingZeros().toPlainString();
    }
}
