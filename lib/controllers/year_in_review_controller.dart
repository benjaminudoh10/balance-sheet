import 'dart:async';

import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/year_in_review.dart';
import 'package:balance_sheet/services/year_in_review_service.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

class YearInReviewController extends GetxController
    with WidgetsBindingObserver {
  YearInReviewController({
    DateTime Function()? clock,
    Future<List<int>> Function(DateTime)? readYears,
    Future<List<Transaction>> Function(int, DateTime)? readTransactions,
  })  : _clock = clock ?? DateTime.now,
        _readYears = readYears ?? db.getYearInReviewYears,
        _readTransactions = readTransactions ?? db.getYearInReviewTransactions;

  final DateTime Function() _clock;
  final Future<List<int>> Function(DateTime) _readYears;
  final Future<List<Transaction>> Function(int, DateTime) _readTransactions;
  final years = <int>[].obs;
  final bannerYear = Rxn<int>();
  final summary = Rxn<YearInReviewSummary>();
  final loading = false.obs;
  final loadingYears = false.obs;
  final error = Rxn<String>();
  final yearsError = Rxn<String>();
  int? _selectedYear;
  int _loadGeneration = 0;
  int _yearsGeneration = 0;
  Timer? _midnight;
  Worker? _revisionWorker;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    if (Get.isRegistered<TransactionController>()) {
      _revisionWorker = ever(
          Get.find<TransactionController>().transactionRevision,
          (_) => refreshData());
    }
    unawaited(refreshData());
    _scheduleMidnight();
  }

  Future<void> refreshData() async {
    await Future.wait([
      refreshYears(),
      if (_selectedYear != null)
        loadReview(_selectedYear!, retainSummary: true),
    ]);
  }

  Future<void> refreshYears() async {
    final generation = ++_yearsGeneration;
    final now = _clock();
    // Remove an expired banner immediately, even if the database is busy.
    final seasonal = YearInReviewCalendar.seasonalYear(now);
    if (bannerYear.value != seasonal) bannerYear.value = null;
    loadingYears.value = true;
    yearsError.value = null;
    try {
      final available = await _readYears(now);
      if (isClosed || generation != _yearsGeneration) return;
      years.assignAll(available
          .where((year) => year <= YearInReviewCalendar.latestReviewYear(now))
          .toSet()
          .toList()
        ..sort((a, b) => b.compareTo(a)));
      bannerYear.value = years.contains(seasonal) ? seasonal : null;
    } catch (_) {
      if (isClosed || generation != _yearsGeneration) return;
      bannerYear.value = null;
      yearsError.value = 'Could not load your review years.';
    } finally {
      if (!isClosed && generation == _yearsGeneration) {
        loadingYears.value = false;
      }
    }
  }

  Future<void> loadReview(int year, {bool retainSummary = false}) async {
    _selectedYear = year;
    final generation = ++_loadGeneration;
    loading.value = true;
    error.value = null;
    if (!retainSummary || summary.value?.year != year) summary.value = null;
    final now = _clock();
    try {
      final transactions = await _readTransactions(year, now);
      if (isClosed || generation != _loadGeneration) return;
      summary.value = summarizeYear(year, now, transactions);
    } catch (_) {
      if (!isClosed && generation == _loadGeneration) {
        error.value = 'Could not load your year in review. Please try again.';
      }
    } finally {
      if (!isClosed && generation == _loadGeneration) loading.value = false;
    }
  }

  void closeReview() {
    _selectedYear = null;
    _loadGeneration++;
    summary.value = null;
    loading.value = false;
    error.value = null;
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = _clock().toLocal();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(tomorrow.difference(now), () {
      unawaited(refreshData());
      _scheduleMidnight();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshData());
      _scheduleMidnight();
    } else {
      _midnight?.cancel();
    }
  }

  @override
  void onClose() {
    _midnight?.cancel();
    _revisionWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _loadGeneration++;
    _yearsGeneration++;
    super.onClose();
  }
}
