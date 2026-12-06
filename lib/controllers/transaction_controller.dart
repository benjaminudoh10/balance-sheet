import 'package:balance_sheet/constants/colors.dart';
import 'package:balance_sheet/controllers/app_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/budget_controller.dart';
import 'package:balance_sheet/controllers/insights_controller.dart';
import 'package:balance_sheet/controllers/report_controller.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/services/budget_completion_notifier.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/utils/app_snack.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

enum DuplicateTransactionResult { created, refreshFailed, unavailable, busy }

enum TransactionLinkSaveResult { saved, refreshFailed, busy }

class TransactionController extends GetxController {
  RxBool addingTransaction = false.obs;
  final RxBool duplicatingTransaction = false.obs;
  final RxBool savingTransactionLink = false.obs;
  final RxInt transactionRevision = 0.obs;
  RxString category = "savings".obs;
  RxString description = "".obs;
  var descController = TextEditingController().obs;

  RxInt amount = 0.obs;
  var amountController = TextEditingController(text: "0.00").obs;

  /// When true, the amount field is in FCY; [amount] stays LCY minor (canonical).
  final RxBool amountEntryIsFcy = false.obs;
  final RxInt entryAmountMinor = 0.obs;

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

  /// Re-read both ends of links and every dependent summary using current filters.
  Future<void> refreshTransactionViews() async {
    transactionRevision.value++;
    await Future.wait<void>([
      loadHomeScreenData(),
      if (Get.isRegistered<ReportController>()) ...[
        Get.find<ReportController>().getTransactions(),
        Get.find<ReportController>().getTransactionTotal(),
      ],
    ]);
  }

  Future<TransactionLinkSaveResult> linkTransactions(
          int sourceId, int targetId, int amountMinor) =>
      _saveTransactionLink(
          () => links.linkTransactions(sourceId, targetId, amountMinor));

  Future<TransactionLinkSaveResult> unlinkTransactions(
          int linkId, int sourceId) =>
      _saveTransactionLink(() => links.unlinkTransactions(linkId, sourceId));

  Future<TransactionLinkSaveResult> _saveTransactionLink(
      Future<void> Function() write) async {
    if (savingTransactionLink.value) return TransactionLinkSaveResult.busy;
    savingTransactionLink.value = true;
    try {
      await write();
      try {
        await refreshTransactionViews();
      } catch (error, stack) {
        debugPrint(
            'Link saved but refreshing transactions failed: $error\n$stack');
        return TransactionLinkSaveResult.refreshFailed;
      }
      return TransactionLinkSaveResult.saved;
    } finally {
      savingTransactionLink.value = false;
    }
  }

  /// Duplicating does not navigate or alter the income/expense form's draft.
  Future<DuplicateTransactionResult> duplicateTransaction(
      Transaction source) async {
    if (source.deletedAt != null) return DuplicateTransactionResult.unavailable;
    if (duplicatingTransaction.value) return DuplicateTransactionResult.busy;
    duplicatingTransaction.value = true;
    try {
      final copy = await db.duplicateTransaction(source.id);
      if (copy == null) return DuplicateTransactionResult.unavailable;
      await notifyBudgetCompletionsAfterTransactionSave(copy);
      try {
        await refreshTransactionViews();
      } catch (error, stack) {
        // The write already succeeded; do not describe this as a failed copy.
        debugPrint(
            'Could not refresh after duplicating transaction: $error\n$stack');
        return DuplicateTransactionResult.refreshFailed;
      }
      return DuplicateTransactionResult.created;
    } finally {
      duplicatingTransaction.value = false;
    }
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

    await refreshTransactionViews();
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
      tags: previousTransaction.tags,
    );

    final previous = await db.getTransactionById(previousTransaction.id);
    try {
      await db.updateTransaction(update);
    } on TransactionLinkException catch (error) {
      AppSnack.show('Cannot update', error.message);
      return;
    }
    final saved = await db.getTransactionById(update.id);
    await notifyBudgetCompletionsAfterTransactionSave(saved ?? update,
        previous: previous ?? previousTransaction);
    await refreshTransactionViews();
    resetFieldValues();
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
      await refreshTransactionViews();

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
      await refreshTransactionViews();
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
    await refreshTransactionViews();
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
      await refreshTransactionViews();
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
    await refreshTransactionViews();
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
    await refreshTransactionViews();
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
    description.value = "";
    descController.value.text = "";
    amount.value = 0;
    amountController.value.text = "0.00";
    amountEntryIsFcy.value = false;
    entryAmountMinor.value = 0;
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
    if (amountEntryIsFcy.value) {
      amount.value = c.lcyMinorFromFcyMinor(minor);
    } else {
      amount.value = minor;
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
      amountController.value.text = (lcy / 100).toStringAsFixed(2);
    } else {
      final int fcy = c.fcyMinorFromLcyMinor(curMinor);
      amountEntryIsFcy.value = true;
      amount.value = curMinor;
      entryAmountMinor.value = fcy;
      amountController.value.text = (fcy / 100).toStringAsFixed(2);
    }
  }
}
