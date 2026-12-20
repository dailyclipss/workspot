import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/services/location_service.dart';
import '../services/app_language.dart';

/// Full-screen map where the pin stays in the middle and the user moves the
/// map underneath it. Pops with the chosen [LatLng].
class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({
    super.key,
    required this.initial,
    this.darkStyle,
  });

  final LatLng initial;
  final String? darkStyle;

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  GoogleMapController? _controller;
  late LatLng _center = widget.initial;
  bool _moving = false;
  bool _locating = false;

  Future<void> _goToMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final point = await LocationService.getCurrentLocation();
      if (point != null) {
        await _controller?.animateCamera(
          CameraUpdate.newLatLngZoom(point, 16.5),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appLang.translateWithArgs('location_failed', {'message': '$error'}),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Stack(
        children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(
              target: widget.initial,
              zoom: 16,
            ),
            style: Theme.of(context).brightness == Brightness.dark
                ? widget.darkStyle
                : null,
            onMapCreated: (c) => _controller = c,
            onCameraMoveStarted: () => setState(() => _moving = true),
            onCameraMove: (position) => _center = position.target,
            onCameraIdle: () => setState(() => _moving = false),
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: false,
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(
                () => EagerGestureRecognizer(),
              ),
            },
          ),
          // The pin: its tip sits on the exact center of the map.
          IgnorePointer(
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                transform: Matrix4.translationValues(0, _moving ? -62 : -50, 0),
                child: Icon(
                  Icons.location_pin,
                  size: 52,
                  color: scheme.primary,
                  shadows: const [
                    Shadow(color: Colors.black38, blurRadius: 8),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Material(
                    color: scheme.surface,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: IconButton(
                      icon: const Icon(CupertinoIcons.arrow_left),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 8),
                        ],
                      ),
                      child: Text(
                        appLang.translate('map_tap_hint'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 108,
            child: FloatingActionButton.small(
              heroTag: 'picker_my_location',
              backgroundColor: scheme.surface,
              foregroundColor: scheme.primary,
              onPressed: _goToMyLocation,
              child: _locating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                    )
                  : const Icon(CupertinoIcons.location_fill),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(_center),
                  icon: const Icon(Icons.check_rounded),
                  label: Text(appLang.translate('map_confirm_location')),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
