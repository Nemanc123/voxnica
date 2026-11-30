import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voxnica/screens/log_viewer_dialog.dart';
import 'package:voxnica/theme.dart';

void main() {
  testWidgets('окно лога открывается и показывает пустой лог', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(body: LogViewerDialog()),
      ),
    );
    await tester.pump();

    expect(find.text('Лог ошибок'), findsOneWidget);
    expect(find.text('Лог пока пуст'), findsOneWidget);
    expect(find.byTooltip('Обновить'), findsOneWidget);
    expect(find.text('Копировать'), findsOneWidget);
    expect(find.text('Очистить'), findsOneWidget);
  });
}
