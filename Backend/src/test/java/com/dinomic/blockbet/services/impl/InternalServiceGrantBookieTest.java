package com.dinomic.blockbet.services.impl;

import blockbet.openapi.model.AccountRolesResponse;
import blockbet.openapi.model.GrantBookieRequest;
import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.daos.Authority;
import com.dinomic.blockbet.enums.AccountRole;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IAccountRepo;
import org.junit.jupiter.api.Test;
import org.springframework.test.util.ReflectionTestUtils;

import java.math.BigInteger;
import java.util.HashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class InternalServiceGrantBookieTest {
    private static final String EMAIL = "bettor@blockbet.test";
    private static final long ACCOUNT_ID = 7L;

    private final IAccountRepo accountRepo = mock(IAccountRepo.class);
    private final InternalService service = new InternalService();

    InternalServiceGrantBookieTest() {
        ReflectionTestUtils.setField(service, "accountRepo", accountRepo);
    }

    @Test
    void addsTheBookieRoleAndKeepsTheBettorRole() {
        Account account = account(AccountRole.ROLE_BETTOR);

        AccountRolesResponse response = service.handleInternalAccountsBookiePostRequest(request(" " + EMAIL + " "));

        assertEquals(BigInteger.valueOf(ACCOUNT_ID), response.getAccountId());
        assertEquals(EMAIL, response.getEmail());
        assertEquals(List.of("ROLE_BETTOR", "ROLE_BOOKIE"), response.getRoles());
        assertEquals(2, account.getAuthorities().size());
    }

    @Test
    void rejectsAnAccountThatIsAlreadyABookie() {
        Account account = account(AccountRole.ROLE_BETTOR, AccountRole.ROLE_BOOKIE);

        BlockBetException e = assertThrows(BlockBetException.class,
                () -> service.handleInternalAccountsBookiePostRequest(request(EMAIL)));

        assertSame(BlockBetError.ROLE_ALREADY_GRANTED, e.getError());
        assertEquals(2, account.getAuthorities().size());
    }

    @Test
    void rejectsAnAccountWithoutTheBettorRole() {
        Account account = account(AccountRole.ROLE_INTERNAL);

        BlockBetException e = assertThrows(BlockBetException.class,
                () -> service.handleInternalAccountsBookiePostRequest(request(EMAIL)));

        assertSame(BlockBetError.INVALID_REQUEST, e.getError());
        assertEquals(1, account.getAuthorities().size());
    }

    @Test
    void answersNotFoundForAnUnknownEmail() {
        when(accountRepo.findByEmail("nobody@blockbet.test")).thenReturn(Optional.empty());

        BlockBetException e = assertThrows(BlockBetException.class,
                () -> service.handleInternalAccountsBookiePostRequest(request("nobody@blockbet.test")));

        assertSame(BlockBetError.ACCOUNT_NOT_FOUND, e.getError());
    }

    @Test
    void requiresAnEmail() {
        BlockBetException e = assertThrows(BlockBetException.class,
                () -> service.handleInternalAccountsBookiePostRequest(request("  ")));

        assertSame(BlockBetError.INVALID_REQUEST, e.getError());
    }

    private Account account(AccountRole... roles) {
        Account account = new Account();
        ReflectionTestUtils.setField(account, "accountId", ACCOUNT_ID);
        account.setEmail(EMAIL);
        Set<Authority> authorities = new HashSet<>();
        for (AccountRole role : roles) {
            authorities.add(new Authority(account, role));
        }
        account.setAuthorities(authorities);
        when(accountRepo.findByEmail(EMAIL)).thenReturn(Optional.of(account));
        when(accountRepo.findByIdForUpdate(ACCOUNT_ID)).thenReturn(Optional.of(account));
        return account;
    }

    private static GrantBookieRequest request(String email) {
        GrantBookieRequest request = new GrantBookieRequest();
        request.setEmail(email);
        return request;
    }
}
