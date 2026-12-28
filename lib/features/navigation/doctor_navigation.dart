import 'package:material_ui/material_ui.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:safepulse_contract/safepulse_contract.dart';
import 'package:url_launcher/url_launcher.dart';

import '../doctor/doctor_models.dart';

class DoctorNavigationView extends StatelessWidget {
  const DoctorNavigationView({
    required this.emergency,
    this.preview = false,
    super.key,
  });
  final DoctorCase emergency;
  final bool preview;

  // Enable only for builds with a configured native Maps SDK.
  static const mapsConfigured = bool.fromEnvironment('GOOGLE_MAPS_CONFIGURED');

  Future<void> _navigate(BuildContext context, GeoPointInput point) async {
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${point.latitude},${point.longitude}',
      'travelmode': 'driving',
      'dir_action': 'navigate',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open navigation.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final point = emergency.location;
    if (point == null) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Patient location is currently unavailable.'),
        ),
      );
    }
    final target = LatLng(point.latitude, point.longitude);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (preview)
          const _SimulatedMap()
        else if (mapsConfigured)
          SizedBox(
            height: 260,
            child: GoogleMap(
              initialCameraPosition: CameraPosition(target: target, zoom: 15),
              markers: {
                Marker(markerId: const MarkerId('patient'), position: target),
              },
              myLocationButtonEnabled: false,
              zoomControlsEnabled: true,
            ),
          )
        else
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Map view requires Google Maps configuration.'),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          'Landmark: ${emergency.landmark?.isNotEmpty == true ? emergency.landmark : 'Not provided'}',
        ),
        Text(
          'Coordinates: ${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
        ),
        Text(
          emergency.etaSeconds == null
              ? 'ETA unavailable'
              : 'Estimated travel time: ${(emergency.etaSeconds! / 60).ceil()} min',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: preview
              ? () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Simulated navigation'),
                    content: const Text(
                      'This route is illustrative. External navigation opens only for an assigned live response.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                )
              : () => _navigate(context, point),
          icon: const Icon(Icons.directions),
          label: const Text('Open turn-by-turn navigation'),
        ),
      ],
    );
  }
}

/// An illustrative local map with no external tiles or real routing.
class _SimulatedMap extends StatelessWidget {
  const _SimulatedMap();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Illustrative map showing a simulated responder and destination',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 240,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const CustomPaint(painter: _SimulatedMapPainter()),
            const Positioned(
              top: 10,
              left: 10,
              child: Material(
                color: Color(0xFFF7FAFC),
                borderRadius: BorderRadius.all(Radius.circular(8)),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text('Illustrative map'),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SimulatedMapPainter extends CustomPainter {
  const _SimulatedMapPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFE7EEE8), BlendMode.src);
    final block = Paint()..color = const Color(0xFFD5E3D7);
    final road = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = 9;
    for (var x = 0; x < 8; x++) {
      for (var y = 0; y < 4; y++) {
        final left = x * size.width / 8 + 7;
        final top = y * size.height / 4 + 7;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, top, size.width / 8 - 14, size.height / 4 - 14),
            const Radius.circular(5),
          ),
          block,
        );
      }
    }
    for (var x = 1; x < 8; x++) {
      final dx = x * size.width / 8;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), road);
    }
    for (var y = 1; y < 4; y++) {
      final dy = y * size.height / 4;
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), road);
    }
    final start = Offset(size.width * 0.25, size.height * 0.75);
    final end = Offset(size.width * 0.75, size.height * 0.25);
    final route = Path()
      ..moveTo(start.dx, start.dy)
      ..lineTo(end.dx, start.dy)
      ..lineTo(end.dx, end.dy);
    canvas.drawPath(
      route,
      Paint()
        ..color = const Color(0xFF087E8B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(start, 9, Paint()..color = const Color(0xFF087E8B));
    canvas.drawCircle(end, 10, Paint()..color = const Color(0xFFB82B40));
    canvas.drawCircle(end, 4, Paint()..color = const Color(0xFFFFFFFF));
  }

  @override
  bool shouldRepaint(covariant _SimulatedMapPainter oldDelegate) => false;
}
