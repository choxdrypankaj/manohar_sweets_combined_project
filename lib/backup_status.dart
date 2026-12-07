// lib/backup_status.dart
// Read-only "Cloud backup" card for Shop Settings. The backup itself is made by the
// scheduled Cloud Function in /functions; the phone only displays its latest result.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'main.dart' show firestoreProvider;

final backupStatusProvider = StreamProvider<Map<String, dynamic>?>((ref) {
  return ref
      .watch(firestoreProvider)
      .collection('system')
      .doc('backups')
      .snapshots()
      .map((d) => d.data());
});

class BackupStatusCard extends ConsumerWidget {
  const BackupStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(backupStatusProvider);
    final data = st.valueOrNull;

    DateTime? last;
    final ts = data?['lastSuccessAt'];
    if (ts is Timestamp) last = ts.toDate();
    final failed = data?['lastStatus'] == 'failed';
    final warn = data?['integrityOk'] == false;
    final stale = last == null || DateTime.now().difference(last).inHours > 36;

    String title;
    String body;
    IconData icon;
    Color color;
    if (st.isLoading && data == null) {
      title = 'Cloud backup';
      body = 'Checking…';
      icon = Icons.cloud_sync_outlined;
      color = Colors.grey;
    } else if (last == null) {
      title = 'No backup recorded yet';
      body = failed
          ? 'The last backup attempt failed. Check the backup function logs.'
          : 'The first automatic backup runs at 2:00 am. Ask your developer to set up backups if this stays empty.';
      icon = Icons.cloud_off_outlined;
      color = Colors.orange;
    } else {
      final when = DateFormat('d MMM y, h:mm a').format(last);
      title = failed
          ? 'Latest backup failed'
          : stale
              ? 'Backup is out of date'
              : 'Cloud backup is up to date';
      body = 'Last successful backup: $when'
          '${warn ? '\nAccounts check found a mismatch. Please contact your developer.' : ''}';
      icon = (failed || stale || warn) ? Icons.warning_amber_rounded : Icons.cloud_done_outlined;
      color = (failed || stale || warn) ? Colors.orange : Colors.green;
    }

    return Card(
      margin: const EdgeInsets.only(top: 24),
      child: ListTile(
        leading: Icon(icon, color: color, size: 30),
        title: Text(title),
        subtitle: Text(body),
      ),
    );
  }
}
