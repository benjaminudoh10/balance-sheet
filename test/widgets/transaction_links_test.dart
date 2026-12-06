import 'dart:async';
import 'dart:io';

import 'package:balance_sheet/controllers/contact_controller.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/tag.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/screens/transaction_detail_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils.dart';
import 'package:balance_sheet/widgets/transaction_link_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../helpers/database_test_setup.dart';

class _Controller extends TransactionController {
  Completer<void>? gate;
  int writes = 0;
  @override
  void onReady() {}
  @override
  Future<TransactionLinkSaveResult> linkTransactions(int a, int b, int amount) {
    writes++;
    return super.linkTransactions(a, b, amount);
  }

  @override
  Future<void> loadHomeScreenData() async {
    if (gate != null) await gate!.future;
    await super.loadHomeScreenData();
  }
}

class _Contacts extends ContactController {
  @override
  void onReady() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storage;
  late Transaction source;
  late int refundId;
  late _Controller controller;
  setUpAll(() async {
    initializeSqfliteFfiForTests();
    await initializeDateFormatting('en_NG');
    storage = await Directory.systemTemp.createTemp('transaction_links');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => storage.path);
    await GetStorage.init();
  });
  setUp(() async {
    await resetAppDatabaseFile();
    final cid = await db.addContact(Contact(name: 'Alice'));
    source = Transaction(
        description: 'Loan to Alice',
        type: TransactionType.expenditure,
        amount: 10000,
        date: DateTime(2024, 1, 1),
        category: 'food',
        contactId: cid);
    source.id = await db.addTransaction(source);
    final tag = Tag(id: await db.addTag('Repaid loan'), name: 'Repaid loan');
    refundId = await db.addTransaction(Transaction(
        description: 'Repayment from Alice',
        type: TransactionType.income,
        amount: 4000,
        date: DateTime(2024, 2, 1),
        category: 'salary',
        tags: [tag],
        contactId: cid));
    await db.addTransaction(Transaction(
        description: 'Unrelated income',
        type: TransactionType.income,
        amount: 1000,
        date: DateTime.now(),
        category: 'salary',
        contactId: 0));
    Get.put(CurrencyController(), permanent: true);
    final contacts = _Contacts()
      ..contacts.assignAll([Contact(id: cid, name: 'Alice')]);
    Get.put<ContactController>(contacts, permanent: true);
    controller = _Controller();
    Get.put<TransactionController>(controller, permanent: true);
  });
  tearDown(Get.reset);
  tearDownAll(() async {
    await AppDb().closeForTesting();
    await storage.delete(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (int i = 0; i < 100; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
      if (ready()) return;
    }
    throw StateError('Timed out waiting for database-backed UI');
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GetMaterialApp(
      theme:
          ThemeData(useMaterial3: true, extensions: const [AppPalette.light]),
      home: TransactionDetailScreen(transaction: source),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Link transaction'));
    await tester.tap(find.text('Link transaction'));
    await waitFor(
        tester,
        () => find
            .byKey(ValueKey('link_candidate_$refundId'))
            .evaluate()
            .isNotEmpty);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  Future<void> preview(WidgetTester tester) async {
    await tester.tap(find.byKey(ValueKey('link_candidate_$refundId')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '40.00');
  }

  testWidgets('search matches contacts and cancellation writes nothing',
      (tester) async {
    await open(tester);
    expect(find.text('Unrelated income'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Alice');
    await tester.pump(const Duration(milliseconds: 300));
    await waitFor(
        tester,
        () => find
            .byKey(ValueKey('link_candidate_$refundId'))
            .evaluate()
            .isNotEmpty);
    expect(find.text('Unrelated income'), findsNothing);
    await preview(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    final rows =
        await tester.runAsync(() => links.getTransactionLinks(source.id));
    expect(rows, isEmpty);
    expect(controller.writes, 0);
    await finish(tester);
  });

  testWidgets(
      'partial linking guards repeat submits, updates Details and can be unlinked',
      (tester) async {
    await open(tester);
    await preview(tester);
    await tester.enterText(find.byType(TextField), '30');
    controller.gate = Completer<void>();
    final submit = tester
        .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Link transactions'))
        .onPressed!;
    final keyboard =
        tester.widget<TextField>(find.byType(TextField)).onSubmitted!;
    submit();
    submit();
    keyboard('30');
    await waitFor(tester, () => find.text('Linking…').evaluate().isNotEmpty);
    expect(controller.writes, 1);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Linking…'))
            .onPressed,
        isNull);
    final saved =
        await tester.runAsync(() => links.getTransactionLinks(source.id));
    expect(saved!.single.amountMinor, 3000);
    controller.gate!.complete();
    await waitFor(
        tester,
        () =>
            find.byType(TransactionLinkPicker).evaluate().isEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(
        find.text('Counted in totals: ${formatAmount(7000)}'), findsOneWidget);
    expect(find.text('Repayment from Alice'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    controller.gate = null;
    await tester.ensureVisible(find.text('Repayment from Alice'));
    await tester.tap(find.text('Repayment from Alice'));
    await waitFor(tester, () => find.text('Repaid loan').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(
        find.text('Counted in totals: ${formatAmount(1000)}'), findsOneWidget);
    Get.back();
    await waitFor(
        tester,
        () =>
            find
                .text('Counted in totals: ${formatAmount(7000)}')
                .evaluate()
                .isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Unlink Repayment from Alice'));
    await tester.tap(find.byTooltip('Unlink Repayment from Alice'));
    await waitFor(
        tester,
        () =>
            find.text('Repayment from Alice').evaluate().isEmpty &&
            !controller.savingTransactionLink.value &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => links.getTransactionLinks(source.id)),
        isEmpty);
    expect(
        (await tester.runAsync(() => db.getTransactionById(source.id)))!.amount,
        10000);
    await finish(tester);
  });

  testWidgets(
      'stale target moved to Trash is rejected and amount input is preserved',
      (tester) async {
    await open(tester);
    await preview(tester);
    await tester.enterText(find.byType(TextField), '20');
    await tester.runAsync(() => db.moveTransactionToTrash(refundId));
    await tester.tap(find.text('Link transactions'));
    await waitFor(
        tester,
        () => find
            .text('Transactions in Trash cannot be linked.')
            .evaluate()
            .isNotEmpty);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '20');
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Link transactions'))
            .onPressed,
        isNotNull);
    expect(await tester.runAsync(() => links.getTransactionLinks(source.id)),
        isEmpty);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await finish(tester);
  });

  testWidgets(
      'over-allocation is caught before a write and keyboard inset stays usable',
      (tester) async {
    await open(tester);
    await preview(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '50');
    await tester.ensureVisible(find.text('Link transactions'));
    await tester.tap(find.text('Link transactions'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a positive amount'), findsOneWidget);
    expect(controller.writes, 0);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await finish(tester);
  });
}
