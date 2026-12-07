// lib/product_screens.dart
// Items & prices (sweets): add, edit, stock, show/hide.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'main.dart' show firestoreProvider, kShopId;
import 'product.dart';

// ───────────────────────── Service & providers ─────────────────────────

class ProductService {
  ProductService(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _col =>
      _db.collection('shops').doc(kShopId).collection('products');

  Stream<List<Product>> watchAll() => _col
      .orderBy('nameLower')
      .snapshots()
      .map((s) => s.docs.map(Product.fromDoc).toList());

  Future<void> save(Product p) async {
    if (p.id.isEmpty) {
      await _col.add({...p.toMap(), 'createdAt': FieldValue.serverTimestamp()});
    } else {
      await _col.doc(p.id).update({...p.toMap(), 'updatedAt': FieldValue.serverTimestamp()});
    }
  }

  Future<void> setActive(String id, bool active) => _col.doc(id).update({'active': active});
  Future<void> delete(String id) => _col.doc(id).delete();
}

final productServiceProvider =
    Provider((ref) => ProductService(ref.watch(firestoreProvider)));

final productsProvider = StreamProvider<List<Product>>(
    (ref) => ref.watch(productServiceProvider).watchAll());

// ───────────────────────── Retailer: product list ─────────────────────────

class RetailerProductsScreen extends ConsumerStatefulWidget {
  const RetailerProductsScreen({super.key});
  @override
  ConsumerState<RetailerProductsScreen> createState() => _RetailerProductsState();
}

class _RetailerProductsState extends ConsumerState<RetailerProductsScreen> {
  String _query = '';

  Future<void> _confirmDelete(Product p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text('"${p.name}" will be removed from the catalog.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await ref.read(productServiceProvider).delete(p.id);
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Items & Prices')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/retailer/products/new'),
        icon: const Icon(Icons.add),
        label: const Text('Add item'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search products',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: products.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not load products.\n$e')),
            data: (list) {
              final shown =
                  list.where((p) => p.name.toLowerCase().contains(_query)).toList();
              if (shown.isEmpty) {
                return Center(
                    child: Text(list.isEmpty ? 'No items yet. Tap "Add item".' : 'No match.'));
              }
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: shown.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final p = shown[i];
                  return ListTile(
                    onTap: () => context.push('/retailer/products/${p.id}/edit'),
                    leading: _Thumb(p.imageUrl, size: 48),
                    title: Text(p.name),
                    subtitle: Text(
                      '${formatPaise(p.pricePaise)} / ${p.unit}  •  '
                      '${p.inStock ? 'Stock: ${p.stock}' : 'Out of stock'}'
                      '${p.lowStock ? '  ⚠ low' : ''}',
                    ),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Switch(
                        value: p.active,
                        onChanged: (v) =>
                            ref.read(productServiceProvider).setActive(p.id, v),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _confirmDelete(p),
                      ),
                    ]),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ───────────────────────── Retailer: add / edit form ─────────────────────────

class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key, this.productId});
  final String? productId; // null = new product
  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormState();
}

class _ProductFormState extends ConsumerState<ProductFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _desc = TextEditingController();
  final _price = TextEditingController();
  final _stock = TextEditingController();
  final _unit = TextEditingController(text: 'piece');
  final _image = TextEditingController();
  bool _active = true;
  bool _busy = false;
  bool _loaded = false;

  @override
  void dispose() {
    for (final c in [_name, _desc, _price, _stock, _unit, _image]) {
      c.dispose();
    }
    super.dispose();
  }

  void _prefill(Product p) {
    _name.text = p.name;
    _desc.text = p.description;
    _price.text = (p.pricePaise / 100).toStringAsFixed(2);
    _stock.text = p.stock.toString();
    _unit.text = p.unit;
    _image.text = p.imageUrl;
    _active = p.active;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final product = Product(
        id: widget.productId ?? '',
        name: _name.text.trim(),
        description: _desc.text.trim(),
        pricePaise: (double.parse(_price.text) * 100).round(),
        stock: int.parse(_stock.text),
        unit: _unit.text.trim().isEmpty ? 'piece' : _unit.text.trim(),
        imageUrl: _image.text.trim(),
        active: _active,
      );
      await ref.read(productServiceProvider).save(product);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not save: $e')));
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.productId != null;

    if (editing && !_loaded) {
      final async = ref.watch(productsProvider);
      return async.when(
        loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
        data: (list) {
          final match = list.where((p) => p.id == widget.productId);
          if (match.isEmpty) {
            return const Scaffold(body: Center(child: Text('Product not found.')));
          }
          _prefill(match.first);
          _loaded = true;
          return _buildForm(editing);
        },
      );
    }
    return _buildForm(editing);
  }

  Widget _buildForm(bool editing) => Scaffold(
        appBar: AppBar(title: Text(editing ? 'Edit product' : 'Add product')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _form,
            child: Column(children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    labelText: 'Product name', border: OutlineInputBorder()),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _desc,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Description (e.g. 1 kg packet)',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: TextFormField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
                    ],
                    decoration: const InputDecoration(
                        labelText: 'Price', prefixText: '₹ ', border: OutlineInputBorder()),
                    validator: (v) {
                      final n = double.tryParse(v ?? '');
                      return (n == null || n <= 0) ? 'Enter price' : null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _unit,
                    decoration: const InputDecoration(
                        labelText: 'Unit', border: OutlineInputBorder()),
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              TextFormField(
                controller: _stock,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                    labelText: 'Stock quantity', border: OutlineInputBorder()),
                validator: (v) =>
                    int.tryParse(v ?? '') == null ? 'Enter stock (0 or more)' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _image,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'Image URL (optional)', border: OutlineInputBorder()),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Visible to customers'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _save,
                  child: _busy
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(editing ? 'Save changes' : 'Add product'),
                ),
              ),
            ]),
          ),
        ),
      );
}

// ───────────────────────── Shared image widget ─────────────────────────

class _Thumb extends StatelessWidget {
  const _Thumb(this.url, {this.size, this.fill = false});
  final String url;
  final double? size;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: const Icon(Icons.inventory_2_outlined),
    );
    final child = url.isEmpty
        ? placeholder
        : Image.network(url,
            fit: BoxFit.cover,
            width: fill ? double.infinity : size,
            height: fill ? double.infinity : size,
            errorBuilder: (_, __, ___) => placeholder);
    if (fill) return child;
    return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: size, height: size, child: child));
  }
}
