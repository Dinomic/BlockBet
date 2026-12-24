package com.dinomic.blockbet.security;

import com.auth0.jwt.interfaces.DecodedJWT;
import com.dinomic.blockbet.security.filters.JwtAuthenticationFilter;
import com.dinomic.blockbet.security.internal.InternalProperties;
import com.dinomic.blockbet.security.jwt.JwtDecoder;
import com.dinomic.blockbet.security.jwt.JwtProperties;
import com.dinomic.blockbet.security.jwt.JwtSecurityMapper;
import jakarta.servlet.Filter;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.context.annotation.AnnotatedBeanDefinitionReader;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;
import org.springframework.mock.web.MockServletContext;
import org.springframework.security.authentication.AuthenticationProvider;
import org.springframework.security.core.authority.AuthorityUtils;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.context.support.GenericWebApplicationContext;
import org.springframework.web.servlet.config.annotation.EnableWebMvc;

import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/** Runs the real {@link SecurityConfig} chain in front of stub endpoints: no database or blockchain node needed. */
class InternalKeySecurityTest {
    private static final String KEY = "test-internal-key";
    private static final String INTERNAL = "/internal/accounts/bookie";

    private final AtomicInteger internalCalls = new AtomicInteger();
    private GenericWebApplicationContext context;
    private MockMvc mvc;

    @BeforeEach
    void setUp() {
        start(KEY);
    }

    @AfterEach
    void tearDown() {
        context.close();
    }

    @Test
    void rightKeyReachesTheEndpoint() throws Exception {
        mvc.perform(post(INTERNAL).header("bb-internal-key", KEY)).andExpect(status().isOk());

        assertEquals(1, internalCalls.get());
    }

    @Test
    void missingOrWrongKeyIsRefused() throws Exception {
        mvc.perform(post(INTERNAL)).andExpect(status().isUnauthorized());
        mvc.perform(post(INTERNAL).header("bb-internal-key", KEY + "x")).andExpect(status().isUnauthorized());
        mvc.perform(post(INTERNAL).header("bb-internal-key", "")).andExpect(status().isUnauthorized());

        assertEquals(0, internalCalls.get());
    }

    @Test
    void anAccessTokenAloneDoesNotOpenInternalEndpoints() throws Exception {
        mvc.perform(post(INTERNAL).header("Authorization", "Bearer token")).andExpect(status().isForbidden());

        assertEquals(0, internalCalls.get());
    }

    @Test
    void theKeyIsNotALoginElsewhere() throws Exception {
        mvc.perform(get("/blockbet/infos").header("bb-internal-key", KEY)).andExpect(status().isUnauthorized());
    }

    @Test
    void withoutAConfiguredKeyNobodyGetsIn() throws Exception {
        context.close();
        start("");

        mvc.perform(post(INTERNAL).header("bb-internal-key", "")).andExpect(status().isUnauthorized());
        mvc.perform(post(INTERNAL).header("bb-internal-key", KEY)).andExpect(status().isUnauthorized());

        assertEquals(0, internalCalls.get());
    }

    private void start(String configuredKey) {
        context = new GenericWebApplicationContext(new MockServletContext());
        context.registerBean(InternalProperties.class, () -> new InternalProperties(configuredKey));
        context.registerBean(Stubs.class, () -> new Stubs(internalCalls));
        new AnnotatedBeanDefinitionReader(context).register(Beans.class);
        context.refresh();
        mvc = MockMvcBuilders.webAppContextSetup(context)
            .addFilters(context.getBean("springSecurityFilterChain", Filter.class))
            .build();
    }

    @Configuration
    @EnableWebMvc
    @Import(SecurityConfig.class)
    static class Beans {
        private final DecodedJWT jwt = mock(DecodedJWT.class);

        /** Only so that Spring can fill the field of the mocked mapper. */
        @Bean
        JwtProperties jwtProperties() {
            return new JwtProperties("unused", 15, 7, "blockbet");
        }

        @Bean
        JwtDecoder jwtDecoder() {
            JwtDecoder decoder = mock(JwtDecoder.class);
            when(decoder.decodedJWT("token")).thenReturn(jwt);
            return decoder;
        }

        /** A token that verifies and carries every role, ROLE_INTERNAL included. */
        @Bean
        JwtSecurityMapper jwtSecurityMapper() {
            BlockBetUserDetails user = mock(BlockBetUserDetails.class);
            doReturn(AuthorityUtils.createAuthorityList("ROLE_BETTOR", "ROLE_BOOKIE", "ROLE_INTERNAL"))
                .when(user).getAuthorities();
            JwtSecurityMapper mapper = mock(JwtSecurityMapper.class);
            when(mapper.decodedJwtToBlockBetUserDetail(jwt)).thenReturn(user);
            return mapper;
        }

        @Bean
        JwtAuthenticationFilter jwtAuthenticationFilter() {
            return new JwtAuthenticationFilter();
        }

        @Bean
        AuthenticationProvider authenticationProvider() {
            return mock(AuthenticationProvider.class);
        }

        @Bean
        BlockBetAuthenticationEntryPoint authenticationEntryPoint() {
            return new BlockBetAuthenticationEntryPoint();
        }
    }

    @RestController
    static class Stubs {
        private final AtomicInteger internalCalls;

        Stubs(AtomicInteger internalCalls) {
            this.internalCalls = internalCalls;
        }

        @PostMapping(INTERNAL)
        Map<String, String> internal() {
            internalCalls.incrementAndGet();
            return Map.of();
        }

        @GetMapping("/blockbet/infos")
        Map<String, String> infos() {
            return Map.of();
        }
    }
}
