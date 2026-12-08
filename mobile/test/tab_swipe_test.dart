import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/app/router/catalog_navigator.dart';

void main() {
  Future<List<int>> mount(WidgetTester tester, {int index = 1}) async {
    final asked = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TabSwipe(
            index: index,
            count: 3,
            onTab: asked.add,
            // Una pestaña como el Inicio: lista vertical con un carrusel.
            child: ListView(
              children: [
                const SizedBox(
                  key: Key('libre'),
                  height: 200,
                  child: Center(child: Text('Zona libre')),
                ),
                SizedBox(
                  key: const Key('carrusel'),
                  height: 150,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < 12; i++)
                        SizedBox(width: 140, child: Text('Tarjeta $i')),
                    ],
                  ),
                ),
                for (var i = 0; i < 20; i++)
                  SizedBox(height: 60, child: Text('Fila $i')),
              ],
            ),
          ),
        ),
      ),
    );
    return asked;
  }

  testWidgets('deslizar fuera de un carrusel va a la pestaña de al lado', (
    tester,
  ) async {
    final asked = await mount(tester);
    // Hacia la izquierda: la siguiente.
    await tester.drag(find.byKey(const Key('libre')), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(asked, [2]);
    // Hacia la derecha: la anterior.
    await tester.drag(find.byKey(const Key('libre')), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(asked, [2, 0]);
  });

  testWidgets('un gesto rápido y corto también cuenta', (tester) async {
    final asked = await mount(tester);
    await tester.fling(
      find.byKey(const Key('libre')),
      const Offset(-60, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(asked, [2]);
  });

  testWidgets('sobre un carrusel se desliza el carrusel', (tester) async {
    final asked = await mount(tester);
    await tester.drag(find.byKey(const Key('carrusel')), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    expect(find.text('Tarjeta 0'), findsNothing);
  });

  testWidgets('un roce lento no cambia de pestaña', (tester) async {
    final asked = await mount(tester);
    await tester.timedDrag(
      find.byKey(const Key('libre')),
      const Offset(-40, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
  });

  testWidgets('desplazarse hacia abajo no cambia de pestaña', (tester) async {
    final asked = await mount(tester);
    await tester.drag(find.byKey(const Key('libre')), const Offset(-30, -300));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
  });

  testWidgets('en los extremos no pasa nada', (tester) async {
    final first = await mount(tester, index: 0);
    await tester.drag(find.byKey(const Key('libre')), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(first, isEmpty);

    final last = await mount(tester, index: 2);
    await tester.drag(find.byKey(const Key('libre')), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(last, isEmpty);
  });
}
