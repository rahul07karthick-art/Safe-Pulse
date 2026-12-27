import 'package:material_ui/material_ui.dart';
import '../../core/notifications/emergency_dialer.dart';

class SharedHomeScreen extends StatelessWidget {
  const SharedHomeScreen({
    required this.firebaseConfigured,
    this.showDemoNotificationTools = false,
    this.simulateNotification,
    super.key,
  });

  final bool firebaseConfigured;
  final bool showDemoNotificationTools;
  final Future<void> Function({required String type, required String emergencyId, String? status})?
      simulateNotification;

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
            const SizedBox(height: 16),
            Text(
              'Emergency dialer shortcuts',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              'These buttons only open the dialer. They never place a call automatically.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              children: [
                OutlinedButton.icon(
                  onPressed: () => EmergencyDialer.openDialer('112'),
                  icon: const Icon(Icons.phone_outlined),
                  label: const Text('Open 112 dialer'),
                ),
                OutlinedButton.icon(
                  onPressed: () => EmergencyDialer.openDialer('108'),
                  icon: const Icon(Icons.phone_outlined),
                  label: const Text('Open 108 dialer'),
                ),
              ],
            ),
            if (showDemoNotificationTools && simulateNotification != null) ...[
              const SizedBox(height: 20),
              _NotificationDemoPanel(onSimulate: simulateNotification!),
            ],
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
            const _ModuleCard(
              icon: Icons.medical_services_outlined,
              title: 'Doctor app',
              owner: 'Member 2',
              path: 'lib/features/doctor/',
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

class _NotificationDemoPanel extends StatefulWidget {
  const _NotificationDemoPanel({required this.onSimulate});

  final Future<void> Function({required String type, required String emergencyId, String? status}) onSimulate;

  @override
  State<_NotificationDemoPanel> createState() => _NotificationDemoPanelState();
}

class _NotificationDemoPanelState extends State<_NotificationDemoPanel> {
  final _emergencyId = TextEditingController();
  String _status = 'ACCEPTED';

  @override
  void dispose() {
    _emergencyId.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Notification test adapter (emulator only)', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text('Enter an opaque seeded emergency ID. Taps still recheck the signed-in role and backend state.'),
        const SizedBox(height: 8),
        TextField(
          controller: _emergencyId,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Opaque emergency ID'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _status,
          decoration: const InputDecoration(labelText: 'Patient update status'),
          items: const [
            DropdownMenuItem(value: 'ACCEPTED', child: Text('Accepted')),
            DropdownMenuItem(value: 'EN_ROUTE', child: Text('Travelling')),
            DropdownMenuItem(value: 'ARRIVED', child: Text('Arrived')),
            DropdownMenuItem(value: 'COMPLETED', child: Text('Completed')),
          ],
          onChanged: (value) {
            if (value != null) {
              setState(() => _status = value);
            }
          },
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton(
            onPressed: () => widget.onSimulate(type: 'invitation', emergencyId: _emergencyId.text.trim()),
            child: const Text('Simulate invitation'),
          ),
          OutlinedButton(
            onPressed: () => widget.onSimulate(type: 'patient_update', emergencyId: _emergencyId.text.trim(), status: _status),
            child: const Text('Simulate patient update'),
          ),
        ]),
      ]),
    ),
  );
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
  });

  final IconData icon;
  final String title;
  final String owner;
  final String path;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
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
                    '$owner · $path',
                    style: Theme.of(context).textTheme.bodySmall,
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
