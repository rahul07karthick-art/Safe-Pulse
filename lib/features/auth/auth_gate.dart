import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../patient/patient_home_screen.dart';
import '../patient/pending_emergency_request_store.dart';
import 'auth_providers.dart';
import 'logout_button.dart';
import 'sign_in_screen.dart';

class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(authStateProvider, (previous, next) {
      final authData = next.asData;
      if (authData == null || authData.value != null) return;

      final uid = previous?.asData?.value?.uid;
      if (uid != null) {
        unawaited(
          ref
              .read(pendingEmergencyRequestStoreProvider)
              .clear(uid)
              .catchError((Object _) {}),
        );
      }
    });
    final authState = ref.watch(authStateProvider);
    return authState.when(
      loading: () => const _LoadingScreen(message: 'Checking sign-in…'),
      error: (_, _) => _RetryScreen(
        title: 'Sign-in status unavailable',
        message:
            'Could not check your account. Check your connection and retry.',
        onRetry: () => ref.invalidate(authStateProvider),
      ),
      data: (user) =>
          user == null ? const SignInScreen() : _RoleGate(user: user),
    );
  }
}

class _RoleGate extends ConsumerWidget {
  const _RoleGate({required this.user});

  final User user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountState = ref.watch(serverAccountProvider(user.uid));
    return accountState.when(
      loading: () => const _LoadingScreen(message: 'Checking account access…'),
      error: (_, _) => _RetryScreen(
        title: 'Account access unavailable',
        message: 'Could not verify your server-assigned role. Check your connection and retry.',
        onRetry: () => ref.invalidate(serverAccountProvider(user.uid)),
        showLogout: true,
      ),
      data: (account) {
        if (account?.role == 'patient') return const PatientHomeScreen();
        if (account?.role == 'doctor') {
          if (account?.verificationStatus == 'VERIFIED') {
            return const _DoctorAccessPlaceholder();
          }
          return _DoctorVerificationScreen(
            uid: user.uid,
            verificationStatus: account?.verificationStatus,
          );
        }
        if (account?.role == 'admin') {
          return const _AccountNoticeScreen(
            title: 'Admin access is not available here',
            message: 'This app does not include an admin interface.',
          );
        }
        return _RoleProvisioningScreen(uid: user.uid);
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Semantics(
          liveRegion: true,
          label: message,
          child: CircularProgressIndicator(color: colors.primary),
        ),
      ),
    );
  }
}

class _RetryScreen extends StatelessWidget {
  const _RetryScreen({
    required this.title,
    required this.message,
    required this.onRetry,
    this.showLogout = false,
  });

  final String title;
  final String message;
  final VoidCallback onRetry;
  final bool showLogout;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SafePulse'),
        actions: [if (showLogout) const LogoutButton()],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off_outlined, color: colors.error, size: 40),
                const SizedBox(height: 14),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoleProvisioningScreen extends ConsumerWidget {
  const _RoleProvisioningScreen({required this.uid});

  final String uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _AccountNoticeScreen(
    title: 'Account access is pending',
    message: 'Your Firebase account is signed in, but SafePulse has not assigned an account role. Contact the project administrator. No patient or doctor role was assigned by this app.',
    showLogout: true,
    onRetry: () => ref.invalidate(serverAccountProvider(uid)),
  );
}

class _DoctorVerificationScreen extends ConsumerWidget {
  const _DoctorVerificationScreen({required this.uid, this.verificationStatus});

  final String uid;
  final String? verificationStatus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rejected = verificationStatus == 'REJECTED';
    return _AccountNoticeScreen(
      title: rejected
          ? 'Doctor account not approved'
          : 'Doctor verification pending',
      message: rejected
          ? 'This doctor account is not verified. Contact the project administrator for help.'
          : 'Doctor access is available after the backend marks the account VERIFIED.',
      showLogout: true,
      onRetry: rejected
          ? null
          : () => ref.invalidate(serverAccountProvider(uid)),
    );
  }
}

class _DoctorAccessPlaceholder extends StatelessWidget {
  const _DoctorAccessPlaceholder();

  @override
  Widget build(BuildContext context) => const _AccountNoticeScreen(
    title: 'Doctor access verified',
    message: 'Your server-managed role and verification are valid. The doctor interface is being built in its own module.',
    showLogout: true,
  );
}

class _AccountNoticeScreen extends StatelessWidget {
  const _AccountNoticeScreen({
    required this.title,
    required this.message,
    this.showLogout = false,
    this.onRetry,
  });

  final String title;
  final String message;
  final bool showLogout;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SafePulse'),
        actions: [if (showLogout) const LogoutButton()],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.health_and_safety_outlined,
                  color: colors.primary,
                  size: 48,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                if (onRetry != null) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Check access again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
