# Firebase setup (console checklist)

This covers task **T2.1**. You do all of it by hand in the Firebase console, with no `firebase` or `flutterfire` CLI. It takes about 10 minutes.

When you finish you will have two files, both saved **outside the repo**:

| File | Used by | Where it goes later |
|------|---------|---------------------|
| `google-services.json` | The Flutter app (Android Gradle plugin) | Copied to `app/android/app/` in T4.2 (git-ignored) |
| Service-account key JSON | `RingFn` / `AckFn` Lambdas, to call the FCM HTTP v1 API | Pasted into SSM `/silent-ring/fcm-service-account` in T2.3 |

Both are secrets for this project. Never commit them, email them or paste them into chat.

---

## 0. Before you start

- [ ] Sign in with a Google account you control long term. A personal Gmail is fine. The project belongs to this account.
- [ ] Create a folder for secrets outside the repo, for example `C:\Users\Anshi D\secrets\silent-ring\`.

## 1. Create the project

1. Open <https://console.firebase.google.com> and click **Create a project** (or **Add project**).
2. **Project name:** `silent-ring`.
   - Firebase shows the **Project ID** under the name. If `silent-ring` is taken, it adds a suffix such as `silent-ring-3f2a1`. You can't change the ID later.
   - [ ] Write down the Project ID: `______________________`
3. Accept the terms and click **Continue**.
4. **Gemini in Firebase / AI assistance:** turn it off (not needed) and click **Continue**.
5. **Google Analytics:** turn it **off**. The app doesn't use it, and leaving it off keeps the setup smaller. Click **Create project**.
6. Wait for "Your new project is ready", then click **Continue**.

**Check:** the plan badge at the bottom of the left sidebar says **Spark** (no cost). **Don't upgrade to Blaze.** This project only needs FCM, which is free on Spark.

## 2. Confirm the FCM HTTP v1 API is enabled

1. Click the **gear icon** next to *Project Overview* → **Project settings** → the **Cloud Messaging** tab.
2. Under **Firebase Cloud Messaging API (V1)**, the status should be **Enabled**.
   - If it says *Disabled*, click the **⋮** menu → **Manage API in Google Cloud Console** → **Enable**, then reload the Firebase page.
3. Ignore the **Cloud Messaging API (Legacy)** section. It's deprecated and the backend doesn't use it. Leave it disabled.
4. Leave **Web Push certificates** and **Apple app configuration** alone. They aren't needed.

## 3. Register the Android app

1. Go to **Project Overview** and click the **Android** icon (or **Add app → Android**).
2. Fill in the form exactly:

   | Field | Value |
   |-------|-------|
   | Android package name | `com.silentring.app` |
   | App nickname | `Silent Ring Android` |
   | Debug signing certificate SHA-1 | *leave blank* (FCM doesn't need it) |

   The package name must match exactly, all lowercase. A mismatch makes the Gradle build fail with *"No matching client found for package name"*. You can't edit it later; you'd have to delete the app and register it again.
3. Click **Register app**.
4. **Download `google-services.json`** and save it to your secrets folder.
5. On the *Add Firebase SDK* and *Next steps* screens, click **Next** and then **Continue to console**. **Don't follow the Gradle snippets shown there.** That wiring is done in the repo in T4.2.

**Check:** open `google-services.json` in a text editor and confirm:
- `"project_id"` is the Project ID you wrote down
- `"package_name": "com.silentring.app"`

If you lose the file, download it again from **Project settings → General → Your apps → Silent Ring Android → google-services.json**.

## 4. Generate the service-account key (for the Lambdas)

1. **Project settings** → the **Service accounts** tab.
2. **Firebase Admin SDK** is selected, and the account shown looks like `firebase-adminsdk-xxxxx@<project-id>.iam.gserviceaccount.com`. Ignore the code snippet; the backend doesn't use the Admin SDK.
3. Click **Generate new private key** → **Generate key**. The browser downloads a file named like `<project-id>-firebase-adminsdk-xxxxx-<hash>.json`.
4. Move it to your secrets folder and rename it **`fcm-service-account.json`**. The `.gitignore` pattern `*service-account*.json` catches that name if it ever ends up in the repo.

**Check:** the file is about 2.3 KB and contains:
- `"type": "service_account"`
- `"project_id"`: your Project ID. The backend reads the project ID from here, so it doesn't need a separate setting.
- `"private_key": "-----BEGIN PRIVATE KEY-----\n..."`
- `"client_email": "firebase-adminsdk-...@<project-id>.iam.gserviceaccount.com"`

Google keeps only the public half. If you lose this file, you have to generate a new key, because the old one can't be downloaded again.

**If "Generate new private key" fails** with *"Key creation is not allowed on this service account"*, your Google account belongs to an organization (for example Workspace) that enforces the `iam.disableServiceAccountKeyCreation` policy. Either use a personal Gmail account for the project or ask the org admin to exempt it. Personal accounts aren't affected.

## 5. Things not to do

- Don't upgrade to the **Blaze** plan.
- Don't enable **Firestore, Realtime Database, Cloud Functions, Hosting, Authentication or Analytics**. The backend lives entirely in AWS.
- Don't run `firebase init`, `flutterfire configure`, or generate `firebase_options.dart`.
- Don't add an iOS or Web app.

## 6. Done — T2.1 checklist

- [ ] The project exists on the **Spark** plan, and the Project ID is written down.
- [ ] **Firebase Cloud Messaging API (V1)** shows **Enabled**.
- [ ] The Android app `com.silentring.app` is registered.
- [ ] `google-services.json` is saved outside the repo, with the package name checked.
- [ ] `fcm-service-account.json` is saved outside the repo, with its contents checked.

Next steps:
- **T2.3:** paste the full contents of `fcm-service-account.json` as the value of SecureString `/silent-ring/fcm-service-account` (see `docs/aws-setup.md`). After that you can delete the local copy or move it to a password manager. SSM is the source of truth.
- **T4.2:** copy `google-services.json` to `app/android/app/google-services.json`.

---

## Rotating the service-account key

Rotate it if the key leaks, or as routine hygiene.

1. Generate a new key (step 4).
2. Update the SSM parameter `/silent-ring/fcm-service-account` with the new JSON (**Edit** → paste → **Save changes**).
3. Make the Lambdas reload it. They cache the key per container, so either publish any small config change to `RingFn` and `AckFn` (for example, edit an environment variable) or wait for their containers to recycle.
4. Ring the doorbell, or run the smoke test, and confirm a push arrives.
5. Delete the old key: Firebase **Service accounts** tab → **Manage service account permissions** (this opens Google Cloud IAM) → click the `firebase-adminsdk-…` account → **Keys** tab → delete the old key ID. The key ID is the `private_key_id` value in the old JSON.

`google-services.json` doesn't need rotating. It identifies the app; it doesn't grant admin access.
