import 'package:equatable/equatable.dart';

/// A blockchain wallet owned by the signed-in account.
///
/// Only the public data is modelled on purpose: the API also returns the wallet's
/// private key, which must never be held in (or rendered by) the app.
class Wallet extends Equatable {
  const Wallet({
    required this.address,
    required this.publicKey,
    required this.balanceWei,
    this.gasWei,
    this.fundingError,
  });

  final String address;
  final String publicKey;

  /// Balance in wei (1 token = 10^18 wei).
  final BigInt balanceWei;

  /// ETH the wallet holds to pay the network fees of its own transactions, in wei. Null when unknown
  /// (a wallet just created, before the list is reloaded).
  final BigInt? gasWei;

  /// Only on a wallet just created: why it did not receive all of its starter tokens / ETH.
  /// The wallet exists either way.
  final String? fundingError;

  /// ETH for fees as a trimmed decimal string (ETH also has 18 decimals), e.g. `0.005`.
  String? get gasEth => gasWei == null ? null : formatWei(gasWei!);

  /// The wallet cannot pay any fee, so it cannot send tokens or place bets.
  bool get hasNoGas => gasWei != null && gasWei! == BigInt.zero;

  /// Mirrors the backend rule (IBlockBetConstant.MAX_WALLETS_PER_ACCOUNT).
  static const maxPerAccount = 5;

  static final _weiPerToken = BigInt.from(10).pow(18);

  /// Balance as a trimmed decimal string, e.g. `1.5`, `0`, `0.000001`.
  String get balanceTokens => formatWei(balanceWei);

  /// `0x1234…abcd` style short form for lists.
  String get shortAddress => shortenAddress(address);

  static String formatWei(BigInt wei, {int maxDecimals = 6}) {
    final negative = wei.isNegative;
    final abs = negative ? -wei : wei;
    final whole = abs ~/ _weiPerToken;
    final frac = (abs % _weiPerToken).toString().padLeft(18, '0').substring(0, maxDecimals);
    final trimmed = frac.replaceFirst(RegExp(r'0+$'), '');
    final wholeStr = _group(whole.toString());
    return '${negative ? '-' : ''}$wholeStr${trimmed.isEmpty ? '' : '.$trimmed'}';
  }

  static final _addressPattern = RegExp(r'^0x[0-9a-fA-F]{40}$');

  static bool isValidAddress(String a) => _addressPattern.hasMatch(a);

  /// Parses a user-typed token amount (`1`, `1.5`, `0,5`, `.25`) into wei.
  /// Returns null for empty / malformed input or more than 18 decimals.
  static BigInt? parseTokens(String input) {
    final s = input.trim().replaceAll(',', '.');
    final m = RegExp(r'^(\d*)(?:\.(\d{0,18}))?$').firstMatch(s);
    if (m == null || s.isEmpty || s == '.') return null;
    final whole = m.group(1)!.isEmpty ? '0' : m.group(1)!;
    final frac = (m.group(2) ?? '').padRight(18, '0');
    return BigInt.parse(whole) * _weiPerToken + BigInt.parse(frac);
  }

  static String shortenAddress(String a) =>
      a.length <= 14 ? a : '${a.substring(0, 6)}…${a.substring(a.length - 4)}';

  static String _group(String digits) {
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return buf.toString();
  }

  @override
  List<Object?> get props => [address, publicKey, balanceWei, gasWei, fundingError];
}
