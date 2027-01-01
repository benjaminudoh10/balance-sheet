import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/services/year_in_review_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database_test_setup.dart';

void main() {
  setUpAll(initializeSqfliteFfiForTests);
  setUp(resetAppDatabaseFile);
  tearDownAll(() => AppDb().closeForTesting());

  Future<int> add(int amount, DateTime date,
      {bool income = false, bool fcy = false}) async {
    return db.addTransaction(Transaction(
      description: 'Record',
      type: income ? TransactionType.income : TransactionType.expenditure,
      amount: amount,
      date: date,
      category: income ? 'salary' : 'food',
      contactId: 0,
      entryIsFcy: fcy,
      entryAmountMinor: fcy ? 100 : amount,
    ));
  }

  test('uses local year boundaries, canonical LCY amounts, and exact cutoff',
      () async {
    final now = DateTime(2026, 12, 18, 12);
    await add(999, DateTime(2025, 12, 31, 23, 59, 59, 999));
    await add(140000, DateTime(2026), fcy: true);
    await add(200, now, income: true);
    await add(999, now.add(const Duration(milliseconds: 1)));
    await add(999, DateTime(2027));
    final trashed = await add(999, DateTime(2026, 5));
    await db.moveTransactionToTrash(trashed);
    final rows = await db.getYearInReviewTransactions(2026, now);
    final summary = summarizeYear(2026, now, rows);
    expect(rows, hasLength(2));
    expect(summary.expenseMinor, 140000);
    expect(summary.incomeMinor, 200);
    expect(await db.getYearInReviewYears(now), [2026, 2025]);
  });

  test('cross-year repayments and trash/restore stay consistent with Insights',
      () async {
    final loan = await add(10000, DateTime(2026, 12, 20));
    final repayment = await add(4000, DateTime(2027, 1, 2), income: true);
    await links.linkTransactions(loan, repayment, 4000);
    final now = DateTime(2027, 1, 5);
    Future<int> expense() async => summarizeYear(
            2026, now, await db.getYearInReviewTransactions(2026, now))
        .expenseMinor;
    expect(await expense(), 6000);
    final report = await db.getExpenseForTimePeriod(
      DateTime(2026).millisecondsSinceEpoch,
      DateTime(2027).millisecondsSinceEpoch - 1,
    );
    expect(report['expenses'], await expense());
    await db.moveTransactionToTrash(repayment);
    expect(await expense(), 10000);
    await db.restoreTransactionFromTrash(repayment);
    expect(await expense(), 6000);
    await db.moveTransactionToTrash(loan);
    expect(await expense(), 0);
    expect(await db.getYearInReviewYears(now), [2027]);
  });
}
