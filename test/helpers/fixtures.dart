import 'package:meeting_room_booking/core/database/models/amenity.dart';
import 'package:meeting_room_booking/core/database/models/app_user.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/models/room.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';

final DateTime _defaultBaseTime = DateTime.utc(2026, 6, 15, 9, 0);

UserProfile aUser({
  String uid = 'user-1',
  String fullName = 'Asha Example',
  String email = 'asha@example.com',
  String employeeId = 'EMP-1001',
  String department = 'Engineering',
  String role = 'member',
}) {
  return UserProfile(
    uid: uid,
    fullName: fullName,
    email: email,
    employeeId: employeeId,
    department: department,
    role: role,
  );
}

AppUser anAppUser({
  String id = 'user-1',
  String email = 'asha@example.com',
  String? displayName = 'Asha Example',
  String? department = 'Engineering',
  String? photoUrl,
  String role = 'member',
  DateTime? createdAt,
  DateTime? updatedAt,
  bool isActive = true,
  bool isAdmin = false,
}) {
  return AppUser(
    id: id,
    email: email,
    displayName: displayName,
    department: department,
    photoUrl: photoUrl,
    role: role,
    createdAt: createdAt ?? _defaultBaseTime,
    updatedAt: updatedAt ?? _defaultBaseTime,
    isActive: isActive,
    isAdmin: isAdmin,
  );
}

Room aRoom({
  String id = 'room-1',
  String name = 'Boardroom Alpha',
  int capacity = 10,
  String location = 'Floor 2, Wing A',
  String? description = 'Primary presentation room',
  String? imageUrl,
  List<String> amenityIds = const ['am-1'],
  double? latitude = 14.5995,
  double? longitude = 120.9842,
  bool isActive = true,
  DateTime? updatedAt,
}) {
  return Room(
    id: id,
    name: name,
    capacity: capacity,
    location: location,
    description: description,
    imageUrl: imageUrl,
    amenityIds: amenityIds,
    latitude: latitude,
    longitude: longitude,
    isActive: isActive,
    updatedAt: updatedAt ?? _defaultBaseTime,
  );
}

Booking aBooking({
  String id = 'booking-1',
  String roomId = 'room-1',
  String userId = 'user-1',
  DateTime? startTime,
  DateTime? endTime,
  BookingStatus status = BookingStatus.confirmed,
  String? title = 'Sprint Planning',
  String? notes = 'Bring roadmap notes',
  DateTime? createdAt,
  DateTime? updatedAt,
  Map<String, dynamic> metadata = const {'source': 'test'},
  String syncStatus = SyncStatus.synced,
  String? pendingOp,
  int syncAttempts = 0,
  String? lastSyncError,
  int? noShowRiskScore,
  bool? checkedIn = false,
}) {
  final start = startTime ?? _defaultBaseTime;
  final end = endTime ?? start.add(const Duration(hours: 1));
  return Booking(
    id: id,
    roomId: roomId,
    userId: userId,
    startTime: start,
    endTime: end,
    status: status,
    title: title,
    notes: notes,
    createdAt: createdAt ?? _defaultBaseTime,
    updatedAt: updatedAt ?? _defaultBaseTime,
    metadata: metadata,
    syncStatus: syncStatus,
    pendingOp: pendingOp,
    syncAttempts: syncAttempts,
    lastSyncError: lastSyncError,
    noShowRiskScore: noShowRiskScore,
    checkedIn: checkedIn,
  );
}

Amenity anAmenity({
  String id = 'am-1',
  String name = 'Projector',
  String? description = '4K laser projector',
  String? icon = 'videocam',
  DateTime? updatedAt,
  Map<String, dynamic>? metadata = const {'resolution': '4k'},
}) {
  return Amenity(
    id: id,
    name: name,
    description: description,
    icon: icon,
    updatedAt: updatedAt ?? _defaultBaseTime,
    metadata: metadata,
  );
}
