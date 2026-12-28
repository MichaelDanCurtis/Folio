import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_headers.dart';
import 'package:folio_native/src/document_table_view.dart';
import 'package:folio_native/src/workspace_file_commands.dart';

import 'desktop_workflow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'Home controls persist point sizes and layered colors in body, table, header and DOCX',
    (t) async {
      final app = DesktopWorkflow(t);
      await app.start();
      final screen = app.screen, model = screen.model;
      Map paragraph(String text) => {
        'type': 'paragraph',
        'content': [
          {'type': 'text', 'text': text},
        ],
      };
      await app.drive(
        () => model.mutate({
          'op': 'document',
          'document': {
            'type': 'doc',
            'content': [
              paragraph('Plan and progress'),
              {
                'type': 'table',
                'attrs': {
                  'columnWidths': [4200],
                },
                'content': [
                  {
                    'type': 'tableRow',
                    'content': [
                      {
                        'type': 'tableCell',
                        'attrs': {'colspan': 1, 'rowspan': 1},
                        'content': [paragraph('Spending')],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        }, refreshDocument: true),
      );
      await app.drive(screen.flush);
      final source = '${app.root.path}/Layout.docx';
      await app.drive(
        () => model.core.call({
          'op': 'exportOffice',
          'format': 'docx',
          'path': source,
        }),
      );
      await app.drive(
        () => model.mutate({
          'op': 'importOffice',
          'path': source,
        }, refreshDocument: true),
      );
      final start = jsonDecode(jsonEncode(model.workspace['document']));
      Future<void> select(q.QuillController editor, int from, int to) async {
        editor.updateSelection(
          TextSelection(baseOffset: from, extentOffset: to),
          q.ChangeSource.local,
        );
        await t.pumpAndSettle();
      }

      Future<void> tap(String key) async {
        await t.tap(find.byKey(Key(key)).last);
        await t.pumpAndSettle();
      }

      Future<void> highlight(String code) async {
        await tap('document-highlight-menu');
        await tap('highlighter-$code');
      }

      Future<void> draftLink(String address, String tip) async {
        final revision = model.revision;
        await tap('draft-link');
        await t.enterText(find.byKey(const Key('link-address')), address);
        await t.enterText(find.byKey(const Key('link-tooltip')), tip);
        await tap('link-apply');
        expect(
          model.revision,
          revision,
          reason: 'Links only commit with the enclosing draft',
        );
      }

      Map run(Map document) => document['content'][0]['content'][0];
      Map attrs(Map node, String mark) => (node['marks'] as List).singleWhere(
        (m) => m['type'] == mark,
      )['attrs'];
      screen.documentKey.currentState!.requestEditorFocus();
      await select(screen.editor, 4, 0);
      await tap('document-font-size');
      await tap('document-custom-size');
      await t.enterText(find.byKey(const Key('document-font-entry')), '13.5');
      await tap('document-font-apply');
      await app.drive(screen.flush);
      final sized = jsonDecode(jsonEncode(model.workspace['document']));
      expect(attrs(run(sized), 'textStyle')['fontSize'], 13.5);
      await app.drive(() => screen.history(false));
      expect(model.workspace['document'], start);
      await app.drive(() => screen.history(true));
      expect(model.workspace['document'], sized);

      await select(screen.editor, 0, 4);
      await tap('document-highlight-menu');
      await tap('document-shading');
      await t.enterText(
        find.byKey(const Key('document-shading-hex')),
        '#F0AB12',
      );
      await tap('document-shading-apply');
      await app.drive(screen.flush);
      final shaded = jsonDecode(jsonEncode(model.workspace['document']));
      await highlight('#FFFF00');
      await app.drive(screen.flush);
      final marked = jsonDecode(jsonEncode(model.workspace['document']));
      expect(attrs(run(marked), 'textStyle')['shading'], '#F0AB12');
      expect(attrs(run(marked), 'highlight')['color'], '#FFFF00');
      await app.drive(() => screen.history(false));
      expect(model.workspace['document'], shaded);
      await app.drive(() => screen.history(true));
      expect(model.workspace['document'], marked);

      final cell = find.byKey(const ValueKey('table-cell-0-0')).first;
      await t.ensureVisible(cell);
      await t.tap(cell);
      await t.pumpAndSettle();
      q.QuillEditor dialog(Type type) => t.widget<q.QuillEditor>(
        find.descendant(
          of: find.byType(type),
          matching: find.byType(q.QuillEditor),
        ),
      );
      final table = dialog(DocumentTableDialog);
      table.focusNode.requestFocus();
      await select(table.controller, 0, 8);
      await tap('document-grow-font');
      await highlight('#00FFFF');
      await draftLink('example.org/rates?a=1&b=2', 'Rates & costs');
      await t.tap(find.byKey(const Key('table-apply')));
      await app.drive(screen.flush);
      final withTable = jsonDecode(jsonEncode(model.workspace['document']));
      await app.drive(() => screen.history(false));
      expect(model.workspace['document'], marked);
      await app.drive(() => screen.history(true));
      expect(model.workspace['document'], withTable);
      await t.tap(find.text('Layout').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('document-headers')));
      await app.until(
        () => find
            .descendant(
              of: find.byType(DocumentHeadersDialog),
              matching: find.byType(q.QuillEditor),
            )
            .evaluate()
            .isNotEmpty,
      );
      final header = dialog(DocumentHeadersDialog);
      header.focusNode.requestFocus();
      header.controller.replaceText(
        0,
        0,
        'Header',
        const TextSelection.collapsed(offset: 6),
      );
      await select(header.controller, 6, 0);
      await tap('document-shrink-font');
      await highlight('#00FF00');
      await draftLink('office@example.org', 'Contact the office');
      await t.tap(find.byKey(const Key('header-apply')));
      await app.until(
        () => find.byType(DocumentHeadersDialog).evaluate().isEmpty,
      );
      await app.drive(screen.flush);
      final complete = jsonDecode(jsonEncode(model.workspace['document']));
      expect(model.error, isNull);
      await app.drive(() => screen.history(false));
      expect(model.workspace['document'], withTable);
      await app.drive(() => screen.history(true));
      expect(model.workspace['document'], complete);

      app.picked = '${app.root.path}/Edited.docx';
      await app.command(WorkspaceFileCommand.saveAs);
      Future<void> check(CoreBridge bridge, Map document) async {
        final text = run(document);
        expect(text['text'], 'Plan');
        expect(attrs(text, 'textStyle')['fontSize'], 13.5);
        expect(attrs(text, 'textStyle')['shading'], '#F0AB12');
        expect(attrs(text, 'highlight')['color'], '#FFFF00');
        expect(document['content'][0]['content'][1]['text'], ' and progress');
        final cellText = run(
          document['content'][1]['content'][0]['content'][0],
        );
        expect(cellText['text'], 'Spending');
        expect(attrs(cellText, 'textStyle')['fontSize'], 14);
        expect(attrs(cellText, 'highlight')['color'], '#00FFFF');
        expect(attrs(cellText, 'link'), {
          'href': 'https://example.org/rates?a=1&b=2',
          'tooltip': 'Rates & costs',
        });
        final header = await app.drive(
          () => bridge.call({
            'op': 'documentHeaders',
            'section': 0,
            'kind': 'header',
            'variant': 'default',
          }),
        );
        final headerText = run(header['document']);
        expect(headerText['text'], 'Header');
        expect(attrs(headerText, 'textStyle')['fontSize'], 11);
        expect(attrs(headerText, 'highlight')['color'], '#00FF00');
        expect(attrs(headerText, 'link'), {
          'href': 'mailto:office@example.org',
          'tooltip': 'Contact the office',
        });
      }

      await check(model.core, complete);
      await app.stop();
      await app.launch();
      await check(
        app.screen.model.core,
        app.screen.model.workspace['document'],
      );
      final imported = CoreBridge();
      try {
        final result = await app.drive(
          () => imported.call({'op': 'importOffice', 'path': app.picked}),
        );
        await check(imported, result['workspace']['document']);
      } finally {
        await app.drive(imported.close);
      }
      expect(t.takeException(), isNull);
    },
  );
}
