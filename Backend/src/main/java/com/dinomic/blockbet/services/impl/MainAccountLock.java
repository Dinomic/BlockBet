package com.dinomic.blockbet.services.impl;

import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import org.springframework.stereotype.Component;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.function.Supplier;

/**
 * Cross-instance locks for what blockchain.mainAccount does, built on PostgreSQL advisory locks (the database
 * is the one thing every backend instance shares).
 * <p>
 * <b>Nonce lock</b> ({@link #withNonce}). web3j reads the account's nonce from the node right before it sends,
 * so two sends from mainAccount that overlap read the same nonce and one is rejected or replaces the other.
 * User wallets are protected by a row lock on the wallet; mainAccount has no row. The lock is held only from
 * "read the nonce" until the node has accepted the transaction into its pool (milliseconds), <b>never</b> while
 * waiting for the block. The node counts pooled transactions in the PENDING nonce, so the next sender gets the
 * next number even though the first one is not mined yet, and many sends share one block.
 * <p>
 * <b>Deploy lock</b> ({@link #withDeployment}). Held for the whole "is the contract there? else deploy and save
 * it" step, which does wait for the block, but only happens once per contract version. It is a different lock
 * from the nonce lock, and a deployment takes the nonce lock inside it, never the other way round, so the two
 * cannot deadlock.
 * <p>
 * Each action runs in its own transaction, so a lock is released as soon as the action ends, not when some
 * outer transaction commits. An action must not take the same lock again: the inner call would use another
 * connection and wait for the lock its own caller holds.
 */
@Component
public class MainAccountLock {
    private static final long NONCE_LOCK_KEY = 0x426C6F636B4E6F6EL;
    private static final long DEPLOY_LOCK_KEY = 0x426C6F636B446570L;

    private final PlatformTransactionManager transactionManager;

    @PersistenceContext
    private EntityManager entityManager;

    public MainAccountLock(PlatformTransactionManager transactionManager) {
        this.transactionManager = transactionManager;
    }

    /** Wrap only the part that reads the nonce and broadcasts; do the receipt wait outside. */
    public <T> T withNonce(Supplier<T> action) {
        return run(NONCE_LOCK_KEY, action);
    }

    public <T> T withDeployment(Supplier<T> action) {
        return run(DEPLOY_LOCK_KEY, action);
    }

    private <T> T run(long key, Supplier<T> action) {
        TransactionTemplate template = new TransactionTemplate(transactionManager);
        template.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
        return template.execute(status -> {
            // pg_advisory_xact_lock returns void, which JPA cannot read, hence the wrapping select.
            entityManager.createNativeQuery("SELECT count(*) FROM (SELECT pg_advisory_xact_lock(:key)) AS locked")
                .setParameter("key", key)
                .getSingleResult();
            return action.get();
        });
    }
}
