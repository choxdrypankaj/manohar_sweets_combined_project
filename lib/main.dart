// Manhor Sweets Note Book – sweets shop billing, Khata (Udhar), invoices, workers and totals.
// Single-owner app: it opens straight to the shop screens (no login or signup).
//
// Behind the scenes the app signs in to Firebase *anonymously* so the database can
// refuse requests that don't come from this app. Enable "Anonymous" under
// Firebase Console -> Authentication -> Sign-in method.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_lock.dart';
import 'billing_screens.dart';
import 'firebase_options.dart';
import 'khata_screens.dart';
import 'product_screens.dart';
import 'shop_screens.dart';
import 'worker_screens.dart';

const String kShopId = 'SHOP_001'; // Single-shop version

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const ProviderScope(child: SmartKhataApp()));
}

// ───────────────────────── Providers ─────────────────────────

final firestoreProvider = Provider((_) => FirebaseFirestore.instance);

/// Silent sign-in. Completes immediately if this device is already signed in.
final signInProvider = FutureProvider<void>((ref) async {
  final auth = FirebaseAuth.instance;
  if (auth.currentUser == null) await auth.signInAnonymously();
});

// ───────────────────────── Router ─────────────────────────

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/retailer',
    routes: [
      GoRoute(
        path: '/retailer',
        builder: (_, __) => const HomeScreen(),
        routes: [
          GoRoute(
            path: 'bills',
            builder: (_, __) => const BillsScreen(),
            routes: [
              // 'new' must come before ':id'.
              GoRoute(
                path: 'new',
                builder: (_, s) => NewBillScreen(customerId: s.uri.queryParameters['customer']),
              ),
              GoRoute(
                path: ':id',
                builder: (_, s) => BillDetailScreen(billId: s.pathParameters['id']!),
              ),
            ],
          ),
          GoRoute(path: 'hisab', builder: (_, __) => const HisabScreen()),
          GoRoute(
            path: 'workers',
            builder: (_, __) => const WorkersScreen(),
            routes: [
              GoRoute(path: 'new', builder: (_, __) => const WorkerFormScreen()),
              GoRoute(
                path: ':id',
                builder: (_, s) => WorkerDetailScreen(workerId: s.pathParameters['id']!),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (_, s) => WorkerFormScreen(workerId: s.pathParameters['id']),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(path: 'reports', builder: (_, __) => const SalesReportsScreen()),
          GoRoute(path: 'settings', builder: (_, __) => const ShopSettingsScreen()),
          GoRoute(
            path: 'customers',
            builder: (_, __) => const RetailerCustomersScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, s) => CustomerLedgerScreen(customerId: s.pathParameters['id']!),
              ),
            ],
          ),
          GoRoute(
            path: 'products',
            builder: (_, __) => const RetailerProductsScreen(),
            routes: [
              GoRoute(path: 'new', builder: (_, __) => const ProductFormScreen()),
              GoRoute(
                path: ':id/edit',
                builder: (_, s) => ProductFormScreen(productId: s.pathParameters['id']),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

// ───────────────────────── App ─────────────────────────

class SmartKhataApp extends ConsumerWidget {
  const SmartKhataApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1B7F5C));
    return MaterialApp.router(
      title: 'Manhor Sweets Note Book',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      // AppLock wraps everything, so nothing can show before the password is entered.
      builder: (context, child) =>
          AppLock(child: _Gate(child: child ?? const SizedBox.shrink())),
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        textTheme: GoogleFonts.poppinsTextTheme(),
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      ),
    );
  }
}

/// Shows the splash screen until the silent sign-in has finished.
class _Gate extends ConsumerWidget {
  const _Gate({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(signInProvider).when(
          data: (_) => child,
          loading: () => const SplashScreen(),
          error: (e, _) => Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off, size: 56),
                  const SizedBox(height: 12),
                  const Text(
                    'Could not connect.\nCheck the internet and try again.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'If this keeps happening, turn on "Anonymous" sign-in in Firebase '
                    'Console → Authentication → Sign-in method.\n\n$e',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => ref.invalidate(signInProvider),
                    child: const Text('Try again'),
                  ),
                ]),
              ),
            ),
          ),
        );
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.menu_book_rounded,
                size: 72, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text('Manhor Sweets Note Book', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 24),
            const CircularProgressIndicator(),
          ]),
        ),
      );
}

// ───────────────────────── Home ─────────────────────────

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shop = ref.watch(shopProvider).value;
    final subtitle = [
      if (shop != null && shop.address.isNotEmpty) shop.address,
      if (shop != null && shop.phone.isNotEmpty) shop.phone,
    ].join('  •  ');

    return Scaffold(
      appBar: AppBar(title: Text(shop?.name ?? 'Manhor Sweets Note Book')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (subtitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ),
        const SummaryCard(),
        const _Tile(Icons.receipt, 'New Bill', 'Make a bill and invoice for a customer',
            route: '/retailer/bills/new'),
        const _Tile(Icons.receipt_long, 'Bills & Invoices', 'All bills, share invoice PDF',
            route: '/retailer/bills'),
        const _Tile(Icons.menu_book, 'Customers & Khata', 'Balances, repayments, statements',
            route: '/retailer/customers'),
        const _Tile(Icons.calculate, 'Hisab (Totals)',
            'Quantity, sales, money received, Udhar',
            route: '/retailer/hisab'),
        const _Tile(Icons.cookie_outlined, 'Items & Prices',
            'Sweets, price per kg/piece, stock',
            route: '/retailer/products'),
        const _Tile(Icons.badge, 'Workers', 'Salary, advances, money given and received',
            route: '/retailer/workers'),
        const _Tile(Icons.bar_chart, 'Sales Reports', 'Daily and monthly sales',
            route: '/retailer/reports'),
        const _Tile(Icons.settings, 'Shop Settings', 'Name, phone, address',
            route: '/retailer/settings'),
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.title, this.subtitle, {required this.route});
  final IconData icon;
  final String title, subtitle, route;
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(route),
        ),
      );
}
