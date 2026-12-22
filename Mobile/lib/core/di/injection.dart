import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';

import '../../features/auth/data/datasources/auth_local_data_source.dart';
import '../../features/auth/data/datasources/auth_remote_data_source.dart';
import '../../features/auth/data/repositories/auth_repository_impl.dart';
import '../../features/auth/domain/repositories/auth_repository.dart';
import '../../features/auth/domain/usecases/get_session.dart';
import '../../features/auth/domain/usecases/login.dart';
import '../../features/auth/domain/usecases/logout.dart';
import '../../features/auth/domain/usecases/sign_up.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';
import '../../features/bet/data/datasources/bet_remote_data_source.dart';
import '../../features/bet/data/repositories/bet_repository_impl.dart';
import '../../features/bet/domain/repositories/bet_repository.dart';
import '../../features/bet/domain/usecases/bet_usecases.dart';
import '../../features/bet/presentation/bloc/bet_detail_bloc.dart';
import '../../features/bet/presentation/bloc/bets_bloc.dart';
import '../../features/bet/presentation/bloc/betting_logs_bloc.dart';
import '../../features/bet/presentation/bloc/create_bet_bloc.dart';
import '../../features/profile/data/datasources/profile_remote_data_source.dart';
import '../../features/profile/data/repositories/profile_repository_impl.dart';
import '../../features/profile/domain/repositories/profile_repository.dart';
import '../../features/profile/domain/usecases/get_profile.dart';
import '../../features/profile/domain/usecases/update_profile.dart';
import '../../features/profile/presentation/bloc/profile_bloc.dart';
import '../../features/receipt/data/datasources/receipt_remote_data_source.dart';
import '../../features/receipt/data/repositories/receipt_repository_impl.dart';
import '../../features/receipt/domain/repositories/receipt_repository.dart';
import '../../features/receipt/domain/usecases/get_receipts.dart';
import '../../features/receipt/presentation/bloc/receipts_bloc.dart';
import '../../features/wallet/data/datasources/wallet_remote_data_source.dart';
import '../../features/wallet/data/repositories/wallet_repository_impl.dart';
import '../../features/wallet/domain/repositories/wallet_repository.dart';
import '../../features/wallet/domain/usecases/create_wallet.dart';
import '../../features/wallet/domain/usecases/get_wallets.dart';
import '../../features/wallet/domain/usecases/transfer_tokens.dart';
import '../../features/wallet/presentation/bloc/transfer_bloc.dart';
import '../../features/wallet/presentation/bloc/wallets_bloc.dart';
import '../config/app_config.dart';
import '../network/api_client.dart';
import '../sandbox/app_mode.dart';
import '../sandbox/sandbox_http_adapter.dart';
import '../sandbox/sandbox_store.dart';

final sl = GetIt.instance;

