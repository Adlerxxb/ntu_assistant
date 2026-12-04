import 'package:flutter_test/flutter_test.dart';
import 'package:ntu_assistant/main.dart';

void main() {
  testWidgets('App 能渲染出课表页和底部导航', (tester) async {
    await tester.pumpWidget(const NtuApp());
    await tester.pumpAndSettle();

    expect(find.text('课表'), findsWidgets);
    expect(find.text('我的'), findsWidgets);
    expect(find.text('空教室'), findsOneWidget);
  });
}
