package com.dinomic.blockbet.exceptions;

public enum BlockBetError {
    UNAUTHORIZED(401),
    INVALID_REFRESH_TOKEN(401),
    BLOCKCHAIN_ERROR(500),
    INVALID_REQUEST(400),
    INSUFFICIENT_BALANCE(400),
    WALLET_NOT_FOUND(404),
    WALLET_LIMIT_REACHED(409),
    BB_RECEIPT_NOT_FOUND(404),
    FORBIDDEN(403),
    BET_NOT_FOUND(404),
    BET_REJECTED(409),
    EMAIL_ALREADY_EXISTS(409),
    ACCOUNT_NOT_FOUND(404),
    ROLE_ALREADY_GRANTED(409);

    final int code;

    BlockBetError(int code) {
        this.code = code;
    }

    public int getCode() {
        return code;
    }
}
