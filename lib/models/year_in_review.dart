import 'package:balance_sheet/models/transaction.dart';

class ReviewMonth {
  const ReviewMonth(
      this.month, this.incomeMinor, this.expenseMinor, this.transactionCount);

  final int month;
  final int incomeMinor;
  final int expenseMinor;
  final int transactionCount;
  int get netMinor => incomeMinor - expenseMinor;
}

class ReviewActivityRun {
  const ReviewActivityRun(this.startMonth, this.endMonth);

  final int startMonth;
  final int endMonth;
  int get length => endMonth - startMonth + 1;
}

class YearInReviewSummary {
  YearInReviewSummary({
    required this.year,
    required this.asOf,
    required this.isPartial,
    required this.transactionCount,
    required this.incomeMinor,
    required this.expenseMinor,
    required List<ReviewMonth> months,
    required List<MapEntry<String, int>> categories,
    this.largestIncome,
    this.largestExpense,
    this.highestNetMonth,
  })  : months = List.unmodifiable(months),
        categories = List.unmodifiable(categories);

  final int year;
  final DateTime asOf;
  final bool isPartial;
  final int transactionCount;
  final int incomeMinor;
  final int expenseMinor;
  final List<ReviewMonth> months;
  final List<MapEntry<String, int>> categories;
  final Transaction? largestIncome;
  final Transaction? largestExpense;
  final ReviewMonth? highestNetMonth;

  int get netMinor => incomeMinor - expenseMinor;
  int get activeMonths => months.where((m) => m.transactionCount > 0).length;
  bool get hasFinancialActivity => incomeMinor > 0 || expenseMinor > 0;

  /// Counts recorded entries, including entries offset by matched repayments.
  /// Months arrive in calendar order, so ties keep the earliest month/run.
  ReviewMonth? get busiestMonth {
    ReviewMonth? busiest;
    for (final month in months) {
      if (month.transactionCount > (busiest?.transactionCount ?? 0)) {
        busiest = month;
      }
    }
    return busiest;
  }

  ReviewActivityRun? get longestActiveRun {
    ReviewActivityRun? current;
    ReviewActivityRun? longest;
    for (final month in months) {
      if (month.transactionCount == 0) {
        current = null;
        continue;
      }
      current = ReviewActivityRun(
        current != null && current.endMonth == month.month - 1
            ? current.startMonth
            : month.month,
        month.month,
      );
      if (current.length > (longest?.length ?? 0)) longest = current;
    }
    return longest;
  }
}
