import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/services/year_in_review_service.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction entry(int amount, DateTime date,
        {bool income = false,
        String category = 'food',
        int matched = 0,
        int id = 1,
        DateTime? deletedAt}) =>
    Transaction(
      id: id,
      description: 'Record',
      type: income ? TransactionType.income : TransactionType.expenditure,
      amount: amount,
      date: date,
      category: category,
      contactId: 0,
      matchedAmountMinor: matched,
      deletedAt: deletedAt,
    );

void main() {
  test('season includes exactly December 18 through January 14', () {
    final cases = <DateTime, int?>{
      DateTime(2026, 12, 17, 23, 59, 59): null,
      DateTime(2026, 12, 18): 2026,
      DateTime(2026, 12, 31, 23, 59, 59): 2026,
      DateTime(2027, 1, 1): 2026,
      DateTime(2027, 1, 14, 23, 59, 59): 2026,
      DateTime(2027, 1, 15): null,
      DateTime(2027, 6, 1): null,
      DateTime(2027, 12, 18): 2027,
    };
    for (final c in cases.entries) {
      expect(YearInReviewCalendar.seasonalYear(c.key), c.value);
      expect(YearInReviewCalendar.seasonalYear(c.key.toUtc()), c.value);
    }
    expect(YearInReviewCalendar.latestReviewYear(DateTime(2027, 12, 17)), 2026);
    expect(YearInReviewCalendar.latestReviewYear(DateTime(2027, 12, 18)), 2027);
  });

  test('calendar year includes leap day but excludes trash and other years',
      () {
    final summary = summarizeYear(2024, DateTime(2025, 1, 1), [
      entry(100, DateTime(2024, 1, 1), income: true),
      entry(30, DateTime(2024, 2, 29)),
      entry(20, DateTime(2024, 12, 31, 23, 59, 59, 999)),
      entry(999, DateTime(2023, 12, 31)),
      entry(999, DateTime(2025, 1, 1)),
      entry(999, DateTime(2024, 5), deletedAt: DateTime(2024, 6)),
    ]);
    expect(summary.transactionCount, 3);
    expect(summary.incomeMinor, 100);
    expect(summary.expenseMinor, 50);
    expect(summary.netMinor, 50);
    expect(summary.activeMonths, 3);
    expect(summary.months, hasLength(12));
    expect(summary.months[1].expenseMinor, 30);
    expect(summary.isPartial, isFalse);
    expect(summary.asOf, DateTime(2024, 12, 31, 23, 59, 59, 999));
  });

  test('December preview has an exact cutoff and excludes future entries', () {
    final now = DateTime(2026, 12, 18, 12);
    final summary = summarizeYear(2026, now, [
      entry(100, now),
      entry(200, now.add(const Duration(milliseconds: 1))),
      entry(300, DateTime(2026, 12, 31)),
    ]);
    expect(summary.transactionCount, 1);
    expect(summary.expenseMinor, 100);
    expect(summary.asOf, now);
    expect(summary.isPartial, isTrue);
  });

  test('matched amounts affect totals, rankings and category shares', () {
    final summary = summarizeYear(2026, DateTime(2027), [
      entry(1000, DateTime(2026, 1), matched: 900),
      entry(900, DateTime(2026, 2), income: true, matched: 900),
      entry(200, DateTime(2026, 3), category: 'transport', id: 2),
    ]);
    expect(summary.transactionCount, 3);
    expect(summary.incomeMinor, 0);
    expect(summary.expenseMinor, 300);
    expect(summary.largestIncome, isNull);
    expect(summary.largestExpense!.id, 2);
    expect(summary.categories.map((c) => c.key), ['transport', 'food']);
    expect(summary.highestNetMonth, isNull);
  });

  test('ties are stable for categories, transactions, and highest net month',
      () {
    final entries = [
      entry(500, DateTime(2026, 2), income: true, id: 4),
      entry(500, DateTime(2026, 1), income: true, id: 3),
      entry(500, DateTime(2026, 1), income: true, id: 2),
      entry(100, DateTime(2026, 1), category: 'transport'),
      entry(100, DateTime(2026, 2), category: 'food'),
    ];
    final a = summarizeYear(2026, DateTime(2027), entries);
    final b = summarizeYear(2026, DateTime(2027), entries.reversed);
    expect(a.largestIncome!.id, 2);
    expect(b.largestIncome!.id, 2);
    expect(a.categories.map((c) => c.key), ['food', 'transport']);
    final tiedMonths = summarizeYear(2026, DateTime(2027), [
      entry(500, DateTime(2026, 2), income: true),
      entry(500, DateTime(2026, 1), income: true),
    ]);
    expect(tiedMonths.highestNetMonth!.month, 1);
  });

  test('empty and fully matched years have no financial highlights', () {
    for (final entries in <List<Transaction>>[
      [],
      [entry(100, DateTime(2026, 1), matched: 100)],
    ]) {
      final summary = summarizeYear(2026, DateTime(2027), entries);
      expect(summary.netMinor, 0);
      expect(summary.categories, isEmpty);
      expect(summary.hasFinancialActivity, isFalse);
      expect(summary.highestNetMonth, isNull);
    }
  });
}
