import 'package:balance_sheet/constants/app.dart';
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
import 'package:balance_sheet/widgets/year_in_review_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  TestWidgetsFlutterBinding.ensureInitialized();
  final platformCalls = <MethodCall>[];
  setUpAll(() async {
    await initializeDateFormatting('en_NG');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
  });
  setUp(platformCalls.clear);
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
      bool fail = false,
      bool reducedMotion = true,
      bool accessibleNavigation = false,
      bool enterReview = true,
      EdgeInsets safeInsets = EdgeInsets.zero}) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(
        top: safeInsets.top,
        bottom: safeInsets.bottom,
        left: safeInsets.left,
        right: safeInsets.right);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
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
          disableAnimations: reducedMotion,
          accessibleNavigation: accessibleNavigation,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: seasonal
            ? const SizedBox.expand()
            : const SafeArea(child: YearInReviewEntry()),
        floatingActionButton:
            seasonal ? const YearInReviewFloatingButton() : null,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(seasonal
        ? find.byTooltip('Your 2026 in review')
        : find.text('Year in Review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    if (!seasonal) {
      expect(find.byType(YearInReviewArchiveScreen), findsOneWidget);
      if (enterReview) {
        await tester.tap(find.text('Your 2026 in review'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
      }
    }
    return controller;
  }

  Future<void> next(WidgetTester tester) async {
    final area =
        tester.getRect(find.byKey(const ValueKey('review_slide_tap_area')));
    await tester.tapAt(
        Offset(area.left + area.width * 0.8, area.top + area.height * 0.7));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await Get.delete<YearInReviewController>(force: true);
    Get.reset();
  }

  Finder shownPage(int page) =>
      find.byKey(ValueKey('review_slide_${page - 1}'));

  List<double> progressValues(WidgetTester tester) => tester
      .widgetList<LinearProgressIndicator>(find.descendant(
        of: find.byKey(const ValueKey('review_progress')),
        matching: find.byType(LinearProgressIndicator),
      ))
      .map((bar) => bar.value!)
      .toList();

  double elapsed(WidgetTester tester) {
    final progress = progressValues(tester);
    final page = List.generate(progress.length, (index) => index)
        .firstWhere((index) => shownPage(index + 1).evaluate().isNotEmpty);
    return progress[page];
  }

  testWidgets(
      'fullscreen backdrop covers wide screens while controls avoid cutouts',
      (tester) async {
    const size = Size(1024, 768);
    const insets = EdgeInsets.fromLTRB(28, 44, 24, 34);
    await open(tester, size: size, safeInsets: insets);
    final backdrop = find.descendant(
        of: find.byType(YearInReviewScreen),
        matching: find.byType(YearInReviewBackdrop));
    expect(tester.getRect(backdrop), Offset.zero & size);
    final close = tester.getRect(find.byTooltip('Close review'));
    final privacy = tester.getRect(find.byTooltip('Hide amounts'));
    final progress =
        tester.getRect(find.byKey(const ValueKey('review_progress')));
    expect(close.top, greaterThanOrEqualTo(insets.top));
    expect(close.left, greaterThanOrEqualTo(insets.left));
    expect(privacy.right, lessThanOrEqualTo(size.width - insets.right));
    expect(progress.width, greaterThan(700));
    expect(progress.left, greaterThanOrEqualTo(insets.left));
    expect(progress.right, lessThanOrEqualTo(size.width - insets.right));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('fullscreen system UI restores when covered and after closing',
      (tester) async {
    List<Object?> modes() => platformCalls
        .where((call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
        .map((call) => call.arguments)
        .toList();
    await open(tester);
    expect(modes().last, SystemUiMode.immersiveSticky.toString());
    Get.to(() => const Scaffold(body: Text('Covering screen')),
        transition: Transition.noTransition);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(modes().last, SystemUiMode.edgeToEdge.toString());
    Get.back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(modes().last, SystemUiMode.immersiveSticky.toString());
    await tester.tap(find.byTooltip('Close review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(modes().last, SystemUiMode.edgeToEdge.toString());
    expect(find.byType(YearInReviewScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('side-by-side segments fill forward and reflect navigation',
      (tester) async {
    await open(tester);
    expect(find.text('1 / 7'), findsNothing);
    expect(find.byTooltip('Pause review'), findsNothing);
    expect(find.byTooltip('Play review'), findsNothing);
    final initial = progressValues(tester);
    expect(initial, hasLength(7));
    expect(initial.skip(1), everyElement(0));
    await tester.pump(const Duration(seconds: 2));
    expect(progressValues(tester).first, greaterThan(initial.first));
    await next(tester);
    final second = progressValues(tester);
    expect(second.first, 1);
    expect(second[1], lessThan(0.1));
    expect(second.skip(2), everyElement(0));
    final firstRect =
        tester.getRect(find.byKey(const ValueKey('review_countdown_0')));
    final nextRect =
        tester.getRect(find.byKey(const ValueKey('review_countdown_1')));
    expect(nextRect.left, greaterThan(firstRect.right));
    expect(nextRect.top, firstRect.top);
    expect(nextRect.width, closeTo(firstRect.width, 0.01));
    final area =
        tester.getRect(find.byKey(const ValueKey('review_slide_tap_area')));
    await tester.tapAt(Offset(area.left + area.width * 0.2, area.center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(progressValues(tester).first, lessThan(0.1));
    expect(progressValues(tester).skip(1), everyElement(0));
    await finish(tester);
  });

  testWidgets('countdown advances, resets on tap, and closes after the recap',
      (tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(elapsed(tester), greaterThan(0.3));
    await next(tester);
    expect(shownPage(2), findsOneWidget);
    expect(elapsed(tester), lessThan(0.1));
    await tester.pump(AppConstants.yearInReviewSlideDuration);
    await tester.pump();
    expect(shownPage(3), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.pump(AppConstants.yearInReviewSlideDuration);
      // Flutter completes its simulation on the frame after the duration.
      await tester.pump(const Duration(milliseconds: 17));
      expect(shownPage(i + 4), findsOneWidget,
          reason: 'Countdown cycle $i; remaining ${elapsed(tester)}');
    }
    expect(shownPage(7), findsOneWidget);
    expect(find.text('Replay'), findsNothing);
    expect(find.text('Done'), findsNothing);
    await tester.pump(AppConstants.yearInReviewSlideDuration);
    await tester.pump(const Duration(milliseconds: 17));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byType(YearInReviewScreen), findsNothing);
    expect(find.byTooltip('Your 2026 in review'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.byTooltip('Your 2026 in review'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('holding pauses progress until the screen is released',
      (tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 2));
    final beforeHold = elapsed(tester);
    final area =
        tester.getRect(find.byKey(const ValueKey('review_slide_tap_area')));
    final touch =
        await tester.startGesture(Offset(area.center.dx, area.bottom - 30));
    await tester.pump(const Duration(seconds: 12));
    expect(shownPage(1), findsOneWidget);
    expect(elapsed(tester), closeTo(beforeHold, 0.02));
    await touch.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(shownPage(2), findsOneWidget);
    await finish(tester);
  });

  testWidgets('background animation resumes after a scroll comes to rest',
      (tester) async {
    await open(tester, size: const Size(320, 480), reducedMotion: false);
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    final backdrop = find.descendant(
        of: find.byType(YearInReviewScreen),
        matching: find.byType(YearInReviewBackdrop));
    final painter = tester
        .widget<CustomPaint>(
            find.descendant(of: backdrop, matching: find.byType(CustomPaint)))
        .painter!;
    var animationTicks = 0;
    void recordTick() => animationTicks++;
    painter.addListener(recordTick);
    addTearDown(() => painter.removeListener(recordTick));
    await tester.pump(const Duration(milliseconds: 100));
    expect(animationTicks, greaterThan(0));

    final scrollable = tester.state<ScrollableState>(
        find.descendant(of: shownPage(4), matching: find.byType(Scrollable)));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    final content = find.descendant(
        of: shownPage(4), matching: find.byType(SingleChildScrollView));
    await tester.fling(content, const Offset(0, -120), 800);
    await tester.pump(const Duration(milliseconds: 16));
    expect(scrollable.position.isScrollingNotifier.value, isTrue);
    expect(tester.widget<YearInReviewBackdrop>(backdrop).active, isFalse);
    for (var frame = 0;
        frame < 120 && scrollable.position.isScrollingNotifier.value;
        frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scrollable.position.isScrollingNotifier.value, isFalse);
    await tester.pump();
    expect(shownPage(4), findsOneWidget);
    expect(tester.widget<YearInReviewBackdrop>(backdrop).active, isTrue);
    final ticksAfterScroll = animationTicks;
    final progressAfterScroll = elapsed(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(animationTicks, greaterThan(ticksAfterScroll));
    expect(elapsed(tester), greaterThan(progressAfterScroll));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('background and refreshed data preserve slide and countdown',
      (tester) async {
    await open(tester);
    await next(tester);
    await tester.pump(const Duration(seconds: 2));
    final before = elapsed(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 20));
    expect(shownPage(2), findsOneWidget);
    expect(elapsed(tester), closeTo(before, 0.02));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(shownPage(2), findsOneWidget);
    expect(elapsed(tester), closeTo(before, 0.04));
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(shownPage(3), findsOneWidget);
    await finish(tester);
  });

  testWidgets('covering the review with another route pauses playback',
      (tester) async {
    await open(tester);
    await next(tester);
    await tester.pump(const Duration(seconds: 2));
    Get.to(() => const Scaffold(body: Text('Covering screen')),
        transition: Transition.noTransition);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(seconds: 20));
    Get.back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(shownPage(2), findsOneWidget);
    expect(elapsed(tester), lessThan(0.5));
    await finish(tester);
  });

  testWidgets(
      'screen-reader playback starts paused and each slide has an opaque backdrop',
      (tester) async {
    await open(tester, accessibleNavigation: true);
    await tester.pump(const Duration(seconds: 12));
    expect(shownPage(1), findsOneWidget);
    expect(find.byTooltip('Play review'), findsNothing);
    expect(find.byTooltip('Pause review'), findsNothing);
    const variants = [0, 1, 2, 3, 4, 6, 5];
    for (var page = 0; page < variants.length; page++) {
      final backdrop = find.descendant(
          of: find.byType(YearInReviewScreen),
          matching: find.byType(YearInReviewBackdrop));
      expect(tester.widget<YearInReviewBackdrop>(backdrop).variant,
          variants[page]);
      expect(reviewBackgroundColor(AppPalette.dark, variants[page]).a, 1);
      expect(find.byType(BackdropFilter), findsNothing);
      if (page < variants.length - 1) await next(tester);
    }
    await finish(tester);
  });

  testWidgets('tapping past the last slide closes and reopening starts fresh',
      (tester) async {
    await open(tester);
    expect(find.text('Your 2026'), findsOneWidget);
    expect(shownPage(1), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    expect(find.text('Back'), findsNothing);
    await next(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('The big picture'), findsOneWidget);
    final area =
        tester.getRect(find.byKey(const ValueKey('review_slide_tap_area')));
    await tester.tapAt(
        Offset(area.left + area.width * 0.2, area.top + area.height * 0.7));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(shownPage(1), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await next(tester);
    }
    expect(find.text('That was your 2026'), findsOneWidget);
    expect(find.text('Replay'), findsNothing);
    expect(find.text('Done'), findsNothing);
    await next(tester);
    expect(find.byType(YearInReviewScreen), findsNothing);
    expect(find.byTooltip('Your 2026 in review'), findsOneWidget);
    await tester.tap(find.byTooltip('Your 2026 in review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(shownPage(1), findsOneWidget);
    expect(elapsed(tester), lessThan(0.1));
    await finish(tester);
  });

  testWidgets('amount visibility masks money, percentages, and chart semantics',
      (tester) async {
    await open(tester, hidden: true);
    await next(tester);
    expect(find.text(formatMinorUnits(100000, 'NGN')), findsNothing);
    expect(find.text('*****'), findsWidgets);
    await tester.tap(find.byTooltip('Show amounts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text(formatMinorUnits(100000, 'NGN')), findsOneWidget);
    await tester.tap(find.byTooltip('Hide amounts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await next(tester);
    expect(find.textContaining('% of recorded expenses'), findsNothing);
    expect(find.byType(LinearProgressIndicator),
        findsNWidgets(7)); // Slide progress only.
    await next(tester);
    expect(find.text('Monthly amounts are hidden.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(7));
    await tester.tap(find.byTooltip('Show amounts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNWidgets(7));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('January: income')), findsOneWidget);
    semantics.dispose();
    await tester.longPress(find.text('Jan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.textContaining('January: income'), findsOneWidget);
    expect(
        Get.find<SummaryAmountsPrivacyController>()
            .showHomeSummaryAmounts
            .value,
        isFalse);
    await tester.tap(find.byTooltip('Close review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await finish(tester);
  });

  testWidgets('monthly columns share a scale and zero amounts use hollow dots',
      (tester) async {
    await open(tester, accessibleNavigation: true);
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    Finder bar(String series, int month) =>
        find.byKey(ValueKey('review_${series}_$month'));
    final incomeHeight = tester.getSize(bar('income', 1)).height;
    final expenseHeight = tester.getSize(bar('expense', 2)).height;
    expect(expenseHeight / incomeHeight, closeTo(0.2, 0.001));
    final zero = tester.widget<Container>(find.descendant(
        of: bar('income', 3), matching: find.byType(Container)));
    final decoration = zero.decoration! as BoxDecoration;
    expect(decoration.color, isNull);
    expect(decoration.border, isNotNull);
    expect(tester.getSize(bar('income', 3)).height, lessThan(expenseHeight));
    expect(
        find.descendant(
            of: shownPage(4), matching: find.byType(LinearProgressIndicator)),
        findsNothing);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('March: income.*No recorded activity')),
        findsOneWidget);
    semantics.dispose();
    await finish(tester);
  });

  testWidgets('rhythm describes activity even when monetary amounts are hidden',
      (tester) async {
    await open(tester, hidden: true, accessibleNavigation: true);
    for (var i = 0; i < 5; i++) {
      await next(tester);
    }
    expect(find.text('Your rhythm'), findsOneWidget);
    expect(find.text('months with recorded activity'), findsOneWidget);
    expect(find.text('Busiest recorded month'), findsOneWidget);
    expect(find.text('January'), findsOneWidget);
    expect(find.text('1 recorded transaction'), findsOneWidget);
    expect(find.text('2 months'), findsOneWidget);
    expect(find.text('January – February'), findsOneWidget);
    expect(find.text(formatMinorUnits(100000, 'NGN')), findsNothing);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('January: 1 recorded transaction'),
        findsOneWidget);
    expect(find.bySemanticsLabel('March: 0 recorded transactions'),
        findsOneWidget);
    semantics.dispose();
    await next(tester);
    expect(find.text('That was your 2026'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Insights archive and sparse years omit spending pages',
      (tester) async {
    await open(tester, records: [populated.first], seasonal: false);
    expect(shownPage(1), findsOneWidget);
    expect(progressValues(tester), hasLength(6));
    await next(tester);
    await next(tester);
    expect(find.text('Month by month'), findsOneWidget);
    expect(
        tester
            .widget<YearInReviewBackdrop>(find.descendant(
              of: find.byType(YearInReviewScreen),
              matching: find.byType(YearInReviewBackdrop),
            ))
            .variant,
        3);
    await next(tester);
    expect(find.text('Standout moments'), findsOneWidget);
    expect(find.text('Largest expense'), findsNothing);
    await finish(tester);
  });

  testWidgets('fully matched records still have a rhythm slide',
      (tester) async {
    await open(tester,
        records: [
          Transaction(
            id: 1,
            description: 'Repaid entry',
            type: TransactionType.income,
            amount: 100000,
            matchedAmountMinor: 100000,
            date: DateTime(2026, 12),
            category: 'salary',
            contactId: 0,
          ),
        ],
        accessibleNavigation: true);
    expect(progressValues(tester), hasLength(4));
    await next(tester);
    await next(tester);
    expect(find.text('Your rhythm'), findsOneWidget);
    expect(find.text('month with recorded activity'), findsOneWidget);
    expect(find.text('1 month'), findsOneWidget);
    expect(find.text('December'), findsNWidgets(2));
    expect(find.text('Month by month'), findsNothing);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  for (final insets in [
    const EdgeInsets.fromLTRB(59, 0, 0, 21),
    const EdgeInsets.fromLTRB(0, 0, 59, 21),
  ]) {
    testWidgets('year picker avoids landscape cutout $insets', (tester) async {
      const size = Size(844, 390);
      await open(tester,
          seasonal: false, enterReview: false, size: size, safeInsets: insets);
      void expectSafePicker() {
        final prompt =
            tester.getRect(find.textContaining('Choose a year to revisit.'));
        final card = tester.getRect(find.byType(Card));
        final viewport = tester.getRect(find.byType(ListView));
        expect(prompt.left, greaterThanOrEqualTo(insets.left + 20));
        expect(prompt.right, lessThanOrEqualTo(size.width - insets.right - 20));
        expect(card.left, greaterThanOrEqualTo(insets.left + 20));
        expect(card.right, lessThanOrEqualTo(size.width - insets.right - 20));
        expect(viewport.bottom, lessThanOrEqualTo(size.height - insets.bottom));
        expect(tester.takeException(), isNull);
      }

      expectSafePicker();
      await tester.tap(find.text('Your 2026 in review'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.tap(find.byTooltip('Close review'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.byType(YearInReviewArchiveScreen), findsOneWidget);
      expectSafePicker();
      await finish(tester);
    });
  }

  testWidgets('empty records and failed loads have usable states',
      (tester) async {
    final controller = await open(tester, records: []);
    expect(find.text('No recorded transactions for 2026 yet.'), findsOneWidget);
    expect(controller.loading.value, isFalse);
    await finish(tester);
    await open(tester, fail: true);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.textContaining('Could not load your year in review'),
        findsOneWidget);
    await finish(tester);
  });

  for (final size in [const Size(320, 568), const Size(844, 390)]) {
    testWidgets('pages fit $size with large text and reduced motion',
        (tester) async {
      await open(tester, size: size, textScale: 2);
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 6; i++) {
        await next(tester);
      }
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Page 7 of 7'), findsOneWidget);
      handle.dispose();
      await finish(tester);
    });
  }
}
