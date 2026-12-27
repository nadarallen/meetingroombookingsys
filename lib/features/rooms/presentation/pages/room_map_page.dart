import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/database/sync_refresh_mixin.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/app_error.dart';
import '../../../../shared/widgets/app_loading.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../shared/widgets/status_badge.dart';
import '../../../maps/services/open_directions.dart';
import '../viewmodels/room_map_view_model.dart';

class RoomMapPage extends StatelessWidget {
  const RoomMapPage({super.key, bool? hasMapKey}) : _hasMapKey = hasMapKey;

  final bool? _hasMapKey;

  bool get _effectiveHasMapKey =>
      _hasMapKey ?? const String.fromEnvironment('MAPS_API_KEY').isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<RoomMapViewModel>(
      create: (_) => RoomMapViewModel(
        localDatabase: context.read<LocalDatabase>(),
        syncManager: context.read<DatabaseSyncManager>(),
      )..load(refreshRemote: false),
      child: _RoomMapView(hasMapKey: _effectiveHasMapKey),
    );
  }
}

class _RoomMapView extends StatefulWidget {
  const _RoomMapView({required this.hasMapKey});

  final bool hasMapKey;

  @override
  State<_RoomMapView> createState() => _RoomMapViewState();
}

class _RoomMapViewState extends State<_RoomMapView>
    with SyncRefreshMixin<_RoomMapView> {
  GoogleMapController? _mapController;
  Room? _selectedRoom;

  @override
  Future<void> onSyncCompleted() async {
    if (!mounted) return;
    await context.read<RoomMapViewModel>().load(refreshRemote: false);
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<RoomMapViewModel>();
    final rooms = vm.roomsWithCoordinates;

    if (vm.loading && rooms.isEmpty) {
      return const Scaffold(
        appBar: _RoomMapAppBar(),
        body: AppLoading(message: 'Loading map...'),
      );
    }

    if (vm.error != null && rooms.isEmpty) {
      return Scaffold(
        appBar: const _RoomMapAppBar(),
        body: AppError(
          message: vm.error!,
          onRetry: () => vm.load(refreshRemote: true),
        ),
      );
    }

    if (rooms.isEmpty) {
      return Scaffold(
        appBar: const _RoomMapAppBar(),
        body: RefreshIndicator(
          onRefresh: pullToRefresh,
          child: LayoutBuilder(
            builder: (context, constraints) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                SizedBox(
                  height: constraints.maxHeight,
                  child: EmptyState(
                    icon: Icons.map_outlined,
                    title: 'No rooms with map coordinates yet.',
                    body:
                        'Add latitude and longitude when creating rooms to see them on the map.',
                    action: ElevatedButton.icon(
                      onPressed: vm.loading ? null : pullToRefresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final now = DateTime.now();
    final booked = {
      for (final room in rooms)
        if (isRoomBookedNow(room.id, vm.bookings, now)) room.id,
    };

    if (!widget.hasMapKey) {
      return Scaffold(
        appBar: const _RoomMapAppBar(),
        body: ListView.separated(
          padding: const EdgeInsets.all(AppSpacing.md),
          itemCount: rooms.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final room = rooms[index];
            final isBooked = booked.contains(room.id);
            return ListTile(
              title: Text(room.name),
              subtitle:
                  Text('${formatPeople(room.capacity)} · ${room.location}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusBadge(
                    icon: isBooked
                        ? Icons.event_busy
                        : Icons.check_circle_outline,
                    label: isBooked ? 'Booked' : 'Free',
                    tone: isBooked ? StatusTone.bad : StatusTone.good,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  OutlinedButton.icon(
                    onPressed: () => openDirections(context, room),
                    icon: const Icon(Icons.directions, size: 18),
                    label: const Text('Directions'),
                  ),
                ],
              ),
              onTap: () => context.push('/rooms/${room.id}'),
            );
          },
        ),
      );
    }

    final initialRoom = _selectedRoom ?? rooms.first;
    final initialCamera = CameraPosition(
      target: LatLng(initialRoom.latitude!, initialRoom.longitude!),
      zoom: 14,
    );

    return Scaffold(
      appBar: const _RoomMapAppBar(),
      body: Stack(
        children: [
          GoogleMap(
            initialCameraPosition: initialCamera,
            markers: _markers(rooms, booked),
            myLocationButtonEnabled: true,
            myLocationEnabled: true,
            zoomControlsEnabled: true,
            mapType: MapType.normal,
            compassEnabled: true,
            rotateGesturesEnabled: true,
            scrollGesturesEnabled: true,
            tiltGesturesEnabled: true,
            zoomGesturesEnabled: true,
            onMapCreated: (controller) {
              _mapController = controller;
            },
            onTap: (_) => setState(() => _selectedRoom = null),
          ),
          Positioned(
            top: 16,
            right: 16,
            child: Column(
              children: [
                FloatingActionButton(
                  heroTag: 'refresh_map',
                  tooltip: 'Refresh map',
                  onPressed:
                      vm.loading ? null : () => vm.load(refreshRemote: true),
                  child: vm.loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
                const SizedBox(height: 12),
                FloatingActionButton(
                  heroTag: 'recenter_map',
                  tooltip: 'Recentre map',
                  onPressed: () => _recenter(initialRoom),
                  child: const Icon(Icons.my_location),
                ),
              ],
            ),
          ),
          Positioned(
            top: 16,
            left: 16,
            right: 88,
            child: _MapLegend(
              free: rooms.length - booked.length,
              bookedNames: [
                for (final room in rooms)
                  if (booked.contains(room.id)) room.name,
              ],
            ),
          ),
          if (_selectedRoom != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: _RoomDetailsCard(
                  room: _selectedRoom!,
                  booked: booked.contains(_selectedRoom!.id),
                  onBook: () => context.push(Uri(
                    path: '/bookings/new',
                    queryParameters: {'roomId': _selectedRoom!.id},
                  ).toString()),
                  onNavigate: () => openDirections(context, _selectedRoom!),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Set<Marker> _markers(List<Room> rooms, Set<String> booked) {
    return {
      for (final room in rooms)
        Marker(
          markerId: MarkerId(room.id),
          position: LatLng(room.latitude!, room.longitude!),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            roomMarkerHue(booked: booked.contains(room.id)),
          ),
          infoWindow: InfoWindow(
            title: room.name,
            snippet: '${booked.contains(room.id) ? 'Booked now' : 'Free now'}'
                ' · ${formatPeople(room.capacity)} · ${room.location}',
            onTap: () => openDirections(context, room),
          ),
          onTap: () => setState(() => _selectedRoom = room),
        ),
    };
  }

  Future<void> _recenter(Room room) async {
    if (_mapController == null) return;
    await _mapController!.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: LatLng(room.latitude!, room.longitude!),
          zoom: 16,
        ),
      ),
    );
  }
}

class _RoomMapAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _RoomMapAppBar();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: const Text('Rooms Map'),
    );
  }
}

class _MapLegend extends StatelessWidget {
  const _MapLegend({required this.free, required this.bookedNames});

  final int free;
  final List<String> bookedNames;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusBadge(
                icon: Icons.event_available,
                label: 'Green pin: free now ($free)',
                tone: StatusTone.good,
              ),
              const SizedBox(height: AppSpacing.xs),
              StatusBadge(
                icon: Icons.event_busy,
                label: 'Red pin: booked now (${bookedNames.length})',
                tone: StatusTone.bad,
              ),
              if (bookedNames.isNotEmpty)
                Text(
                  bookedNames.join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoomDetailsCard extends StatelessWidget {
  const _RoomDetailsCard({
    required this.room,
    required this.booked,
    required this.onBook,
    required this.onNavigate,
  });

  final Room room;
  final bool booked;
  final VoidCallback onBook;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final description = room.description;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.5,
      ),
      child: Card(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(room.name, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              StatusBadge(
                icon: booked ? Icons.event_busy : Icons.event_available,
                label: booked ? 'Booked now' : 'Free now',
                tone: booked ? StatusTone.bad : StatusTone.good,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(room.location),
              if (description != null && description.isNotEmpty)
                Text(
                  description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  TextButton.icon(
                    onPressed: onNavigate,
                    icon: const Icon(Icons.directions),
                    label: const Text('Directions'),
                  ),
                  ElevatedButton.icon(
                    onPressed: onBook,
                    icon: const Icon(Icons.event_available),
                    label: const Text('Book room'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
