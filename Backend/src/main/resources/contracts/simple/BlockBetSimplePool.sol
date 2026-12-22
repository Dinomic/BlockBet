// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// The part of ERC-20 this contract uses. The token is fixed at deployment (the BlockBet token, TOKEN_ADDRESS).
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/**
 * Simple pool betting markets with 2 to 5 options (BetContractType.MULTIPLE_OPTION_SIMPLE_POOL), staked in one
 * ERC-20 token. One deployed contract holds many markets; every market has its own number of options.
 *
 * Compile (the backend deploys BlockBetSimplePool.bin with the token address as constructor argument):
 *   solc --optimize --bin --abi --overwrite -o <out> BlockBetSimplePool.sol
 *
 * Options are numbered from 1 (1 = A, 2 = B, ... 5 = E); 0 means "none" (no winner yet / no bet).
 *
 * Rules:
 *  - the bookie creates a market: the names of its 2 to 5 options, the fixed stake every bettor pays (in the
 *    token's smallest unit), and how long betting stays open
 *  - a bettor address can bet once per market, on one option. placeBet takes the stake with transferFrom, so the
 *    bettor must have approved this contract for at least the stake first
 *  - after the close time nobody can bet; only the bookie can then pick the winning option
 *  - on resolve, the pool is split equally between the addresses that bet on the winning option. The division
 *    remainder goes to the internal account at once (InternalPayout event); if nobody bet on the winner, the whole
 *    pool does. Winners are not paid by resolve: each one calls claim() and pays the gas of their own payment.
 *  - the internal account is whoever deploys the contract.
 *  - if the bookie has not resolved RESOLVE_DEADLINE after the close time, only the internal account can mark the
 *    market refunded (refundExpired); every bettor then gets their stake back with claim().
 *    Flagging such bets for the internal team (CAUTION) is done off-chain.
 */
