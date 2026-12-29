import 'package:flutter/material.dart';

import '../../../../core/theme/app_tokens.dart';
import '../viewmodels/room_list_view_model.dart';

/// Filter chips for the rooms list: Free now, capacity (2+, 6+, 12+), and amenities.
class RoomFilterChips extends StatelessWidget {
  const RoomFilterChips({super.key, required this.vm});

  final RoomListViewModel vm;

  static const _capacityOptions = [2, 6, 12];

  @override
  Widget build(BuildContext context) {
    final amenities = vm.availableAmenityOptions;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Row(
        children: [
          FilterChip(
            label: const Text('Free now'),
            selected: vm.freeNowOnly,
            onSelected: (_) => vm.toggleFreeNow(),
          ),
          const SizedBox(width: AppSpacing.xs),
          for (final cap in _capacityOptions) ...[
            FilterChip(
              label: Text('$cap+'),
              selected: vm.minCapacity == cap,
              onSelected: (_) => vm.setMinCapacity(cap),
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          for (final amenity in amenities) ...[
            FilterChip(
              label: Text(amenity.name),
              selected: vm.selectedAmenities.contains(amenity.id),
              onSelected: (_) => vm.toggleAmenity(amenity.id),
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          if (vm.hasActiveFilters)
            ActionChip(
              avatar: const Icon(Icons.clear, size: 16),
              label: const Text('Clear'),
              onPressed: vm.clearAllFilters,
            ),
        ],
      ),
    );
  }
}
