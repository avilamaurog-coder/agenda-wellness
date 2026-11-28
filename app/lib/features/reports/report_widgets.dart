import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import 'report_definitions.dart';

/// Tarjetas con los totales del período (en los reportes de plata).
class ReportTotals extends StatelessWidget {
  const ReportTotals({super.key, required this.items});
  final List<(String, num, Color?)> items;

  static num _suma(List<Map<String, dynamic>> rows, String k) =>
      rows.fold<num>(0, (a, r) => a + ((r[k] as num?) ?? 0));

  static List<(String, num, Color?)> of(ReportType type, List<Map<String, dynamic>> rows) {
    switch (type) {
      case ReportType.sales:
        return [('Total cobrado', _suma(rows, 'total'), AppColors.completed)];
      case ReportType.expenses:
        return [
          ('Total gastos', _suma(rows, 'total'), AppColors.terracotta),
          ('Pagado', _suma(rows, 'paid'), null),
          ('Pendiente', _suma(rows, 'pending'), null),
          ('Vencido', _suma(rows, 'overdue'), AppColors.cancelled),
        ];
      case ReportType.balance:
        final ing = _suma(rows, 'income'), egr = _suma(rows, 'expenses'), res = ing - egr;
        return [
          ('Ingresos', ing, AppColors.completed),
          ('Gastos', egr, AppColors.terracotta),
          ('Resultado', res, res >= 0 ? AppColors.completed : AppColors.cancelled),
        ];
      default:
        return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, valor, color) in items)
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 150),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label, style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text(Fmt.money(valor),
                          style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: color)),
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

/// Barras de ingresos (verde) y gastos (terracota) por período.
class BalanceChart extends StatelessWidget {
  const BalanceChart({super.key, required this.rows, required this.group});
  final List<Map<String, dynamic>> rows;
  final ReportGroup group;

  String _etiqueta(String iso) {
    final d = DateTime.parse(iso);
    String dos(int n) => n.toString().padLeft(2, '0');
    return switch (group) {
      ReportGroup.year => '${d.year}',
      ReportGroup.month => '${dos(d.month)}/${d.year % 100}',
      _ => '${dos(d.day)}/${dos(d.month)}',
    };
  }

  double _v(Map<String, dynamic> r, String k) => ((r[k] as num?) ?? 0).toDouble();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxV = rows.fold<double>(1, (m, r) => math.max(m, math.max(_v(r, 'income'), _v(r, 'expenses'))));
    final cada = math.max(1, (rows.length / 6).ceil());
    final ancho = rows.length > 12 ? 5.0 : 10.0;

    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              _Ref(color: AppColors.completed, texto: 'Ingresos'),
              SizedBox(width: 16),
              _Ref(color: AppColors.terracotta, texto: 'Gastos'),
            ]),
            const SizedBox(height: 12),
            SizedBox(
              height: 190,
              child: BarChart(
                BarChartData(
                  maxY: maxV * 1.15,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 44,
                        getTitlesWidget: (v, meta) => v == meta.max
                            ? const SizedBox.shrink()
                            : Text(Fmt.compactMoney(v), style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 22,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= rows.length || i % cada != 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(_etiqueta(rows[i]['period'] as String),
                                style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => scheme.inverseSurface,
                      getTooltipItem: (group, _, rod, rodIndex) => BarTooltipItem(
                        '${rodIndex == 0 ? 'Ingresos' : 'Gastos'}\n${Fmt.money(rod.toY)}',
                        TextStyle(color: scheme.onInverseSurface, fontWeight: FontWeight.w600, fontSize: 12),
                      ),
                    ),
                  ),
                  barGroups: [
                    for (var i = 0; i < rows.length; i++)
                      BarChartGroupData(x: i, barsSpace: 3, barRods: [
                        BarChartRodData(
                          toY: _v(rows[i], 'income'),
                          width: ancho,
                          borderRadius: BorderRadius.circular(3),
                          color: AppColors.completed,
                        ),
                        BarChartRodData(
                          toY: _v(rows[i], 'expenses'),
                          width: ancho,
                          borderRadius: BorderRadius.circular(3),
                          color: AppColors.terracotta,
                        ),
                      ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Ref extends StatelessWidget {
  const _Ref({required this.color, required this.texto});
  final Color color;
  final String texto;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(texto, style: Theme.of(context).textTheme.labelMedium),
      ]);
}
