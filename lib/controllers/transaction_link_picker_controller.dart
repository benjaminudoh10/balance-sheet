import 'dart:async';

import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:get/get.dart';

/// Search across the full ledger without depending on the report's loaded pages.
class TransactionLinkPickerController extends GetxController {
  TransactionLinkPickerController(this.sourceId);
  final int sourceId;
  static const pageSize = 50;
  final source = Rxn<Transaction>();
  final candidates = <TransactionLinkCandidate>[].obs;
  final loading = false.obs;
  final loadingMore = false.obs;
  final hasMore = false.obs;
  final error = RxnString();
  String query = '';
  int _generation = 0;
  bool _disposed = false;
  Timer? _debounce;

  Future<void> load() async {
    loading.value = true;
    error.value = null;
    try {
      final record = await db.getTransactionById(sourceId);
      if (_disposed) return;
      source.value = record;
      if (record == null || record.deletedAt != null) {
        error.value = 'This transaction was deleted or moved to Trash.';
        loading.value = false;
        return;
      }
      await searchNow(query);
    } catch (_) {
      if (_disposed) return;
      loading.value = false;
      error.value = 'Could not load transactions. Please try again.';
    }
  }

  void search(String value) {
    query = value;
    _generation++;
    _debounce?.cancel();
    candidates.clear();
    loading.value = true;
    loadingMore.value = false;
    hasMore.value = false;
    _debounce =
        Timer(const Duration(milliseconds: 250), () => searchNow(value));
  }

  Future<void> searchNow(String value) async {
    _debounce?.cancel();
    query = value;
    final generation = ++_generation;
    loading.value = true;
    loadingMore.value = false;
    error.value = null;
    candidates.clear();
    try {
      final page = await links.searchTransactionLinkCandidates(sourceId,
          query: value, limit: pageSize);
      if (_disposed || generation != _generation) return;
      candidates.assignAll(page);
      hasMore.value = page.length == pageSize;
    } catch (_) {
      if (!_disposed && generation == _generation) {
        error.value = 'Could not search transactions. Please try again.';
      }
    } finally {
      if (!_disposed && generation == _generation) loading.value = false;
    }
  }

  Future<void> loadMore() async {
    if (loading.value || loadingMore.value || !hasMore.value) return;
    final generation = _generation;
    loadingMore.value = true;
    error.value = null;
    try {
      final page = await links.searchTransactionLinkCandidates(sourceId,
          query: query, limit: pageSize, offset: candidates.length);
      if (_disposed || generation != _generation) return;
      candidates.addAll(page);
      hasMore.value = page.length == pageSize;
    } catch (_) {
      if (!_disposed && generation == _generation) {
        error.value = 'Could not load more transactions. Please try again.';
      }
    } finally {
      if (!_disposed && generation == _generation) loadingMore.value = false;
    }
  }

  @override
  void onClose() {
    _disposed = true;
    _debounce?.cancel();
    super.onClose();
  }
}
