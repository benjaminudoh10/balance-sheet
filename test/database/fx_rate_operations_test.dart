import 'package:balance_sheet/database/fx_rate_operations.dart' as fx_ops;
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database_test_setup.dart';
import '../helpers/path_provider_mock.dart';

void main() {
  setUpAll(() {
    setupPathProviderMock();
    initializeSqfliteFfiForTests();
  });

  setUp(() async {
    await resetAppDatabaseFile();
  });

  tearDownAll(() async {
    await resetAppDatabaseFile();
  });

  group('fx_rate_operations', () {
    test('upsert and latest lookup return most recent row', () async {
      await fx_ops.upsertFxRate(
        baseCode: 'usd',
        quoteCode: 'ngn',
        rate: 1500,
        asOfDay: 20260901,
        fetchedAtMs: 1,
        source: 'seed',
      );
      await fx_ops.upsertFxRate(
        baseCode: 'USD',
        quoteCode: 'NGN',
        rate: 1525.75,
        asOfDay: 20260902,
        fetchedAtMs: 2,
        source: 'seed',
      );

      final double? latest =
          await fx_ops.getLatestFxRate(baseCode: 'USD', quoteCode: 'NGN');
      expect(latest, isNotNull);
      expect((latest! - 1525.75).abs() < 0.0001, isTrue);
    });

    test('upsert replaces existing unique (base/quote/day) row', () async {
      await fx_ops.upsertFxRate(
        baseCode: 'EUR',
        quoteCode: 'NGN',
        rate: 1600,
        asOfDay: 20260903,
        fetchedAtMs: 1,
        source: 'a',
      );
      await fx_ops.upsertFxRate(
        baseCode: 'EUR',
        quoteCode: 'NGN',
        rate: 1611.5,
        asOfDay: 20260903,
        fetchedAtMs: 2,
        source: 'b',
      );

      final double? latest =
          await fx_ops.getLatestFxRate(baseCode: 'EUR', quoteCode: 'NGN');
      expect(latest, isNotNull);
      expect((latest! - 1611.5).abs() < 0.0001, isTrue);
    });

    test('on-or-before lookup falls back to nearest prior day', () async {
      await fx_ops.upsertFxRate(
        baseCode: 'GBP',
        quoteCode: 'NGN',
        rate: 1800,
        asOfDay: 20260901,
        fetchedAtMs: 1,
        source: 'seed',
      );
      await fx_ops.upsertFxRate(
        baseCode: 'GBP',
        quoteCode: 'NGN',
        rate: 1810,
        asOfDay: 20260905,
        fetchedAtMs: 2,
        source: 'seed',
      );

      final double? day2 = await fx_ops.getFxRateOnOrBeforeDay(
        baseCode: 'GBP',
        quoteCode: 'NGN',
        asOfDay: 20260902,
      );
      final double? day6 = await fx_ops.getFxRateOnOrBeforeDay(
        baseCode: 'GBP',
        quoteCode: 'NGN',
        asOfDay: 20260906,
      );
      expect(day2, 1800);
      expect(day6, 1810);
    });
  });
}
