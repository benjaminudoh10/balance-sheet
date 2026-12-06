import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;

Future<int> linkTransactions(
    int sourceId, int targetId, int amountMinor) async {
  final db = await AppDb().db;
  return db.transaction((txn) async {
    final rows = await txn.query(DBConstants.TRANSACTION,
        columns: ['type'], where: 'id = ?', whereArgs: [sourceId]);
    if (rows.isEmpty) {
      throw const TransactionLinkException(
          'This transaction no longer exists.');
    }
    final bool sourceIsExpense = rows.single['type'] == 'expenditure';
    return insertTransactionLink(
      txn,
      expenseId: sourceIsExpense ? sourceId : targetId,
      incomeId: sourceIsExpense ? targetId : sourceId,
      amountMinor: amountMinor,
    );
  });
}

/// Used inside a database transaction by linking and backup restore alike.
Future<int> insertTransactionLink(
  DatabaseExecutor db, {
  required int expenseId,
  required int incomeId,
  required int amountMinor,
  int? createdAt,
  int? id,
  bool allowTrashed = false,
}) async {
  if (expenseId == incomeId || amountMinor <= 0) {
    throw const TransactionLinkException(
        'Choose two different transactions and a positive amount.');
  }
  final rows = await db.query(DBConstants.TRANSACTION_REPORTING,
      where: 'id IN (?, ?)', whereArgs: [expenseId, incomeId]);
  if (rows.length != 2) {
    throw const TransactionLinkException('A transaction no longer exists.');
  }
  final expense =
      Transaction.fromJson(rows.firstWhere((r) => r['id'] == expenseId));
  final income =
      Transaction.fromJson(rows.firstWhere((r) => r['id'] == incomeId));
  if (expense.type != TransactionType.expenditure ||
      income.type != TransactionType.income) {
    throw const TransactionLinkException(
        'Link an expense with an income transaction.');
  }
  if (!allowTrashed &&
      (expense.deletedAt != null || income.deletedAt != null)) {
    throw const TransactionLinkException(
        'Transactions in Trash cannot be linked.');
  }
  final existing = await db.query(DBConstants.TRANSACTION_LINK,
      where: 'expense_id = ? AND income_id = ?',
      whereArgs: [expenseId, incomeId]);
  if (existing.isNotEmpty) {
    throw const TransactionLinkException(
        'These transactions are already linked. Unlink them to change the amount.');
  }
  if (amountMinor > expense.availableToLinkMinor ||
      amountMinor > income.availableToLinkMinor) {
    throw const TransactionLinkException(
        'The amount exceeds what remains available to link. Refresh and try again.');
  }
  return db.insert(DBConstants.TRANSACTION_LINK, {
    if (id != null) 'id': id,
    'expense_id': expenseId,
    'income_id': incomeId,
    'amount_minor': amountMinor,
    'created_at': createdAt ?? DateTime.now().millisecondsSinceEpoch,
  });
}

Future<void> unlinkTransactions(int linkId, int transactionId) async {
  final db = await AppDb().db;
  await db.delete(DBConstants.TRANSACTION_LINK,
      where: 'id = ? AND (expense_id = ? OR income_id = ?)',
      whereArgs: [linkId, transactionId, transactionId]);
}

Future<List<LinkedTransaction>> getTransactionLinks(int transactionId) async {
  final db = await AppDb().db;
  final rows = await db.rawQuery('''
    SELECT t.*, c.name AS contact_name, l.id AS link_id, l.amount_minor,
      (s.deletedAt IS NULL AND t.deletedAt IS NULL) AS link_active
    FROM ${DBConstants.TRANSACTION_LINK} l
    JOIN ${DBConstants.TRANSACTION_REPORTING} t
      ON t.id = CASE WHEN l.expense_id = ? THEN l.income_id ELSE l.expense_id END
    JOIN ${DBConstants.TRANSACTION} s ON s.id = ?
    LEFT JOIN ${DBConstants.CONTACT} c ON c.id = t.contactId
    WHERE l.expense_id = ? OR l.income_id = ?
    ORDER BY t.date DESC, l.id DESC
  ''', [transactionId, transactionId, transactionId, transactionId]);
  return rows
      .map((row) => LinkedTransaction(
            transaction: Transaction.fromJson(row),
            contactName: row['contact_name'] as String? ?? '',
            linkId: row['link_id'] as int,
            amountMinor: row['amount_minor'] as int,
            active: row['link_active'] == 1,
          ))
      .toList();
}

Future<List<TransactionLinkCandidate>> searchTransactionLinkCandidates(
    int sourceId,
    {String query = '',
    int limit = 50,
    int offset = 0}) async {
  final db = await AppDb().db;
  final pattern =
      '%${query.trim().replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_')}%';
  final rows = await db.rawQuery('''
    SELECT t.*, c.name AS contact_name
    FROM ${DBConstants.TRANSACTION_REPORTING} t
    JOIN ${DBConstants.TRANSACTION_REPORTING} s ON s.id = ?
    LEFT JOIN ${DBConstants.CONTACT} c ON c.id = t.contactId
    WHERE t.deletedAt IS NULL AND s.deletedAt IS NULL
      AND t.type != s.type AND t.id != s.id
      AND t.amount > t.linkedAmountMinor AND s.amount > s.linkedAmountMinor
      AND NOT EXISTS (SELECT 1 FROM ${DBConstants.TRANSACTION_LINK} l
        WHERE (l.expense_id = s.id AND l.income_id = t.id)
          OR (l.expense_id = t.id AND l.income_id = s.id))
      AND (t.description LIKE ? ESCAPE '!' OR COALESCE(c.name, '') LIKE ? ESCAPE '!')
    ORDER BY CASE WHEN s.contactId > 0 AND t.contactId = s.contactId THEN 0 ELSE 1 END,
      t.date DESC, t.id DESC
    LIMIT ? OFFSET ?
  ''', [sourceId, pattern, pattern, limit, offset]);
  return rows
      .map((row) => TransactionLinkCandidate(
            transaction: Transaction.fromJson(row),
            contactName: row['contact_name'] as String? ?? '',
          ))
      .toList();
}
