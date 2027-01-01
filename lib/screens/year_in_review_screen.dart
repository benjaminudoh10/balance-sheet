import 'dart:async';
import 'dart:math' as math;

import 'package:balance_sheet/constants/category.dart';
import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/summary_amounts_privacy_controller.dart';
import 'package:balance_sheet/controllers/year_in_review_controller.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/year_in_review.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/widgets/dual_currency_total.dart';
import 'package:balance_sheet/widgets/year_in_review_player.dart';
import 'package:balance_sheet/widgets/year_in_review_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

class YearInReviewArchiveScreen extends StatefulWidget {
  const YearInReviewArchiveScreen({super.key});

  @override
  State<YearInReviewArchiveScreen> createState() =>
      _YearInReviewArchiveScreenState();
}

class _YearInReviewArchiveScreenState extends State<YearInReviewArchiveScreen> {
  final _controller = Get.find<YearInReviewController>();

  @override
  void initState() {
    super.initState();
    _controller.refreshYears();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Year in Review')),
      body: SafeArea(
        top: false,
        child: Obx(() {
          if (_controller.loadingYears.value) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_controller.yearsError.value != null) {
            return _ReviewMessage(
              message: _controller.yearsError.value!,
              retry: _controller.refreshYears,
            );
          }
          if (_controller.years.isEmpty) {
            return const _ReviewMessage(
              message: 'Your story is still taking shape.\n'
                  'Reviews appear from December 18 for years with recorded transactions.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text(
                    'Choose a year to revisit. Reviews reflect your current records.'),
              ),
              for (final year in _controller.years)
                Card(
                  child: ListTile(
                    leading: Icon(Icons.auto_awesome_outlined,
                        color: AppPalette.of(context).mint),
                    title: Text('Your $year in review'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      AppHaptics.light();
                      Get.to(() => YearInReviewScreen(year: year));
                    },
                  ),
                ),
            ],
          );
        }),
      ),
    );
  }
}

class YearInReviewScreen extends StatefulWidget {
  const YearInReviewScreen({super.key, required this.year});

  final int year;

  @override
  State<YearInReviewScreen> createState() => _YearInReviewScreenState();
}

class _YearInReviewScreenState extends State<YearInReviewScreen>
    with WidgetsBindingObserver {
  final _controller = Get.find<YearInReviewController>();
  late bool _showAmounts;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _showAmounts = Get.find<SummaryAmountsPrivacyController>()
        .showHomeSummaryAmounts
        .value;
    _controller.loadReview(widget.year);
  }

  void _setFullscreen(bool fullscreen) {
    if (_fullscreen == fullscreen) return;
    _fullscreen = fullscreen;
    unawaited(SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setFullscreen(
        TickerMode.of(context) && ModalRoute.of(context)?.isCurrent == true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      // Reapply immersive mode if the OS revealed its controls while away.
      _fullscreen = false;
      _setFullscreen(true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _setFullscreen(false);
    _controller.closeReview();
    super.dispose();
  }

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close review',
              onPressed: () {
                AppHaptics.light();
                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.close_rounded),
            ),
            Expanded(
              child: Text('${widget.year} in Review',
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(
                        color: AppPalette.of(context).textSecondary,
                        letterSpacing: 0.2,
                      )),
            ),
            IconButton(
              tooltip: _showAmounts ? 'Hide amounts' : 'Show amounts',
              onPressed: () {
                AppHaptics.selection();
                setState(() => _showAmounts = !_showAmounts);
              },
              icon: Icon(_showAmounts
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppPalette.of(context).background,
      body: Obx(() {
        final summary = _controller.summary.value;
        if (summary != null && summary.transactionCount > 0) {
          return _ReviewStory(
            key: ValueKey(summary.year),
            summary: summary,
            showAmounts: _showAmounts,
            header: _header(context),
          );
        }
        final Widget message;
        if (_controller.loading.value) {
          message = const Center(child: CircularProgressIndicator());
        } else if (_controller.error.value != null) {
          message = _ReviewMessage(
            message: _controller.error.value!,
            retry: () => _controller.loadReview(widget.year),
          );
        } else {
          message = _ReviewMessage(
              message: 'No recorded transactions for ${widget.year} yet.');
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            const YearInReviewBackdrop(variant: 0, active: false),
            SafeArea(
              child: Column(children: [
                _header(context),
                Expanded(child: message),
              ]),
            ),
          ],
        );
      }),
    );
  }
}

