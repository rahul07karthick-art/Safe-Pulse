import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';

import 'doctor_controller.dart';
import 'doctor_dashboard.dart';
import 'doctor_models.dart';
import 'doctor_services.dart';

/// Synthetic, local-only walkthrough. No Firebase or device location is used.
class DoctorDemo extends StatefulWidget {
  const DoctorDemo({super.key});

  @override
  State<DoctorDemo> createState() => _DoctorDemoState();
}

class _DoctorDemoState extends State<DoctorDemo> {
  late final controller = DoctorController(
    service: DemoDoctorService(),
    location: DemoDoctorLocation(),
  );
  DoctorVerification _verification = DoctorVerification.verified;
  DoctorProfile? _draft;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Column(
          children: [
            const Material(
              color: Color(0xFFFFE7A8),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Local simulation · No live emergency data'),
                ),
              ),
            ),
            Expanded(
              child: DoctorDashboard(
                key: ValueKey(_verification),
                controller: controller,
                preview: true,
                verification: _verification,
                initialProfile: _draft,
                onProfileDraft: (profile) async {
                  setState(() => _draft = profile);
                },
              ),
            ),
          ],
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Material(
            type: MaterialType.transparency,
            child: PopupMenuButton<DoctorVerification>(
              tooltip: 'Choose simulated verification state',
              onSelected: (value) => setState(() => _verification = value),
              itemBuilder: (context) => [
                for (final value in DoctorVerification.values)
                  PopupMenuItem(
                    value: value,
                    child: Text('Preview ${value.name}'),
                  ),
              ],
              child: const CircleAvatar(
                backgroundColor: Color(0xFFB2EBF2),
                child: Icon(Icons.person_search),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class DemoDoctorLocation implements DoctorLocationService {
  static const point = GeoPointInput(latitude: 12.9716, longitude: 77.5946);
  @override
  Future<void> requestPermission() async {}
  @override
  Future<GeoPointInput> current() async => point;
  @override
  Stream<GeoPointInput> watch() => const Stream.empty();
}

class DemoDoctorService implements DoctorService {
  bool _available = false;
  bool _accepted = false;
  bool _declined = false;
  String _status = 'ACCEPTED';
  late DateTime _expiry;

  @override
  Future<void> availability(bool available) async {
    _available = available;
    if (available) _expiry = DateTime.now().add(const Duration(minutes: 2));
  }

  @override
  Future<void> publishLocation(GeoPointInput location) async {}

  @override
  Future<List<DoctorInvitation>> invitations() async => [
    if (_available && !_accepted && !_declined)
      DoctorInvitation(
        id: 'demo-1',
        category: 'BREATHING',
        distanceM: 850,
        expiresAt: _expiry,
      ),
  ];

  @override
  Future<void> accept(String id) async {
    if (!_available ||
        _declined ||
        _accepted ||
        DateTime.now().isAfter(_expiry)) {
      throw const DoctorFailure('Invitation is no longer available.');
    }
    _accepted = true;
    _status = 'ACCEPTED';
  }

  @override
  Future<void> decline(String id) async {
    _declined = true;
  }

  @override
  Future<DoctorCase> emergency(String id) async => DoctorCase(
    id: id,
    status: _status,
    location: const GeoPointInput(latitude: 12.975, longitude: 77.598),
    landmark: 'Simulated community centre',
  );

  @override
  Future<void> advance(String id, String status) async {
    _status = status;
    if (status == 'COMPLETED') {
      _accepted = false;
      _declined = false;
      _available = false;
    }
  }
}
