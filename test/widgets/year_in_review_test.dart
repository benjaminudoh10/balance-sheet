import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/summary_amounts_privacy_controller.dart';
import 'package:balance_sheet/controllers/year_in_review_controller.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/screens/year_in_review_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/theme/app_theme.dart';
import 'package:balance_sheet/utils.dart';
import 'package:balance_sheet/widgets/year_in_review_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

class _Currency extends CurrencyController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Privacy extends SummaryAmountsPrivacyController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  setUpAll(() => initializeDateFormatting('en_NG'));
  tearDown(() async {
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  });

  final populated = [
    Transaction(
      id: 1,
      description: 'Salary',
      type: TransactionType.income,
      amount: 100000,
      date: DateTime(2026, 1, 1),
      category: 'salary',
      contactId: 0,
    ),
    Transaction(
      id: 2,
      description: 'Groceries',
      type: TransactionType.expenditure,
      amount: 20000,
      date: DateTime(2026, 2, 1),
      category: 'food',
      contactId: 0,
    ),
  ];

  Future<YearInReviewController> open(WidgetTester tester,
      {List<Transaction>? records,
      bool hidden = false,
      bool seasonal = true,
      Size size = const Size(390, 844),
      double textScale = 1,
      bool fail = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.put<CurrencyController>(_Currency());
    final privacy = Get.put<SummaryAmountsPrivacyController>(_Privacy());
    privacy.showHomeSummaryAmounts.value = !hidden;
    final controller = Get.put(YearInReviewController(
      clock: () => DateTime(2027, 1, 1),
      readYears: (_) async => [2026],
      readTransactions: (year, now) async {
        if (fail) throw StateError('database');
        return records ?? populated;
      },
    ));
    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.dark(primary: AppPalette.dark.mint),
        extensions: const [AppPalette.dark],
        textTheme: midnightScaledTextTheme(ThemeData.dark().textTheme),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Scaffold(
          body: SafeArea(child: YearInReviewEntry(seasonal: seasonal))),
    ));
    await tester.pumpAndSettle();
    await tester
        .tap(find.text(seasonal ? 'Your 2026 in review' : 'Year in Review'));
    await tester.pumpAndSettle();
    if (!seasonal) {
      expect(find.byType(YearInReviewArchiveScreen), findsOneWidget);
      await tester.tap(find.text('Your 2026 in review'));
      await tester.pumpAndSettle();
    }
    return controller;
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  }

  testWidgets('banner opens six pages, supports swipe, replay and Done',
      (tester) async {
    await open(tester);
    expect(find.text('Your 2026'), findsOneWidget);
    expect(find.text('1 / 6'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(find.text('The big picture'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await next(tester);
    }
    expect(find.text('That was your 2026'), findsOneWidget);
    await tester.tap(find.text('Replay'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await next(tester);
    }
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(YearInReviewScreen), findsNothing);
    expect(find.text('Your 2026 in review'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('amount visibility masks money, percentages, and chart semantics',
      (tester) async {
    await open(tester, hidden: true);
    await next(tester);
    expect(find.text(formatMinorUnits(100000, 'NGN')), findsNothing);
    expect(find.text('*****'), findsWidgets);
    await tester.tap(find.byTooltip('Show amounts'));
    await tester.pumpAndSettle();
    expect(find.text(formatMinorUnits(100000, 'NGN')), findsOneWidget);
    await tester.tap(find.byTooltip('Hide amounts'));
    await tester.pumpAndSettle();
    await next(tester);
    expect(find.textContaining('% of recorded expenses'), findsNothing);
    expect(find.byType(LinearProgressIndicator),
        findsOneWidget); // Page progress only.
    await next(tester);
    expect(find.text('Monthly amounts are hidden.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Show amounts'));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNWidgets(25));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('January: income')), findsOneWidget);
    semantics.dispose();
    await tester.longPress(find.text('Jan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('January: income'), findsOneWidget);
    expect(
        Get.find<SummaryAmountsPrivacyController>()
            .showHomeSummaryAmounts
            .value,
        isFalse);
    await tester.tap(find.byTooltip('Close review'));
    await tester.pumpAndSettle();
    await finish(tester);
  });

  testWidgets('Insights archive and sparse years omit spending pages',
      (tester) async {
    await open(tester, records: [populated.first], seasonal: false);
    expect(find.text('1 / 5'), findsOneWidget);
    await next(tester);
    await next(tester);
    expect(find.text('Month by month'), findsOneWidget);
    await next(tester);
    expect(find.text('Standout moments'), findsOneWidget);
    expect(find.text('Largest expense'), findsNothing);
    await finish(tester);
  });

  testWidgets('empty records and failed loads have usable states',
      (tester) async {
    final controller = await open(tester, records: []);
    expect(find.text('No recorded transactions for 2026 yet.'), findsOneWidget);
    expect(controller.loading.value, isFalse);
    await finish(tester);
    await open(tester, fail: true);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load your year in review'),
        findsOneWidget);
    await finish(tester);
  });

  for (final size in [const Size(320, 568), const Size(844, 390)]) {
    testWidgets('pages fit $size with large text and reduced motion',
        (tester) async {
      await open(tester, size: size, textScale: 2);
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 5; i++) {
        await next(tester);
      }
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Page 6 of 6'), findsOneWidget);
      handle.dispose();
      await finish(tester);
    });
  }
}
