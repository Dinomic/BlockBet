import '../../../../core/result.dart';
import '../../../../core/usecase/usecase.dart';
import '../entities/wallet.dart';
import '../repositories/wallet_repository.dart';

class CreateWallet implements UseCase<Wallet, NoParams> {
  const CreateWallet(this._repository);
  final WalletRepository _repository;

  @override
  Future<Result<Wallet>> call(NoParams params) => _repository.createWallet();
}
