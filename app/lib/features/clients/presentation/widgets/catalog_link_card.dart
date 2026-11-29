// Link personal de catálogo del cliente (29/11/2026, migración 20_link_personal_catalogo.sql).
// /catalogo?c=<centro>&k=<código>: el catálogo lo saluda por su nombre, precarga su dirección, usa los
// precios de su lista y el pedido llega vinculado a su ficha. El código lo crea y lo cambia el servidor
// (agenda_cliente_link); "Nuevo link" anula el anterior. Solo administración y recepción.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/supabase/supabase_providers.dart';
import '../../../../core/widgets/common_widgets.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../center/data/supabase_center_repository.dart';
import '../../../showcase/presentation/catalog_page.dart';
import '../../domain/entities/client.dart';

class CatalogLinkCard extends ConsumerWidget {
  const CatalogLinkCard({super.key, required this.client});
  final Client client;

  Future<String> _link(WidgetRef ref, {bool nuevo = false}) async {
    final code = await ref
        .read(supabaseClientProvider)
        .rpc('agenda_cliente_link', params: {'p_client': client.id, 'p_nuevo': nuevo});
    return '${catalogLinkFor(ref.read(sessionUserProvider))}&k=$code';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final center = ref.watch(centerProvider).valueOrNull;
    final t = Theme.of(context);
    final c = client;
    final phone = (c.whatsapp ?? c.phone)?.replaceAll(RegExp(r'\D'), '');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.storefront_outlined, color: t.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text('Su catálogo personal', style: t.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: 6),
            const Text('Al abrirlo ve sus precios y su dirección ya cargada, y el pedido llega directo a su ficha.'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (phone != null && phone.isNotEmpty)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('Enviar por WhatsApp'),
                    onPressed: () async {
                      try {
                        final link = await _link(ref);
                        final to = phone.length == 10 ? '549$phone' : phone;
                        final msg = '¡Hola ${c.firstName}! 🌿 Este es tu catálogo personal de '
                            '${center?.name ?? 'nuestro centro'}: elegí lo que quieras y tu pedido nos llega directo. $link';
                        await launchUrl(Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(msg)}'),
                            mode: LaunchMode.externalApplication);
                      } catch (e) {
                        if (context.mounted) context.showError(e);
                      }
                    },
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copiar link'),
                  onPressed: () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: await _link(ref)));
                      if (context.mounted) context.showSnack('Link copiado');
                    } catch (e) {
                      if (context.mounted) context.showError(e);
                    }
                  },
                ),
                TextButton(
                  onPressed: () async {
                    if (!await context.confirm('Nuevo link',
                        'El link que tiene ahora deja de funcionar. Después mandale el nuevo.', ok: 'Generar')) {
                      return;
                    }
                    try {
                      await _link(ref, nuevo: true);
                      if (context.mounted) context.showSnack('Listo: el link anterior ya no funciona');
                    } catch (e) {
                      if (context.mounted) context.showError(e);
                    }
                  },
                  child: const Text('Nuevo link'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
