import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The sandbox "database": one JSON document kept in secure storage, loaded once and saved after
/// every change. Accounts, wallets, receipts, bets, bets placed and the betting log all live here.
///
/// Wei amounts are stored as decimal strings (they exceed a 64-bit int).
class SandboxStore {
  SandboxStore(this._storage);

  final FlutterSecureStorage _storage;

  static const _key = 'sandbox_db';
  static const _version = 1;

  static final _wei = BigInt.from(10).pow(18);

  /// Fake addresses used by the mock chain.
  static final contractAddress = fixedAddress('b10cbe70', '1');
  static final faucetAddress = fixedAddress('fa0ce7', '1');
  static final internalAddress = fixedAddress('1e7e7a1', '1');

  /// Tokens a new wallet receives, like the faucet of the real chain.
  static final walletFunding = BigInt.from(100) * _wei;

  static final _random = Random.secure();

  Map<String, dynamic>? _db;

  Map<String, dynamic> get db => _db!;

  /// True once something was loaded or created in memory.
  bool get isLoaded => _db != null;

  List<Map<String, dynamic>> list(String key) => (db[key] as List).cast<Map<String, dynamic>>();

  Future<void> ensureLoaded() async {
    if (_db != null) return;
    String? raw;
    try {
      raw = await _storage.read(key: _key);
    } catch (_) {
      raw = null;
    }
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['version'] == _version) {
          _db = Map<String, dynamic>.from(decoded);
          return;
        }
      } catch (_) {
        // Unreadable: start again from the seed.
      }
    }
    _db = _seed();
    await save();
  }

  Future<void> save() async {
    if (_db == null) return;
    try {
      await _storage.write(key: _key, value: jsonEncode(_db));
    } catch (_) {
      // Keeps working from memory; it just will not survive a restart.
    }
  }

  /// Deletes every sandbox account and all of their data. The next request re-creates the seed.
  Future<void> reset() async {
    _db = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // Nothing more to do.
    }
  }

  // ---------------------------------------------------------------- helpers

  static String randomHex(int bytes) =>
      List.generate(bytes, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  static String randomAddress() => '0x${randomHex(20)}';

  static String randomHash() => '0x${randomHex(32)}';

  /// A readable but valid address: `0x` + [prefix] + zeros + [suffix] (40 hex digits).
  static String fixedAddress(String prefix, String suffix) =>
      '0x$prefix${'0' * (40 - prefix.length - suffix.length)}$suffix';

  static String nowIso() => DateTime.now().toUtc().toIso8601String();

  /// The next number of a counter kept in the document (starts at 1).
  int nextId(String counter) {
    final next = (db[counter] as num? ?? 1).toInt();
    db[counter] = next + 1;
    return next;
  }

  // ---------------------------------------------------------------- seed

  /// A few bets by a made-up bookie, so the Bets tab is not empty for a new account.
  Map<String, dynamic> _seed() {
    final now = DateTime.now().toUtc();
    final bookie = randomAddress();
    final bets = <Map<String, dynamic>>[];
    final participants = <Map<String, dynamic>>[];

    void seedBet({
      required String title,
      required String description,
      required List<String> options,
      required BigInt stake,
      required DateTime closeTime,
      required List<int> votes,
      String? winner,
    }) {
      final id = bets.length + 1;
      bets.add({
        'betId': id,
        'title': title,
        'description': description,
        'imageUrl': null,
        'bookieAddress': bookie,
        'options': options,
        'stake': stake.toString(),
        'closeTime': closeTime.toIso8601String(),
        'createdAt': closeTime.subtract(const Duration(days: 2)).toIso8601String(),
        'winner': winner,
        'resolved': winner != null,
      });
      for (var i = 0; i < votes.length; i++) {
        for (var v = 0; v < votes[i]; v++) {
          participants.add({
            'betId': id,
            'email': 'seed@sandbox',
            'wallet': randomAddress(),
            'option': String.fromCharCode(65 + i),
            'txHash': randomHash(),
          });
        }
      }
    }

    seedBet(
      title: 'Who wins the final?',
      description: 'Pick the team you think lifts the cup. Demo bet, not a real match.',
      options: ['Team Red', 'Team Blue'],
      stake: _wei,
      closeTime: now.add(const Duration(days: 2)),
      votes: [3, 2],
    );
    seedBet(
      title: 'Will it rain tomorrow?',
      description: 'Demo bet about the weather.',
      options: ['Yes', 'No', 'Only a little'],
      stake: _wei ~/ BigInt.two,
      closeTime: now.add(const Duration(hours: 6)),
      votes: [1, 2, 1],
    );
    seedBet(
      title: 'Best programming language of 2026',
      description: 'Already resolved: shows how a finished bet looks.',
      options: ['Dart', 'Java', 'Rust', 'Go'],
      stake: BigInt.two * _wei,
      closeTime: now.subtract(const Duration(days: 3)),
      votes: [2, 1, 1, 0],
      winner: 'A',
    );

    return {
      'version': _version,
      'nextBetId': bets.length + 1,
      'nextLogId': 1,
      'blockNumber': 1000,
      'accounts': <Map<String, dynamic>>[],
      'refreshTokens': <String, dynamic>{},
      'receipts': <Map<String, dynamic>>[],
      'bets': bets,
      'participants': participants,
      'logs': <Map<String, dynamic>>[],
      'transfers': <String, dynamic>{}, // idempotency key -> tx hash
    };
  }
}