contract BlockBetSimplePool {
    // Derived, see _status(): OPEN -> CLOSED (betting time is over, waiting for the result) -> RESOLVED / REFUNDED.
    enum Status { OPEN, CLOSED, RESOLVED, REFUNDED }

    struct Market {
        address bookie;
        bool settled;
        bool refunded;
        uint8 winner;
        string[] options;
        uint256 stake;
        uint256 closeTime;
        uint256 bettorCount;
        uint256 payoutEach;               // what each winner can claim, set by resolve
        mapping(uint8 => uint256) counts; // bettors per option
    }

    uint256 public constant MIN_OPTIONS = 2;
    uint256 public constant MAX_OPTIONS = 5;
    uint256 public constant MAX_DURATION = 365 days;
    uint256 public constant RESOLVE_DEADLINE = 7 days;

    IERC20 public immutable token;

    /// Receives the division remainder and the pool of bets nobody won; the only one that can call refundExpired.
    address public immutable internalAccount;

    uint256 public marketCount;
    mapping(uint256 => Market) private markets;
    mapping(uint256 => mapping(address => uint8)) private choices;
    mapping(uint256 => mapping(address => bool)) public claimed;

    event BetCreated(uint256 indexed betId, address indexed bookie, uint256 stake, uint256 closeTime);
    event BetPlaced(uint256 indexed betId, address indexed bettor, uint8 option);
    event BetResolved(uint256 indexed betId, uint8 winner, uint256 payoutEach, uint256 winners);
    event BetRefunded(uint256 indexed betId);
    /// Emitted whenever part of a pool goes to the internal account, so the backend can log it.
    event InternalPayout(uint256 indexed betId, address indexed to, uint256 amount);
    /// A winner took their share (refund = false) or a bettor took their stake back (refund = true).
    event Claimed(uint256 indexed betId, address indexed to, uint256 amount, bool refund);

    modifier exists(uint256 betId) {
        require(betId > 0 && betId <= marketCount, "Bet not found");
        _;
    }

    constructor(address token_) {
        // _safeCall accepts an empty answer, which an address without code would also give
        require(token_.code.length > 0, "Token must be a contract");
        token = IERC20(token_);
        internalAccount = msg.sender;
    }

    function createBet(
        string[] calldata options,
        uint256 stake,
        uint256 durationSeconds
    ) external returns (uint256 betId) {
        require(options.length >= MIN_OPTIONS && options.length <= MAX_OPTIONS, "Between 2 and 5 options");
        for (uint256 i = 0; i < options.length; i++) {
            require(bytes(options[i]).length > 0, "Option names required");
        }
        require(stake > 0, "Stake must be positive");
        require(durationSeconds > 0 && durationSeconds <= MAX_DURATION, "Invalid duration");

        betId = ++marketCount;
        Market storage m = markets[betId];
        m.bookie = msg.sender;
        for (uint256 i = 0; i < options.length; i++) {
            m.options.push(options[i]);
        }
        m.stake = stake;
        m.closeTime = block.timestamp + durationSeconds;

        emit BetCreated(betId, msg.sender, stake, m.closeTime);
    }

    function placeBet(uint256 betId, uint8 option) external exists(betId) {
        Market storage m = markets[betId];
        require(option >= 1 && option <= m.options.length, "Invalid option");
        require(!m.settled, "Bet already settled");
        require(block.timestamp < m.closeTime, "Betting closed");
        require(choices[betId][msg.sender] == 0, "Already bet");

        choices[betId][msg.sender] = option;
        m.counts[option]++;
        m.bettorCount++;

        _safeCall(abi.encodeCall(IERC20.transferFrom, (msg.sender, address(this), m.stake)), "Stake transfer failed");

        emit BetPlaced(betId, msg.sender, option);
    }

    function resolve(uint256 betId, uint8 winner) external exists(betId) {
        Market storage m = markets[betId];
        require(msg.sender == m.bookie, "Only the bookie can resolve");
        require(!m.settled, "Bet already settled");
        require(block.timestamp >= m.closeTime, "Betting still open");
        require(winner >= 1 && winner <= m.options.length, "Invalid winner");

        m.settled = true;
        m.winner = winner;

        uint256 count = m.counts[winner];
        uint256 pool = m.stake * m.bettorCount;
        uint256 toInternal;
        if (count == 0) {
            // nobody picked the winning option: the whole pool goes to the internal account
            toInternal = pool;
        } else {
            m.payoutEach = pool / count;
            toInternal = pool - m.payoutEach * count;
        }
        if (toInternal > 0) {
            _safeCall(abi.encodeCall(IERC20.transfer, (internalAccount, toInternal)), "Internal payout failed");
            emit InternalPayout(betId, internalAccount, toInternal);
        }

        emit BetResolved(betId, winner, m.payoutEach, count);
    }

    /// Internal team only: lets every bettor of a bet the bookie left unresolved for RESOLVE_DEADLINE claim their stake back.
    function refundExpired(uint256 betId) external exists(betId) {
        Market storage m = markets[betId];
        require(msg.sender == internalAccount, "Only the internal account can refund");
        require(!m.settled, "Bet already settled");
        require(block.timestamp >= m.closeTime + RESOLVE_DEADLINE, "Bookie still has time");

        m.settled = true;
        m.refunded = true;

        emit BetRefunded(betId);
    }

    /// Pays the caller what they are owed on a settled bet: their share if they won, their stake if it was refunded.
    function claim(uint256 betId) external exists(betId) returns (uint256 amount) {
        Market storage m = markets[betId];
        require(m.settled, "Bet not settled yet");
        require(choices[betId][msg.sender] != 0, "You did not bet on this bet");
        require(!claimed[betId][msg.sender], "Already claimed");
        amount = _owed(betId, m, msg.sender);
        require(amount > 0, "Nothing to claim");

        claimed[betId][msg.sender] = true;
        _safeCall(abi.encodeCall(IERC20.transfer, (msg.sender, amount)), "Payout transfer failed");

        emit Claimed(betId, msg.sender, amount, m.refunded);
    }

    // ----- views -----

    function getMarket(uint256 betId) external view exists(betId)
        returns (address bookie, string[] memory options, uint256 stake, uint256 closeTime)
    {
        Market storage m = markets[betId];
        return (m.bookie, m.options, m.stake, m.closeTime);
    }

    /// counts[i] = number of addresses that bet on option i + 1; payoutEach = what each winner can claim.
    function getState(uint256 betId) external view exists(betId)
        returns (uint8 state, uint8 winner, uint256[] memory counts, uint256 payoutEach)
    {
        Market storage m = markets[betId];
        counts = new uint256[](m.options.length);
        for (uint256 i = 0; i < counts.length; i++) {
            counts[i] = m.counts[uint8(i + 1)];
        }
        return (uint8(_status(m)), m.winner, counts, m.payoutEach);
    }

    function choiceOf(uint256 betId, address bettor) external view exists(betId) returns (uint8) {
        return choices[betId][bettor];
    }

    /// What claim() would pay this address now (0 if nothing, or already claimed).
    function claimable(uint256 betId, address bettor) external view exists(betId) returns (uint256) {
        Market storage m = markets[betId];
        if (!m.settled || choices[betId][bettor] == 0 || claimed[betId][bettor]) {
            return 0;
        }
        return _owed(betId, m, bettor);
    }

    // ----- internals -----

    function _owed(uint256 betId, Market storage m, address bettor) private view returns (uint256) {
        if (m.refunded) return m.stake;
        return choices[betId][bettor] == m.winner ? m.payoutEach : 0;
    }

    function _status(Market storage m) private view returns (Status) {
        if (m.refunded) return Status.REFUNDED;
        if (m.settled) return Status.RESOLVED;
        if (block.timestamp >= m.closeTime) return Status.CLOSED;
        return Status.OPEN;
    }

    /// Calls the token and reverts unless it succeeded; also accepts tokens whose transfer returns nothing.
    function _safeCall(bytes memory data, string memory reason) private {
        (bool ok, bytes memory ret) = address(token).call(data);
        require(ok && (ret.length == 0 || abi.decode(ret, (bool))), reason);
    }
}
