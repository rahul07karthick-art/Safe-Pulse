import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Configure with --dart-define=SAFE_PULSE_EMERGENCY_NUMBER=...
const emergencyServicesNumber = String.fromEnvironment(
  'SAFE_PULSE_EMERGENCY_NUMBER',
  defaultValue: '112',
);

class EmergencyCallButton extends StatelessWidget {
  const EmergencyCallButton({super.key});

  Future<void> _openDialer(BuildContext context) async {
    final dialer = Uri(scheme: 'tel', path: emergencyServicesNumber);
    try {
      if (await canLaunchUrl(dialer)) {
        await launchUrl(dialer);
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Open your phone app and call $emergencyServicesNumber.')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Open your phone app and call $emergencyServicesNumber.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () => _openDialer(context),
    icon: const Icon(Icons.phone_in_talk_outlined),
    label: Text('Call emergency services ($emergencyServicesNumber)'),
  );
}
