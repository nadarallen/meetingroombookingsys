enum ConfirmationMode {
  autoConfirmCheckIn('auto_confirm_checkin'),
  approval('approval'),
  autoConfirmOnly('auto_confirm_only');

  const ConfirmationMode(this.value);
  final String value;

  static ConfirmationMode fromString(String? raw) {
    return ConfirmationMode.values.firstWhere(
      (mode) => mode.value == raw,
      orElse: () => ConfirmationMode.autoConfirmCheckIn,
    );
  }
}

class AppSettings {
  const AppSettings({
    this.businessStartHour = 8,
    this.businessEndHour = 20,
    this.maxBookingMinutes = 240,
    this.bookingHorizonDays = 30,
    this.confirmationMode = ConfirmationMode.autoConfirmCheckIn,
    this.checkInWindowMinutes = 15,
    this.reminderMinutesBefore = 15,
    this.siteUtcOffsetMinutes = 330,
    this.updatedAt,
  });

  factory AppSettings.defaults() => const AppSettings();

  final int businessStartHour;
  final int businessEndHour;
  final int maxBookingMinutes;
  final int bookingHorizonDays;
  final ConfirmationMode confirmationMode;
  final int checkInWindowMinutes;
  final int reminderMinutesBefore;
  final int siteUtcOffsetMinutes;
  final DateTime? updatedAt;

  AppSettings copyWith({
    int? businessStartHour,
    int? businessEndHour,
    int? maxBookingMinutes,
    int? bookingHorizonDays,
    ConfirmationMode? confirmationMode,
    int? checkInWindowMinutes,
    int? reminderMinutesBefore,
    int? siteUtcOffsetMinutes,
    DateTime? updatedAt,
  }) {
    return AppSettings(
      businessStartHour: businessStartHour ?? this.businessStartHour,
      businessEndHour: businessEndHour ?? this.businessEndHour,
      maxBookingMinutes: maxBookingMinutes ?? this.maxBookingMinutes,
      bookingHorizonDays: bookingHorizonDays ?? this.bookingHorizonDays,
      confirmationMode: confirmationMode ?? this.confirmationMode,
      checkInWindowMinutes: checkInWindowMinutes ?? this.checkInWindowMinutes,
      reminderMinutesBefore:
          reminderMinutesBefore ?? this.reminderMinutesBefore,
      siteUtcOffsetMinutes: siteUtcOffsetMinutes ?? this.siteUtcOffsetMinutes,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toCloudMap() {
    return {
      'businessStartHour': businessStartHour,
      'businessEndHour': businessEndHour,
      'maxBookingMinutes': maxBookingMinutes,
      'bookingHorizonDays': bookingHorizonDays,
      'confirmationMode': confirmationMode.value,
      'checkInWindowMinutes': checkInWindowMinutes,
      'reminderMinutesBefore': reminderMinutesBefore,
      'siteUtcOffsetMinutes': siteUtcOffsetMinutes,
    };
  }

  factory AppSettings.fromCloudMap(Map<String, dynamic>? map) {
    if (map == null) return AppSettings.defaults();
    return AppSettings(
      businessStartHour: (map['businessStartHour'] as num?)?.toInt() ?? 8,
      businessEndHour: (map['businessEndHour'] as num?)?.toInt() ?? 20,
      maxBookingMinutes: (map['maxBookingMinutes'] as num?)?.toInt() ?? 240,
      bookingHorizonDays: (map['bookingHorizonDays'] as num?)?.toInt() ?? 30,
      confirmationMode:
          ConfirmationMode.fromString(map['confirmationMode'] as String?),
      checkInWindowMinutes:
          (map['checkInWindowMinutes'] as num?)?.toInt() ?? 15,
      reminderMinutesBefore:
          (map['reminderMinutesBefore'] as num?)?.toInt() ?? 15,
      siteUtcOffsetMinutes:
          (map['siteUtcOffsetMinutes'] as num?)?.toInt() ?? 330,
      updatedAt: _parseTimestamp(map['updatedAt']),
    );
  }

  static DateTime? _parseTimestamp(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is! String && value is! num) {
      try {
        final date = (value as dynamic).toDate();
        if (date is DateTime) return date.toLocal();
      } on NoSuchMethodError {
        // Not a Timestamp.
      }
    }
    return DateTime.tryParse(value.toString())?.toLocal();
  }
}
