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
import 'package:balance_sheet/widgets/midnight_grid_painter.dart';
import 'package:flutter/material.dart';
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
      body: Obx(() {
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
    );
  }
}

class YearInReviewScreen extends StatefulWidget {
  const YearInReviewScreen({super.key, required this.year});

  final int year;

  @override
  State<YearInReviewScreen> createState() => _YearInReviewScreenState();
}

class _YearInReviewScreenState extends State<YearInReviewScreen> {
  final _controller = Get.find<YearInReviewController>();
  late bool _showAmounts;

  @override
  void initState() {
    super.initState();
    _showAmounts = Get.find<SummaryAmountsPrivacyController>()
        .showHomeSummaryAmounts
        .value;
    _controller.loadReview(widget.year);
  }

  @override
  void dispose() {
    _controller.closeReview();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      backgroundColor: p.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: MidnightGridPainter(
                heightFraction: 1, gridLineColor: p.gridLine),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: Column(
                  children: [
                    Padding(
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
                                style: Theme.of(context).textTheme.titleLarge),
                          ),
                          IconButton(
                            tooltip:
                                _showAmounts ? 'Hide amounts' : 'Show amounts',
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
                    ),
                    Expanded(
                      child: Obx(() {
                        if (_controller.loading.value) {
                          return const Center(
                              child: CircularProgressIndicator());
                        }
                        if (_controller.error.value != null) {
                          return _ReviewMessage(
                            message: _controller.error.value!,
                            retry: () => _controller.loadReview(widget.year),
                          );
                        }
                        final summary = _controller.summary.value;
                        if (summary == null || summary.transactionCount == 0) {
                          return _ReviewMessage(
                            message:
                                'No recorded transactions for ${widget.year} yet.',
                          );
                        }
                        return _ReviewStory(
                          key: ObjectKey(summary),
                          summary: summary,
                          showAmounts: _showAmounts,
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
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
      {super.key, required this.summary, required this.showAmounts});
  final YearInReviewSummary summary;
  final bool showAmounts;

  @override
  State<_ReviewStory> createState() => _ReviewStoryState();
}

class _ReviewStoryState extends State<_ReviewStory> {
  final _pager = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _go(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(page);
    } else {
      _pager.animateToPage(page,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  String _categoryLabel(String key) =>
      Categories.CATEGORIES.firstWhere((c) => c['key'] == key,
          orElse: () => {'label': key})['label']!;

  Widget _amount(String label, int minor, Color color) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.bodyMedium),
          const SizedBox(height: 4),
          DualCurrencyTotal(
            lcyMinor: minor,
            obscureAmount: !widget.showAmounts,
            textAlign: TextAlign.start,
            primaryStyle: theme.headlineSmall!.copyWith(color: color),
          ),
        ],
      ),
    );
  }

  Widget _transaction(String label, Transaction t, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _amount(label, t.reportAmountMinor, color),
          Text(
              '${DateFormat.MMMd().format(t.date)} · ${_categoryLabel(t.category)}'),
          if (t.description.trim().isNotEmpty) Text(t.description),
        ],
      );

  Widget _slide(String title, String subtitle, List<Widget> content) {
    final p = AppPalette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(title,
                style: Theme.of(context)
                    .textTheme
                    .displaySmall!
                    .copyWith(color: p.mint)),
          ),
          const SizedBox(height: 10),
          Text(subtitle, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: p.settingsHeroGradient,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: content,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final p = AppPalette.of(context);
    final cutoff = s.isPartial
        ? 'Your year so far · through ${DateFormat.yMMMd().format(s.asOf)}'
        : 'January 1 – December 31, ${s.year}';
    final pages = <Widget>[
      _slide('Your ${s.year}', cutoff, [
        Icon(Icons.auto_awesome_outlined, size: 64, color: p.mint),
        const SizedBox(height: 20),
        Text('${s.transactionCount} recorded transactions',
            style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        Text(
            'Across ${s.activeMonths} ${s.activeMonths == 1 ? 'month' : 'months'} with activity.'),
        const SizedBox(height: 24),
        const Text('A look back at the money you recorded in Balanced.'),
      ]),
      _slide('The big picture', 'Income, expenses, and the difference.', [
        _amount('Income', s.incomeMinor, p.mint),
        _amount('Expenses', s.expenseMinor, p.coral),
        const Divider(),
        _amount('Income minus expenses', s.netMinor,
            s.netMinor < 0 ? p.coral : p.mint),
        const SizedBox(height: 12),
        const Text(
            'Matched repayments are excluded from these totals, just as in Insights.'),
      ]),
      if (s.categories.isNotEmpty)
        _slide('Where it went', 'Your top spending categories.', [
          for (final category in s.categories.take(5)) ...[
            _amount(_categoryLabel(category.key), category.value, p.coral),
            if (widget.showAmounts) ...[
              Text(
                  '${(category.value / s.expenseMinor * 100).toStringAsFixed(1)}% of recorded expenses'),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: category.value / s.expenseMinor,
                color: p.coral,
                backgroundColor: p.surfaceElevated,
                semanticsLabel: '${_categoryLabel(category.key)} share',
              ),
            ],
            const SizedBox(height: 14),
          ],
        ]),
      if (s.hasFinancialActivity)
        _slide('Month by month', 'Income and expenses across your year.', [
          _ReviewMonthChart(summary: s, showAmounts: widget.showAmounts),
        ]),
      if (s.largestIncome != null || s.largestExpense != null)
        _slide('Standout moments', 'A few entries that shaped the year.', [
          if (s.largestIncome != null)
            _transaction('Largest income', s.largestIncome!, p.mint),
          if (s.largestExpense != null)
            _transaction('Largest expense', s.largestExpense!, p.coral),
          if (s.highestNetMonth != null) ...[
            const Divider(),
            _amount(
              '${DateFormat.MMMM().format(DateTime(s.year, s.highestNetMonth!.month))} · highest positive net',
              s.highestNetMonth!.netMinor,
              p.mint,
            ),
          ],
        ]),
      _slide('That was your ${s.year}', 'Your records tell your story.', [
        Text(
            '${s.transactionCount} transactions · ${s.activeMonths} active months',
            style: Theme.of(context).textTheme.titleLarge),
        _amount('Income minus expenses', s.netMinor,
            s.netMinor < 0 ? p.coral : p.mint),
        const SizedBox(height: 16),
        Text(s.isPartial
            ? 'There is more of the year to come. Your review updates as you record it.'
            : 'You can revisit this review anytime from Insights.'),
        const SizedBox(height: 12),
        const Text('Based on your current recorded transactions.'),
      ]),
    ];
    final last = _page == pages.length - 1;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Semantics(
            liveRegion: true,
            label: 'Page ${_page + 1} of ${pages.length}',
            child: ExcludeSemantics(
              child: Column(
                children: [
                  LinearProgressIndicator(
                    value: (_page + 1) / pages.length,
                    color: p.mint,
                    backgroundColor: p.surfaceElevated,
                  ),
                  const SizedBox(height: 8),
                  Text('${_page + 1} / ${pages.length}'),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: PageView(
            controller: _pager,
            onPageChanged: (page) {
              AppHaptics.selection();
              setState(() => _page = page);
            },
            children: pages,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Wrap(
            spacing: 12,
            alignment: WrapAlignment.center,
            children: [
              if (_page > 0)
                TextButton(
                    onPressed: () => _go(_page - 1), child: const Text('Back')),
              if (last)
                TextButton(
                    onPressed: () => _go(0), child: const Text('Replay')),
              FilledButton(
                onPressed: () {
                  if (last) {
                    AppHaptics.light();
                    Navigator.of(context).pop();
                  } else {
                    _go(_page + 1);
                  }
                },
                child: Text(last ? 'Done' : 'Next'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReviewMonthChart extends StatelessWidget {
  const _ReviewMonthChart({required this.summary, required this.showAmounts});
  final YearInReviewSummary summary;
  final bool showAmounts;

  @override
  Widget build(BuildContext context) {
    if (!showAmounts) return const Text('Monthly amounts are hidden.');
    final p = AppPalette.of(context);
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
            children: [
              Text('Income', style: TextStyle(color: p.mint)),
              Text('Expenses', style: TextStyle(color: p.coral)),
            ],
          ),
          const SizedBox(height: 8),
          Text('Scale: 0 – ${formatMinorUnits(maxMonth, code)}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          for (final month in summary.months)
            Builder(builder: (context) {
              final date = DateTime(summary.year, month.month);
              final label = '${DateFormat.MMMM().format(date)}: '
                  'income ${formatMinorUnits(month.incomeMinor, code)}, '
                  'expenses ${formatMinorUnits(month.expenseMinor, code)}';
              return Semantics(
                label: label,
                child: ExcludeSemantics(
                  child: Tooltip(
                    message: label,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 54,
                            child: Text(DateFormat.MMM().format(date),
                                style: Theme.of(context).textTheme.bodySmall),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                LinearProgressIndicator(
                                  value: month.incomeMinor / maxMonth,
                                  minHeight: 6,
                                  color: p.mint,
                                  backgroundColor: p.surfaceElevated,
                                ),
                                const SizedBox(height: 4),
                                LinearProgressIndicator(
                                  value: month.expenseMinor / maxMonth,
                                  minHeight: 6,
                                  color: p.coral,
                                  backgroundColor: p.surfaceElevated,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          const SizedBox(height: 12),
          Text('Press and hold a month for amounts.',
              style: Theme.of(context).textTheme.bodySmall),
        ],
      );
    });
  }
}
