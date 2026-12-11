package com.dinomic.blockbet.services.impl;

import com.dinomic.blockbet.daos.Account;
import com.dinomic.blockbet.exceptions.BlockBetError;
import com.dinomic.blockbet.exceptions.BlockBetException;
import com.dinomic.blockbet.repositories.IAccountRepo;
import org.junit.jupiter.api.Test;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.util.ReflectionTestUtils;

import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class AccountServiceSignUpTest {
    private final IAccountRepo repo = mock(IAccountRepo.class);
    private final PasswordEncoder encoder = mock(PasswordEncoder.class);
    private final AccountService service = new AccountService();

    AccountServiceSignUpTest() {
        ReflectionTestUtils.setField(service, "accountRepo", repo);
        ReflectionTestUtils.setField(service, "passwordEncoder", encoder);
        when(encoder.encode("secret")).thenReturn("hashed");
    }

    @Test
    void savesANewAccountWithTheEmailAsUsername() {
        when(repo.findByEmail("a@b.c")).thenReturn(Optional.empty());
        when(repo.save(any(Account.class))).thenAnswer(call -> call.getArgument(0));

        Account saved = service.addNewAccount("a@b.c", "secret");

        assertEquals("a@b.c", saved.getEmail());
        assertEquals("a@b.c", saved.getUsername());
        assertEquals("hashed", saved.getPassword());
    }

    @Test
    void rejectsAnEmailThatIsAlreadyRegisteredWithoutTouchingTheDatabase() {
        when(repo.findByEmail("a@b.c")).thenReturn(Optional.of(new Account()));

        BlockBetException e = assertThrows(BlockBetException.class, () -> service.addNewAccount("a@b.c", "secret"));

        assertSame(BlockBetError.EMAIL_ALREADY_EXISTS, e.getError());
        assertEquals(409, e.getError().getCode());
        verify(repo, never()).save(any(Account.class));
    }

    @Test
    void turnsTheUniqueConstraintOfTwoSimultaneousSignUpsIntoTheSameError() {
        when(repo.findByEmail("a@b.c")).thenReturn(Optional.empty());
        when(repo.save(any(Account.class))).thenThrow(new DataIntegrityViolationException("duplicate key"));

        BlockBetException e = assertThrows(BlockBetException.class, () -> service.addNewAccount("a@b.c", "secret"));

        assertSame(BlockBetError.EMAIL_ALREADY_EXISTS, e.getError());
    }
}
