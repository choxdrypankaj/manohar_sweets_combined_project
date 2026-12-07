// lib/product.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

/// Prices are stored as integer paise (₹28.00 = 2800) to avoid float errors.
class Product {
  Product({
    this.id = '',
    required this.name,
    this.description = '',
    required this.pricePaise,
    required this.stock,
    this.unit = 'piece',
    this.imageUrl = '',
    this.active = true,
  });

  final String id, name, description, unit, imageUrl;
  final int pricePaise, stock;
  final bool active;

  bool get inStock => stock > 0;
  bool get lowStock => stock > 0 && stock <= 5;

  factory Product.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return Product(
      id: d.id,
      name: m['name'] ?? '',
      description: m['description'] ?? '',
      pricePaise: (m['pricePaise'] ?? 0) as int,
      stock: (m['stock'] ?? 0) as int,
      unit: m['unit'] ?? 'piece',
      imageUrl: m['imageUrl'] ?? '',
      active: m['active'] ?? true,
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'nameLower': name.toLowerCase(),
        'description': description,
        'pricePaise': pricePaise,
        'stock': stock,
        'unit': unit,
        'imageUrl': imageUrl,
        'active': active,
      };
}

final _rupee = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
String formatPaise(int paise) => _rupee.format(paise / 100);
