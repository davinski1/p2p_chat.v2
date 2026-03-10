import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:p2p_chat/main.dart';

void main() {
  testWidgets('App launches and shows title', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: P2PChatApp()));
    expect(find.text('P2P Chat'), findsOneWidget);
  });
}
