import 'package:balance_sheet/constants/app.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/year_in_review.dart';

/// All review boundaries are device-local calendar dates.
class YearInReviewCalendar {
  static int? seasonalYear(DateTime now) {
    final local = now.toLocal();
    if (local.month == 12 && local.day >= AppConstants.yearInReviewStartDay) {
      return local.year;
    }
    if (local.month == 1 && local.day <= AppConstants.yearInReviewEndDay) {
      return local.year - 1;
    }
    return null;
  }

  static int latestReviewYear(DateTime now) {
    final local = now.toLocal();
    return local.month == 12 && local.day >= AppConstants.yearInReviewStartDay
        ? local.year
        : local.year - 1;
  }
}

/// Pure aggregation; totals match Insights, including linked repayments.
YearInReviewSummary summarizeYear(
    int year, DateTime now, Iterable<Transaction> transactions) {
  final localNow = now.toLocal();
  final start = DateTime(year);
  final end = DateTime(year + 1);
  final partial = localNow.isBefore(end);
  final cutoff =
      partial ? localNow : end.subtract(const Duration(milliseconds: 1));
  final incomes = List<int>.filled(12, 0);
  final expenses = List<int>.filled(12, 0);
  final counts = List<int>.filled(12, 0);
  final categories = <String, int>{};
  Transaction? largestIncome;
  Transaction? largestExpense;
  var count = 0;

  // Stable ties: earliest date, then lowest id.
  bool outranks(Transaction candidate, Transaction? previous) {
    if (previous == null) return true;
    final comparison =
        candidate.reportAmountMinor.compareTo(previous.reportAmountMinor);
    if (comparison != 0) return comparison > 0;
    final dateComparison = candidate.date.compareTo(previous.date);
    return dateComparison != 0
        ? dateComparison < 0
        : candidate.id < previous.id;
  }

  for (final t in transactions) {
    final date = t.date.toLocal();
    if (t.deletedAt != null ||
        date.isBefore(start) ||
        !date.isBefore(end) ||
        date.isAfter(cutoff)) {
      continue;
    }
    count++;
    final index = date.month - 1;
    counts[index]++;
    final amount = t.reportAmountMinor;
    if (t.type == TransactionType.income) {
      incomes[index] += amount;
      if (amount > 0 && outranks(t, largestIncome)) largestIncome = t;
    } else {
      expenses[index] += amount;
      if (amount > 0) {
        categories.update(t.category, (v) => v + amount,
            ifAbsent: () => amount);
        if (outranks(t, largestExpense)) largestExpense = t;
      }
    }
  }

  final months = [
    for (var i = 0; i < (partial ? cutoff.month : 12); i++)
      ReviewMonth(i + 1, incomes[i], expenses[i], counts[i]),
  ];
  ReviewMonth? highest;
  for (final month in months) {
    if (month.netMinor > 0 &&
        (highest == null || month.netMinor > highest.netMinor)) {
      highest = month;
    }
  }
  final sortedCategories = categories.entries.toList()
    ..sort((a, b) {
      final amount = b.value.compareTo(a.value);
      return amount != 0 ? amount : a.key.compareTo(b.key);
    });
  return YearInReviewSummary(
    year: year,
    asOf: cutoff,
    isPartial: partial,
    transactionCount: count,
    incomeMinor: incomes.fold(0, (a, b) => a + b),
    expenseMinor: expenses.fold(0, (a, b) => a + b),
    months: months,
    categories: sortedCategories,
    largestIncome: largestIncome,
    largestExpense: largestExpense,
    highestNetMonth: highest,
  );
}
