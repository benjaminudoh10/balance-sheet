import 'dart:async';

import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/controllers/year_in_review_controller.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Transactions extends TransactionController {
  @override
  void onReady() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() async {
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  });

  test('archive filters current year until launch and banner needs records',
      () async {
    var now = DateTime(2026, 12, 17);
    final controller = YearInReviewController(
      clock: () => now,
      readYears: (_) async => [2026, 2025, 2025, 2024],
    );
    await controller.refreshYears();
    expect(controller.years, [2025, 2024]);
    expect(controller.bannerYear.value, isNull);
    now = DateTime(2026, 12, 18);
    await controller.refreshYears();
    expect(controller.years, [2026, 2025, 2024]);
    expect(controller.bannerYear.value, 2026);
    now = DateTime(2027, 1, 15);
    await controller.refreshYears();
    expect(controller.years, [2026, 2025, 2024]);
    expect(controller.bannerYear.value, isNull);
  });

  test('late results cannot replace newer loads or reopen a closed review',
      () async {
    final first = Completer<List<Transaction>>();
    final second = Completer<List<Transaction>>();
    final controller = YearInReviewController(
      clock: () => DateTime(2027),
      readTransactions: (year, _) =>
          year == 2025 ? first.future : second.future,
    );
    final oldLoad = controller.loadReview(2025);
    final newLoad = controller.loadReview(2026);
    second.complete([]);
    await newLoad;
    expect(controller.summary.value!.year, 2026);
    first.complete([]);
    await oldLoad;
    expect(controller.summary.value!.year, 2026);
    controller.closeReview();
    expect(controller.summary.value, isNull);
    expect(controller.loading.value, isFalse);

    final pending = Completer<List<Transaction>>();
    final closing =
        YearInReviewController(readTransactions: (year, now) => pending.future);
    final load = closing.loadReview(2026);
    closing.closeReview();
    pending.complete([]);
    await load;
    expect(closing.summary.value, isNull);
  });

  test('errors are retryable without leaving stale summary or banner',
      () async {
    var fail = true;
    final controller = YearInReviewController(
      clock: () => DateTime(2027, 1, 1),
      readYears: (_) async {
        if (fail) throw StateError('database');
        return [2026];
      },
      readTransactions: (year, now) async {
        if (fail) throw StateError('database');
        return [];
      },
    );
    await controller.refreshYears();
    await controller.loadReview(2026);
    expect(controller.yearsError.value, isNotNull);
    expect(controller.error.value, isNotNull);
    expect(controller.loading.value, isFalse);
    expect(controller.bannerYear.value, isNull);
    fail = false;
    await controller.refreshData();
    expect(controller.error.value, isNull);
    expect(controller.yearsError.value, isNull);
    expect(controller.summary.value, isNotNull);
    expect(controller.bannerYear.value, 2026);
  });

  testWidgets('midnight and resume refresh the year without relaunching',
      (tester) async {
    var now = DateTime(2026, 12, 17, 23, 59, 59);
    final controller = Get.put(YearInReviewController(
      clock: () => now,
      readYears: (_) async => [2026],
      readTransactions: (year, now) async => [],
    ));
    await tester.pump();
    expect(controller.bannerYear.value, isNull);
    now = DateTime(2026, 12, 18);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.bannerYear.value, 2026);
    await controller.loadReview(2026);
    expect(controller.summary.value!.isPartial, isTrue);
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    now = DateTime(2027, 1, 1);
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.summary.value!.isPartial, isFalse);
    expect(controller.bannerYear.value, 2026);
    now = DateTime(2027, 1, 15);
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.bannerYear.value, isNull);
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  });

  testWidgets('transaction changes update eligibility and the open review',
      (tester) async {
    final transactions = Get.put<TransactionController>(_Transactions());
    var years = <int>[];
    var reads = 0;
    final controller = Get.put(YearInReviewController(
      clock: () => DateTime(2027, 1, 2),
      readYears: (_) async => years,
      readTransactions: (year, now) async {
        reads++;
        return [];
      },
    ));
    await tester.pump();
    expect(controller.bannerYear.value, isNull);
    await controller.loadReview(2026);
    years = [2026];
    transactions.transactionRevision.value++;
    await tester.pump();
    expect(controller.bannerYear.value, 2026);
    expect(reads, 2);
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  });
}
