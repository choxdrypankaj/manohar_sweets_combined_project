// Pure, dependency-free helpers (unit-tested). No Firebase imports here.
import { createHash } from "node:crypto";

export interface LedgerEntry {
  id: string;
  customerId: string;
  type: string; // 'debit' = customer owes more, 'credit' = customer paid / reversal
  amountPaise: number;
}
export interface CustomerRow {
  id: string;
  totalDuePaise: number;
}
export interface Mismatch {
  customerId: string;
  storedPaise: number;
  computedPaise: number;
}
export interface IntegrityReport {
  customers: number;
  entries: number;
  invalidEntries: string[];
  orphanEntries: string[];
  mismatches: Mismatch[];
  ok: boolean;
  ledgerSha256: string;
}

/** Balance owed by each customer, computed only from ledger entries (integer paise). */
export function computeBalances(entries: LedgerEntry[]): Map<string, number> {
  const out = new Map<string, number>();
  for (const e of entries) {
    if (!isValidEntry(e)) continue;
    const delta = e.type === "debit" ? e.amountPaise : -e.amountPaise;
    out.set(e.customerId, (out.get(e.customerId) ?? 0) + delta);
  }
  return out;
}

export function isValidEntry(e: LedgerEntry): boolean {
  return (
    !!e.customerId &&
    (e.type === "debit" || e.type === "credit") &&
    Number.isInteger(e.amountPaise) &&
    e.amountPaise >= 0
  );
}

/** Stable SHA-256 over the ledger so two backups of the same data compare equal. */
export function ledgerChecksum(entries: LedgerEntry[]): string {
  const h = createHash("sha256");
  [...entries]
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .forEach((e) => h.update(`${e.id}|${e.customerId}|${e.type}|${e.amountPaise}\n`));
  return h.digest("hex");
}

export function checkIntegrity(customers: CustomerRow[], entries: LedgerEntry[]): IntegrityReport {
  const computed = computeBalances(entries);
  const known = new Set(customers.map((c) => c.id));
  const invalidEntries = entries.filter((e) => !isValidEntry(e)).map((e) => e.id);
  const orphanEntries = entries.filter((e) => isValidEntry(e) && !known.has(e.customerId)).map((e) => e.id);
  const mismatches: Mismatch[] = [];
  for (const c of customers) {
    const comp = computed.get(c.id) ?? 0;
    if (comp !== c.totalDuePaise) {
      mismatches.push({ customerId: c.id, storedPaise: c.totalDuePaise, computedPaise: comp });
    }
  }
  return {
    customers: customers.length,
    entries: entries.length,
    invalidEntries,
    orphanEntries,
    mismatches,
    ok: invalidEntries.length === 0 && orphanEntries.length === 0 && mismatches.length === 0,
    ledgerSha256: ledgerChecksum(entries),
  };
}

/** Folder name like 2026-11-21T02-00-00Z (sortable, safe for bucket paths). */
export function backupFolderName(d: Date): string {
  return d.toISOString().replace(/\.\d{3}Z$/, "Z").replace(/:/g, "-");
}

/** Backups older than this many days are considered expired (bucket lifecycle does the deleting). */
export function isStale(lastSuccess: Date | null, now: Date, maxHours = 36): boolean {
  if (!lastSuccess) return true;
  return now.getTime() - lastSuccess.getTime() > maxHours * 3600_000;
}

export function shortError(e: unknown): string {
  const m = e instanceof Error ? e.message : String(e);
  return m.length > 500 ? m.slice(0, 500) + "..." : m;
}
