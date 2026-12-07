// Independent daily backup of the Manhor Sweets Note Book Firestore database.
// Live sync (Firestore itself) and backups (this) are two different systems.
import * as admin from "firebase-admin";
import { v1 } from "@google-cloud/firestore";
import { Storage } from "@google-cloud/storage";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { logger } from "firebase-functions/v2";
import { checkIntegrity, backupFolderName, shortError, CustomerRow, LedgerEntry } from "./integrity";

admin.initializeApp();
const db = admin.firestore();
const SHOP_ID = "SHOP_001";
const REGION = "asia-south1"; // Mumbai. Must match your Firestore/bucket location.

function bucketName(): string {
  const project = process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || "";
  return process.env.BACKUP_BUCKET || `${project}-khata-backups`;
}

async function loadLedger(): Promise<{ customers: CustomerRow[]; entries: LedgerEntry[] }> {
  const shop = db.collection("shops").doc(SHOP_ID);
  const [cs, es] = await Promise.all([shop.collection("customers").get(), shop.collection("khataEntries").get()]);
  const customers = cs.docs.map((d) => ({ id: d.id, totalDuePaise: Math.trunc(Number(d.get("totalDue") ?? 0)) }));
  const entries = es.docs.map((d) => ({
    id: d.id,
    customerId: String(d.get("customerId") ?? ""),
    type: String(d.get("type") ?? ""),
    amountPaise: Number(d.get("amountPaise") ?? 0),
  }));
  return { customers, entries };
}

export const dailyBackup = onSchedule(
  { schedule: "0 2 * * *", timeZone: "Asia/Kolkata", region: REGION, timeoutSeconds: 540, memory: "512MiB", retryCount: 1 },
  async () => {
    const started = new Date();
    const folder = backupFolderName(started);
    const bucket = bucketName();
    const project = process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || "";
    const prefix = `gs://${bucket}/firestore/${folder}`;
    const runRef = db.collection("system").doc("backups").collection("runs").doc(folder);
    const summaryRef = db.collection("system").doc("backups");
    await runRef.set({ status: "started", startedAt: started, path: prefix });

    try {
      // 1) Integrity check of the live ledger (stored balances must equal ledger sums).
      const { customers, entries } = await loadLedger();
      const report = checkIntegrity(customers, entries);
      if (!report.ok) logger.error("Ledger integrity problem", { mismatches: report.mismatches.slice(0, 20), invalid: report.invalidEntries.length, orphan: report.orphanEntries.length });

      // 2) Full Firestore export to a private bucket.
      const client = new v1.FirestoreAdminClient();
      const [op] = await client.exportDocuments({
        name: client.databasePath(project, "(default)"),
        outputUriPrefix: prefix,
        collectionIds: [],
      });
      await op.promise();

      // 3) Verify the export really landed in the bucket.
      const storage = new Storage();
      const [files] = await storage.bucket(bucket).getFiles({ prefix: `firestore/${folder}/` });
      const meta = files.find((f) => f.name.endsWith(".overall_export_metadata"));
      if (!meta) throw new Error("Export finished but metadata file is missing in the bucket.");
      const totalBytes = files.reduce((s, f) => s + Number(f.metadata.size ?? 0), 0);

      // 4) Small readable summary stored beside the export (counts + checksum for later comparison).
      const summary = { createdAt: started.toISOString(), project, customers: report.customers, entries: report.entries, ledgerSha256: report.ledgerSha256, integrityOk: report.ok, mismatches: report.mismatches.length, files: files.length, totalBytes };
      await storage.bucket(bucket).file(`firestore/${folder}/summary.json`).save(JSON.stringify(summary, null, 2), { contentType: "application/json" });

      const status = report.ok ? "success" : "success_with_warnings";
      const finished = new Date();
      await runRef.set({ status, startedAt: started, finishedAt: finished, path: prefix, ...summary }, { merge: true });
      await summaryRef.set({ lastStatus: status, lastRunAt: finished, lastSuccessAt: finished, lastPath: prefix, integrityOk: report.ok, customers: report.customers, entries: report.entries }, { merge: true });
      logger.info("Backup complete", summary);
    } catch (e) {
      const msg = shortError(e);
      logger.error("BACKUP FAILED", { error: msg }); // hook a Cloud Monitoring alert to this (see docs)
      await runRef.set({ status: "failed", startedAt: started, finishedAt: new Date(), path: prefix, error: msg }, { merge: true });
      await summaryRef.set({ lastStatus: "failed", lastRunAt: new Date(), lastError: msg }, { merge: true });
      throw e;
    }
  }
);
