# Patient onboarding

New accounts use Firebase email/password registration. The client does not assign a patient or doctor role or collect optional patient details before access is provisioned. After registration, `AuthGate` waits for a server-managed role record and blocks access while the role is missing. Any future profile onboarding must use an agreed backend contract and follow the data access and retention rules in `docs/api/contracts.md` and `firestore.rules`.
