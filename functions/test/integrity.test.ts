import test from "node:test";
import assert from "node:assert/strict";
import { computeBalances, checkIntegrity, ledgerChecksum, backupFolderName, isStale, LedgerEntry } from "../src/integrity";

const e = (id: string, customerId: string, type: string, amountPaise: number): LedgerEntry => ({ id, customerId, type, amountPaise });

test("ledger example: 1000 given, 400 received leaves 600", () => {
  const b = computeBalances([e("1", "A", "debit", 100000), e("2", "A", "credit", 40000)]);
  assert.equal(b.get("A"), 60000);
});

test("integrity ok when stored balances match the ledger", () => {
  const r = checkIntegrity([{ id: "A", totalDuePaise: 60000 }], [e("1", "A", "debit", 100000), e("2", "A", "credit", 40000)]);
  assert.equal(r.ok, true);
});

test("detects a tampered stored balance", () => {
  const r = checkIntegrity([{ id: "A", totalDuePaise: 1 }], [e("1", "A", "debit", 100)]);
  assert.equal(r.ok, false);
  assert.deepEqual(r.mismatches, [{ customerId: "A", storedPaise: 1, computedPaise: 100 }]);
});

test("detects orphan and invalid entries", () => {
  const r = checkIntegrity([{ id: "A", totalDuePaise: 0 }], [e("1", "ZZ", "debit", 5), e("2", "A", "debit", 1.5), e("3", "A", "weird", 5)]);
  assert.deepEqual(r.orphanEntries, ["1"]);
  assert.deepEqual(r.invalidEntries.sort(), ["2", "3"]);
  assert.equal(r.ok, false);
});

test("customer with no entries must have zero balance", () => {
  assert.equal(checkIntegrity([{ id: "A", totalDuePaise: 0 }], []).ok, true);
  assert.equal(checkIntegrity([{ id: "A", totalDuePaise: 5 }], []).ok, false);
});

test("checksum is order independent and changes with data", () => {
  const a = [e("1", "A", "debit", 5), e("2", "A", "credit", 2)];
  assert.equal(ledgerChecksum(a), ledgerChecksum([...a].reverse()));
  assert.notEqual(ledgerChecksum(a), ledgerChecksum([e("1", "A", "debit", 6), a[1]]));
});

test("folder name is sortable and bucket safe", () => {
  assert.equal(backupFolderName(new Date("2026-11-21T02:00:00.123Z")), "2026-11-21T02-00-00Z");
});

test("stale detection", () => {
  const now = new Date("2026-11-21T12:00:00Z");
  assert.equal(isStale(null, now), true);
  assert.equal(isStale(new Date("2026-11-21T02:00:00Z"), now), false);
  assert.equal(isStale(new Date("2026-11-19T02:00:00Z"), now), true);
});
