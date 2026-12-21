import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('theme preference is persisted and restored', () async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    expect(await loadThemeMode(), ThemeMode.dark);
    await saveThemeMode(ThemeMode.light);
    expect(await loadThemeMode(), ThemeMode.light);
  });

  testWidgets('app restores saved theme', (tester) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    await tester.pumpWidget(const MjolnirApp(forceDesktop: false));
    await tester.pump();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(app.supportedLocales, contains(const Locale('zh', 'CN')));
    expect(app.supportedLocales, contains(const Locale('en')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('snackbar colors follow the selected light or dark theme', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'theme': 'dark'});
    await tester.pumpWidget(const MjolnirApp(forceDesktop: false));
    await tester.pump();
    var app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      app.darkTheme!.snackBarTheme.backgroundColor,
      const Color(0xff292a31),
    );
    expect(
      app.darkTheme!.snackBarTheme.contentTextStyle!.color,
      const Color(0xfff0f0f7),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: app.theme,
        darkTheme: app.darkTheme,
        themeMode: ThemeMode.light,
        home: const SizedBox(),
      ),
    );
    app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme!.snackBarTheme.backgroundColor, const Color(0xfff0f1f6));
    expect(
      app.theme!.snackBarTheme.contentTextStyle!.color,
      const Color(0xff20212a),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
