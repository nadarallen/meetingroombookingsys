import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/utils/validators.dart';

void main() {
  group('Validators', () {
    test('requiredField rejects null, empty, and whitespace', () {
      expect(Validators.requiredField(null), 'Field is required');
      expect(Validators.requiredField(''), 'Field is required');
      expect(Validators.requiredField('   \t\n '), 'Field is required');
      expect(
        Validators.requiredField('  ', fieldName: 'Room name'),
        'Room name is required',
      );
      expect(Validators.requiredField('Boardroom'), isNull);
    });

    test('email accepts a@b.co and trims surrounding spaces', () {
      expect(Validators.email('a@b.co'), isNull);
      expect(Validators.email('  asha@example.com  '), isNull);
    });

    test('email rejects missing dot, missing at, space, or empty', () {
      expect(Validators.email(null), 'Email is required');
      expect(Validators.email('   '), 'Email is required');
      expect(Validators.email('asha@example'), 'Enter a valid email address');
      expect(
          Validators.email('asha.example.com'), 'Enter a valid email address');
      expect(
          Validators.email('asha @example.com'), 'Enter a valid email address');
    });

    test('minLength trims before measuring length', () {
      expect(
        Validators.minLength('  ab  ', 3, fieldName: 'Password'),
        'Password must be at least 3 characters',
      );
      expect(
        Validators.minLength(null, 3, fieldName: 'Password'),
        'Password must be at least 3 characters',
      );
      expect(Validators.minLength('  abc  ', 3), isNull);
    });
  });
}
