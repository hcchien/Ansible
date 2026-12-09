import 'package:ansible_node/screens/home/board_swipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('page indicator tolerates two attached page views', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    expect(boardPageValue(controller, 2), 2);
    await tester.pumpWidget(MaterialApp(
      home: Column(children: [
        Expanded(child: PageView(controller: controller, children: const [Text('one')])),
        Expanded(child: PageView(controller: controller, children: const [Text('two')])),
      ]),
    ));
    expect(controller.positions.length, 2);
    expect(boardPageValue(controller, 2), 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
