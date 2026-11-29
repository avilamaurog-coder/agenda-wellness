// Envíos y retiros de pedidos dentro de la Agenda (29/11/2026).
// Lee la tabla orders (pedidos.html, migraciones 15 a 19): los pedidos confirmados, en camino o
// entregados con fecha de entrega en el rango visible. Solo administración y recepción los ven.
// Se muestran en otro color y con ícono de camión (envío) o de local (retiro), arriba de los turnos;
// en la vista Mes, con su marca en el calendario y en la lista del día.
// Tocar uno abre su ficha y, desde ahí, el pedido completo en pedidos.html.
// Tiempo real (29/11/2026, migración 21): la tabla orders está en Realtime; ante cualquier cambio de un
// pedido del centro (RLS) se vuelve a pedir la lista, así un envío nuevo o un cambio de estado aparece solo.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/supabase/supabase_providers.dart';
import '../../../../core/utils/formatters.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../agenda_providers.dart';

/// Color de los envíos en la agenda (distinto de los turnos).
const deliveryColor = Color(0xFFD4A64A);

class Delivery {
  const Delivery({
    required this.id,
    required this.number,
    required this.clientName,
    required this.isShipping,
    required this.date,
    required this.status,
    required this.total,
    required this.paid,
    this.slot,
    this.address,
    this.phone,
  });

  final String id;
  final int number;
  final String clientName;
  final bool isShipping; // true = envío a domicilio, false = retiro en el local
  final DateTime date;
  final String status; // confirmado · en_camino · entregado
  final num total;
  final bool paid;
  final String? slot;
  final String? address;
  final String? phone;

  String get code => 'P-${number.toString().padLeft(4, '0')}';
  String get kind => isShipping ? 'Envío' : 'Retiro';
  IconData get icon => isShipping ? Icons.local_shipping_outlined : Icons.storefront_outlined;
  bool get done => status == 'entregado';

  String get statusLabel => switch (status) {
        'en_camino' => 'En camino',
        'entregado' => 'Entregado',
        _ => 'Confirmado',
      };

  Color get color => switch (status) {
        'en_camino' => const Color(0xFF8FB8DE),
        'entregado' => const Color(0xFF7BC59A),
        _ => deliveryColor,
      };

  /// Para ordenar por franja: la primera hora que aparece ("9 a 13 h" → 9).
  int get slotOrder {
    final m = RegExp(r'\d{1,2}').firstMatch(slot ?? '');
    return m == null ? 99 : int.parse(m.group(0)!);
  }

  factory Delivery.fromJson(Map<String, dynamic> j) => Delivery(
        id: j['id'] as String,
        number: (j['number'] as num?)?.toInt() ?? 0,
        clientName: (j['client_name'] as String?)?.trim().isNotEmpty == true ? j['client_name'] as String : 'Sin nombre',
        isShipping: j['delivery'] == 'envio',
        date: DateTime.parse(j['delivery_date'] as String),
        status: j['status'] as String? ?? 'confirmado',
        total: j['total'] as num? ?? 0,
        paid: j['paid'] as bool? ?? false,
        slot: (j['delivery_slot'] as String?)?.trim().isEmpty == true ? null : j['delivery_slot'] as String?,
        address: j['address'] as String?,
        phone: j['client_phone'] as String?,
      );
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Avisos de cambios en pedidos (Realtime). Un solo canal mientras la Agenda está abierta; agrupa los
/// avisos seguidos (guardar un pedido genera varios) en uno cada 600 ms.
final ordersChangesProvider = StreamProvider.autoDispose<int>((ref) {
  final db = ref.watch(supabaseClientProvider);
  final controller = StreamController<int>();
  var n = 0;
  Timer? wait;
  final channel = db
      .channel('orders-agenda-${DateTime.now().millisecondsSinceEpoch}')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'orders',
        callback: (_) {
          wait?.cancel();
          wait = Timer(const Duration(milliseconds: 600), () => controller.add(++n));
        },
      )
      .subscribe();
  ref.onDispose(() {
    wait?.cancel();
    db.removeChannel(channel);
    controller.close();
  });
  return controller.stream;
});

