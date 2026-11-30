// Precios fijos por lista de precios en la ficha del producto (29/11/2026).
// Usa las tablas de la migración 17: price_lists (reglas) y price_list_items (precio propio por producto).
// Vacío = el producto toma la regla de la lista (% sobre la General y redondeo), como en precios.html.
// Solo el administrador escribe price_list_items (RLS); la cantidad mínima se sigue editando en precios.html
// y no se toca al guardar desde acá.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/supabase_providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/validators.dart';

class PriceListRule {
  const PriceListRule({required this.id, required this.name, this.adjustPct, this.roundTo = 0, this.hideMissing = false});
  final String id;
  final String name;
  final num? adjustPct;
  final num roundTo;
  final bool hideMissing;

  /// Precio por regla (mismo cálculo que agenda_precio_lista). null = no se ofrece en esta lista.
  num? ruleFor(num base) {
    final a = adjustPct;
    if (a == null) return hideMissing ? null : base;
    final raw = base * (1 + a / 100);
    return roundTo > 0 ? (raw / roundTo).round() * roundTo : (raw * 100).round() / 100;
  }
}

typedef ProductListPrices = ({List<PriceListRule> lists, Map<String, num> fixed});

/// Listas del centro y precios fijos ya cargados para este producto (productId null = producto nuevo).
final productListPricesProvider =
    FutureProvider.autoDispose.family<ProductListPrices, String?>((ref, productId) async {
  final db = ref.watch(supabaseClientProvider);
  final rows = await db.from('price_lists').select('id,name,adjust_pct,round_to,hide_missing').order('name', ascending: true);
  final lists = [
    for (final r in rows)
      PriceListRule(
        id: r['id'] as String,
        name: r['name'] as String,
        adjustPct: r['adjust_pct'] as num?,
        roundTo: r['round_to'] as num? ?? 0,
        hideMissing: r['hide_missing'] as bool? ?? false,
      ),
  ];
  final fixed = <String, num>{};
  if (productId != null && lists.isNotEmpty) {
    final items = await db.from('price_list_items').select('list_id,price').eq('product_id', productId);
    for (final i in items) {
      fixed[i['list_id'] as String] = i['price'] as num;
    }
  }
  return (lists: lists, fixed: fixed);
});

/// Guarda los precios fijos: con valor → se crea o actualiza; vacío → se borra (vuelve a la regla).
Future<void> saveProductListPrices(WidgetRef ref, String productId, Map<String, String> entered) async {
  final db = ref.read(supabaseClientProvider);
  final upserts = <Map<String, dynamic>>[];
  final clear = <String>[];
  entered.forEach((listId, text) {
    final v = Validators.parseMoney(text);
    if (v == null || text.trim().isEmpty) {
      clear.add(listId);
    } else {
      upserts.add({'list_id': listId, 'product_id': productId, 'price': v});
    }
  });
  if (upserts.isNotEmpty) await db.from('price_list_items').upsert(upserts, onConflict: 'list_id,product_id');
  if (clear.isNotEmpty) {
    await db.from('price_list_items').delete().eq('product_id', productId).inFilter('list_id', clear);
  }
}

/// Sección "Precios por lista" del formulario de producto.
class ProductListPricesSection extends ConsumerWidget {
  const ProductListPricesSection({
    super.key,
    required this.productId,
    required this.controllers,
    required this.basePrice,
  });

  final String? productId;

  /// Un controlador por lista (lo crea y conserva el formulario).
  final TextEditingController Function(String listId, num? initial) controllers;

  /// Precio General actual del formulario (promo si hay, si no el precio), para mostrar la regla.
  final num? Function() basePrice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final async = ref.watch(productListPricesProvider(productId));
    return async.when(
      loading: () => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
      error: (_, __) => const Text('No se pudieron cargar las listas de precios.'),
      data: (d) {
        if (d.lists.isEmpty) {
          return Text('No hay listas de precios. Se crean en Más → Listas de precios.',
              style: t.textTheme.bodySmall);
        }
        final base = basePrice();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Precio fijo para cada lista. Vacío = usa la regla de la lista.', style: t.textTheme.bodySmall),
            const SizedBox(height: 8),
            for (final l in d.lists)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  controller: controllers(l.id, d.fixed[l.id]),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l.name,
                    prefixText: r'$ ',
                    helperText: () {
                      if (base == null) return 'Por regla: según el precio';
                      final r = l.ruleFor(base);
                      return r == null ? 'Por regla: no se ofrece en esta lista' : 'Por regla: ${Fmt.money(r)}';
                    }(),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null;
                    final n = Validators.parseMoney(v);
                    return n == null || n < 0 ? 'Precio inválido' : null;
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
