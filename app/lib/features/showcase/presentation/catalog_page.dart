import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/env.dart';
import '../../../core/supabase/supabase_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/common_widgets.dart';
import '../../auth/domain/entities/app_user.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../services/presentation/pages/services_page.dart';
import '../data/supabase_showcase_repository.dart';
import '../domain/showcase.dart';

/// Enlace público del catálogo de ESTE centro (`/catalogo?c=<centro>`), para que cada centro
/// comparta el suyo (migración 10_catalogo_por_centro.sql).
String catalogLinkFor(AppUser user) {
  final base = Env.catalogUrl;
  if (base.isEmpty || user.centerId.isEmpty) return base;
  return '$base${base.contains('?') ? '&' : '?'}c=${user.centerId}';
}

/// Antes de compartir el catálogo, deja elegir con qué lista de precios va el enlace (30/11/2026):
/// General (`?c=<centro>`) o una lista (`&l=<enlace de la lista>`, migración 17). Sin listas en el
/// centro, devuelve directo el enlace General. null = se cerró sin elegir.
Future<String?> pickCatalogLink(BuildContext context, WidgetRef ref) async {
  final user = ref.read(sessionUserProvider);
  final general = catalogLinkFor(user);
  if (general.isEmpty) return general;
  List<({String name, String token})> lists = const [];
  try {
    final rows = await ref
        .read(supabaseClientProvider)
        .from('price_lists')
        .select('name,link_token')
        .order('name', ascending: true);
    lists = [for (final r in rows) (name: r['name'] as String, token: r['link_token'] as String)];
  } catch (_) {/* sin listas o sin permiso: va la General */}
  if (lists.isEmpty || !context.mounted) return general;
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text('¿Con qué lista de precios mandás el catálogo?', style: Theme.of(ctx).textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('El cliente ve solo los precios de esa lista (nunca el nombre de la lista).',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          ),
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('General'),
            subtitle: const Text('Precios del catálogo'),
            onTap: () => Navigator.pop(ctx, general),
          ),
          for (final l in lists)
            ListTile(
              leading: const Icon(Icons.sell_outlined),
              title: Text(l.name),
              onTap: () => Navigator.pop(ctx, '$general&l=${l.token}'),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// "Compartir catálogo": primero la lista de precios y después el formato (30/11/2026):
/// mensaje con el link, o imagen promocional para estados de WhatsApp (página estado-catalogo.html,
/// que arma la imagen 1080×1920 con QR y la comparte).
Future<void> shareCatalog(BuildContext context, WidgetRef ref) async {
  final link = await pickCatalogLink(context, ref);
  if (link == null || link.isEmpty || !context.mounted) return;
  final formato = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('¿Cómo lo compartís?', style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: const Text('Mensaje con el link'),
            subtitle: const Text('Para mandar por WhatsApp, Instagram o donde quieras'),
            onTap: () => Navigator.pop(ctx, 'link'),
          ),
          ListTile(
            leading: const Icon(Icons.amp_stories_outlined),
            title: const Text('Imagen para estados de WhatsApp'),
            subtitle: const Text('Imagen vertical con tus productos, precios y un QR'),
            onTap: () => Navigator.pop(ctx, 'estado'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (formato == 'link') {
    await Share.share('Conocé nuestros servicios y promociones 🌿 $link');
  } else if (formato == 'estado') {
    final q = Uri.parse(link).query;
    await launchUrl(Uri.base.resolve('/estado-catalogo.html?$q'), webOnlyWindowName: '_self');
  }
}

/// Cómo se ven los productos: iconos grandes (cuadrícula) o lista. Se recuerda en el dispositivo.
enum ProductsView { grid, list }

class ProductsViewNotifier extends Notifier<ProductsView> {
  static const _key = 'productos_vista';

  @override
  ProductsView build() =>
      ref.watch(sharedPreferencesProvider).getString(_key) == 'list' ? ProductsView.list : ProductsView.grid;

  Future<void> set(ProductsView v) async {
    state = v;
    await ref.read(sharedPreferencesProvider).setString(_key, v.name);
  }
}

final productsViewProvider = NotifierProvider<ProductsViewNotifier, ProductsView>(ProductsViewNotifier.new);

/// Catálogo: servicios, productos y publicaciones promocionales (vitrina).
class CatalogPage extends ConsumerWidget {
  const CatalogPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Catálogo'),
          actions: [
            IconButton(
              tooltip: 'Ver catálogo público',
              icon: const Icon(Icons.storefront_outlined),
              onPressed: () => context.push('/catalogo'),
            ),
            if (Env.catalogUrl.isNotEmpty)
              IconButton(
                tooltip: 'Compartir catálogo',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: () => shareCatalog(context, ref),
              ),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'Servicios'), Tab(text: 'Productos'), Tab(text: 'Promociones')]),
        ),
        body: const TabBarView(children: [ServicesPage(embedded: true), _ProductsTab(), _PostsTab()]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------- Productos
class _ProductsTab extends ConsumerWidget {
  const _ProductsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionUserProvider);
    final products = ref.watch(productsProvider);
    final view = ref.watch(productsViewProvider);
    void open(Product p) => context.push('/servicios/productos/${p.id}', extra: p);

    return Scaffold(
      floatingActionButton: user.isAdmin
          ? FloatingActionButton.extended(
              heroTag: 'fab-product',
              onPressed: () => context.push('/servicios/productos/nuevo'),
              icon: const Icon(Icons.add_shopping_cart_rounded),
              label: const Text('Producto'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(productsProvider.future),
        child: AsyncValueView(
          value: products,
          onRetry: () => ref.invalidate(productsProvider),
          data: (list) => list.isEmpty
              ? ListView(children: const [
                  SizedBox(height: 80),
                  EmptyState(
                    icon: Icons.shopping_bag_outlined,
                    title: 'Sin productos',
                    message: 'Cargá aceites, cremas, gift cards o kits para publicitarlos.',
                  ),
                ])
              : Column(
                  children: [
                    // Selector de vista: iconos grandes o lista.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${list.length} producto${list.length == 1 ? '' : 's'}',
                              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                          SegmentedButton<ProductsView>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(visualDensity: VisualDensity.compact),
                            segments: const [
                              ButtonSegment(
                                value: ProductsView.grid,
                                icon: Icon(Icons.grid_view_rounded),
                                label: Text('Iconos'),
                                tooltip: 'Iconos grandes',
                              ),
                              ButtonSegment(
                                value: ProductsView.list,
                                icon: Icon(Icons.view_list_rounded),
                                label: Text('Lista'),
                                tooltip: 'Lista',
                              ),
                            ],
                            selected: {view},
                            onSelectionChanged: (s) => ref.read(productsViewProvider.notifier).set(s.first),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: view == ProductsView.list
                          ? ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                              itemCount: list.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (_, i) => ProductTile(
                                product: list[i],
                                onTap: user.isAdmin ? () => open(list[i]) : null,
                              ),
                            )
                          : GridView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                childAspectRatio: 0.72,
                              ),
                              itemCount: list.length,
                              itemBuilder: (_, i) => ProductCard(
                                product: list[i],
                                onTap: user.isAdmin ? () => open(list[i]) : null,
                              ),
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, this.onTap, this.footer});
  final Product product;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final t = Theme.of(context);
    return Opacity(
      opacity: p.isActive ? 1 : 0.5,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    p.imageUrl != null
                        ? CachedNetworkImage(imageUrl: p.imageUrl!, fit: BoxFit.cover)
                        : ColoredBox(
                            color: AppColors.sageLight.withValues(alpha: 0.35),
                            child: const Icon(Icons.shopping_bag_outlined, size: 40, color: AppColors.sage),
                          ),
                    if (p.isFeatured)
                      const Positioned(top: 8, left: 8, child: _Badge('Destacado', AppColors.terracotta)),
                    if (!p.inStock)
                      const Positioned(top: 8, right: 8, child: _Badge('Sin stock', AppColors.noShow)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (p.category != null)
                      Text(p.category!, style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (p.promoPrice != null) ...[
                          Text(Fmt.money(p.price),
                              style: t.textTheme.labelSmall?.copyWith(decoration: TextDecoration.lineThrough)),
                          const SizedBox(width: 6),
                        ],
                        Text(Fmt.money(p.effectivePrice),
                            style: t.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: p.promoPrice != null ? t.colorScheme.secondary : null,
                            )),
                      ],
                    ),
                    if (footer != null) ...[const SizedBox(height: 8), footer!],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fila compacta de un producto para la vista de lista.
class ProductTile extends StatelessWidget {
  const ProductTile({super.key, required this.product, this.onTap});
  final Product product;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final t = Theme.of(context);
    final detalle = [
      if (p.code != null && p.code!.isNotEmpty) p.code!,
      if (p.category != null && p.category!.isNotEmpty) p.category!,
      if (p.stock != null) 'Stock: ${p.stock}',
    ].join(' · ');
    return Opacity(
      opacity: p.isActive ? 1 : 0.5,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: p.imageUrl != null
                        ? CachedNetworkImage(imageUrl: p.imageUrl!, fit: BoxFit.cover)
                        : ColoredBox(
                            color: AppColors.sageLight.withValues(alpha: 0.35),
                            child: const Icon(Icons.shopping_bag_outlined, size: 28, color: AppColors.sage),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      if (detalle.isNotEmpty)
                        Text(detalle, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                      if (p.isFeatured || !p.inStock)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(spacing: 6, children: [
                            if (p.isFeatured) const _Badge('Destacado', AppColors.terracotta),
                            if (!p.inStock) const _Badge('Sin stock', AppColors.noShow),
                          ]),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (p.promoPrice != null)
                      Text(Fmt.money(p.price),
                          style: t.textTheme.labelSmall?.copyWith(decoration: TextDecoration.lineThrough)),
                    Text(Fmt.money(p.effectivePrice),
                        style: t.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: p.promoPrice != null ? t.colorScheme.secondary : null,
                        )),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

// ---------------------------------------------------------------------------- Promociones
class _PostsTab extends ConsumerWidget {
  const _PostsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionUserProvider);
    final posts = ref.watch(postsProvider);

    return Scaffold(
      floatingActionButton: user.isAdmin
          ? FloatingActionButton.extended(
              heroTag: 'fab-post',
              onPressed: () => context.push('/servicios/promociones/nueva'),
              icon: const Icon(Icons.campaign_rounded),
              label: const Text('Promoción'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(postsProvider.future),
        child: AsyncValueView(
          value: posts,
          onRetry: () => ref.invalidate(postsProvider),
          data: (list) => list.isEmpty
              ? ListView(children: const [
                  SizedBox(height: 80),
                  EmptyState(
                    icon: Icons.campaign_outlined,
                    title: 'Sin promociones',
                    message: 'Creá publicaciones para el catálogo público, WhatsApp, Instagram y Telegram.',
                  ),
                ])
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _PostCard(post: list[i], canEdit: user.isAdmin),
                ),
        ),
      ),
    );
  }
}

class _PostCard extends ConsumerWidget {
  const _PostCard({required this.post, required this.canEdit});
  final PromoPost post;
  final bool canEdit;

  String _shareText(String url) {
    final until = post.endsOn == null ? '' : '\n⏳ Hasta el ${Fmt.date(post.endsOn!)}';
    final link = url.isEmpty ? '' : '\n\n👉 $url';
    return '✨ ${post.title}\n\n${post.body ?? ''}$until$link';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = post;
    final t = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canEdit ? () => context.push('/servicios/promociones/${p.id}', extra: p) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (p.imageUrl != null)
              AspectRatio(aspectRatio: 16 / 9, child: CachedNetworkImage(imageUrl: p.imageUrl!, fit: BoxFit.cover)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(p.title, style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(p.isLive ? 'Activa' : (p.isActive ? 'Programada / vencida' : 'Pausada')),
                        backgroundColor: (p.isLive ? AppColors.completed : AppColors.noShow).withValues(alpha: 0.15),
                      ),
                    ],
                  ),
                  if (p.body != null) Text(p.body!, maxLines: 3, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (p.linkedName != null) '🔗 ${p.linkedName}',
                      'Desde ${Fmt.date(p.startsOn)}${p.endsOn == null ? '' : ' hasta ${Fmt.date(p.endsOn!)}'}',
                      if (p.publishedTelegramAt != null) 'Telegram ✓',
                    ].join(' · '),
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Compartir'),
                        onPressed: () async {
                          final link = await pickCatalogLink(context, ref);
                          if (link != null) await Share.share(_shareText(link), subject: p.title);
                        },
                      ),
                      if (canEdit)
                        ActionChip(
                          avatar: const Icon(Icons.send_rounded, size: 18),
                          label: Text(p.publishedTelegramAt == null ? 'Publicar en Telegram' : 'Volver a publicar'),
                          onPressed: () async {
                            try {
                              await ref.read(showcaseRepositoryProvider).publishToTelegram(p.id!);
                              ref.invalidate(postsProvider);
                              if (context.mounted) context.showSnack('Publicado en el canal de Telegram');
                            } catch (e) {
                              if (context.mounted) context.showError(e);
                            }
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
