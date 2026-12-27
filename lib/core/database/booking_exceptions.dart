const String roomAlreadyBookedMessage =
    'That room is already booked at this time. Pick another time or room.';

class BookingConflictException implements Exception {
  BookingConflictException(this.message);
  final String message;

  @override
  String toString() => 'BookingConflictException(message: $message)';
}

/// The remote copy is terminal (e.g. cancelled/rejected), so an edit must not revive it.
class BookingCancelledException extends BookingConflictException {
  BookingCancelledException() : super('This booking has been cancelled.');
}

class BookingCrossesMidnightException extends BookingConflictException {
  BookingCrossesMidnightException()
      : super(
            'A booking must end by midnight. Start earlier or make it shorter.');
}
