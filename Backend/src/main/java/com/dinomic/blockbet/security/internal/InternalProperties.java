package com.dinomic.blockbet.security.internal;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "security.internal")
public record InternalProperties(
    /** What the {@code bb-internal-key} header must hold to call /internal/**. Blank: nobody can. */
    String key
) {
}
