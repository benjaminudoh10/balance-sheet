import 'dart:async';

import 'package:balance_sheet/budget/budget_completion_logic.dart';
import 'package:balance_sheet/controllers/budget_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/insights_controller.dart';
import 'package:balance_sheet/controllers/report_controller.dart';
import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/controllers/transaction_link_picker_controller.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/tag.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../helpers/database_test_setup.dart';

class _Currency extends CurrencyController {
  @override
  // Use the default currency without loading platform preferences.
  // ignore: must_call_super
  void onInit() {}
}

class _Report extends ReportController {
  @override
  void onReady() {}
}

class _DelayedRefresh extends TransactionController {
  final started = Completer<void>();
  final pending = Completer<void>();
  @override
  Future<void> loadHomeScreenData() {
    started.complete();
    return pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    initializeSqfliteFfiForTests();
    await initializeDateFormatting('en_NG');
  });
  setUp(() async {
    await resetAppDatabaseFile();
    Get.testMode = true;
    Get.put<CurrencyController>(_Currency());
  });
  tearDown(Get.reset);
  tearDownAll(() => AppDb().closeForTesting());

  Future<({int loan, int refund, int tagId})> seed() async {
    final tag = Tag(id: await db.addTag('Loan'), name: 'Loan');
    final now = DateTime.now();
    final loan = await db.addTransaction(Transaction(
        description: 'Loan',
        type: TransactionType.expenditure,
        amount: 10000,
        date: DateTime(now.year, now.month, 1),
        category: 'food',
        contactId: 0,
        tags: [tag]));
    final refund = await db.addTransaction(Transaction(
        description: 'Refund',
        type: TransactionType.income,
        amount: 4000,
        date: now,
        category: 'salary',
        contactId: 0));
    return (loan: loan, refund: refund, tagId: tag.id);
  }

  test(
      'link and unlink refresh filtered reports, budgets and insights while preserving cash movement',
      () async {
    final ids = await seed();
    final controller = TransactionController();
    final report = Get.put<ReportController>(_Report());
    report.type.value = ReportType.allTime;
    report.timeFrames = report.getTimeFrame();
    report.category.value = 'food';
    report.filterTagIds.assignAll([ids.tagId]);
    final filters = report.captureSavedViewState();
    final budget = Get.put(BudgetController());
    final now = DateTime.now();
    final month = await db.ensureBudgetMonth(now.year, now.month);
    final lineId = await db.insertBudgetLine(
        budgetMonthId: month.id,
        description: 'Tracked loan',
        plannedAmount: 20000,
        tagId: ids.tagId);
    final insights = Get.put(InsightsController());
    expect(await controller.linkTransactions(ids.loan, ids.refund, 4000),
        TransactionLinkSaveResult.saved);
    expect(controller.total.value, -6000);
    expect(controller.todaysIncome.value, 4000);
    expect(report.expense.value, 6000);
    expect(report.income.value, 0);
    expect(report.captureSavedViewState(), filters);
    expect(report.transactions.single.reportAmountMinor, 6000);
    expect(insights.expenseTotal.value, 6000);
    expect(insights.incomeTotal.value, 0);
    expect(
        insights.weeklyCashRows
            .fold(0, (int sum, row) => sum + row.expenseMinor),
        6000);
    expect(
        insights.dailyNet.fold(0, (int sum, row) => sum + row.netMinor), -6000);
    expect(budget.spentMinorByLineId[lineId], 6000);
    final range = db.calendarMonthEpochRange(now.year, now.month);
    expect(
        lineContributionForMonth(report.transactions.single,
            budget.lines.single, range.startMs, range.endMs),
        6000);
    final link = (await links.getTransactionLinks(ids.loan)).single;
    await controller.unlinkTransactions(link.linkId, ids.loan);
    expect(report.expense.value, 10000);
    expect(insights.incomeTotal.value, 4000);
    expect(budget.spentMinorByLineId[lineId], 10000);
    expect(controller.transactionRevision.value, 2);
  });

  test(
      'shared save guard blocks double submissions and distinguishes post-write refresh failure',
      () async {
    final ids = await seed();
    final controller = _DelayedRefresh();
    final first = controller.linkTransactions(ids.loan, ids.refund, 4000);
    expect(await controller.linkTransactions(ids.loan, ids.refund, 4000),
        TransactionLinkSaveResult.busy);
    await controller.started.future;
    controller.pending.completeError(Exception('Refresh failed'));
    expect(await first, TransactionLinkSaveResult.refreshFailed);
    expect(await links.getTransactionLinks(ids.loan), hasLength(1));
    expect(controller.savingTransactionLink.value, isFalse);
  });

  test('validation failure releases save guard and permits a corrected retry',
      () async {
    final ids = await seed();
    final controller = TransactionController();
    await expectLater(controller.linkTransactions(ids.loan, ids.refund, 5000),
        throwsA(isA<TransactionLinkException>()));
    expect(controller.savingTransactionLink.value, isFalse);
    expect(await links.getTransactionLinks(ids.loan), isEmpty);
    expect(await controller.linkTransactions(ids.loan, ids.refund, 4000),
        TransactionLinkSaveResult.saved);
  });

  test('search controller keeps only the newest query and respects disposal',
      () async {
    final ids = await seed();
    final picker = TransactionLinkPickerController(ids.loan);
    await picker.load();
    expect(picker.candidates.single.transaction.id, ids.refund);
    await Future.wait(
        [picker.searchNow('Refund'), picker.searchNow('No match')]);
    expect(picker.candidates, isEmpty);
    expect(picker.loading.value, isFalse);
    final pending = picker.searchNow('Refund');
    picker.onClose();
    await pending;
    expect(picker.candidates, isEmpty);
  });
}