Future<void> configureDependencies() async {
  // External
  sl.registerLazySingleton<FlutterSecureStorage>(() => const FlutterSecureStorage());

  // Sandbox: a mock backend inside the app (accounts, wallets, bets kept on the phone).
  final appMode = AppModeController(sl());
  await appMode.load();
  sl.registerSingleton<AppModeController>(appMode);
  sl.registerLazySingleton(() => SandboxStore(sl()));
  sl.registerLazySingleton(() => SandboxHttpAdapter(sl()));

  // Auth - data
  sl.registerLazySingleton<AuthLocalDataSource>(() => AuthLocalDataSourceImpl(sl()));
  sl.registerLazySingleton<ApiClient>(() {
    final client = ApiClient(
      tokenProvider: () => sl<AuthLocalDataSource>().readToken(),
      refreshTokenProvider: () => sl<AuthLocalDataSource>().readRefreshToken(),
      onTokensRefreshed: (access, refresh) =>
          sl<AuthLocalDataSource>().saveTokens(accessToken: access, refreshToken: refresh),
      // Refresh token rejected by the server: drop the session and go back to login.
      onSessionExpired: () async => sl<AuthBloc>().add(const LogoutRequested()),
    );
    // Sandbox: every request goes to the mock server. Live / local: to the network, at their own address.
    void applyMode() {
      client.useSandbox(appMode.isSandbox ? sl<SandboxHttpAdapter>() : null);
      client.setBaseUrl(appMode.value == AppMode.local ? appMode.localUrl : AppConfig.apiBaseUrl);
    }
    applyMode();
    appMode.addListener(applyMode);
    return client;
  });
  sl.registerLazySingleton<AuthRemoteDataSource>(() => AuthRemoteDataSourceImpl(sl()));
  sl.registerLazySingleton<AuthRepository>(
    () => AuthRepositoryImpl(remote: sl(), local: sl()),
  );

  // Auth - domain
  sl.registerLazySingleton(() => Login(sl()));
  sl.registerLazySingleton(() => SignUp(sl()));
  sl.registerLazySingleton(() => GetSession(sl()));
  sl.registerLazySingleton(() => Logout(sl()));

  // Profile
  sl.registerLazySingleton<ProfileRemoteDataSource>(() => ProfileRemoteDataSourceImpl(sl()));
  sl.registerLazySingleton<ProfileRepository>(() => ProfileRepositoryImpl(remote: sl()));
  sl.registerLazySingleton(() => GetProfile(sl()));
  sl.registerLazySingleton(() => UpdateProfile(sl()));
  // Factory: each visit to the profile page starts from a fresh load.
  sl.registerFactory(() => ProfileBloc(getProfile: sl(), updateProfile: sl()));

  // Wallet
  sl.registerLazySingleton<WalletRemoteDataSource>(() => WalletRemoteDataSourceImpl(sl()));
  sl.registerLazySingleton<WalletRepository>(() => WalletRepositoryImpl(remote: sl()));
  sl.registerLazySingleton(() => GetWallets(sl()));
  sl.registerLazySingleton(() => CreateWallet(sl()));
  sl.registerLazySingleton(() => TransferTokens(sl()));
  sl.registerFactory(() => TransferBloc(transferTokens: sl()));
  sl.registerFactory(() => WalletsBloc(getWallets: sl(), createWallet: sl()));

  // Receipts (transaction history)
  sl.registerLazySingleton<ReceiptRemoteDataSource>(() => ReceiptRemoteDataSourceImpl(sl()));
  sl.registerLazySingleton<ReceiptRepository>(() => ReceiptRepositoryImpl(remote: sl()));
  sl.registerLazySingleton(() => GetReceipts(sl()));
  sl.registerFactory(() => ReceiptsBloc(getReceipts: sl()));

  // Bets (bettor: place; bookie: create / resolve; everybody: browse)
  sl.registerLazySingleton<BetRemoteDataSource>(() => BetRemoteDataSourceImpl(sl()));
  sl.registerLazySingleton<BetRepository>(() => BetRepositoryImpl(remote: sl()));
  sl.registerLazySingleton(() => GetBets(sl()));
  sl.registerLazySingleton(() => GetBet(sl()));
  sl.registerLazySingleton(() => GetBettingLogs(sl()));
  sl.registerFactory(() => BettingLogsBloc(getLogs: sl()));
  sl.registerLazySingleton(() => PlaceBet(sl()));
  sl.registerLazySingleton(() => CreateBet(sl()));
  sl.registerLazySingleton(() => ResolveBet(sl()));
  sl.registerLazySingleton(() => ClaimBet(sl()));
  sl.registerFactory(() => BetsBloc(getBets: sl()));
  sl.registerFactoryParam<BetDetailBloc, int, void>(
    (betId, _) => BetDetailBloc(
      betId: betId,
      getBet: sl(),
      placeBet: sl(),
      resolveBet: sl(),
      claimBet: sl(),
    ),
  );
  sl.registerFactory(() => CreateBetBloc(createBet: sl()));

  // Auth - presentation (singleton: it owns the app-wide session state)
  sl.registerLazySingleton(
    () => AuthBloc(getSession: sl(), login: sl(), signUp: sl(), logout: sl()),
  );
}
