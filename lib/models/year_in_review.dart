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
}
