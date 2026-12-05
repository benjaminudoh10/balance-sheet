import 'dart:async';

import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/controllers/budget_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/insights_controller.dart';
import 'package:balance_sheet/controllers/report_controller.dart';
import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/tag.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;

import '../helpers/database_test_setup.dart';

class _ReportController extends ReportController {
  @override
  void onReady() {}
}

class _CurrencyController extends CurrencyController {
  // Use default currencies without reading platform preferences in this test.
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _DelayedRefreshController extends TransactionController {
  final pendingRefresh = Completer<void>();
  final refreshStarted = Completer<void>();

  @override
  Future<void> loadHomeScreenData() {
    refreshStarted.complete();
    return pendingRefresh.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    initializeSqfliteFfiForTests();
    await initializeDateFormatting('en_NG');
  });
  setUp(() async {
    Get.testMode = true;
    await resetAppDatabaseFile();
    Get.put<CurrencyController>(_CurrencyController());
  });
  tearDown(Get.reset);
  tearDownAll(() => AppDb().closeForTesting());

  Future<Transaction> seed() async {
    final source = Transaction(
      description: 'Groceries',
      type: TransactionType.expenditure,
      amount: 4200,
      date: DateTime(2020, 1, 1),
      category: 'food',
      contactId: await db.addContact(Contact(name: 'Shop')),
      tags: [Tag(id: await db.addTag('Household'), name: 'Household')],
    );
    source.id = await db.addTransaction(source);
    return source;
  }

  test(
      'refreshes totals, budgets, insights and filtered reports without changing the draft',
      () async {
    final source = await seed();
    final controller = TransactionController();
    controller.description.value = 'Unfinished draft';
    controller.amount.value = 700;
    final report = Get.put<ReportController>(_ReportController());
    report.type.value = ReportType.today;
    report.timeFrames = report.getTimeFrame();
    report.category.value = source.category;
    report.contact.value = Contact(id: source.contactId, name: 'Shop');
    report.filterTagIds.assignAll([source.tags.single.id]);
    final filters = report.captureSavedViewState();
    final insights = Get.put(InsightsController());
    final budget = Get.put(BudgetController());
    final now = DateTime.now();
    final month = await db.ensureBudgetMonth(now.year, now.month);
    final lineId = await db.insertBudgetLine(
      budgetMonthId: month.id,
      description: 'Food',
      plannedAmount: 100000,
      categoryKey: 'food',
    );

    expect(await controller.duplicateTransaction(source),
        DuplicateTransactionResult.created);
    expect(controller.total.value, -8400);
    expect(controller.todaysExpense.value, 4200);
    expect(controller.transactions.single.id, isNot(source.id));
    expect(report.transactions.single.id, controller.transactions.single.id);
    expect(report.expense.value, 4200);
    expect(report.captureSavedViewState(), filters);
    expect(insights.expenseTotal.value, 4200);
    expect(budget.spentMinorByLineId[lineId], 4200);
    expect(controller.description.value, 'Unfinished draft');
    expect(controller.amount.value, 700);
    expect(controller.duplicatingTransaction.value, isFalse);
  });

  test('a copy dated today stays out of a historical report', () async {
    final source = await seed();
    final report = Get.put<ReportController>(_ReportController());
    report.type.value = ReportType.singleDay;
    report.singleDate = source.date;
    report.timeFrames = report.getTimeFrame();
    final filters = report.captureSavedViewState();
    final controller = TransactionController();
    await controller.duplicateTransaction(source);
    expect(report.transactions.single.id, source.id);
    expect(report.expense.value, 4200);
    expect(report.captureSavedViewState(), filters);
    expect(controller.transactions.single.id, isNot(source.id));
  });

  test('repeated requests while saving create only one copy', () async {
    final source = await seed();
    final controller = _DelayedRefreshController();
    final first = controller.duplicateTransaction(source);
    expect(controller.duplicatingTransaction.value, isTrue);
    expect(await controller.duplicateTransaction(source),
        DuplicateTransactionResult.busy);
    controller.pendingRefresh.complete();
    expect(await first, DuplicateTransactionResult.created);
    expect(await db.getAllTransactions(0, 0), hasLength(2));
    expect(controller.duplicatingTransaction.value, isFalse);
  });

  test('rejects a stale active snapshot after its source moves to Trash',
      () async {
    final source = await seed();
    await db.moveTransactionToTrash(source.id);
    final controller = TransactionController();
    expect(await controller.duplicateTransaction(source),
        DuplicateTransactionResult.unavailable);
    expect(
        await controller
            .duplicateTransaction((await db.getTrashedTransactions()).single),
        DuplicateTransactionResult.unavailable);
    expect(await db.getAllTransactions(0, 0), isEmpty);
    expect(controller.duplicatingTransaction.value, isFalse);
  });

  test('write failure releases the guard and permits a safe retry', () async {
    final source = await seed();
    final database = await AppDb().db;
    await database.execute('''
      CREATE TRIGGER fail_copy BEFORE INSERT ON ${DBConstants.TRANSACTION}
      BEGIN SELECT RAISE(ABORT, 'Write failed'); END
    ''');
    final controller = TransactionController();
    await expectLater(controller.duplicateTransaction(source),
        throwsA(isA<DatabaseException>()));
    expect(controller.duplicatingTransaction.value, isFalse);
    expect(await db.getAllTransactions(0, 0), hasLength(1));
    await database.execute('DROP TRIGGER fail_copy');
    expect(await controller.duplicateTransaction(source),
        DuplicateTransactionResult.created);
    expect(await db.getAllTransactions(0, 0), hasLength(2));
  });

  test('refresh failure reports that the copy was already saved', () async {
    final source = await seed();
    final controller = _DelayedRefreshController();
    final operation = controller.duplicateTransaction(source);
    await controller.refreshStarted.future;
    controller.pendingRefresh.completeError(Exception('Read failed'));
    expect(await operation, DuplicateTransactionResult.refreshFailed);
    expect(await db.getAllTransactions(0, 0), hasLength(2));
    expect(controller.duplicatingTransaction.value, isFalse);
  });
}
