# Cloud backup and recovery: Manhor Sweets Note Book

Two separate systems protect your data:

| | What it is | Protects against |
|---|---|---|
| **Live sync** | Firestore itself; the app always reads and writes it | Using the app on a new phone |
| **Independent backup** | A copy of the whole database exported every night to a **private** bucket | Accidental deletion, bad edits, a corrupted database |

Every night at **2:00 am (India time)** a Cloud Function:
1. Checks the ledger: each customer's stored balance must equal the sum of their ledger entries (debits minus credits).
2. Exports the whole Firestore database to `gs://<project>-khata-backups/firestore/<date>/`.
3. Confirms the export files really exist in the bucket and saves a `summary.json` (customer count, entry count, ledger SHA-256).
4. Writes the result to `system/backups` and `system/backups/runs/<date>` so the app can show "Last backup" in **Shop Settings**. Failures are logged as errors.

## Billing (read first)
Scheduled functions, Cloud Scheduler and a Cloud Storage bucket require the **Blaze (pay-as-you-go)** plan, which needs a billing card. For one shop the usage is tiny and usually costs very little, but it is not guaranteed to be zero. **Set a budget alert** (Google Cloud Console > Billing > Budgets & alerts, e.g. Rs. 200) before you start.

## One-time setup (everything in the browser using Cloud Shell)
Replace `YOUR_PROJECT_ID` with your Firebase project ID (Firebase Console > Project settings).

1. **Upgrade to Blaze:** Firebase Console > bottom-left "Spark" > Upgrade.
2. Open **https://console.cloud.google.com**, choose your project, click the **Cloud Shell** icon (top right, `>_`).
3. Get the code into Cloud Shell: `git clone <your GitHub repo URL> app && cd app`
4. Set the project and enable the services:
   ```
   gcloud config set project YOUR_PROJECT_ID
   gcloud services enable cloudfunctions.googleapis.com cloudscheduler.googleapis.com run.googleapis.com eventarc.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com firestore.googleapis.com
   ```
5. Create the **private** backup bucket (same region as Firestore; Mumbai shown) and block public access:
   ```
   gcloud storage buckets create gs://YOUR_PROJECT_ID-khata-backups --location=asia-south1 --uniform-bucket-level-access --public-access-prevention
   ```
6. Let the function's service account export Firestore and write to that bucket. Find your project number (`gcloud projects describe YOUR_PROJECT_ID --format="value(projectNumber)"`), then:
   ```
   SA=YOUR_PROJECT_NUMBER-compute@developer.gserviceaccount.com
   gcloud projects add-iam-policy-binding YOUR_PROJECT_ID --member=serviceAccount:$SA --role=roles/datastore.importExportAdmin
   gcloud storage buckets add-iam-policy-binding gs://YOUR_PROJECT_ID-khata-backups --member=serviceAccount:$SA --role=roles/storage.objectAdmin
   ```
   (If your function runs as a different service account, shown in the Cloud Functions details page, use that one.)
7. **Keep backups for 90 days** then delete older ones automatically:
   ```
   echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":90}}]}' > lifecycle.json
   gcloud storage buckets update gs://YOUR_PROJECT_ID-khata-backups --lifecycle-file=lifecycle.json
   ```
8. Install the Firebase CLI and deploy the rules and the function:
   ```
   npm install -g firebase-tools
   firebase login --no-localhost
   firebase use YOUR_PROJECT_ID
   firebase deploy --only firestore:rules,functions
   ```
9. **Run it once now** to test (Cloud Scheduler > the `firebase-schedule-dailyBackup-...` job > "Force run"), or wait for 2:00 am. Then check:
   - Bucket `YOUR_PROJECT_ID-khata-backups` contains `firestore/<date>/...` and `summary.json`.
   - In the app, **Shop Settings** shows "Cloud backup is up to date".

If the region of your Firestore is not `asia-south1`, change `REGION` in `functions/src/index.ts` and the bucket location to match.

## Get an alert when a backup fails
Google Cloud Console > Logging > Logs Explorer, query `severity=ERROR AND textPayload:"BACKUP FAILED" OR jsonPayload.message:"BACKUP FAILED"` > **Create alert** > add your email. The app also shows "Latest backup failed" or "Backup is out of date" (older than 36 hours).

## Restore procedure
**Always restore into a new database first, check it, and only then decide what to do.** Restoring over the live database can overwrite newer entries.
1. Choose the backup folder: `gcloud storage ls gs://YOUR_PROJECT_ID-khata-backups/firestore/`
2. Read its `summary.json` (counts and checksum): `gcloud storage cat gs://.../firestore/<date>/summary.json`
3. Create a scratch database and import into it:
   ```
   gcloud firestore databases create --database=restore-check --location=asia-south1
   gcloud firestore import gs://YOUR_PROJECT_ID-khata-backups/firestore/<date>/ --database=restore-check
   ```
4. In the Firebase Console open `restore-check` and compare customers, entries and balances with `summary.json`.
5. Only if you must bring data back into the live database: `gcloud firestore import gs://.../firestore/<date>/` (documents with the same ID are overwritten; documents created after the backup stay). Take a fresh export first so this is reversible.
6. Delete the scratch database when done: `gcloud firestore databases delete --database=restore-check`

## Changing phones
Install the app on the new phone. The data is in Firestore, so everything appears automatically; no restore is needed. (The app lock password is built into the app.)

## Not included, and why
The app has no logins and a single shop, so there is no per-user access, dispute workflow or admin panel. Anyone holding the APK can read and write the shop's data (see README). The backup is the safety net for mistakes; it does not stop a person with the APK from changing data.

## Tests
`cd functions && npm install && npm test` runs the ledger-integrity and backup-naming unit tests (8 pass). The Cloud Function itself and the Firestore rules need a real Firebase project to test: run steps 8 and 9 above. They have not been run against a live project.
