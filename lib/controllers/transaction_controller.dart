import 'package:balance_sheet/constants/colors.dart';
import 'package:balance_sheet/controllers/app_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/budget_controller.dart';
import 'package:balance_sheet/controllers/insights_controller.dart';
import 'package:balance_sheet/controllers/report_controller.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/fx_rate_operations.dart' as fx_db;
import 'package:balance_sheet/services/budget_completion_notifier.dart';
import 'package:balance_sheet/services/fx_sync_service.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/utils/app_snack.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class TransactionController extends GetxController {
  RxBool addingTransaction = false.obs;
  RxString category = "savings".obs;
  RxString description = "".obs;
  var descController = TextEditingController().obs;

  RxInt amount = 0.obs;
  var amountController = TextEditingController(text: "0.00").obs;

  /// When true, the amount field is in FCY; [amount] stays LCY minor (canonical).
  final RxBool amountEntryIsFcy = false.obs;
  final RxInt entryAmountMinor = 0.obs;
  final RxString amountEntryCurrencyCode = ''.obs;
  final RxnDouble amountEntryRateToLcy = RxnDouble();
  final RxnInt amountEntryRateAsOfMs = RxnInt();
  final RxString amountEntryRateSource = ''.obs;

  RxInt total = 0.obs;
  RxInt todaysExpense = 0.obs;
  RxInt todaysIncome = 0.obs;

  var transactions = <Transaction>[].obs;
  var trashedTransactions = <Transaction>[].obs;
  final Rxn<Contact> contact = Rxn<Contact>();

  /// When the income/expense sheet saves, this becomes [Transaction.date].
  final Rx<DateTime> entryDateTime = DateTime.now().obs;

  @override
  void onInit() {
    contact.value = Contact(name: '');
    final CurrencyController c = Get.find<CurrencyController>();
    amountEntryCurrencyCode.value = c.lcyCode.value;
    super.onInit();
  }

  @override
  void onReady() {
    super.onReady();
    loadHomeScreenData();
  }

  /// Balance card + "Recent transactions" read from SQLite (not only txs added this session).
  Future<void> loadHomeScreenData() async {
    await Future.wait<void>([
      getTotalBalance(),
      getTodaysBalance(),
    ]);
    final DateTime now = DateTime.now();
    final int start =
        DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final int end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
    await getTransactions(start, end);
    final List<Future<void>> downstream = <Future<void>>[];
    if (Get.isRegistered<InsightsController>()) {
      downstream.add(Get.find<InsightsController>().load());
    }
    if (Get.isRegistered<BudgetController>()) {
      downstream.add(Get.find<BudgetController>().reloadFocusMonth());
    }
    if (downstream.isNotEmpty) {
      await Future.wait<void>(downstream);
    }
  }

  resetContact() {
    contact.value = Contact(name: "");
  }

  addTransaction(Transaction transaction) async {
    addingTransaction.value = true;
    int id;
    try {
      id = await db.addTransaction(transaction);
      addingTransaction.value = false;
    } catch (error) {
      debugPrint('$error');
      addingTransaction.value = false;
      AppSnack.show(
        "Error",
        "Error occured while adding transaction",
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
        backgroundColor: AppColors.SNACKBAR_RED,
      );
      return;
    }
    transaction.id = id;
    await notifyBudgetCompletionsAfterTransactionSave(transaction);
    Get.back();

    await loadHomeScreenData();
    resetFieldValues();
  }

  updateTransaction(
      Transaction transaction, Transaction previousTransaction) async {
    final Transaction update = Transaction(
      id: previousTransaction.id,
      description: transaction.description,
      type: transaction.type,
      amount: transaction.amount,
      date: transaction.date,
      category: transaction.category,
      contactId: transaction.contactId,
      entryIsFcy: transaction.entryIsFcy,
      entryAmountMinor: transaction.entryAmountMinor,
      entryCurrencyCode: transaction.entryCurrencyCode,
      appliedRateToLcy: transaction.appliedRateToLcy,
      rateAsOfMs: transaction.rateAsOfMs,
      rateSource: transaction.rateSource,
      rateInferred: transaction.rateInferred,
      tags: previousTransaction.tags,
    );

    await db.updateTransaction(update);
    await notifyBudgetCompletionsAfterTransactionSave(update,
        previous: previousTransaction);
    await loadHomeScreenData();
    updateControllerDataAfterUpdate(update, previousTransaction);
    Get.back();
    AppSnack.show(
      "Successful",
      "Transaction updated successfully",
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      backgroundColor: AppColors.GREEN,
    );
  }

  deleteTransaction(Transaction transaction) async {
    final AppController app = Get.find();
    int res;
    bool movedToTrash = false;

    if (app.useTrash.value) {
      res = await db.moveTransactionToTrash(transaction.id);
      movedToTrash = true;
    } else {
      res = await db.deleteTransaction(transaction);
    }

    Get.back();
    if (res == 1) {
      // remove txn from UI
      transactions.value =
          transactions.where((txn) => transaction.id != txn.id).toList();
      updateControllerDataAfterDeletion(transaction);
      if (Get.isRegistered<InsightsController>()) {
        Get.find<InsightsController>().load();
      }
      if (Get.isRegistered<BudgetController>()) {
        Get.find<BudgetController>().reloadFocusMonth();
      }

      AppSnack.show(
        "Successful",
        movedToTrash
            ? "Transaction moved to trash"
            : "Transaction deleted successfully",
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
        backgroundColor: AppColors.GREEN,
      );
    } else {
      AppSnack.show(
        "Error",
        "Could not delete transaction. It may have already been removed.",
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
        backgroundColor: AppColors.SNACKBAR_RED,
      );
    }
  }

  Future<void> restoreTransaction(Transaction transaction) async {
    final int res = await db.restoreTransactionFromTrash(transaction.id);
    if (res == 1) {
      trashedTransactions.value =
          trashedTransactions.where((t) => t.id != transaction.id).toList();
      await loadHomeScreenData();
      AppSnack.show(
        "Restored",
        "Transaction restored successfully",
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
        backgroundColor: AppColors.GREEN,
      );
    }
  }

  /// Restores multiple transactions from trash.
  Future<void> bulkRestoreTransactions(List<int> ids) async {
    for (final id in ids) {
      await db.restoreTransactionFromTrash(id);
    }
    await loadTrashedTransactions(); // Reload the trashed list
    await loadHomeScreenData(); // Refresh main data
    AppSnack.show(
      "Restored",
      "${ids.length} transaction(s) restored successfully",
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      backgroundColor: AppColors.GREEN,
    );
  }

  Future<void> loadTrashedTransactions() async {
    trashedTransactions.value = await db.getTrashedTransactions();
  }

  Future<void> permanentlyDeleteTransaction(Transaction transaction) async {
    final int res = await db.permanentlyDeleteTransaction(transaction.id);
    if (res == 1) {
      trashedTransactions.value =
          trashedTransactions.where((t) => t.id != transaction.id).toList();
      AppSnack.show(
        "Deleted",
        "Transaction permanently deleted",
        colorText: Colors.white,
        snackPosition: SnackPosition.TOP,
        backgroundColor: AppColors.GREEN,
      );
    }
  }

  /// Permanently deletes multiple transactions from trash.
  Future<void> bulkPermanentlyDeleteTransactions(List<int> ids) async {
    for (final id in ids) {
      await db.permanentlyDeleteTransaction(id);
    }
    await loadTrashedTransactions(); // Reload the trashed list
    AppSnack.show(
      "Deleted",
      "${ids.length} transaction(s) permanently deleted",
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      backgroundColor: AppColors.GREEN,
    );
  }

  Future<void> emptyTrash() async {
    await db.emptyTrash();
    trashedTransactions.clear();
    AppSnack.show(
      "Trash Emptied",
      "All items in trash have been permanently removed.",
      colorText: Colors.white,
      snackPosition: SnackPosition.TOP,
      backgroundColor: AppColors.GREEN,
    );
  }

  getTransactions(int startMillisecond, int endMillisecond) async {
    transactions.value = await db.getAllTransactions(
      startMillisecond,
      endMillisecond,
    );
  }

  getTotalBalance() async {
    total.value = await db.getBalances();
  }

  getTodaysBalance() async {
    Map<String, dynamic> todaysData = await db.getTodayBalances();
    todaysExpense.value = todaysData['expenses'] ?? 0;
    todaysIncome.value = todaysData['income'] ?? 0;
  }

  /// Updates in-memory totals after an add without reloading from SQLite (e.g. tests).
  void updateControllerData(Transaction transaction) {
    resetFieldValues();
    final DateTime now = DateTime.now();
    final DateTime beginningOfDay = DateTime(now.year, now.month, now.day);
    final bool onToday = transaction.date.year == beginningOfDay.year &&
        transaction.date.month == beginningOfDay.month &&
        transaction.date.day == beginningOfDay.day;
    if (transaction.type == TransactionType.expenditure) {
      if (onToday) todaysExpense.value += transaction.amount;
      total.value -= transaction.amount;
    } else {
      if (onToday) todaysIncome.value += transaction.amount;
      total.value += transaction.amount;
    }
  }

  updateControllerDataAfterDeletion(Transaction transaction) {
    DateTime now = DateTime.now();
    DateTime beginningOfDay = DateTime(now.year, now.month, now.day);
    if (transaction.type == TransactionType.expenditure) {
      if (transaction.date.year == beginningOfDay.year &&
          transaction.date.month == beginningOfDay.month &&
          transaction.date.day == beginningOfDay.day) {
        todaysExpense.value -= transaction.amount;
      }
      total.value += transaction.amount;
    } else {
      if (transaction.date.year == beginningOfDay.year &&
          transaction.date.month == beginningOfDay.month &&
          transaction.date.day == beginningOfDay.day) {
        todaysIncome.value -= transaction.amount;
      }
      total.value -= transaction.amount;
    }

    try {
      final ReportController reportController = Get.find();

      reportController.transactions.value = reportController.transactions
          .where((txn) => transaction.id != txn.id)
          .toList();
      if (transaction.type == TransactionType.expenditure) {
        reportController.expense.value -= transaction.amount;
      } else {
        reportController.income.value -= transaction.amount;
      }
    } catch (error) {
      debugPrint('$error');
    }
  }

  updateControllerDataAfterUpdate(
      Transaction transaction, Transaction previousTransaction) {
    resetFieldValues();

    try {
      final ReportController reportController = Get.find();

      final int index = reportController.transactions.indexWhere(
        (txn) => txn.id == transaction.id,
      );
      if (index != -1) {
        reportController.transactions[index] = transaction;
        if (transaction.type == TransactionType.expenditure) {
          reportController.expense.value +=
              (transaction.amount - previousTransaction.amount);
        } else {
          reportController.income.value +=
              (transaction.amount - previousTransaction.amount);
        }
      }
    } catch (error) {
      debugPrint('$error');
    }
  }

  resetFieldValues() {
    final CurrencyController c = Get.find<CurrencyController>();
    description.value = "";
    descController.value.text = "";
    amount.value = 0;
    amountController.value.text = "0.00";
    amountEntryIsFcy.value = false;
    entryAmountMinor.value = 0;
    amountEntryCurrencyCode.value = c.lcyCode.value;
    amountEntryRateToLcy.value = null;
    amountEntryRateAsOfMs.value = null;
    amountEntryRateSource.value = '';
    entryDateTime.value = DateTime.now();
    resetContact();
  }

  /// Parses the amount field into minor units of the selected entry currency and updates [amount] (LCY).
  void applyAmountFieldText(String raw) {
    final String t = raw.trim();
    if (t.isEmpty || t == '.') {
      amount.value = 0;
      entryAmountMinor.value = 0;
      return;
    }
    final double? d = double.tryParse(t);
    if (d == null) {
      amount.value = 0;
      entryAmountMinor.value = 0;
      return;
    }
    final int minor = (d * 1000).floor() ~/ 10;
    entryAmountMinor.value = minor;
    final CurrencyController c = Get.find<CurrencyController>();
    final String lcy = c.lcyCode.value.trim().toUpperCase();
    final String fcy = c.fcyCode.value.trim().toUpperCase();
    final String entryCode = amountEntryCurrencyCode.value.trim().toUpperCase();
    if (entryCode == lcy || entryCode.isEmpty) {
      amountEntryIsFcy.value = false;
      amount.value = minor;
      return;
    }

    amountEntryIsFcy.value = true;
    if (entryCode == fcy) {
      amount.value = c.lcyMinorFromFcyMinor(minor);
    } else {
      final double? snap = amountEntryRateToLcy.value;
      final double rate = (snap != null && snap > 0) ? snap : c.rate.value;
      amount.value = (minor * rate).round();
    }
  }

  void toggleAmountEntryCurrency() {
    final CurrencyController c = Get.find<CurrencyController>();
    final int curMinor = entryAmountMinor.value;
    if (amountEntryIsFcy.value) {
      final int lcy = c.lcyMinorFromFcyMinor(curMinor);
      amountEntryIsFcy.value = false;
      amount.value = lcy;
      entryAmountMinor.value = lcy;
      amountEntryCurrencyCode.value = c.lcyCode.value;
      amountEntryRateToLcy.value = 1.0;
      amountEntryRateSource.value = 'identity';
      amountEntryRateAsOfMs.value = entryDateTime.value.millisecondsSinceEpoch;
      amountController.value.text = (lcy / 100).toStringAsFixed(2);
    } else {
      final int fcy = c.fcyMinorFromLcyMinor(curMinor);
      amountEntryIsFcy.value = true;
      amount.value = curMinor;
      entryAmountMinor.value = fcy;
      amountEntryCurrencyCode.value = c.fcyCode.value;
      amountEntryRateToLcy.value = c.rate.value;
      amountEntryRateSource.value = 'manual_settings_rate';
      amountEntryRateAsOfMs.value = entryDateTime.value.millisecondsSinceEpoch;
      amountController.value.text = (fcy / 100).toStringAsFixed(2);
    }
  }

  void setEntryCurrencyCode(
    String code, {
    double? rateToLcy,
    int? rateAsOfMs,
    String? rateSource,
  }) {
    final CurrencyController c = Get.find<CurrencyController>();
    final String entryCode = code.trim().toUpperCase();
    if (entryCode.isEmpty) return;

    amountEntryCurrencyCode.value = entryCode;
    final String lcy = c.lcyCode.value.trim().toUpperCase();
    final String fcy = c.fcyCode.value.trim().toUpperCase();
    amountEntryIsFcy.value = entryCode != lcy;

    if (entryCode == lcy) {
      amountEntryRateToLcy.value = 1.0;
      amountEntryRateSource.value = 'identity';
    } else if (entryCode == fcy) {
      amountEntryRateToLcy.value = c.rate.value;
      amountEntryRateSource.value = 'manual_settings_rate';
    } else {
      amountEntryRateToLcy.value = rateToLcy;
      amountEntryRateSource.value = (rateSource ?? '').trim();
    }

    amountEntryRateAsOfMs.value =
        rateAsOfMs ?? entryDateTime.value.millisecondsSinceEpoch;
  }

  Future<bool> switchEntryCurrencyCode(String code) async {
    final CurrencyController c = Get.find<CurrencyController>();
    final String target = code.trim().toUpperCase();
    if (!CurrencyController.isValidCurrencyCode(target)) return false;

    final String lcy = c.lcyCode.value.trim().toUpperCase();
    final String fcy = c.fcyCode.value.trim().toUpperCase();
    double? rateToLcy;
    String rateSource = '';

    if (target == lcy) {
      rateToLcy = 1.0;
      rateSource = 'identity';
    } else if (target == fcy) {
      rateToLcy = await fx_db.getLatestFxRate(baseCode: target, quoteCode: lcy);
      rateToLcy ??= c.rate.value > 0 ? c.rate.value : null;
      rateToLcy ??= await FxSyncService.fetchAndStorePairRate(
        baseCode: target,
        quoteCode: lcy,
      );
      if (rateToLcy == null || rateToLcy <= 0) {
        return false;
      }
      rateSource = 'cached_or_manual_or_fetched_rate';
    } else {
      rateToLcy = await fx_db.getLatestFxRate(baseCode: target, quoteCode: lcy);
      rateToLcy ??= await FxSyncService.fetchAndStorePairRate(
        baseCode: target,
        quoteCode: lcy,
      );
      if (rateToLcy == null || rateToLcy <= 0) {
        return false;
      }
      rateSource = 'cached_or_fetched_rate';
    }

    final int canonicalLcy = amount.value;
    final int nextEntryMinor = target == lcy
        ? canonicalLcy
        : (canonicalLcy / (rateToLcy <= 0 ? 1 : rateToLcy)).round();

    setEntryCurrencyCode(
      target,
      rateToLcy: rateToLcy,
      rateAsOfMs: entryDateTime.value.millisecondsSinceEpoch,
      rateSource: rateSource,
    );
    entryAmountMinor.value = nextEntryMinor;
    amountController.value.text = (nextEntryMinor / 100).toStringAsFixed(2);
    return true;
  }

  Future<double?> ensureRateForCurrentEntryCurrency() async {
    final CurrencyController c = Get.find<CurrencyController>();
    final String entryCode = amountEntryCurrencyCode.value.trim().toUpperCase();
    final String lcy = c.lcyCode.value.trim().toUpperCase();
    final String fcy = c.fcyCode.value.trim().toUpperCase();

    if (entryCode.isEmpty || entryCode == lcy) {
      amountEntryRateToLcy.value = 1.0;
      amountEntryRateSource.value = 'identity';
      amountEntryRateAsOfMs.value = entryDateTime.value.millisecondsSinceEpoch;
      return 1.0;
    }

    double? rate = amountEntryRateToLcy.value;
    if (rate != null && rate > 0) {
      return rate;
    }

    rate = await fx_db.getLatestFxRate(baseCode: entryCode, quoteCode: lcy);
    if ((rate == null || rate <= 0) && entryCode == fcy && c.rate.value > 0) {
      rate = c.rate.value;
    }
    rate ??= await FxSyncService.fetchAndStorePairRate(
      baseCode: entryCode,
      quoteCode: lcy,
    );
    if (rate == null || rate <= 0) {
      return null;
    }

    amountEntryRateToLcy.value = rate;
    amountEntryRateSource.value = 'cached_or_fetched_rate';
    amountEntryRateAsOfMs.value = entryDateTime.value.millisecondsSinceEpoch;
    amount.value = (entryAmountMinor.value * rate).round();
    return rate;
  }
}
