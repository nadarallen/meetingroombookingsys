import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/database/models/room.dart';

Uri directionsUri(Room room) => Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': room.latitude != null && room.longitude != null
          ? '${room.latitude},${room.longitude}'
          : '${room.name}, ${room.location}',
    });

/// Opens the maps app with directions to [room], or says why it could not.
Future<void> openDirections(BuildContext context, Room room) async {
  final messenger = ScaffoldMessenger.of(context);
  var launched = false;
  try {
    launched = await launchUrl(
      directionsUri(room),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    launched = false;
  }
  if (!launched) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Unable to launch Maps for navigation.')),
    );
  }
}
