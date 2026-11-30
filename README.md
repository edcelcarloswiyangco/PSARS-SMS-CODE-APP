# PSARS SMS Gateway App (`PSARS-SMS-CODE-APP`)

Dedicated Android companion app for sending **PSARS Website Forgot Password SMS OTPs** using your own Philippine SIM (such as **DITO Unli All-Net Text**) — with **zero paid SMS API required**.

> **Install this APK ONLY on your own gateway Android phone** (not on residents' phones).

---

## Setup Checklist

### 1. Backend (`BACKEND-PSARS`)
1. Run the migration to create the `sms_outbox` table:
   ```bash
   php artisan migrate
   ```
2. Add these lines to `BACKEND-PSARS/.env` (and on `psar.site`):
   ```env
   SMS_DRIVER=android_gateway
   SMS_GATEWAY_SECRET=put-a-long-random-secret-key-here
   ```
3. Make sure the admin account has a valid PH mobile number saved in `admins.contact_number` (e.g., `09912345678`).

### 2. Build & Install the Android APK
```bash
flutter pub get
flutter build apk --release
```
Install `build/app/outputs/flutter-apk/app-release.apk` on your Android phone holding the **DITO SIM** (with active **Unli All-Net Text** promo).

### 3. Configure on Your DITO Phone
1. Open **PSARS SMS Gateway** → tap **Grant Permissions**.
   - **Android 13/14/15 Sideload Tip:** If Android blocks SMS permission as a *"Restricted setting"*, tap **Open App Info** → tap `⋮` (top-right) → **Allow restricted settings** → enable **SMS** and **Phone**.
2. Tap **Battery Mode** and allow **Unrestricted** background usage so Android doesn't pause polling when the screen turns off.
3. Under **Select Sender SIM Card**, choose your **DITO SIM**.
4. Enter your Server URL (`https://psar.site/api`) and the exact `SMS_GATEWAY_SECRET` from `.env`, then tap **Test Ping**.
5. Tap **Start SMS Gateway**.
6. Test it using the website `/admin/forgot-password` → **SMS Code (PH)** tab!
