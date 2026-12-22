import 'package:equatable/equatable.dart';

enum ReceiptType {
  /// The starter tokens sent to a new wallet.
  funding,

  /// The starter ETH sent to a new wallet to pay network fees; its amount is in wei.
  gasFunding,
  tokenTransfer,

  /// A bettor's stake going from their wallet to the bet's contract.
  betStake,

  /// A winner's share, paid by the contract when they claimed it.
  betPayout,

  /// A bettor's stake given back (claimed) after the bet was refunded.
  betRefund,

  /// The part of a pool that goes to the BlockBet internal account.
  betInternalPayout,
  unknown,
}

/// Where a transaction stands on the chain.
enum ReceiptStatus { pending, confirmed, failed }

/// One on-chain transaction sent from or to one of the account's wallets.
class Receipt extends Equatable {
  const Receipt({
    required this.hash,
    required this.fromAddress,
    required this.toAddress,
    required this.type,
    required this.success,
    this.blockHash,
    this.blockNumber,
    this.gasUsed,
    this.effectiveGasPrice,
    this.amount,
  });

  final String hash;
  final String fromAddress;
  final String toAddress;
  final ReceiptType type;

  /// null = broadcast but not confirmed yet, true = confirmed, false = failed.
  final bool? success;

  final String? blockHash;
  final BigInt? blockNumber;
  final BigInt? gasUsed;
  final BigInt? effectiveGasPrice;

  /// Amount moved, in the token's smallest unit; in wei (ETH) for [ReceiptType.gasFunding].
  final BigInt? amount;

  /// True when [amount] is ETH rather than the token.
  bool get isEthAmount => type == ReceiptType.gasFunding;

  ReceiptStatus get status => switch (success) {
        null => ReceiptStatus.pending,
        true => ReceiptStatus.confirmed,
        false => ReceiptStatus.failed,
      };

  /// Network fee in wei, known once the transaction is mined.
  BigInt? get feeWei =>
      gasUsed == null || effectiveGasPrice == null ? null : gasUsed! * effectiveGasPrice!;

  @override
  List<Object?> get props =>
      [hash, fromAddress, toAddress, type, success, blockHash, blockNumber, gasUsed, effectiveGasPrice, amount];
}

/// One page of the receipt list, newest first.
class ReceiptsPage extends Equatable {
  const ReceiptsPage({required this.offset, required this.total, required this.receipts});

  final int offset;

  /// Number of receipts on the server, across all pages.
  final int total;
  final List<Receipt> receipts;

  @override
  List<Object?> get props => [offset, total, receipts];
}
