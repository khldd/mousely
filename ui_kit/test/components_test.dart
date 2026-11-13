import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_ui/mousely_ui.dart';

Widget _host(Widget child) => MaterialApp(
  theme: buildMouselyTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('a button fires once per tap and exposes its label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(
      _host(MButton(label: 'Pair', onPressed: () => taps++)),
    );
    await tester.tap(find.text('PAIR'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.bySemanticsLabel('Pair'), findsWidgets);
    semantics.dispose();
  });

  testWidgets('a disabled or busy button does nothing', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            const MButton(label: 'Off', onPressed: null),
            MButton(label: 'Busy', busy: true, onPressed: () => taps++),
          ],
        ),
      ),
    );
    await tester.tap(find.text('OFF'));
    await tester.tap(find.text('BUSY'));
    await tester.pump();
    expect(taps, 0);
  });

  testWidgets('the segmented control reports a new choice only', (
    tester,
  ) async {
    final picked = <int>[];
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 300,
          child: MSegmented<int>(
            value: 0,
            segments: const [MChoice(0, 'Trackpad'), MChoice(1, 'Present')],
            onChanged: picked.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('TRACKPAD'));
    await tester.tap(find.text('PRESENT'));
    await tester.pumpAndSettle();
    expect(picked, [1]);
  });

  testWidgets('a choice tile opens a sheet and returns the pick', (
    tester,
  ) async {
    String? value = 'a';
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => MChoiceTile<String>(
            title: 'Swipe',
            value: value!,
            choices: const [MChoice('a', 'Alpha'), MChoice('b', 'Bravo')],
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Swipe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bravo'));
    await tester.pumpAndSettle();
    expect(value, 'b');
  });

  testWidgets('a card separates its rows', (tester) async {
    await tester.pumpWidget(
      _host(
        const MCard(
          label: 'Group',
          children: [
            MTile(title: 'One'),
            MTile(title: 'Two'),
          ],
        ),
      ),
    );
    expect(find.text('GROUP'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('layouts survive large text', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
        child: _host(
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const MBanner(
                  title: 'Reconnecting',
                  message:
                      'Trying to reach your PC again. This can take a moment.',
                ),
                MSliderTile(
                  title: 'Pointer speed',
                  value: 1,
                  min: 0.3,
                  max: 3,
                  format: (v) => '${v.toStringAsFixed(1)}×',
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dock switches tabs and marks the selected one', (
    tester,
  ) async {
    final picked = <int>[];
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 360,
          height: 60,
          child: MDock<int>(
            value: 0,
            items: const [
              MDockItem(0, Icons.touch_app, 'Pad'),
              MDockItem(1, Icons.games, 'Game'),
            ],
            onChanged: picked.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('GAME'));
    await tester.tap(find.text('PAD'));
    await tester.pump();
    expect(picked, [1]);
  });

  testWidgets('the square toggle flips', (tester) async {
    var value = false;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => MToggle(
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(MToggle));
    await tester.pumpAndSettle();
    expect(value, isTrue);
  });
}
