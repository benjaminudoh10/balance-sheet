import 'package:balance_sheet/database/fx_rate_operations.dart' as fx_db;
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class FxRatesScreen extends StatefulWidget {
  const FxRatesScreen({super.key});

  @override
  State<FxRatesScreen> createState() => _FxRatesScreenState();
}

class _FxRatesScreenState extends State<FxRatesScreen> {
  late Future<List<Map<String, Object?>>> _rowsFuture;

  @override
  void initState() {
    super.initState();
    _rowsFuture = fx_db.listFxRates();
  }

  Future<void> _reload() async {
    setState(() {
      _rowsFuture = fx_db.listFxRates();
    });
    await _rowsFuture;
  }

  String _asDayLabel(int yyyymmdd) {
    final DateTime? d = fx_db.dateFromYyyymmdd(yyyymmdd);
    if (d == null) return '$yyyymmdd';
    return DateFormat('yyyy-MM-dd').format(d);
  }

  String _asMsLabel(int ms) {
    if (ms <= 0) return '-';
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateFormat('yyyy-MM-dd HH:mm').format(d);
  }

  String _asRateLabel(Object? raw) {
    final double? v = raw is num ? raw.toDouble() : double.tryParse('$raw');
    if (v == null) return '$raw';
    return v.toStringAsFixed(6);
  }

  int _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse('$raw') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = AppPalette.of(context);
    final TextTheme tt = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: const Text('FX Rates Cache'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _rowsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Could not load rates: ${snapshot.error}',
                style: tt.bodyMedium?.copyWith(color: p.textSecondary),
                textAlign: TextAlign.center,
              ),
            );
          }

          final rows = snapshot.data ?? const <Map<String, Object?>>[];
          if (rows.isEmpty) {
            return Center(
              child: Text(
                'No FX rates cached yet.',
                style: tt.bodyMedium?.copyWith(color: p.textSecondary),
              ),
            );
          }

          return Scrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              scrollDirection: Axis.horizontal,
              child: SingleChildScrollView(
                child: DataTable(
                  columns: const <DataColumn>[
                    DataColumn(label: Text('Base')),
                    DataColumn(label: Text('Quote')),
                    DataColumn(label: Text('Rate')),
                    DataColumn(label: Text('As of')),
                    DataColumn(label: Text('Fetched at')),
                    DataColumn(label: Text('Source')),
                  ],
                  rows: rows.map((row) {
                    final String base = '${row['base_code'] ?? ''}';
                    final String quote = '${row['quote_code'] ?? ''}';
                    final int day = _asInt(row['as_of_day']);
                    final int fetched = _asInt(row['fetched_at_ms']);
                    final String source = '${row['source'] ?? ''}';
                    return DataRow(
                      cells: <DataCell>[
                        DataCell(Text(base)),
                        DataCell(Text(quote)),
                        DataCell(Text(_asRateLabel(row['rate']))),
                        DataCell(Text(_asDayLabel(day))),
                        DataCell(Text(_asMsLabel(fetched))),
                        DataCell(Text(source.isEmpty ? '-' : source)),
                      ],
                    );
                  }).toList(growable: false),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