class _ReviewMessage extends StatelessWidget {
  const _ReviewMessage({required this.message, this.retry});
  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            if (retry != null)
              TextButton(
                onPressed: AppHaptics.wrap(retry),
                child: const Text('Try again'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ReviewStory extends StatefulWidget {
  const _ReviewStory(
      {super.key,
      required this.summary,
      required this.showAmounts,
      required this.header});
  final YearInReviewSummary summary;
  final bool showAmounts;
  final Widget header;

  @override
  State<_ReviewStory> createState() => _ReviewStoryState();
}

class _ReviewStoryState extends State<_ReviewStory> {
  String _categoryLabel(String key) =>
      Categories.CATEGORIES.firstWhere((c) => c['key'] == key,
          orElse: () => {'label': key})['label']!;

  Widget _amount(String label, int minor, Color color,
      {bool prominent = false}) {
    final type = _ReviewTypography(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: type.label),
        const SizedBox(height: 6),
        DualCurrencyTotal(
          lcyMinor: minor,
          obscureAmount: !widget.showAmounts,
          textAlign: TextAlign.start,
          primaryStyle: type.amount.copyWith(
            color: color,
            fontSize: prominent ? 36 : 28,
          ),
          secondaryStyle: type.caption.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _transaction(String label, Transaction t, Color color) {
    final type = _ReviewTypography(context);
    return _ReviewCard(
      accent: color,
      children: [
        _amount(label, t.reportAmountMinor, color),
        const SizedBox(height: 12),
        Text(
            '${DateFormat.MMMd().format(t.date)} · ${_categoryLabel(t.category)}',
            style: type.caption),
        if (t.description.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(t.description, style: type.body),
        ],
      ],
    );
  }

  YearInReviewSlide _slide(String title, String subtitle, List<Widget> content,
      {required int backdrop}) {
    final type = _ReviewTypography(context);
    return YearInReviewSlide(
      backdrop: backdrop,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: DefaultTextStyle.merge(
          style: type.body,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: type.heading),
              ),
              const SizedBox(height: 12),
              Text(subtitle, style: type.subtitle),
              const SizedBox(height: 28),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: content,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final p = AppPalette.of(context);
    final type = _ReviewTypography(context);
    final cutoff = s.isPartial
        ? 'Your year so far · through ${DateFormat.yMMMd().format(s.asOf)}'
        : 'January 1 – December 31, ${s.year}';
    final busiest = s.busiestMonth;
    final run = s.longestActiveRun;
    String monthName(int month) =>
        DateFormat.MMMM().format(DateTime(s.year, month));
    final pages = <YearInReviewSlide>[
      _slide(
          'Your ${s.year}',
          cutoff,
          [
            _ReviewCard(
              accent: p.mint,
              children: [
                Align(
                  alignment: Alignment.center,
                  child: Icon(Icons.auto_awesome_outlined,
                      size: 40, color: p.mint),
                ),
                const SizedBox(height: 24),
                MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text('${s.transactionCount}',
                          style: type.statistic, textAlign: TextAlign.center),
                      const SizedBox(height: 4),
                      Text('recorded transactions',
                          style: type.label, textAlign: TextAlign.center),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                    'Across ${s.activeMonths} ${s.activeMonths == 1 ? 'month' : 'months'} with activity.',
                    textAlign: TextAlign.center),
              ],
            ),
            const SizedBox(height: 24),
            Text('A look back at the money you recorded in Balanced.',
                style: type.subtitle),
          ],
          backdrop: 0),
      _slide(
          'The big picture',
          'Income, expenses, and the difference.',
          [
            _ReviewCard(children: [
              _amount('Income', s.incomeMinor, p.mint),
              Divider(height: 28, color: p.border),
              _amount('Expenses', s.expenseMinor, p.coral),
            ]),
            const SizedBox(height: 14),
            _ReviewCard(
              accent: s.netMinor < 0 ? p.coral : p.mint,
              children: [
                _amount('Income minus expenses', s.netMinor,
                    s.netMinor < 0 ? p.coral : p.mint,
                    prominent: true),
              ],
            ),
            const SizedBox(height: 16),
            Text(
                'Matched repayments are excluded from these totals, just as in Insights.',
                style: type.caption),
          ],
          backdrop: 1),
      if (s.categories.isNotEmpty)
        _slide(
            'Where it went',
            'Your top spending categories.',
            [
              _ReviewCard(children: [
                for (var index = 0;
                    index < math.min(5, s.categories.length);
                    index++) ...[
                  if (index > 0) Divider(height: 28, color: p.border),
                  _amount(_categoryLabel(s.categories[index].key),
                      s.categories[index].value, p.coral),
                  if (widget.showAmounts) ...[
                    const SizedBox(height: 8),
                    Text(
                        '${(s.categories[index].value / s.expenseMinor * 100).toStringAsFixed(1)}% of recorded expenses',
                        style: type.caption),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: s.categories[index].value / s.expenseMinor,
                      color: p.coral,
                      backgroundColor: p.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      semanticsLabel:
                          '${_categoryLabel(s.categories[index].key)} share',
                    ),
                  ],
                ],
              ]),
            ],
            backdrop: 2),
      if (s.hasFinancialActivity)
        _slide(
            'Month by month',
            'Income and expenses across your year.',
            [
              _ReviewMonthChart(summary: s, showAmounts: widget.showAmounts),
            ],
            backdrop: 3),
      if (s.largestIncome != null || s.largestExpense != null)
        _slide(
            'Standout moments',
            'A few entries that shaped the year.',
            [
              if (s.largestIncome != null) ...[
                _transaction('Largest income', s.largestIncome!, p.mint),
                const SizedBox(height: 14),
              ],
              if (s.largestExpense != null) ...[
                _transaction('Largest expense', s.largestExpense!, p.coral),
                const SizedBox(height: 14),
              ],
              if (s.highestNetMonth != null)
                _ReviewCard(accent: p.mint, children: [
                  _amount(
                    '${monthName(s.highestNetMonth!.month)} · highest positive net',
                    s.highestNetMonth!.netMinor,
                    p.mint,
                  ),
                ]),
            ],
            backdrop: 4),
      _slide(
          'Your rhythm',
          'The months you captured in Balanced.',
          [
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${s.activeMonths}', style: type.statistic),
                  Text(
                      s.activeMonths == 1
                          ? 'month with recorded activity'
                          : 'months with recorded activity',
                      style: type.label),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _ReviewActivityCalendar(summary: s),
            const SizedBox(height: 28),
            if (busiest != null) ...[
              _ReviewCard(children: [
                Text('Busiest recorded month', style: type.label),
                const SizedBox(height: 6),
                Text(monthName(busiest.month),
                    style: type.amount.copyWith(color: p.mint)),
                const SizedBox(height: 4),
                Text(
                    '${busiest.transactionCount} recorded ${busiest.transactionCount == 1 ? 'transaction' : 'transactions'}',
                    style: type.caption),
              ]),
              const SizedBox(height: 14),
            ],
            if (run != null) ...[
              _ReviewCard(children: [
                Text('Longest run of active months', style: type.label),
                const SizedBox(height: 6),
                Text('${run.length} ${run.length == 1 ? 'month' : 'months'}',
                    style: type.amount.copyWith(color: p.mint)),
                const SizedBox(height: 4),
                Text(
                    run.length == 1
                        ? monthName(run.startMonth)
                        : '${monthName(run.startMonth)} – ${monthName(run.endMonth)}',
                    style: type.caption),
              ]),
              const SizedBox(height: 16),
            ],
            Text(
                'Based on recorded entries, including matched repayments. '
                'Empty months have no recorded entries.',
                style: type.caption),
          ],
          backdrop: 6),
      _slide(
          'That was your ${s.year}',
          'Your records tell your story.',
          [
            _ReviewCard(
              accent: s.netMinor < 0 ? p.coral : p.mint,
              children: [
                Text(
                    '${s.transactionCount} transactions · ${s.activeMonths} active months',
                    style: type.label),
                Divider(height: 28, color: p.border),
                _amount('Income minus expenses', s.netMinor,
                    s.netMinor < 0 ? p.coral : p.mint,
                    prominent: true),
              ],
            ),
            const SizedBox(height: 16),
            Text(s.isPartial
                ? 'There is more of the year to come. Your review updates as you record it.'
                : 'You can revisit this review anytime from Insights.'),
            const SizedBox(height: 12),
            Text('Based on your current recorded transactions.',
                style: type.caption),
          ],
          backdrop: 5),
    ];
    return YearInReviewPlayer(slides: pages, header: widget.header);
  }
}

/// A translucent fill lets decoration show through without dimming the content.
class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.children, this.accent});

