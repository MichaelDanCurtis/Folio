import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/document_table_format_dialog.dart';
import 'package:folio_native/src/document_tables.dart';
import 'document_table_headers_test.dart' as f;

void main() {
  testWidgets(
    'header checkbox handles mixed selection, no-op, Cancel, and off on small windows',
    (tester) async {
      tester.view.physicalSize = const Size(700, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final grid = DocumentTable(f.table(headers: 1, bodyRows: 3));
      Map? result;
      var selection = const TableArea(0, 0, 1, 1);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<Map>(
                    context: context,
                    builder: (_) =>
                        DocumentTableFormatDialog(table: grid, area: selection),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('table-repeat-header')),
        );
        await tester.pumpAndSettle();
      }

      CheckboxListTile checkbox() =>
          tester.widget(find.byKey(const Key('table-repeat-header')));
      await open();
      expect(checkbox().value, isNull);
      await tester.tap(find.byKey(const Key('table-format-apply')));
      await tester.pumpAndSettle();
      expect(result, isEmpty);
      await open();
      await tester.tap(find.byKey(const Key('table-repeat-header')));
      await tester.pumpAndSettle();
      expect(checkbox().value, true);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(grid.headerRows, 1);
      await open();
      await tester.tap(find.byKey(const Key('table-repeat-header')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('table-format-apply')));
      await tester.pumpAndSettle();
      expect(result, {'header': true});
      selection = const TableArea(0, 0, 0, 1);
      await open();
      expect(checkbox().value, true);
      await tester.tap(find.byKey(const Key('table-repeat-header')));
      await tester.pumpAndSettle();
      expect(checkbox().value, false);
      await tester.tap(find.byKey(const Key('table-format-apply')));
      await tester.pumpAndSettle();
      expect(result, {'header': false});
      selection = const TableArea(2, 0, 2, 1);
      await open();
      expect(
        find.textContaining('Only consecutive header rows'),
        findsOneWidget,
      );
      expect(checkbox().value, false);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'left inset validates, resets on realignment and accepts fractional points',
    (t) async {
      t.view.physicalSize = const Size(700, 480);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final grid = DocumentTable(f.table(headers: 1, bodyRows: 3));
      Map? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<Map>(
                    context: context,
                    builder: (_) => DocumentTableFormatDialog(
                      table: grid,
                      area: const TableArea(0, 0, 0, 0),
                    ),
                  );
                },
                child: const Text('Properties'),
              ),
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('table-indent'));
      final apply = find.byKey(const Key('table-format-apply'));
      final align = find.byKey(const Key('table-alignment'));
      Future<void> select(String value) async {
        await t.ensureVisible(align);
        await t.pumpAndSettle();
        await t.tap(align);
        await t.pumpAndSettle();
        await t.tap(find.text(value).last);
        await t.pumpAndSettle();
      }

      await t.tap(find.text('Properties'));
      await t.pumpAndSettle();
      await t.ensureVisible(field);
      await t.pumpAndSettle();
      for (final wrong in ['-1', '1584.05', 'NaN', '']) {
        await t.enterText(field, wrong);
        await t.tap(apply);
        await t.pumpAndSettle();
        expect(find.textContaining('Enter a table indent'), findsOneWidget);
        expect(field.hitTestable(), findsOneWidget);
        expect(result, isNull);
      }
      await t.enterText(field, '48');
      await select('Right');
      expect(field, findsNothing);
      await select('Left');
      await t.ensureVisible(field);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '0');
      await t.enterText(field, '18.5');
      await t.tap(apply);
      await t.pumpAndSettle();
      expect(result, {'alignment': 'left', 'indentTwips': 370});
      final table = grid.format(
        const TableArea(0, 0, 0, 0),
        indentTwips: result!['indentTwips'],
      );
      expect(table['attrs']['indentTwips'], 370);
      expect(table['attrs']['alignment'], 'left');
      expect(
        () => grid.format(const TableArea(0, 0, 0, 0), indentTwips: -1),
        throwsFormatException,
      );
      expect(
        () => grid.format(const TableArea(0, 0, 0, 0), indentTwips: 31681),
        throwsFormatException,
      );
      expect(
        grid.format(
          const TableArea(0, 0, 0, 0),
          indentTwips: 0,
        )['attrs']['indentTwips'],
        0,
      );
    },
  );
}
