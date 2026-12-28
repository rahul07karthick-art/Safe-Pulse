import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:safepulse_contract/safepulse_contract.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/firebase_emergency_api.dart';
import 'emergency_call_button.dart';

class ActiveEmergencyStatusScreen extends ConsumerStatefulWidget {
  const ActiveEmergencyStatusScreen({
    required this.emergencyId,
    required this.status,
    super.key,
  });

  final String emergencyId;

  /// The status returned by createEmergency, shown as the initial known state
  /// while the authoritative emergency view is being fetched.
  final String status;

  @override
  ConsumerState<ActiveEmergencyStatusScreen> createState() =>
      _ActiveEmergencyStatusScreenState();
}

class _ActiveEmergencyStatusScreenState
    extends ConsumerState<ActiveEmergencyStatusScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  EmergencyStatus? _currentStatus;
  String? _unknownStatus;
  String? _etaLabel;
  String? _responderLocationLabel;
  bool _isCancelling = false;
  ApiRequest<Map<String, Object?>>? _pendingCancelRequest;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadEmergency);
  }

  Future<void> _loadEmergency() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await ref.read(emergencyApiProvider).getEmergency(
        ApiRequest<Map<String, Object?>>(
          requestId: const Uuid().v4(),
          data: {'emergencyId': widget.emergencyId},
        ),
      );
      if (!mounted) return;

      if (!response.ok) {
        setState(() {
          _errorMessage = response.error?.message.trim().isNotEmpty == true
              ? response.error!.message
              : 'We couldn’t load this emergency status. Please try again.';
          _isLoading = false;
        });
        return;
      }

      final statusValue = response.data?['status'];
      if (statusValue is! String || statusValue.trim().isEmpty) {
        setState(() {
          _errorMessage =
              'The service returned an invalid emergency status. Please try again.';
          _isLoading = false;
        });
        return;
      }

      final parsedStatus = _parseStatus(statusValue);
      Object? etaValue;
      if (parsedStatus == EmergencyStatus.accepted ||
          parsedStatus == EmergencyStatus.enRoute) {
        final etaResponse = await ref.read(emergencyApiProvider).getEmergencyETA(
          ApiRequest<Map<String, Object?>>(
            requestId: const Uuid().v4(),
            data: {'emergencyId': widget.emergencyId},
          ),
        );
        if (etaResponse.ok) etaValue = etaResponse.data?['etaSeconds'];
      }
      if (!mounted) return;
      final etaSeconds = etaValue;
      final doctorLocation = response.data?['doctorLocation'];
      String? locationLabel;
      if (doctorLocation is Map) {
        final point = doctorLocation['location'];
        if (point is Map && point['latitude'] is num && point['longitude'] is num) {
          locationLabel = '${(point['latitude'] as num).toStringAsFixed(4)}, ${(point['longitude'] as num).toStringAsFixed(4)}';
        }
      }
      setState(() {
        _currentStatus = parsedStatus;
        _unknownStatus = parsedStatus == null ? statusValue : null;
        _etaLabel = etaSeconds is num && etaSeconds > 0
            ? '${(etaSeconds / 60).ceil()} min estimated'
            : null;
        _responderLocationLabel = locationLabel;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage =
            'We couldn’t reach the service to load this emergency status. Check your connection and try again.';
        _isLoading = false;
      });
    }
  }

  Future<void> _cancel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this emergency?'),
        content: const Text('The responder search will stop if cancellation is accepted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep request')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Cancel request')),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isCancelling) return;
    setState(() => _isCancelling = true);
    try {
      final request = _pendingCancelRequest ??= ApiRequest<Map<String, Object?>>(
        requestId: const Uuid().v4(),
        data: {'emergencyId': widget.emergencyId},
      );
      final response = await ref.read(emergencyApiProvider).cancelEmergency(request);
      if (!mounted) return;
      if (response.ok || response.error?.retryable == false) {
        _pendingCancelRequest = null;
      }
      if (!response.ok) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(response.error?.message ?? 'Cancellation could not be confirmed.')));
      }
      await _loadEmergency();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cancellation could not be confirmed. Check status and try again.')));
        await _loadEmergency();
      }
    } finally {
      if (mounted) setState(() => _isCancelling = false);
    }
  }

  EmergencyStatus? _parseStatus(String value) {
    for (final status in EmergencyStatus.values) {
      if (status.wireValue == value) return status;
    }
    return null;
  }

  String _statusLabel(EmergencyStatus status) => switch (status) {
    EmergencyStatus.searching => 'Searching for a responder',
    EmergencyStatus.accepted => 'A responder accepted',
    EmergencyStatus.enRoute => 'Responder is en route',
    EmergencyStatus.arrived => 'Responder has arrived',
    EmergencyStatus.completed => 'Emergency completed',
    EmergencyStatus.cancelled => 'Emergency cancelled',
    EmergencyStatus.noResponder => 'No responder found',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Emergency status')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Emergency update',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 20),
                _EmergencyIdCard(emergencyId: widget.emergencyId),
                const SizedBox(height: 12),
                if (_isLoading)
                  _LoadingStatus(initialStatus: widget.status)
                else if (_errorMessage != null)
                  _ErrorStatus(
                    message: _errorMessage!,
                    onRetry: _loadEmergency,
                  )
                else if (_currentStatus != null)
                  _CurrentStatusCard(
                    status: _currentStatus!,
                    label: _statusLabel(_currentStatus!),
                  )
                else
                  _UnknownStatusCard(status: _unknownStatus ?? 'Unknown'),
                const SizedBox(height: 20),
                if (_etaLabel != null || _responderLocationLabel != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.directions_run_rounded),
                      title: Text(_etaLabel ?? 'Responder location'),
                      subtitle: _responderLocationLabel == null ? null : Text('Responder coordinates: $_responderLocationLabel'),
                    ),
                  ),
                if (_currentStatus != null && const {
                  EmergencyStatus.searching,
                  EmergencyStatus.accepted,
                  EmergencyStatus.enRoute,
                  EmergencyStatus.arrived,
                }.contains(_currentStatus)) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _isCancelling ? null : _cancel,
                    icon: _isCancelling ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.cancel_outlined),
                    label: Text(_isCancelling ? 'Cancelling…' : 'Cancel emergency request'),
                  ),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(onPressed: _isLoading ? null : _loadEmergency, icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh status')),
                const SizedBox(height: 20),
                _EmergencyServicesNotice(
                  background: colors.errorContainer,
                  foreground: colors.onErrorContainer,
                ),
                const SizedBox(height: 12),
                const EmergencyCallButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmergencyIdCard extends StatelessWidget {
  const _EmergencyIdCard({required this.emergencyId});

  final String emergencyId;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(Icons.tag_rounded, color: colors.primary),
        title: const Text('Emergency reference'),
        subtitle: SelectableText(emergencyId),
      ),
    );
  }
}