  final List<Widget> children;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final fill =
        accent == null ? p.surface : Color.lerp(p.surface, accent, 0.06)!;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      color: fill.withValues(alpha: 0.8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: accent == null ? p.border : Color.lerp(p.border, accent, 0.3)!,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

/// Local story hierarchy that retains the user's selected font family.
class _ReviewTypography {
  _ReviewTypography(BuildContext context)
      : _text = Theme.of(context).textTheme,
        _palette = AppPalette.of(context);

  final TextTheme _text;
  final AppPalette _palette;

  TextStyle get heading => _text.displayLarge!.copyWith(
        color: _palette.mint,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        height: 1.12,
      );

  TextStyle get amount => _text.headlineLarge!.copyWith(
        letterSpacing: -0.5,
        height: 1.18,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  TextStyle get statistic => amount.copyWith(
        fontSize: 56,
        color: _palette.mint,
        letterSpacing: -1.2,
        height: 1.05,
      );

  TextStyle get label => _text.titleSmall!.copyWith(
        color: _palette.textSecondary,
        letterSpacing: 0.1,
        height: 1.4,
      );

  TextStyle get body => _text.bodyLarge!.copyWith(
        color: _palette.textPrimary,
        height: 1.5,
      );

  TextStyle get subtitle => body.copyWith(color: _palette.textSecondary);

  TextStyle get caption => _text.bodySmall!.copyWith(
        color: _palette.textSecondary,
        height: 1.5,
      );
}

class _ReviewMonthChart extends StatelessWidget {
  const _ReviewMonthChart({required this.summary, required this.showAmounts});
  final YearInReviewSummary summary;
  final bool showAmounts;

  @override
  Widget build(BuildContext context) {
    if (!showAmounts) return const Text('Monthly amounts are hidden.');
    final p = AppPalette.of(context);
    final type = _ReviewTypography(context);
    final currency = Get.find<CurrencyController>();
    final maxMonth = summary.months.fold<int>(
        1, (v, m) => math.max(v, math.max(m.incomeMinor, m.expenseMinor)));
    return Obx(() {
      final code = currency.lcyCode.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              Text('Income', style: type.label.copyWith(color: p.mint)),
              Text('Expenses', style: type.label.copyWith(color: p.coral)),
            ],
          ),
          const SizedBox(height: 8),
          Text('Scale: 0 – ${formatMinorUnits(maxMonth, code)}',
              style: type.caption),
          const SizedBox(height: 16),
          _ReviewMonthGrid(
            months: summary.months,
            builder: (month) {
              final date = DateTime(summary.year, month.month);
              final label = '${DateFormat.MMMM().format(date)}: '
                  'income ${formatMinorUnits(month.incomeMinor, code)}, '
                  'expenses ${formatMinorUnits(month.expenseMinor, code)}'
                  '${month.transactionCount == 0 ? '. No recorded activity.' : ''}';
              return Semantics(
                label: label,
                child: ExcludeSemantics(
                  child: Tooltip(
                    message: label,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 96,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              _ReviewMonthBar(
                                key: ValueKey('review_income_${month.month}'),
                                amount: month.incomeMinor,
                                maximum: maxMonth,
                                color: p.mint,
                              ),
                              const SizedBox(width: 6),
                              _ReviewMonthBar(
                                key: ValueKey('review_expense_${month.month}'),
                                amount: month.expenseMinor,
                                maximum: maxMonth,
                                color: p.coral,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(DateFormat.MMM().format(date),
                            style: type.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: month.transactionCount > 0
                                  ? p.textPrimary
                                  : p.textSecondary,
                            ),
                            textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Text('Hollow dots mark zero amounts.', style: type.caption),
          const SizedBox(height: 4),
          Text('Press and hold a month for amounts.', style: type.caption),
        ],
      );
    });
  }
}

class _ReviewMonthBar extends StatelessWidget {
  const _ReviewMonthBar(
      {super.key,
      required this.amount,
      required this.maximum,
      required this.color});

  final int amount;
  final int maximum;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 12,
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: Container(
            width: amount == 0 ? 6 : 12,
            height: amount == 0 ? 6 : math.max(2, amount / maximum * 96),
            decoration: BoxDecoration(
              color: amount == 0 ? null : color,
              border: amount == 0 ? Border.all(color: color, width: 1.5) : null,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
      );
}

/// Calendar-order columns with room for month labels at larger text sizes.
class _ReviewMonthGrid extends StatelessWidget {
  const _ReviewMonthGrid({required this.months, required this.builder});

  final List<ReviewMonth> months;
  final Widget Function(ReviewMonth month) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final minWidth = MediaQuery.textScalerOf(context).scale(42);
          final columns = [12, 6, 4, 3, 2, 1].firstWhere(
            (count) =>
                minWidth * count + gap * (count - 1) <= constraints.maxWidth,
            orElse: () => 1,
          );
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: 22,
            children: [
              for (final month in months)
                SizedBox(width: width, child: builder(month)),
            ],
          );
        },
      );
}

class _ReviewActivityCalendar extends StatelessWidget {
  const _ReviewActivityCalendar({required this.summary});

  final YearInReviewSummary summary;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final type = _ReviewTypography(context);
    return _ReviewMonthGrid(
      months: summary.months,
      builder: (month) {
        final date = DateTime(summary.year, month.month);
        final active = month.transactionCount > 0;
        return Semantics(
          label: '${DateFormat.MMMM().format(date)}: '
              '${month.transactionCount} recorded '
              '${month.transactionCount == 1 ? 'transaction' : 'transactions'}',
          child: ExcludeSemantics(
            child: Column(
              children: [
                SizedBox(
                  height: 14,
                  child: Center(
                    child: Container(
                      width: active ? 10 : 6,
                      height: active ? 10 : 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? p.mint : null,
                        border:
                            active ? null : Border.all(color: p.textSecondary),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(DateFormat.MMM().format(date),
                    style: type.caption, textAlign: TextAlign.center),
              ],
            ),
          ),
        );
      },
    );
  }
}
