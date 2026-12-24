package com.dinomic.blockbet.security.filters;

import com.dinomic.blockbet.security.internal.InternalProperties;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.apache.commons.lang3.StringUtils;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.AuthorityUtils;
import org.springframework.security.core.context.SecurityContext;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.web.servlet.util.matcher.PathPatternRequestMatcher;
import org.springframework.security.web.util.matcher.RequestMatcher;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/**
 * Authenticates calls to /internal/** by the {@code bb-internal-key} header. No account is involved: a request with
 * the right key gets {@link #AUTHORITY}, which no access token can give.
 * <p>
 * Deliberately not a bean: a {@code Filter} bean is also registered on the whole servlet container, and this one
 * belongs to the security chain only.
 */
public class InternalKeyFilter extends OncePerRequestFilter {
    public static final String HEADER = "bb-internal-key";
    public static final String AUTHORITY = "INTERNAL_KEY";
    public static final String PATH = "/internal/**";

    private static final Logger log = LoggerFactory.getLogger(InternalKeyFilter.class);

    private final RequestMatcher internalPaths = PathPatternRequestMatcher.pathPattern(PATH);
    private final byte[] key;

    public InternalKeyFilter(InternalProperties properties) {
        if (StringUtils.isBlank(properties.key())) {
            log.warn("security.internal.key is not set: every {} request is refused", PATH);
            this.key = null;
        } else {
            this.key = properties.key().getBytes(StandardCharsets.UTF_8);
        }
    }

    /** Only internal paths: elsewhere the key must not count as being logged in. */
    @Override
    protected boolean shouldNotFilter(HttpServletRequest request) {
        return !internalPaths.matches(request);
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain filterChain)
            throws ServletException, IOException {
        String given = request.getHeader(HEADER);
        if (given != null) {
            // isEqual takes the same time wherever the first wrong byte is, so the key cannot be guessed by timing.
            if (key != null && MessageDigest.isEqual(key, given.getBytes(StandardCharsets.UTF_8))) {
                SecurityContext context = SecurityContextHolder.createEmptyContext();
                context.setAuthentication(UsernamePasswordAuthenticationToken.authenticated(
                    "internal", null, AuthorityUtils.createAuthorityList(AUTHORITY)));
                SecurityContextHolder.setContext(context);
            } else {
                log.warn("Refused {} {}: wrong {} header", request.getMethod(), request.getRequestURI(), HEADER);
            }
        }

        filterChain.doFilter(request, response);
    }
}
