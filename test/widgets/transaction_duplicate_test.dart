import 'dart:async';
import 'dart:io';

import 'package:balance_sheet/constants/app.dart';
import 'package:balance_sheet/controllers/app_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/screens/transaction_detail_screen.dart';
import 'package:balance_sheet/screens/trash_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/widgets/transaction_duplicate_action.dart';
import 'package:balance_sheet/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:intl/date_symbol_data_local.dart';

class _PendingTransactionController extends TransactionController {
  late Completer<DuplicateTransactionResult> result;
  int requests = 0;

  @override
  void onReady() {}

  @override
  Future<void> loadTrashedTransactions() async {}

  @override
  Future<DuplicateTransactionResult> duplicateTransaction(
      Transaction source) async {
    requests++;
    duplicatingTransaction.value = true;
    try {
      return await result.future;
    } finally {
      duplicatingTransaction.value = false;
    }
  }
}

class _AppController extends AppController {
  // Avoid platform version lookup and automatic database cleanup in UI tests.
  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storage;
  late _PendingTransactionController controller;

  Transaction transaction({bool trashed = false}) => Transaction(
        id: 1,
        description: 'Original groceries',
        type: TransactionType.expenditure,
        amount: 4200,
        date: DateTime(2020, 1, 1),
        category: 'food',
        contactId: 0,
        deletedAt: trashed ? DateTime.now() : null,
      );

  setUpAll(() async {
    await initializeDateFormatting('en_NG');
    storage = await Directory.systemTemp.createTemp('transaction_duplicate');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => storage.path,
    );
    await GetStorage.init();
    await GetStorage().write(AppConstants.SLIDABLE_PEEK_TRASH, true);
  });
  setUp(() {
    Get.put(CurrencyController(), permanent: true);
    Get.put<AppController>(_AppController(), permanent: true);
    controller = _PendingTransactionController();
    Get.put<TransactionController>(controller, permanent: true);
  });
  tearDown(Get.reset);
  tearDownAll(() async => storage.delete(recursive: true));

  Future<void> open(WidgetTester tester, Widget screen) async {
    controller.result = Completer<DuplicateTransactionResult>();
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GetMaterialApp(
      theme:
          ThemeData(useMaterial3: true, extensions: const [AppPalette.light]),
      home: Scaffold(
          body: TextButton(
        onPressed: () => Get.to(() => screen),
        child: const Text('Open test screen'),
      )),
    ));
    await tester.tap(find.text('Open test screen'));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  Finder duplicateButton(String tooltip) => find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == tooltip);

  for (final details in [false, true]) {
    testWidgets(
        '${details ? 'details' : 'row'} shows progress, disables repeat taps and stays open',
        (tester) async {
      final source = transaction();
      await open(
          tester,
          details
              ? TransactionDetailScreen(transaction: source)
              : Scaffold(body: TransactionRow(transaction: source)));
      if (!details) {
        await tester.drag(find.byType(TransactionRow), const Offset(250, 0));
        await tester.pumpAndSettle();
      }
      final action = details
          ? find.byTooltip('Duplicate transaction')
          : find.text('Duplicate');
      await tester.tap(action);
      await tester.pump();
      expect(controller.requests, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      if (details) {
        expect(
            tester
                .widget<IconButton>(duplicateButton('Copying transaction…'))
                .onPressed,
            isNull);
      } else {
        expect(
            tester
                .widget<CustomSlidableAction>(find.ancestor(
                    of: find.text('Copying…'),
                    matching: find.byType(CustomSlidableAction)))
                .onPressed,
            isNull);
      }
      controller.result.complete(DuplicateTransactionResult.created);
      await tester.pumpAndSettle();
      expect(find.text('Original groceries'), findsOneWidget);
      expect(find.text('Open test screen'), findsNothing);
      expect(find.text('Duplicated'), findsOneWidget);
      expect(source.date, DateTime(2020, 1, 1));
      expect(controller.requests, 1);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  }

  testWidgets('failed writes leave the action available for retry',
      (tester) async {
    await open(tester, TransactionDetailScreen(transaction: transaction()));
    await tester.tap(find.byTooltip('Duplicate transaction'));
    await tester.pump();
    controller.result.completeError(Exception('Write failed'));
    await tester.pumpAndSettle();
    expect(find.text('No copy was saved. Please try again.'), findsOneWidget);
    expect(
        tester
            .widget<IconButton>(duplicateButton('Duplicate transaction'))
            .onPressed,
        isNotNull);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    controller.result = Completer<DuplicateTransactionResult>();
    await tester.tap(find.byTooltip('Duplicate transaction'));
    await tester.pump();
    controller.result.complete(DuplicateTransactionResult.created);
    await tester.pumpAndSettle();
    expect(controller.requests, 2);
    expect(find.text('Duplicated'), findsOneWidget);
    await finish(tester);
  });

  for (final outcome in [
    DuplicateTransactionResult.refreshFailed,
    DuplicateTransactionResult.unavailable
  ]) {
    testWidgets('communicates $outcome without submitting again',
        (tester) async {
      await open(tester, TransactionDetailScreen(transaction: transaction()));
      await tester.tap(find.byTooltip('Duplicate transaction'));
      await tester.pump();
      controller.result.complete(outcome);
      await tester.pumpAndSettle();
      expect(
          find.text(outcome == DuplicateTransactionResult.refreshFailed
              ? 'Transaction saved. Reopen the list to refresh it.'
              : 'This transaction was deleted or moved to Trash.'),
          findsOneWidget);
      expect(controller.requests, 1);
      expect(find.text('Original groceries'), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('multi-select mode hides duplication even on an unselected row',
      (tester) async {
    await open(
        tester,
        Scaffold(
            body: TransactionRow(
                transaction: transaction(), isMultiSelectMode: true)));
    await tester.drag(find.byType(TransactionRow), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionDuplicateAction), findsNothing);
    expect(tester.widget<Slidable>(find.byType(Slidable)).enabled, isFalse);
    await finish(tester);
  });

  testWidgets('Trash exposes restore and delete without duplication',
      (tester) async {
    controller.trashedTransactions.assignAll([transaction(trashed: true)]);
    await open(tester, const TrashView());
    await tester.drag(find.text('Original groceries'), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(find.text('Restore'), findsOneWidget);
    expect(find.byType(TransactionDuplicateAction), findsNothing);
    expect(find.text('Duplicate'), findsNothing);
    expect(controller.requests, 0);
    await finish(tester);
  });

  testWidgets('a trashed transaction has no duplicate action in details',
      (tester) async {
    await open(tester,
        TransactionDetailScreen(transaction: transaction(trashed: true)));
    expect(find.byType(TransactionDuplicateAction), findsNothing);
    expect(controller.requests, 0);
    await finish(tester);
  });
}
