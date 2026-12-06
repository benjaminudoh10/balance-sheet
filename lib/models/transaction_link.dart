import 'package:balance_sheet/models/transaction.dart';

class TransactionLinkException implements Exception {
  const TransactionLinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

class TransactionLinkCandidate {
  const TransactionLinkCandidate(
      {required this.transaction, required this.contactName});
  final Transaction transaction;
  final String contactName;
}

class LinkedTransaction extends TransactionLinkCandidate {
  const LinkedTransaction({
    required super.transaction,
    required super.contactName,
    required this.linkId,
    required this.amountMinor,
    required this.active,
  });
  final int linkId;
  final int amountMinor;
  final bool active;
}
