import 'package:material_ui/material_ui.dart';
import '../doctor/doctor_demo.dart';

class SharedHomeScreen extends StatelessWidget {
  const SharedHomeScreen({required this.firebaseConfigured, super.key});

  final bool firebaseConfigured;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('SafePulse'), centerTitle: false),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'A shared base for the SafePulse team',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              'Patient and doctor features can be built independently on top of the shared app and backend contract.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            _StatusCard(firebaseConfigured: firebaseConfigured),
            const SizedBox(height: 20),
            Text(
              'Team modules',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            const _ModuleCard(
              icon: Icons.health_and_safety_outlined,
              title: 'Patient app',
              owner: 'Member 1',
              path: 'lib/features/patient/',
            ),
            const SizedBox(height: 10),
            _ModuleCard(
              icon: Icons.medical_services_outlined,
              title: 'Doctor app · local preview',
              owner: 'Member 2',
              path: 'lib/features/doctor/',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DoctorDemo()),
              ),
            ),
            const SizedBox(height: 10),
            const _ModuleCard(
              icon: Icons.notifications_active_outlined,
              title: 'Notifications and integration',
              owner: 'Member 4',
              path: 'lib/core/notifications/ · lib/features/admin/',
            ),
            const SizedBox(height: 20),
            Text(
              'SafePulse supports coordination while official emergency services remain the primary response route.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.firebaseConfigured});

  final bool firebaseConfigured;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              firebaseConfigured
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_off_outlined,
              color: firebaseConfigured
                  ? colorScheme.primary
                  : colorScheme.tertiary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    firebaseConfigured
                        ? 'Firebase configured'
                        : 'Firebase not configured',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    firebaseConfigured
                        ? 'The shared app can use the configured Firebase services.'
                        : 'The app shell is ready. Follow the README to connect a Firebase project or local emulators.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.icon,
    required this.title,
    required this.owner,
    required this.path,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String owner;
  final String path;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 3),
                    Text(
                      '$owner - $path',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}