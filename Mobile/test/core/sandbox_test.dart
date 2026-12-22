import 'package:bbmobile/core/error/exceptions.dart';
import 'package:bbmobile/core/network/api_client.dart';
import 'package:bbmobile/core/sandbox/app_mode.dart';
import 'package:bbmobile/core/sandbox/sandbox_http_adapter.dart';
import 'package:bbmobile/core/sandbox/sandbox_store.dart';
import 'package:bbmobile/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:bbmobile/features/bet/data/datasources/bet_remote_data_source.dart';
import 'package:bbmobile/features/bet/domain/entities/bet.dart';
import 'package:bbmobile/features/bet/domain/entities/betting_log.dart';
import 'package:bbmobile/features/profile/data/datasources/profile_remote_data_source.dart';
import 'package:bbmobile/features/profile/domain/entities/profile.dart';
import 'package:bbmobile/features/receipt/data/datasources/receipt_remote_data_source.dart';
import 'package:bbmobile/features/receipt/domain/entities/receipt.dart';
import 'package:bbmobile/features/wallet/data/datasources/wallet_remote_data_source.dart';
import 'package:bbmobile/features/wallet/domain/entities/wallet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FlutterSecureStorage storage;
  late SandboxStore store;
  late ApiClient client;
  String? token;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    storage = const FlutterSecureStorage();
    store = SandboxStore(storage);
    token = null;
    client = ApiClient(tokenProvider: () async => token)
      ..useSandbox(SandboxHttpAdapter(store, readDelay: Duration.zero, writeDelay: Duration.zero));
  });

  Future<String> signUpAndLogin(String email) async {
    final auth = AuthRemoteDataSourceImpl(client);
    await auth.signUp(email: email, password: 'password1');
    final session = await auth.login(email: email, password: 'password1');
    token = session.token;
    return session.token;
  }

  test('login needs an account registered before', () async {
    final auth = AuthRemoteDataSourceImpl(client);
    await expectLater(
      auth.login(email: 'nobody@example.com', password: 'password1'),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 401)),
    );
    await auth.signUp(email: 'Me@Example.com', password: 'password1');
    final session = await auth.login(email: 'me@example.com', password: 'password1');
    expect(session.email, 'me@example.com');
    expect(session.roles, isNotEmpty);
    await expectLater(
      auth.signUp(email: 'me@example.com', password: 'password1'),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 409)),
    );
    await expectLater(
      auth.login(email: 'me@example.com', password: 'wrong-password'),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 401)),
    );
  });

  test('protected endpoints refuse a request without a token', () async {
    await expectLater(
      ProfileRemoteDataSourceImpl(client).getProfile(),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 401)),
    );
  });

  test('profile edits are kept', () async {
    await signUpAndLogin('p@example.com');
    final profiles = ProfileRemoteDataSourceImpl(client);
    expect((await profiles.getProfile()).email, 'p@example.com');
    final updated = await profiles.updateProfile(
      const ProfileUpdate(displayName: 'Pat', nationality: 'vn', gender: Gender.other),
    );
    expect(updated.displayName, 'Pat');
    expect(updated.nationality, 'VN');
    expect((await profiles.getProfile()).gender, Gender.other);
  });

  test('wallet is funded, transfers move tokens and are idempotent', () async {
    await signUpAndLogin('w@example.com');
    final wallets = WalletRemoteDataSourceImpl(client);
    final a = await wallets.createWallet();
    final b = await wallets.createWallet();
    expect(Wallet.isValidAddress(a.address), isTrue);

    final amount = BigInt.from(10).pow(19) + BigInt.one; // above 2^63: must survive the JSON round trip
    final hash = await wallets.transferTokens(
      fromAddress: a.address,
      toAddress: b.address,
      amountWei: amount,
      idempotencyKey: 'k1',
    );
    final again = await wallets.transferTokens(
      fromAddress: a.address,
      toAddress: b.address,
      amountWei: amount,
      idempotencyKey: 'k1',
    );
    expect(again, hash);

    final byAddress = {for (final w in await wallets.getWallets()) w.address: w.balanceWei};
    final funding = SandboxStore.walletFunding;
    expect(byAddress[a.address], funding - amount);
    expect(byAddress[b.address], funding + amount);

    await expectLater(
      wallets.transferTokens(
        fromAddress: a.address,
        toAddress: b.address,
        amountWei: funding,
        idempotencyKey: 'k2',
      ),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 400)),
    );

    final receipts = await ReceiptRemoteDataSourceImpl(client).getReceipts(offset: 0, limit: 20);
    expect(receipts.receipts.first.type, ReceiptType.tokenTransfer);
    expect(receipts.receipts.where((r) => r.type == ReceiptType.funding), hasLength(2));
    final gas = receipts.receipts.where((r) => r.type == ReceiptType.gasFunding).toList();
    expect(gas, hasLength(2));
    expect(gas.every((r) => r.isEthAmount && r.amount == BigInt.from(5000000000000000)), isTrue);
  });

  test('a bookie creates a bet, a bettor places one, the bookie resolves it and the winner claims', () async {
    await signUpAndLogin('bookie@example.com');
    final wallets = WalletRemoteDataSourceImpl(client);
    final bets = BetRemoteDataSourceImpl(client);
    final bookieWallet = await wallets.createWallet();
    final stake = BigInt.from(10).pow(18);

    final seeded = await bets.getBets(offset: 0, limit: 20);
    expect(seeded.total, 3); // the demo bets

    final betId = await bets.createBet(NewBet(
      fromAddress: bookieWallet.address,
      title: 'Coin flip',
      options: const ['Heads', 'Tails'],
      stakeWei: stake,
      duration: const Duration(hours: 1),
    ));
    var bet = await bets.getBet(betId);
    expect(bet.status, BetStatus.open);
    expect(bet.options.map((o) => o.letter), ['A', 'B']);
    expect((await bets.getBets(offset: 0, limit: 1)).bets.single.id, betId); // newest first

    // The bookie also bets (own wallet), so there is something to pay out.
    await bets.placeBet(betId: betId, fromAddress: bookieWallet.address, option: 'A');
    await expectLater(
      bets.placeBet(betId: betId, fromAddress: bookieWallet.address, option: 'B'),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 409)),
    );
    bet = await bets.getBet(betId);
    expect(bet.pool, stake);
    expect(bet.options.first.bettors, 1);

    expect(bet.myOption, 'A');
    expect(bet.canClaim, isFalse);

    await bets.resolveBet(betId: betId, winner: 'A');
    bet = await bets.getBet(betId);
    expect(bet.status, BetStatus.resolved);
    expect(bet.winner, 'A');
    expect(bet.payoutEach, stake);
    expect(bet.claimable, stake);

    // Resolving pays nobody: the winner claims.
    expect((await wallets.getWallets()).single.balanceWei, SandboxStore.walletFunding - stake);
    await bets.claim(betId);
    expect((await wallets.getWallets()).single.balanceWei, SandboxStore.walletFunding); // got the whole pool back
    bet = await bets.getBet(betId);
    expect(bet.claimed, isTrue);
    expect(bet.canClaim, isFalse);
    await expectLater(
      bets.claim(betId),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 409)),
    );

    final logs = await bets.getBettingLogs(offset: 0, limit: 20);
    expect(logs.logs.map((l) => l.action), [
      BettingAction.claimed,
      BettingAction.resolved,
      BettingAction.placed,
      BettingAction.created,
    ]);

    // Someone else's bet cannot be resolved.
    await expectLater(
      bets.resolveBet(betId: 1, winner: 'A'),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 403)),
    );
  });

  test('data survives a restart and reset removes it', () async {
    await signUpAndLogin('keep@example.com');
    await WalletRemoteDataSourceImpl(client).createWallet();

    // A new store over the same storage = the app was restarted.
    final restarted = SandboxStore(storage);
    final client2 = ApiClient(tokenProvider: () async => token)
      ..useSandbox(SandboxHttpAdapter(restarted, readDelay: Duration.zero, writeDelay: Duration.zero));
    expect(await WalletRemoteDataSourceImpl(client2).getWallets(), hasLength(1));

    await restarted.reset();
    final fresh = ApiClient(tokenProvider: () async => token)
      ..useSandbox(SandboxHttpAdapter(SandboxStore(storage), readDelay: Duration.zero, writeDelay: Duration.zero));
    await expectLater(
      WalletRemoteDataSourceImpl(fresh).getWallets(),
      throwsA(isA<ServerException>().having((e) => e.statusCode, 'status', 401)), // the account is gone
    );
  });

  test('the chosen mode is remembered', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = AppModeController(const FlutterSecureStorage());
    await first.load();
    expect(first.value, AppMode.live);
    await first.switchTo(AppMode.sandbox);

    final second = AppModeController(const FlutterSecureStorage());
    await second.load();
    expect(second.isSandbox, isTrue);
  });

  test('the local server address is validated, trimmed and remembered', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final controller = AppModeController(const FlutterSecureStorage());
    expect(controller.localUrl, AppModeController.defaultLocalUrl);
    expect(AppModeController.isValidLocalUrl('192.168.1.10:8080'), isFalse);
    expect(AppModeController.isValidLocalUrl('ftp://192.168.1.10'), isFalse);
    expect(AppModeController.isValidLocalUrl('http://192.168.1.10:8080'), isTrue);

    var notified = 0;
    controller.addListener(() => notified++);
    await controller.switchTo(AppMode.local, localUrl: ' http://192.168.1.10:8080/ ');
    await controller.switchTo(AppMode.local, localUrl: 'http://192.168.1.11:8080'); // same mode, new address
    expect(notified, 2);

    final restarted = AppModeController(const FlutterSecureStorage());
    await restarted.load();
    expect(restarted.value, AppMode.local);
    expect(restarted.localUrl, 'http://192.168.1.11:8080');

    await controller.switchTo(AppMode.live, localUrl: 'not a url'); // invalid: the old address stays
    expect(controller.localUrl, 'http://192.168.1.11:8080');
  });
}
