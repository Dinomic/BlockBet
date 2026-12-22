import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'sandbox_store.dart';

/// An error the mock server answers with, like the backend's `{"message": ...}` bodies.
class _ApiError implements Exception {
  const _ApiError(this.status, this.message);
  final int status;
  final String message;
}

/// A mock of the whole BlockBet REST API that runs inside the app.
///
/// Plugged into Dio in place of the network adapter, so every data source, repository and screen works
/// unchanged: they send the same requests and get answers of the same shape. Data lives in [SandboxStore].
/// There is no blockchain: balances move inside the store and every "transaction" gets a random hash.
class SandboxHttpAdapter implements HttpClientAdapter {
  SandboxHttpAdapter(
    this._store, {
    this.readDelay = const Duration(milliseconds: 250),
    this.writeDelay = const Duration(milliseconds: 900),
  });

  final SandboxStore _store;

  /// Small pauses so loading states look like a real network; zero them in tests.
  final Duration readDelay;
  final Duration writeDelay;

  bool _dirty = false;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final isWrite = options.method.toUpperCase() != 'GET';
    final delay = isWrite ? writeDelay : readDelay;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    await _store.ensureLoaded();

    _dirty = false;
    try {
      final body = _route(options);
      if (_dirty) await _store.save();
      return _reply(200, body);
    } on _ApiError catch (e) {
      // Handlers validate before they change anything, so nothing needs undoing here.
      if (_dirty) await _store.save();
      return _reply(e.status, {'message': e.message});
    }
  }

  ResponseBody _reply(int status, Object? body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  // ---------------------------------------------------------------- routing

  Object? _route(RequestOptions o) {
    final method = o.method.toUpperCase();
    final path = o.path;

    // Public endpoints.
    if (method == 'POST') {
      switch (path) {
        case '/auth/sign-up':
          return _signUp(o);
        case '/auth/login':
          return _login(o);
        case '/auth/refresh':
          return _refresh(o);
        case '/auth/logout':
          return _logout(o);
      }
    }

    final account = _authenticate(o);

    if (path == '/blockbet/infos') {
      if (method == 'GET') return _profileJson(account);
      if (method == 'PUT') return _updateProfile(account, o);
    }
    if (path == '/blockbet/wallets' && method == 'GET') return _listWallets(account);
    if (path == '/blockbet/wallet' && method == 'POST') return _createWallet(account);
    if (path == '/blockbet/transfer-tokens' && method == 'PUT') return _transfer(account, o);
    if (path == '/blockbet/receipts' && method == 'GET') return _receipts(account, o);

    if (path == '/blockbet/bets' && method == 'GET') return _betsPage(o);
    final betMatch = RegExp(r'^/blockbet/bets/(\d+)$').firstMatch(path);
    if (betMatch != null && method == 'GET') {
      return _betJson(_findBet(int.parse(betMatch.group(1)!)), account: account);
    }

    if (path == '/bettor/betting-logs' && method == 'GET') return _logsPage(account, o);
    final placeMatch = RegExp(r'^/bettor/bets/[\w-]+/(\d+)/place$').firstMatch(path);
    if (placeMatch != null && method == 'POST') {
      return _placeBet(account, int.parse(placeMatch.group(1)!), o);
    }
    final claimMatch = RegExp(r'^/bettor/bets/[\w-]+/(\d+)/claim$').firstMatch(path);
    if (claimMatch != null && method == 'POST') {
      return _claim(account, int.parse(claimMatch.group(1)!));
    }

    if (path.startsWith('/bookie/bets/') && method == 'POST') {
      return _createBet(account, o);
    }
    final resultMatch = RegExp(r'^/bookie/bets/[\w-]+/(\d+)/result$').firstMatch(path);
    if (resultMatch != null && method == 'PUT') {
      return _resolveBet(account, int.parse(resultMatch.group(1)!), o);
    }

    throw _ApiError(404, 'Not found in sandbox mode: $method $path');
  }

  // ---------------------------------------------------------------- auth

  static const _roles = ['ROLE_BETTOR', 'ROLE_BOOKIE'];

  Object? _signUp(RequestOptions o) {
    final body = _body(o);
    final email = _normalizeEmail(body['email']);
    final password = body['password'];
    if (email.isEmpty || password is! String || password.isEmpty) {
      throw const _ApiError(400, 'Email and password are required');
    }
    if (_accountByEmail(email) != null) {
      throw const _ApiError(409, 'This email is already registered');
    }
    _store.list('accounts').add({
      'email': email,
      'password': password,
      'profile': <String, dynamic>{},
      'wallets': <Map<String, dynamic>>[],
    });
    _dirty = true;
    return <String, dynamic>{};
  }

  Object? _login(RequestOptions o) {
    final body = _body(o);
    final email = _normalizeEmail(body['email']);
    final account = _accountByEmail(email);
    if (account == null || account['password'] != body['password']) {
      throw const _ApiError(401, 'Invalid email or password');
    }
    return _issueTokens(email);
  }

  Object? _refresh(RequestOptions o) {
    final token = _body(o)['refreshToken'];
    final tokens = _store.db['refreshTokens'] as Map<String, dynamic>;
    final email = token is String ? tokens.remove(token) : null;
    if (email is! String || _accountByEmail(email) == null) {
      throw const _ApiError(401, 'The session expired');
    }
    _dirty = true;
    return _issueTokens(email); // refresh tokens are single use, so the old one is already gone
  }

  Object? _logout(RequestOptions o) {
    final token = _body(o)['refreshToken'];
    if (token is String) {
      (_store.db['refreshTokens'] as Map<String, dynamic>).remove(token);
      _dirty = true;
    }
    return <String, dynamic>{};
  }

  Map<String, dynamic> _issueTokens(String email) {
    final refresh = 'sbx-${SandboxStore.randomHex(24)}';
    (_store.db['refreshTokens'] as Map<String, dynamic>)[refresh] = email;
    _dirty = true;
    return {'accessToken': _jwt(email), 'refreshToken': refresh};
  }

  /// An unsigned token with the claims the app reads (`email`, `roles`). It only ever stays on this phone.
  String _jwt(String email) {
    String part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return '${part({'alg': 'none', 'typ': 'JWT'})}.'
        '${part({'sub': email, 'email': email, 'roles': _roles, 'iat': now, 'exp': now + 15 * 60})}.sandbox';
  }

  Map<String, dynamic> _authenticate(RequestOptions o) {
    final header = o.headers['Authorization'];
    if (header is! String || !header.startsWith('Bearer ')) {
      throw const _ApiError(401, 'Log in first');
    }
    final parts = header.substring(7).split('.');
    String? email;
    if (parts.length == 3) {
      try {
        final claims = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
        if (claims is Map && claims['email'] is String) email = claims['email'] as String;
      } catch (_) {
        email = null;
      }
    }
    final account = email == null ? null : _accountByEmail(email);
    if (account == null) throw const _ApiError(401, 'Log in again');
    return account;
  }

  // ---------------------------------------------------------------- profile

  Object? _profileJson(Map<String, dynamic> account) {
    final p = Map<String, dynamic>.from(account['profile'] as Map);
    return {
      'email': account['email'],
      'name': p['name'],
      'displayName': p['displayName'],
      'avatarUrl': p['avatarUrl'],
      'phone': p['phone'],
      'address': p['address'],
      'nationality': p['nationality'],
      'dateOfBirth': p['dateOfBirth'],
      'gender': p['gender'],
    };
  }

  Object? _updateProfile(Map<String, dynamic> account, RequestOptions o) {
    final body = _body(o);
    final profile = account['profile'] as Map<String, dynamic>;
    const fields = ['displayName', 'avatarUrl', 'phone', 'address', 'nationality', 'dateOfBirth', 'gender'];
    for (final field in fields) {
      if (!body.containsKey(field)) continue;
      final value = body[field];
      if (value is String) {
        final trimmed = value.trim();
        profile[field] = trimmed.isEmpty ? null : (field == 'nationality' ? trimmed.toUpperCase() : trimmed);
      } else {
        profile[field] = value;
      }
    }
    _dirty = true;
    return _profileJson(account);
  }

  // ---------------------------------------------------------------- wallets

  static const _maxWallets = 5;

  List<Map<String, dynamic>> _wallets(Map<String, dynamic> account) =>
      (account['wallets'] as List).cast<Map<String, dynamic>>();

  Object? _listWallets(Map<String, dynamic> account) => {
        'wallets': [
          for (final w in _wallets(account))
            {
              'address': w['address'],
              'publicKey': w['publicKey'],
              'balance': w['balance'],
              'gasBalance': w['gasBalance'] ?? '0',
            },
        ],
      };

  Object? _createWallet(Map<String, dynamic> account) {
    final wallets = _wallets(account);
    if (wallets.length >= _maxWallets) {
      throw const _ApiError(409, 'You can have at most $_maxWallets wallets');
    }
    // Like the backend: only an account's first 2 wallets get 0.005 ETH for fees.
    final withGas = wallets.length < 2;
    final wallet = {
      'address': SandboxStore.randomAddress(),
      'publicKey': '0x${SandboxStore.randomHex(64)}',
      'balance': SandboxStore.walletFunding.toString(),
      'gasBalance': withGas ? '5000000000000000' : '0',
    };
    wallets.add(wallet);
    _addReceipt(
      hash: SandboxStore.randomHash(),
      from: SandboxStore.faucetAddress,
      to: wallet['address']!,
      type: 'FUNDING',
      amount: SandboxStore.walletFunding,
    );
    if (withGas) {
      _addReceipt(
        hash: SandboxStore.randomHash(),
        from: SandboxStore.faucetAddress,
        to: wallet['address']!,
        type: 'GAS_FUNDING',
        amount: BigInt.parse(wallet['gasBalance']!),
      );
    }
    _dirty = true;
    return {
      'address': wallet['address'],
      'publicKey': wallet['publicKey'],
      'funded': true,
      'gasFunded': withGas,
    };
  }

  Map<String, dynamic>? _walletByAddress(String address) {
    final wanted = address.toLowerCase();
    for (final account in _store.list('accounts')) {
      for (final w in _wallets(account)) {
        if ((w['address'] as String).toLowerCase() == wanted) return w;
      }
    }
    return null;
  }

  Map<String, dynamic> _ownWallet(Map<String, dynamic> account, Object? address) {
    if (address is! String) throw const _ApiError(400, 'fromAddress is required');
    final wanted = address.toLowerCase();
    for (final w in _wallets(account)) {
      if ((w['address'] as String).toLowerCase() == wanted) return w;
    }
    throw const _ApiError(404, 'Wallet not found');
  }

  Object? _transfer(Map<String, dynamic> account, RequestOptions o) {
    final body = _body(o);
    final to = body['toAddress'];
    final key = body['idempotencyKey'];
    final amount = _rawBigInt(o, 'amount');
    final from = _ownWallet(account, body['fromAddress']);

    final transfers = _store.db['transfers'] as Map<String, dynamic>;
    if (key is String && transfers.containsKey(key)) {
      return {'txHash': transfers[key]}; // the same request again: same transaction, nothing moves twice
    }
    if (to is! String || !RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(to)) {
      throw const _ApiError(400, 'toAddress is not a valid address');
    }
    if (amount == null || amount <= BigInt.zero) {
      throw const _ApiError(400, 'amount must be greater than 0');
    }
    final balance = BigInt.parse(from['balance'] as String);
    if (amount > balance) throw const _ApiError(400, 'Insufficient balance');

    from['balance'] = (balance - amount).toString();
    final target = _walletByAddress(to);
    if (target != null) {
      target['balance'] = (BigInt.parse(target['balance'] as String) + amount).toString();
    }
    final hash = SandboxStore.randomHash();
    _addReceipt(hash: hash, from: from['address'] as String, to: to.toLowerCase(), type: 'TOKEN_TRANSFER', amount: amount);
    if (key is String) transfers[key] = hash;
    _dirty = true;
    return {'txHash': hash};
  }

  // ---------------------------------------------------------------- receipts

  void _addReceipt({
    required String hash,
    required String from,
    required String to,
    required String type,
    required BigInt amount,
    bool success = true,
  }) {
    final block = (_store.db['blockNumber'] as num).toInt() + 1;
    _store.db['blockNumber'] = block;
    _store.list('receipts').add({
      'hash': hash,
      'fromAddress': from.toLowerCase(),
      'toAddress': to.toLowerCase(),
      'transactionType': type,
      'success': success,
      'blockHash': SandboxStore.randomHash(),
      'blockNumber': block.toString(),
      'gasUsed': '21000',
      'effectiveGasPrice': '1000000000',
      'amount': amount.toString(),
    });
  }

  Object? _receipts(Map<String, dynamic> account, RequestOptions o) {
    final mine = {for (final w in _wallets(account)) (w['address'] as String).toLowerCase()};
    final all = _store
        .list('receipts')
        .where((r) => mine.contains(r['fromAddress']) || mine.contains(r['toAddress']))
        .toList()
        .reversed
        .toList();
    final (offset, limit) = _paging(o);
    return {
      'offset': offset,
      'limit': limit,
      'total': all.length,
      'result': _slice(all, offset, limit),
    };
  }

  // ---------------------------------------------------------------- bets

  static const _sevenDays = Duration(days: 7);
  static const _maxDuration = Duration(days: 365);

  Map<String, dynamic> _findBet(int id) {
    for (final b in _store.list('bets')) {
      if (b['betId'] == id) return b;
    }
    throw const _ApiError(404, 'Bet not found');
  }

  List<Map<String, dynamic>> _participants(int betId) =>
      _store.list('participants').where((p) => p['betId'] == betId).toList();

  String _status(Map<String, dynamic> bet) {
    if (bet['resolved'] == true) return 'RESOLVED';
    final close = DateTime.parse(bet['closeTime'] as String);
    final now = DateTime.now().toUtc();
    if (now.isBefore(close)) return 'OPEN';
    return now.isAfter(close.add(_sevenDays)) ? 'CAUTION' : 'CLOSED';
  }

  /// What the participant can claim now, like the contract's `claimable`.
  BigInt _claimable(Map<String, dynamic> bet, Map<String, dynamic> participant) {
    if (bet['resolved'] != true || participant['claimed'] == true) return BigInt.zero;
    if (participant['option'] != bet['winner']) return BigInt.zero;
    return BigInt.parse((bet['payoutEach'] as String?) ?? '0');
  }

  /// [account] adds the caller's own part (only the bet detail does, like the backend).
  Map<String, dynamic> _betJson(Map<String, dynamic> bet, {Map<String, dynamic>? account}) {
    final id = bet['betId'] as int;
    final names = (bet['options'] as List).cast<String>();
    final parts = _participants(id);
    final stake = BigInt.parse(bet['stake'] as String);
    final mine = account == null ? null : parts.where((p) => p['email'] == account['email']).firstOrNull;
    return {
      'payoutEach': (bet['payoutEach'] as String?) ?? '0',
      if (mine != null) ...{
        'myWalletAddress': mine['wallet'],
        'myOption': mine['option'],
        'claimable': _claimable(bet, mine).toString(),
        'claimed': mine['claimed'] == true,
      },
      'betId': id,
      'title': bet['title'],
      'description': bet['description'],
      'imageUrl': bet['imageUrl'],
      'bookieAddress': bet['bookieAddress'],
      'options': [
        for (var i = 0; i < names.length; i++)
          {
            'option': String.fromCharCode(65 + i),
            'name': names[i],
            'bettors': parts.where((p) => p['option'] == String.fromCharCode(65 + i)).length,
          },
      ],
      'stake': stake.toString(),
      'pool': (stake * BigInt.from(parts.length)).toString(),
      'status': _status(bet),
      'closeTime': bet['closeTime'],
      'winner': bet['winner'],
      'createdAt': bet['createdAt'],
    };
  }

  Object? _betsPage(RequestOptions o) {
    final bets = _store.list('bets').toList().reversed.toList(); // newest first
    final (offset, limit) = _paging(o);
    return {
      'offset': offset,
      'limit': limit,
      'total': bets.length,
      'result': [for (final b in _slice(bets, offset, limit)) _betJson(b)],
    };
  }

  Object? _createBet(Map<String, dynamic> account, RequestOptions o) {
    final body = _body(o);
    final title = (body['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) throw const _ApiError(400, 'title is required');

    final rawOptions = body['options'];
    final names = rawOptions is List ? [for (final n in rawOptions) (n?.toString() ?? '').trim()] : <String>[];
    if (names.length < 2 || names.length > 5) {
      throw const _ApiError(400, 'options must have between 2 and 5 names');
    }
    if (names.any((n) => n.isEmpty)) throw const _ApiError(400, 'Option names cannot be empty');
    if (names.any((n) => utf8.encode(n).length > 64)) {
      throw const _ApiError(400, 'An option name can be at most 64 bytes');
    }
    if (names.map((n) => n.toLowerCase()).toSet().length != names.length) {
      throw const _ApiError(400, 'The option names must be different');
    }

    final stake = _rawBigInt(o, 'stake');
    if (stake == null || stake <= BigInt.zero) throw const _ApiError(400, 'stake must be greater than 0');
    final seconds = body['durationSeconds'];
    if (seconds is! num || seconds <= 0 || Duration(seconds: seconds.toInt()) > _maxDuration) {
      throw const _ApiError(400, 'durationSeconds must be between 1 and 31536000');
    }
    final wallet = _ownWallet(account, body['fromAddress']);

    final now = DateTime.now().toUtc();
    final id = _store.nextId('nextBetId');
    final hash = SandboxStore.randomHash();
    String? text(Object? v) {
      final t = (v as String?)?.trim() ?? '';
      return t.isEmpty ? null : t;
    }

    _store.list('bets').add({
      'betId': id,
      'title': title,
      'description': text(body['description']),
      'imageUrl': text(body['imageUrl']),
      'bookieAddress': wallet['address'],
      'options': names,
      'stake': stake.toString(),
      'closeTime': now.add(Duration(seconds: seconds.toInt())).toIso8601String(),
      'createdAt': now.toIso8601String(),
      'winner': null,
      'resolved': false,
    });
    _log(
      action: 'BET_CREATED',
      betId: id,
      email: account['email'] as String,
      wallet: wallet['address'] as String,
      amount: stake,
      txHash: hash,
      detail: 'title=$title; options=${names.join(' | ')}; durationSeconds=${seconds.toInt()}',
    );
    _dirty = true;
    return {'betId': id, 'txHash': hash};
  }

  Object? _placeBet(Map<String, dynamic> account, int betId, RequestOptions o) {
    final body = _body(o);
    final option = body['option'];
    if (option is! String || option.isEmpty) throw const _ApiError(400, 'option is required');

    final bet = _findBet(betId);
    final email = account['email'] as String;
    if (_participants(betId).any((p) => p['email'] == email)) {
      throw const _ApiError(409, 'You have already bet on this bet');
    }
    final wallet = _ownWallet(account, body['fromAddress']);
    if (_status(bet) != 'OPEN') throw const _ApiError(409, 'Betting is closed for this bet');

    final names = (bet['options'] as List).cast<String>();
    final index = option.codeUnitAt(0) - 65;
    if (option.length != 1 || index < 0 || index >= names.length) {
      throw _ApiError(400, 'This bet only has the options A to ${String.fromCharCode(64 + names.length)}');
    }

    final stake = BigInt.parse(bet['stake'] as String);
    final balance = BigInt.parse(wallet['balance'] as String);
    if (balance < stake) throw const _ApiError(400, 'Insufficient balance');

    wallet['balance'] = (balance - stake).toString();
    final hash = SandboxStore.randomHash();
    _store.list('participants').add({
      'betId': betId,
      'email': email,
      'wallet': wallet['address'],
      'option': option,
      'txHash': hash,
    });
    _addReceipt(
      hash: hash,
      from: wallet['address'] as String,
      to: SandboxStore.contractAddress,
      type: 'BET_STAKE',
      amount: stake,
    );
    _log(
      action: 'BET_PLACED',
      betId: betId,
      email: email,
      wallet: wallet['address'] as String,
      option: option,
      amount: stake,
      txHash: hash,
    );
    _dirty = true;
    return {'txHash': hash};
  }

  /// Like the contract: the pool is split evenly between the winners, who each claim their share later; the
  /// remainder (or the whole pool when nobody picked the winner) goes to the internal account now. Unlike the
  /// real contract, the bookie may resolve before the closing time, so a sandbox bet can be finished without waiting.
  Object? _resolveBet(Map<String, dynamic> account, int betId, RequestOptions o) {
    final winner = _body(o)['winner'];
    if (winner is! String || winner.isEmpty) throw const _ApiError(400, 'winner is required');

    final bet = _findBet(betId);
    final bookie = (bet['bookieAddress'] as String).toLowerCase();
    final owns = _wallets(account).any((w) => (w['address'] as String).toLowerCase() == bookie);
    if (!owns) throw const _ApiError(403, 'Only the bookie of this bet can resolve it');
    if (bet['resolved'] == true) throw const _ApiError(409, 'This bet is already resolved');

    final names = (bet['options'] as List).cast<String>();
    final index = winner.codeUnitAt(0) - 65;
    if (winner.length != 1 || index < 0 || index >= names.length) {
      throw const _ApiError(400, 'Invalid winner');
    }

    final stake = BigInt.parse(bet['stake'] as String);
    final parts = _participants(betId);
    final pool = stake * BigInt.from(parts.length);
    final winners = parts.where((p) => p['option'] == winner).toList();
    final hash = SandboxStore.randomHash();

    final share = winners.isEmpty ? BigInt.zero : pool ~/ BigInt.from(winners.length);
    final rest = pool - share * BigInt.from(winners.length);
    if (rest > BigInt.zero) {
      _addReceipt(
        hash: hash,
        from: SandboxStore.contractAddress,
        to: SandboxStore.internalAddress,
        type: 'BET_INTERNAL_PAYOUT',
        amount: rest,
      );
    }

    bet['resolved'] = true;
    bet['winner'] = winner;
    bet['payoutEach'] = share.toString();
    _log(
      action: 'BET_RESOLVED',
      betId: betId,
      email: account['email'] as String,
      wallet: bet['bookieAddress'] as String,
      option: winner,
      txHash: hash,
      detail: 'winners=${winners.length}; payoutEach=$share; internalPayout=$rest',
    );
    _dirty = true;
    return {'txHash': hash};
  }

  /// Like the contract's claim: pays the caller's share of a resolved bet into the wallet that bet.
  Object? _claim(Map<String, dynamic> account, int betId) {
    final bet = _findBet(betId);
    final email = account['email'] as String;
    final participant = _participants(betId).where((p) => p['email'] == email).firstOrNull;
    if (participant == null) throw const _ApiError(409, 'You did not bet on this bet');
    if (bet['resolved'] != true) throw const _ApiError(409, 'This bet has no result yet');
    if (participant['claimed'] == true) throw const _ApiError(409, 'You have already claimed on this bet');
    final amount = _claimable(bet, participant);
    if (amount == BigInt.zero) throw const _ApiError(409, 'Your option did not win, there is nothing to claim');

    final address = participant['wallet'] as String;
    final wallet = _walletByAddress(address);
    if (wallet != null) {
      wallet['balance'] = (BigInt.parse(wallet['balance'] as String) + amount).toString();
    }
    participant['claimed'] = true;
    final hash = SandboxStore.randomHash();
    _addReceipt(hash: hash, from: SandboxStore.contractAddress, to: address, type: 'BET_PAYOUT', amount: amount);
    _log(
      action: 'BET_CLAIMED',
      betId: betId,
      email: email,
      wallet: address,
      option: participant['option'] as String,
      amount: amount,
      txHash: hash,
      detail: 'winnings',
    );
    _dirty = true;
    return {'txHash': hash};
  }

  // ---------------------------------------------------------------- betting log

  void _log({
    required String action,
    required int betId,
    required String email,
    String? wallet,
    String? option,
    BigInt? amount,
    String? txHash,
    String? detail,
  }) {
    _store.list('logs').add({
      'bettingLogId': _store.nextId('nextLogId'),
      'betId': betId,
      'email': email,
      'action': action,
      'walletAddress': wallet,
      'option': option,
      'amount': amount?.toString(),
      'txHash': txHash,
      'detail': detail,
      'createdAt': SandboxStore.nowIso(),
    });
  }

  Object? _logsPage(Map<String, dynamic> account, RequestOptions o) {
    final betId = _int(o.queryParameters['betId']);
    final logs = _store
        .list('logs')
        .where((l) => l['email'] == account['email'] && (betId == null || l['betId'] == betId))
        .toList()
        .reversed
        .toList();
    final (offset, limit) = _paging(o);
    return {
      'offset': offset,
      'limit': limit,
      'total': logs.length,
      'result': [
        for (final l in _slice(logs, offset, limit))
          {
            'bettingLogId': l['bettingLogId'],
            'betId': l['betId'],
            'action': l['action'],
            'walletAddress': l['walletAddress'],
            'option': l['option'],
            'amount': l['amount'],
            'txHash': l['txHash'],
            'detail': l['detail'],
            'createdAt': l['createdAt'],
          },
      ],
    };
  }

  // ---------------------------------------------------------------- utilities

  Map<String, dynamic>? _accountByEmail(String email) {
    for (final a in _store.list('accounts')) {
      if (a['email'] == email) return a;
    }
    return null;
  }

  String _normalizeEmail(Object? value) => value is String ? value.trim().toLowerCase() : '';

  Map<String, dynamic> _body(RequestOptions o) {
    final data = o.data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.isNotEmpty) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        throw const _ApiError(400, 'The request body is not valid JSON');
      }
    }
    return {};
  }

  /// Wei amounts arrive as JSON integers above 2^63, which `jsonDecode` turns into a lossy double: read the
  /// digits straight from the text instead.
  BigInt? _rawBigInt(RequestOptions o, String key) {
    final data = o.data;
    if (data is String) {
      final m = RegExp('"$key"\\s*:\\s*"?(\\d+)"?').firstMatch(data);
      return m == null ? null : BigInt.parse(m.group(1)!);
    }
    if (data is Map) {
      final v = data[key];
      if (v is int) return BigInt.from(v);
      if (v is String) return BigInt.tryParse(v);
    }
    return null;
  }

  int? _int(Object? v) => v is int ? v : (v is String ? int.tryParse(v) : null);

  (int, int) _paging(RequestOptions o) {
    final offset = _int(o.queryParameters['offset']) ?? 0;
    final limit = _int(o.queryParameters['limit']) ?? 20;
    if (offset < 0) throw const _ApiError(400, 'offset must be 0 or greater');
    if (limit <= 0 || limit > 100) throw const _ApiError(400, 'limit must be between 1 and 100');
    return (offset, limit);
  }

  List<Map<String, dynamic>> _slice(List<Map<String, dynamic>> items, int offset, int limit) {
    if (offset >= items.length) return const [];
    final end = offset + limit > items.length ? items.length : offset + limit;
    return items.sublist(offset, end);
  }
}
