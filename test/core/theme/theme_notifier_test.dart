import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/theme/theme_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ThemeNotifier', () {
    test('load reads prefs and defaults to system', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final emptyPrefs = await SharedPreferences.getInstance();
      final defaultNotifier = ThemeNotifier(emptyPrefs);
      await defaultNotifier.load();
      expect(defaultNotifier.themeMode, ThemeMode.system);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'theme_mode': 'dark',
      });
      final darkPrefs = await SharedPreferences.getInstance();
      final darkNotifier = ThemeNotifier(darkPrefs);
      await darkNotifier.load();
      expect(darkNotifier.themeMode, ThemeMode.dark);
    });

    test('toggle cycles theme mode and persists to prefs', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);
      await notifier.load();
      expect(notifier.themeMode, ThemeMode.system);

      await notifier.toggle();
      expect(notifier.themeMode, ThemeMode.dark);
      expect(prefs.getString('theme_mode'), 'dark');

      await notifier.toggle();
      expect(notifier.themeMode, ThemeMode.light);
      expect(prefs.getString('theme_mode'), 'light');
    });
  });
}
