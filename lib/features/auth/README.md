# Authentication module

`SignInScreen` supports Firebase email/password sign-in and registration with inline validation and readable Firebase errors. Registration creates only a Firebase Auth account. `AuthGate` waits for the signed-in UID's server-managed `users/{uid}.role` document before routing; this client never assigns roles. Doctor access additionally requires `doctors/{uid}.verificationStatus == VERIFIED`. Unknown or missing roles remain blocked and show account provisioning guidance.

`LogoutButton` clears the UID-scoped pending SOS record before signing out. Keep any new onboarding fields minimal and coordinate profile fields with the backend owner before adding writes.