/// Envíos y retiros del rango visible de la agenda (vacío para profesionales o si falla la consulta).
final deliveriesProvider = FutureProvider.autoDispose<List<Delivery>>((ref) async {
  final user = ref.watch(sessionUserProvider);
  if (!user.isFrontDesk) return const [];
  ref.listen(ordersChangesProvider, (_, next) {
    if (next.hasValue) ref.invalidateSelf();
  });
  final (from, to) = ref.watch(agendaFilterProvider.select((f) => f.range));
  try {
    final rows = await ref
        .watch(supabaseClientProvider)
        .from('orders')
        .select('id,number,client_name,client_phone,delivery,delivery_date,delivery_slot,address,total,paid,status')
        .inFilter('status', ['confirmado', 'en_camino', 'entregado'])
        .gte('delivery_date', _iso(from))
        .lt('delivery_date', _iso(to))
        .order('delivery_date')
        .limit(1000);
    final list = (rows as List).map((e) => Delivery.fromJson(e as Map<String, dynamic>)).toList()
      ..sort((a, b) {
        final c = a.date.compareTo(b.date);
        return c != 0 ? c : a.slotOrder.compareTo(b.slotOrder);
      });
    return list;
  } catch (_) {
    return const []; // sin pedidos (o sin la tabla) la agenda sigue igual
  }
});

/// Franja de envíos arriba de la grilla de turnos (vistas Día y Semana).
class DeliveriesBar extends ConsumerWidget {
  const DeliveriesBar({super.key, this.showDay = false});

  /// En la vista Semana cada tarjeta lleva el día.
  final bool showDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(deliveriesProvider).valueOrNull ?? const <Delivery>[];
    if (list.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final envios = list.where((d) => d.isShipping).length;
    final retiros = list.length - envios;
    final pendientes = list.where((d) => !d.done).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_shipping_outlined, size: 18, color: deliveryColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    if (envios > 0) '$envios ${envios == 1 ? 'envío' : 'envíos'}',
                    if (retiros > 0) '$retiros ${retiros == 1 ? 'retiro' : 'retiros'}',
                    if (pendientes < list.length)
                      '${list.length - pendientes} ${list.length - pendientes == 1 ? 'entregado' : 'entregados'}',
                  ].join(' · '),
                  style: t.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: () => openOrdersPage(),
                child: const Text('Ver en Pedidos'),
              ),
            ],
          ),
          SizedBox(
            height: 66,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => _DeliveryChip(d: list[i], showDay: showDay),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeliveryChip extends StatelessWidget {
  const _DeliveryChip({required this.d, required this.showDay});
  final Delivery d;
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final when = [if (showDay) Fmt.shortDate(d.date), d.slot ?? 'Sin franja'].join(' · ');
    return Material(
      color: d.color.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: d.color.withValues(alpha: 0.55)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showDeliveryDetail(context, d),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 150, maxWidth: 230),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(d.done ? Icons.check_circle_outline : d.icon, color: d.color, size: 22),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.clientName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            decoration: d.done ? TextDecoration.lineThrough : null,
                          )),
                      Text('${d.code} · $when',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Renglón de envío para la lista del día (vista Mes).
class DeliveryTile extends StatelessWidget {
  const DeliveryTile({super.key, required this.d});
  final Delivery d;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      tileColor: d.color.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: d.color.withValues(alpha: 0.45)),
      ),
      leading: Icon(d.done ? Icons.check_circle_outline : d.icon, color: d.color),
      title: Text('${d.kind} · ${d.clientName}'),
      subtitle: Text('${d.code} · ${d.slot ?? 'Sin franja'} · ${d.statusLabel}'),
      onTap: () => showDeliveryDetail(context, d),
    );
  }
}

/// Abre la página de Pedidos (si se pasa un id, abre ese pedido).
Future<void> openOrdersPage([String? orderId]) => launchUrl(
      Uri.base.resolve(orderId == null ? '/pedidos.html' : '/pedidos.html?p=$orderId'),
      webOnlyWindowName: '_self',
    );

Future<void> showDeliveryDetail(BuildContext context, Delivery d) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final t = Theme.of(ctx);
      Widget fila(IconData icon, String text) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: t.colorScheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(child: Text(text, style: t.textTheme.bodyLarge)),
              ],
            ),
          );
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(d.icon, color: d.color, size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('${d.kind} ${d.code}',
                        style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  Chip(
                    label: Text(d.statusLabel),
                    backgroundColor: d.color.withValues(alpha: 0.18),
                    side: BorderSide(color: d.color.withValues(alpha: 0.5)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              fila(Icons.person_outline, d.clientName),
              if ((d.phone ?? '').isNotEmpty) fila(Icons.phone_outlined, d.phone!),
              fila(Icons.event_outlined, '${Fmt.longDate(d.date)}${d.slot != null ? ' · ${d.slot}' : ''}'),
              fila(d.isShipping ? Icons.place_outlined : Icons.storefront_outlined,
                  d.isShipping ? (d.address?.isNotEmpty == true ? d.address! : 'Sin dirección cargada') : 'Retira en el local'),
              fila(Icons.payments_outlined, d.paid ? '${Fmt.money(d.total)} · Pagado' : '${Fmt.money(d.total)} · A cobrar'),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => openOrdersPage(d.id),
                  icon: const Icon(Icons.open_in_new_rounded),
                  label: const Text('Abrir el pedido'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