class _LoadingStatus extends StatelessWidget {
  const _LoadingStatus({required this.initialStatus});

  final String initialStatus;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            CircularProgressIndicator(color: colors.primary),
            const SizedBox(height: 14),
            Text(
              'Loading the latest emergency status…',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Initial request status: $initialStatus',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CurrentStatusCard extends StatelessWidget {
  const _CurrentStatusCard({required this.status, required this.label});

  final EmergencyStatus status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(Icons.radio_button_checked, color: colors.primary),
        title: const Text('Current status'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label),
              const SizedBox(height: 3),
              Text(
                status.wireValue,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnknownStatusCard extends StatelessWidget {
  const _UnknownStatusCard({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(Icons.help_outline_rounded, color: colors.tertiary),
        title: const Text('Unknown emergency status'),
        subtitle: Text('The service returned: $status'),
      ),
    );
  }
}

class _ErrorStatus extends StatelessWidget {
  const _ErrorStatus({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.cloud_off_outlined, color: colors.error),
            const SizedBox(height: 10),
            Text(message, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmergencyServicesNotice extends StatelessWidget {
  const _EmergencyServicesNotice({
    required this.background,
    required this.foreground,
  });

  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.priority_high_rounded, color: foreground),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'For immediate danger, contact your local emergency services. SafePulse does not replace official emergency response.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
