import 'dart:async';
import 'dart:io';

import 'package:balance_sheet/constants/app.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/investment_controller.dart';
import 'package:balance_sheet/controllers/summary_amounts_privacy_controller.dart';
import 'package:balance_sheet/models/other_asset_line_item.dart';
import 'package:balance_sheet/models/other_investment.dart';
import 'package:balance_sheet/screens/plan_stocks_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:intl/date_symbol_data_local.dart';

class _DelayedInvestmentController extends InvestmentController {
  late Completer<void> save;
  int saveCalls = 0;
  String? lastOperation;

  @override
  void onReady() {}

  Future<void> _write(String operation) {
    saveCalls++;
    lastOperation = operation;
    return save.future;
  }

  @override
  Future<void> addOtherInvestment({
    required String label,
    required bool entryIsFcy,
  }) =>
      _write('add investment');

  @override
  Future<void> updateOtherInvestment(OtherInvestment investment) =>
      _write('edit investment');

  @override
  Future<void> addOtherAssetLineItem({
    required int assetId,
    required String description,
    required int amountMinor,
    required bool entryIsFcy,
    required int entryAmountMinor,
    required int occurredAtMs,
  }) =>
      _write('add entry');

  @override
  Future<void> updateOtherAssetLineItem(OtherAssetLineItem item) =>
      _write('edit entry');

  @override
  Future<List<OtherAssetLineItem>> getLineItemsForAsset(int assetId) async => [
        OtherAssetLineItem(
          id: 11,
          assetId: assetId,
          description: 'Opening deposit',
          amountMinor: 10000,
          entryCurrency: 'lcy',
          entryAmountMinor: 10000,
          occurredAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
          createdAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
        ),
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storageDirectory;
  late _DelayedInvestmentController investments;

  setUpAll(() async {
    await initializeDateFormatting('en_NG');
    storageDirectory = await Directory.systemTemp.createTemp('investment_save');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => storageDirectory.path,
    );
    await GetStorage.init();
  });

  setUp(() async {
    await GetStorage().erase();
    await GetStorage()
        .write(AppConstants.SLIDABLE_PEEK_INVESTMENTS_OTHER, true);
    Get.put(CurrencyController());
    Get.put(SummaryAmountsPrivacyController());
    investments = _DelayedInvestmentController();
    investments.otherInvestments.add(OtherInvestment(
      id: 1,
      label: 'Cash reserve',
      valueLcyMinor: 10000,
      entryCurrency: 'lcy',
      entryMinor: 10000,
      sortOrder: 0,
      updatedAtMs: 0,
    ));
    investments.otherInvestmentsTotalMinor.value = 10000;
    Get.put<InvestmentController>(investments);
  });

  tearDown(Get.reset);
  tearDownAll(() async => storageDirectory.delete(recursive: true));

  Future<void> openEditor(WidgetTester tester, String operation) async {
    investments.save = Completer<void>();
    tester.view.physicalSize = const Size(500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: const [AppPalette.light],
      ),
      home: const PlanStocksScreen(),
    ));
    await tester.tap(find.text('Other investments'));
    await tester.pumpAndSettle();
    if (operation == 'add investment') {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'New investment');
      return;
    }

    await tester.tap(find.text('Cash reserve'));
    await tester.pumpAndSettle();
    switch (operation) {
      case 'edit investment':
        await tester.tap(find.text('Edit'));
        break;
      case 'add entry':
        await tester.tap(find.text('Add entry'));
        break;
      case 'edit entry':
        final row = find.byKey(const ValueKey('other_asset_line_item_11'));
        await tester.drag(row, const Offset(-300, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: row, matching: find.text('Edit')));
        break;
    }
    await tester.pumpAndSettle();
    if (operation == 'add entry') {
      await tester.enterText(find.byType(TextField).first, 'New deposit');
      await tester.enterText(find.byType(TextField).last, '25');
    }
  }

  Finder saveButton(String operation) => find.widgetWithText(
      FilledButton, operation.startsWith('add') ? 'Add' : 'Save');

  Future<void> finish(WidgetTester tester) async {
    // Complete the success snackbar's timer and exit animation before teardown.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  for (final operation in [
    'add investment',
    'edit investment',
    'add entry',
    'edit entry',
  ]) {
    testWidgets('$operation submits once while a save is pending',
        (tester) async {
      await openEditor(tester, operation);
      final submit =
          tester.widget<FilledButton>(saveButton(operation)).onPressed!;
      final keyboardSubmit =
          tester.widget<TextField>(find.byType(TextField).last).onSubmitted!;

      // Two taps and a keyboard submission before a rebuild must still write once.
      submit();
      submit();
      keyboardSubmit('');
      await tester.pump();
      expect(investments.saveCalls, 1);
      expect(investments.lastOperation, operation);
      expect(find.text('Saving…'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Saving…'))
              .onPressed,
          isNull);
      expect(
          tester
              .widgetList<TextField>(find.byType(TextField))
              .every((field) => field.enabled == false),
          isTrue);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Saving…'), findsOneWidget);
      investments.save.complete();
      await tester.pumpAndSettle();
      expect(find.text('Saving…'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(investments.saveCalls, 1);
      await finish(tester);
    });
  }

  for (final operation in ['add investment', 'add entry']) {
    testWidgets(
        '$operation preserves input and allows retry after a write error',
        (tester) async {
      await openEditor(tester, operation);
      final originalInput = tester
          .widgetList<TextField>(find.byType(TextField))
          .map((field) => field.controller!.text)
          .toList();
      await tester.tap(saveButton(operation));
      await tester.pump();
      investments.save.completeError(Exception('Write failed'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Please try again.'), findsOneWidget);
      expect(tester.widget<FilledButton>(saveButton(operation)).onPressed,
          isNotNull);
      expect(
          tester
              .widgetList<TextField>(find.byType(TextField))
              .map((field) => field.controller!.text)
              .toList(),
          originalInput);

      investments.save = Completer<void>();
      await tester.tap(saveButton(operation));
      await tester.pump();
      expect(investments.saveCalls, 2);
      investments.save.complete();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await finish(tester);
    });

    testWidgets(
        '$operation does not offer a duplicate write after refresh fails',
        (tester) async {
      await openEditor(tester, operation);
      await tester.tap(saveButton(operation));
      await tester.pump();
      investments.save.completeError(
        OtherInvestmentsRefreshException(Exception('Read failed')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('Pull to refresh'), findsOneWidget);
      expect(investments.saveCalls, 1);
      await finish(tester);
    });
  }
}
