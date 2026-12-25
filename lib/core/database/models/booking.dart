import 'dart:convert';

class SyncStatus {
  static const synced = 'synced';
  static const pendingUp = 'pending_up';
  static const pendingDelete = 'pending_delete';
  static const failed = 'failed';
}

class PendingOp {
  static const create = 'create';
  static const update = 'update';
  static const status = 'status';
  static const delete = 'delete';
}

enum BookingStatus {
  pending,
  confirmed,
  rejected,
  cancelled,
  completed,
  noShow,
}

BookingStatus bookingStatusFromString(String value) {
  return BookingStatus.values.firstWhere(
    (status) => status.name == value,
    orElse: () => BookingStatus.pending,
  );
}

class Booking {
  Booking({
    required this.id,
    required this.roomId,
    required this.userId,
    required this.startTime,
    required this.endTime,
    this.status = BookingStatus.pending,
    this.title,
    this.notes,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.metadata = const {},
    this.syncStatus = SyncStatus.synced,
    this.pendingOp,
    this.syncAttempts = 0,
    this.lastSyncError,
    this.noShowRiskScore,
    this.checkedIn,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  final String roomId;
  final String userId;
  final DateTime startTime;
  final DateTime endTime;
  final BookingStatus status;
  final String? title;
  final String? notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final Map<String, dynamic> metadata;
  final String syncStatus;
  final String? pendingOp;
  final int syncAttempts;
  final String? lastSyncError;
  final int? noShowRiskScore;
  final bool? checkedIn;

  Booking copyWith({
    String? id,
    String? roomId,
    String? userId,
    DateTime? startTime,
    DateTime? endTime,
    BookingStatus? status,
    String? title,
    String? notes,
    DateTime? createdAt,
    DateTime? updatedAt,
    Map<String, dynamic>? metadata,
    String? syncStatus,
    String? pendingOp,
    bool clearPendingOp = false,
    int? syncAttempts,
    String? lastSyncError,
    bool clearLastSyncError = false,
    int? noShowRiskScore,
    bool? checkedIn,
  }) {
    return Booking(
      id: id ?? this.id,
      roomId: roomId ?? this.roomId,
      userId: userId ?? this.userId,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      status: status ?? this.status,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      metadata: metadata ?? this.metadata,
      syncStatus: syncStatus ?? this.syncStatus,
      pendingOp: clearPendingOp ? null : (pendingOp ?? this.pendingOp),
      syncAttempts: syncAttempts ?? this.syncAttempts,
      lastSyncError:
          clearLastSyncError ? null : (lastSyncError ?? this.lastSyncError),
      noShowRiskScore: noShowRiskScore ?? this.noShowRiskScore,
      checkedIn: checkedIn ?? this.checkedIn,
    );
  }

  Map<String, dynamic> toLocalMap() {
    return {
      'id': id,
      'room_id': roomId,
      'user_id': userId,
      'start_time': startTime.millisecondsSinceEpoch,
      'end_time': endTime.millisecondsSinceEpoch,
      'status': status.name,
      'title': title,
      'notes': notes,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
      'metadata': jsonEncode(metadata),
      'sync_status': syncStatus,
      'pending_op': pendingOp,
      'sync_attempts': syncAttempts,
      'last_sync_error': lastSyncError,
      'no_show_risk_score': noShowRiskScore,
      'checked_in': checkedIn == true ? 1 : 0,
    };
  }

  factory Booking.fromLocalMap(Map<String, dynamic> map) {
    return Booking(
      id: map['id'] as String,
      roomId: map['room_id'] as String,
      userId: map['user_id'] as String,
      startTime: DateTime.fromMillisecondsSinceEpoch(
        (map['start_time'] as num).toInt(),
      ),
      endTime: DateTime.fromMillisecondsSinceEpoch(
        (map['end_time'] as num).toInt(),
      ),
      status: bookingStatusFromString(map['status'] as String),
      title: map['title'] as String?,
      notes: map['notes'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num).toInt(),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['updated_at'] as num).toInt(),
      ),
      metadata: _decodeMetadata(map['metadata'] as String?),
      syncStatus: map['sync_status'] as String? ?? SyncStatus.synced,
      pendingOp: map['pending_op'] as String?,
      syncAttempts: (map['sync_attempts'] as num?)?.toInt() ?? 0,
      lastSyncError: map['last_sync_error'] as String?,
      noShowRiskScore: map['no_show_risk_score'] as int?,
      checkedIn: (map['checked_in'] as num?)?.toInt() == 1,
    );
  }

  Map<String, dynamic> toCloudMap() {
    return {
      'roomId': roomId,
      'userId': userId,
      'startTime': startTime.toUtc(),
      'endTime': endTime.toUtc(),
      'status': status.name,
      'title': title,
      'notes': notes,
      'createdAt': createdAt.toUtc(),
      'updatedAt': updatedAt.toUtc(),
      'metadata': metadata,
      'syncStatus': syncStatus,
      'noShowRiskScore': noShowRiskScore,
      'checkedIn': checkedIn,
    };
  }

  factory Booking.fromCloudMap(String id, Map<String, dynamic> map) {
    return Booking(
      id: id,
      roomId: map['roomId'] as String,
      userId: map['userId'] as String,
      startTime: _fromTimestamp(map['startTime']),
      endTime: _fromTimestamp(map['endTime']),
      status: bookingStatusFromString(
        map['status'] is String ? map['status'] as String : 'pending',
      ),
      title: map['title'] is String ? map['title'] as String : null,
      notes: map['notes'] is String ? map['notes'] as String : null,
      createdAt: _fromTimestamp(map['createdAt']),
      updatedAt: _fromTimestamp(map['updatedAt']),
      metadata: _cloudMetadata(map['metadata']),
      syncStatus: map['syncStatus'] is String
          ? map['syncStatus'] as String
          : SyncStatus.synced,
      noShowRiskScore: map['noShowRiskScore'] is num &&
              (map['noShowRiskScore'] as num).isFinite
          ? (map['noShowRiskScore'] as num).toInt()
          : null,
      checkedIn: map['checkedIn'] is bool ? map['checkedIn'] as bool : null,
    );
  }

  /// The local cache stores metadata as JSON, and one value it can't encode
  /// would fail the whole batch, so such metadata is dropped.
  static Map<String, dynamic> _cloudMetadata(Object? raw) {
    if (raw is! Map) return const {};
    try {
      return jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  static Map<String, dynamic> _decodeMetadata(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const {};
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  static DateTime _fromTimestamp(dynamic value) {
    if (value == null) return DateTime.now();
    if (value is DateTime) return value.toLocal();
    // Outside DateTime's range the constructor throws, which would drop the
    // whole document.
    if (value is int) {
      return value.abs() <= 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(value)
          : DateTime.now();
    }
    final fromTs = _timestampToDate(value);
    if (fromTs != null) return fromTs;
    final parsed = DateTime.tryParse(value.toString());
    return parsed ?? DateTime.now();
  }

  /// Firestore returns stored dates as `Timestamp`. Models don't import
  /// cloud_firestore, so call its `toDate()` dynamically.
  static DateTime? _timestampToDate(dynamic value) {
    if (value is String || value is num) return null;
    try {
      final date = (value as dynamic).toDate();
      return date is DateTime ? date.toLocal() : null;
    } on NoSuchMethodError {
      return null;
    }
  }
}
