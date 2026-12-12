import 'package:dart_pdf_editor_app/bottom_bar_setting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('menus show only the usable entries until the user chooses otherwise',
      () async {
    SharedPreferences.setMockInitialValues({});
    final setting = ShowDisabledMenuSetting();
    await setting.load();
    expect(setting.value, isFalse);

    await setting.save(true);
    expect(setting.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('dart_pdf_editor_app.show_disabled_menu'), isTrue);

    final reopened = ShowDisabledMenuSetting();
    await reopened.load();
    expect(reopened.value, isTrue);
  });
}
