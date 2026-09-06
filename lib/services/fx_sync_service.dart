import 'dart:convert';
import 'dart:io';

import 'package:balance_sheet/constants/app.dart';
import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/constants/iso4217_currencies.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/fx_rate_operations.dart' as fx_ops;
import 'package:flutter/foundation.dart';
import 'package:get_storage/get_storage.dart';
import 'package:workmanager/workmanager.dart';

class FxSyncService {
  FxSyncService._();

  static const String taskName = 'com.benjaminudoh10.balanced.fxSync';
  static const String _workId = 'balanced_fx_sync_periodic';

  static final Set<String> _fiatCodes =
      kIso4217Currencies.map((e) => e.code.toUpperCase()).toSet();

  static Future<void> scheduleDaily() async {
    final DateTime now = DateTime.now();
    final DateTime nextMidnight = DateTime(now.year, now.month, now.day + 1);
    final Duration initialDelay = nextMidnight.difference(now);
    await Workmanager().registerPeriodicTask(
      _workId,
      taskName,
      frequency: const Duration(hours: 24),
      initialDelay: initialDelay,
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresBatteryNotLow: true,
      ),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  static Future<bool> performDailySync() async {
    try {
      await GetStorage.init();
      final GetStorage box = GetStorage();
      final String lcy =
          (box.read<String>(AppConstants.CURRENCY_LCY_KEY) ?? 'NGN')
              .trim()
              .toUpperCase();
      final String fcy =
          (box.read<String>(AppConstants.CURRENCY_FCY_KEY) ?? 'USD')
              .trim()
              .toUpperCase();

      final Set<String> tracked = await _trackedFiatCurrencies(
        lcyCode: lcy,
        fcyCode: fcy,
      );

      final DateTime now = DateTime.now();
      final int today = fx_ops.yyyymmddFromDate(now);

      bool anySuccess = false;
      for (final String code in tracked) {
        if (code == lcy) {
          await fx_ops.upsertFxRate(
            baseCode: code,
            quoteCode: lcy,
            rate: 1.0,
            asOfDay: today,
            fetchedAtMs: now.millisecondsSinceEpoch,
            source: 'identity',
          );
          anySuccess = true;
          continue;
        }

        final _RateFetchResult? fetched =
            await _fetchLatestPairRate(baseCode: code, quoteCode: lcy);
        if (fetched == null || fetched.rate <= 0) {
          continue;
        }

        await fx_ops.upsertFxRate(
          baseCode: code,
          quoteCode: lcy,
          rate: fetched.rate,
          asOfDay: fetched.asOfDay,
          fetchedAtMs: now.millisecondsSinceEpoch,
          source: fetched.source,
        );

        if (code == fcy) {
          box.write(AppConstants.CURRENCY_RATE_KEY, fetched.rate);
        }
        anySuccess = true;
      }

      box.write(AppConstants.CURRENCY_RATE_LAST_SYNC_DAY_KEY, today);
      box.write(
        AppConstants.CURRENCY_RATE_LAST_SYNC_AT_MS_KEY,
        now.millisecondsSinceEpoch,
      );
      return anySuccess;
    } catch (e, st) {
      debugPrint('FxSyncService.performDailySync error: $e\n$st');
      return false;
    }
  }

  static Future<double?> fetchAndStorePairRate({
    required String baseCode,
    required String quoteCode,
  }) async {
    final _RateFetchResult? fetched =
        await _fetchLatestPairRate(baseCode: baseCode, quoteCode: quoteCode);
    if (fetched == null || fetched.rate <= 0) {
      return null;
    }
    await fx_ops.upsertFxRate(
      baseCode: baseCode,
      quoteCode: quoteCode,
      rate: fetched.rate,
      asOfDay: fetched.asOfDay,
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      source: fetched.source,
    );
    return fetched.rate;
  }

  static Future<void> performDailySyncIfStale() async {
    try {
      await GetStorage.init();
      final GetStorage box = GetStorage();
      final int? lastDay =
          box.read<int>(AppConstants.CURRENCY_RATE_LAST_SYNC_DAY_KEY);
      final int today = fx_ops.yyyymmddFromDate(DateTime.now());
      if (lastDay != null && lastDay >= today) {
        return;
      }
      await performDailySync();
    } catch (e, st) {
      debugPrint('FxSyncService.performDailySyncIfStale error: $e\n$st');
    }
  }

  static Future<Set<String>> _trackedFiatCurrencies({
    required String lcyCode,
    required String fcyCode,
  }) async {
    final Set<String> out = <String>{};
    if (_fiatCodes.contains(lcyCode)) out.add(lcyCode);
    if (_fiatCodes.contains(fcyCode)) out.add(fcyCode);

    final dbClient = await AppDb().db;
    final rows = await dbClient.rawQuery('''
      SELECT DISTINCT entryCurrencyCode, entryCurrency
      FROM ${DBConstants.TRANSACTION}
    ''');

    for (final row in rows) {
      final String entryCode =
          ('${row['entryCurrencyCode'] ?? ''}').trim().toUpperCase();
      if (_fiatCodes.contains(entryCode)) {
        out.add(entryCode);
        continue;
      }

      final String legacy =
          ('${row['entryCurrency'] ?? ''}').trim().toLowerCase();
      if (legacy == 'fcy' && _fiatCodes.contains(fcyCode)) {
        out.add(fcyCode);
      } else if (legacy == 'lcy' && _fiatCodes.contains(lcyCode)) {
        out.add(lcyCode);
      }
    }

    return out;
  }

  static Future<_RateFetchResult?> _fetchLatestPairRate({
    required String baseCode,
    required String quoteCode,
  }) async {
    final String b = baseCode.trim().toUpperCase();
    final String q = quoteCode.trim().toUpperCase();
    if (b.isEmpty || q.isEmpty || b == q) {
      final int today = fx_ops.yyyymmddFromDate(DateTime.now());
      return _RateFetchResult(
        rate: 1.0,
        asOfDay: today,
        source: 'identity',
      );
    }

    final HttpClient client = HttpClient();
    try {
      final Uri uri = Uri.parse(
        'https://api.frankfurter.app/latest?from=$b&to=$q',
      );
      final HttpClientRequest req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final HttpClientResponse res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return null;
      }
      final String body = await utf8.decodeStream(res);
      final dynamic parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) {
        return null;
      }

      final dynamic ratesRaw = parsed['rates'];
      if (ratesRaw is! Map) return null;
      final Object? rateRaw = ratesRaw[q];
      final double? rate =
          rateRaw is num ? rateRaw.toDouble() : double.tryParse('$rateRaw');
      if (rate == null || rate <= 0) return null;

      final String rawDate = '${parsed['date'] ?? ''}'.trim();
      final int asOfDay = _parseIsoDateToYyyymmdd(rawDate) ??
          fx_ops.yyyymmddFromDate(DateTime.now());
      return _RateFetchResult(
        rate: rate,
        asOfDay: asOfDay,
        source: 'frankfurter_app',
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static int? _parseIsoDateToYyyymmdd(String raw) {
    final String s = raw.trim();
    if (s.isEmpty) return null;
    final DateTime? d = DateTime.tryParse(s);
    if (d == null) return null;
    return fx_ops.yyyymmddFromDate(d);
  }
}

class _RateFetchResult {
  const _RateFetchResult({
    required this.rate,
    required this.asOfDay,
    required this.source,
  });

  final double rate;
  final int asOfDay;
  final String source;
}
