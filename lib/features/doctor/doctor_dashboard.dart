import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../navigation/doctor_navigation.dart';
import 'doctor_controller.dart';
import 'doctor_models.dart';

/// Mount from the shared role router with the current verification state.
class DoctorDashboard extends StatefulWidget {
  const DoctorDashboard({
    required this.controller,
    required this.verification,
    this.activeEmergencyId,
    this.onSignOut,
    this.onProfileDraft,
    this.initialProfile,
    this.preview = false,
    super.key,
  });

  final DoctorController controller;
  final DoctorVerification verification;
  final String? activeEmergencyId;
  final Future<void> Function()? onSignOut;
  final Future<void> Function(DoctorProfile)? onProfileDraft;
  final DoctorProfile? initialProfile;
  final bool preview;

  @override
  State<DoctorDashboard> createState() => _DoctorDashboardState();
}

class _DoctorDashboardState extends State<DoctorDashboard>
    with WidgetsBindingObserver {
  bool get verified => widget.verification == DoctorVerification.verified;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (verified) {
      widget.controller.start(activeEmergencyId: widget.activeEmergencyId);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!verified) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(widget.controller.suspend());
    } else if (state == AppLifecycleState.resumed) {
      widget.controller.start(activeEmergencyId: widget.controller.activeId);
    }
  }

  Future<void> _signOut() async {
    await widget.controller.endSession();
    if (mounted) await widget.onSignOut?.call();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.controller.endSession());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Doctor dashboard'),
            actions: [
              if (widget.onSignOut != null)
                IconButton(
                  onPressed: _signOut,
                  tooltip: 'Sign out',
                  icon: const Icon(Icons.logout),
                ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Responder workspace',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text('Verification: ${widget.verification.name.toUpperCase()}'),
                if (!verified) ...[
                  const SizedBox(height: 16),
                  Text(
                    widget.verification == DoctorVerification.rejected
                        ? 'Your application was rejected. Contact the review team for guidance.'
                        : 'Your application is awaiting review. Invitations are unavailable until verification.',
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DoctorProfileScreen(
                          onSave: widget.onProfileDraft,
                          initialProfile: widget.initialProfile,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.edit_document),
                    label: const Text('Doctor application details'),
                  ),
                ] else ...[
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Available for invitations'),
                    subtitle: const Text(
                      'Location permission is requested when enabled.',
                    ),
                    value: c.available,
                    onChanged: c.busy || c.activeId != null
                        ? null
                        : c.setAvailable,
                  ),
                  if (c.busy) const LinearProgressIndicator(),
                  if (c.error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        c.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (c.activeId != null)
                    _ActiveCase(controller: c, preview: widget.preview)
                  else ...[
                    Text(
                      'Nearby invitations',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (c.invitations.isNotEmpty)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          '${c.invitations.length} active invitation(s)',
                        ),
                      ),
                    const SizedBox(height: 8),
                    if (c.invitations.isEmpty)
                      Text(
                        c.available
                            ? 'No current invitations.'
                            : 'Become available to see invitations.',
                      ),
                    for (final invitation in c.invitations)
                      _InvitationCard(invitation: invitation, controller: c),
                  ],
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : c.refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh status'),
                  ),
                ],
                const SizedBox(height: 24),
                const Text(
                  'SafePulse is a coordination prototype. Official emergency services remain the primary response route.',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _InvitationCard extends StatelessWidget {
  const _InvitationCard({required this.invitation, required this.controller});
  final DoctorInvitation invitation;
  final DoctorController controller;

  @override
  Widget build(BuildContext context) {
    final expired = !invitation.expiresAt.isAfter(DateTime.now());
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              invitation.category.replaceAll('_', ' '),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              'Approx. ${(invitation.distanceM / 1000).toStringAsFixed(1)} km away',
            ),
            Text(
              'Expires at ${TimeOfDay.fromDateTime(invitation.expiresAt.toLocal()).format(context)}',
            ),
            if (invitation.etaSeconds != null)
              Text(
                'Estimated travel time: ${(invitation.etaSeconds! / 60).ceil()} min',
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: controller.busy || expired
                      ? null
                      : () => controller.accept(invitation.id),
                  child: const Text('Accept'),
                ),
                OutlinedButton(
                  onPressed: controller.busy || expired
                      ? null
                      : () => controller.decline(invitation.id),
                  child: const Text('Decline'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveCase extends StatelessWidget {
  const _ActiveCase({required this.controller, required this.preview});
  final DoctorController controller;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final emergency = controller.active;
    if (emergency == null) {
      return const Text(
        'Waiting for current emergency details. Refresh to retry.',
      );
    }
    final next = switch (emergency.status) {
      'ACCEPTED' => 'EN_ROUTE',
      'EN_ROUTE' => 'ARRIVED',
      'ARRIVED' => 'COMPLETED',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Assigned emergency',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text('Status: ${emergency.status.replaceAll('_', ' ')}'),
        const SizedBox(height: 12),
        DoctorNavigationView(emergency: emergency, preview: preview),
        const SizedBox(height: 12),
        if (!controller.sharingLocation)
          OutlinedButton(
            onPressed: controller.busy ? null : controller.resumeSharing,
            child: const Text('Enable location sharing for this response'),
          )
        else
          const Text('Sharing your location during this response.'),
        if (next != null)
          FilledButton(
            onPressed: controller.busy ? null : () => controller.advance(next),
            child: Text(switch (next) {
              'EN_ROUTE' => 'Mark en route',
              'ARRIVED' => 'Mark arrived',
              _ => 'Complete response',
            }),
          ),
      ],
    );
  }
}

/// Application details are handed to the shared onboarding owner for submission.
class DoctorProfileScreen extends StatefulWidget {
  const DoctorProfileScreen({this.onSave, this.initialProfile, super.key});
  final Future<void> Function(DoctorProfile)? onSave;
  final DoctorProfile? initialProfile;

  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _registration = TextEditingController();
  final _specialization = TextEditingController();
  final _council = TextEditingController();
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null) {
      _name.text = profile.name;
      _registration.text = profile.registrationNumber;
      _specialization.text = profile.specialization;
      _council.text = profile.council;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _registration.dispose();
    _specialization.dispose();
    _council.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final save = widget.onSave;
    if (save == null) {
      setState(() => _message = 'Application submission is not connected yet.');
      return;
    }
    setState(() => _saving = true);
    try {
      await save(
        DoctorProfile(
          name: _name.text.trim(),
          registrationNumber: _registration.text.trim(),
          specialization: _specialization.text.trim(),
          council: _council.text.trim(),
        ),
      );
      if (mounted) setState(() => _message = 'Application details saved.');
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not save application details.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Doctor application')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (final field in [
            (_name, 'Full name'),
            (_registration, 'Registration number'),
            (_specialization, 'Specialization'),
            (_council, 'Medical council'),
          ]) ...[
            TextFormField(
              controller: field.$1,
              decoration: InputDecoration(
                labelText: field.$2,
                border: const OutlineInputBorder(),
              ),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? 'Required' : null,
            ),
            const SizedBox(height: 12),
          ],
          const Text('Credential upload is not connected in this build.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save application details'),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!),
            ),
        ],
      ),
    ),
  );
}
