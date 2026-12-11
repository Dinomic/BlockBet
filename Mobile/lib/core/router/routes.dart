class Routes {
  Routes._();

  static const splash = '/splash';
  static const login = '/login';
  static const signUp = '/sign-up';

  /// Hidden screen to switch between the live server and the sandbox (long-press the login logo).
  static const mode = '/mode';
  static const home = '/';
  static const bets = '/bets';
  static const createBet = '/bets/create';
  static const bettingLogs = '/bets/logs';
  static const wallets = '/wallets';
  static const transfer = '/wallets/transfer';
  static const receipts = '/wallets/receipts';
  static const profile = '/profile';

  static String betPath(int betId) => '/bets/$betId';
}
