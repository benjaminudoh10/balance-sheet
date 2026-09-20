import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:sqflite/sqflite.dart';

int yyyymmddFromDate(DateTime date) =>
    date.year * 10000 + date.month * 100 + date.day;

DateTime? dateFromYyyymmdd(int day) {
  if (day <= 0) return null;
  final int year = day ~/ 10000;
  final int month = (day ~/ 100) % 100;
  final int date = day % 100;
  if (year <= 0 || month <= 0 || month > 12 || date <= 0 || date > 31) {
    return null;
  }
  return DateTime(year, month, date);
}

Future<void> upsertFxRate({
  required String baseCode,
  required String quoteCode,
  required double rate,
  required int asOfDay,
  required int fetchedAtMs,
  required String source,
}) async {
  if (rate <= 0) return;
  final String b = baseCode.trim().toUpperCase();
  final String q = quoteCode.trim().toUpperCase();
  if (b.isEmpty || q.isEmpty || asOfDay <= 0) return;
  final dbClient = await AppDb().db;
  await dbClient.insert(
    DBConstants.FX_RATE,
    <String, Object?>{
      'base_code': b,
      'quote_code': q,
      'rate': rate,
      'as_of_day': asOfDay,
      'fetched_at_ms': fetchedAtMs,
      'source': source.trim(),
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<double?> getLatestFxRate({
  required String baseCode,
  required String quoteCode,
}) async {
  final String b = baseCode.trim().toUpperCase();
  final String q = quoteCode.trim().toUpperCase();
  if (b.isEmpty || q.isEmpty) return null;
  final dbClient = await AppDb().db;
  final rows = await dbClient.query(
    DBConstants.FX_RATE,
    columns: <String>['rate'],
    where: 'base_code = ? AND quote_code = ?',
    whereArgs: <Object>[b, q],
    orderBy: 'as_of_day DESC, fetched_at_ms DESC',
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final Object? raw = rows.first['rate'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('$raw');
}

Future<double?> getFxRateOnOrBeforeDay({
  required String baseCode,
  required String quoteCode,
  required int asOfDay,
}) async {
  final String b = baseCode.trim().toUpperCase();
  final String q = quoteCode.trim().toUpperCase();
  if (b.isEmpty || q.isEmpty || asOfDay <= 0) return null;
  final dbClient = await AppDb().db;
  final rows = await dbClient.query(
    DBConstants.FX_RATE,
    columns: <String>['rate'],
    where: 'base_code = ? AND quote_code = ? AND as_of_day <= ?',
    whereArgs: <Object>[b, q, asOfDay],
    orderBy: 'as_of_day DESC, fetched_at_ms DESC',
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final Object? raw = rows.first['rate'];
  if (raw is num) return raw.toDouble();
  return double.tryParse('$raw');
}

Future<List<Map<String, Object?>>> listFxRates() async {
  final dbClient = await AppDb().db;
  final rows = await dbClient.query(
    DBConstants.FX_RATE,
    orderBy: 'as_of_day DESC, base_code ASC, quote_code ASC',
  );
  return rows
      .map((Map<String, Object?> e) => Map<String, Object?>.from(e))
      .toList();
}
