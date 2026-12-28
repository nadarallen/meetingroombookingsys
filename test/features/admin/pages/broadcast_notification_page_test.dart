import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/features/admin/presentation/pages/broadcast_notification_page.dart';

import '../../../helpers/site_time.dart';

void main() {
  test('formatBroadcastDateTime formats in site time regardless of phone zone',
      () {
    final instant = siteTime(2026, 6, 15, 18, 5); // 12:35 UTC
    expect(formatBroadcastDateTime(instant), '15/6/2026 at 18:05');
  });
}
