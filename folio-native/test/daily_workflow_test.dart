// ignore_for_file: experimental_member_use
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as q;
import 'package:flutter_quill/src/editor_toolbar_controller_shared/clipboard/clipboard_service_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/document_codec.dart';
import 'package:folio_native/src/document_comments.dart';
import 'package:folio_native/src/document_page_layout.dart';
import 'package:folio_native/src/document_pdf.dart';
import 'package:folio_native/src/workspace_file_commands.dart';
import 'desktop_workflow.dart';
import 'document_clipboard.dart';

const _sheets = ['Summary', 'Sales', 'Payroll', 'Facilities', 'Other'];
const _plan = [0, 20000, 10000, 4000, 1000];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

Map<String, dynamic> _paragraph(
  String text, {
  bool heading = false,
  bool next = false,
}) => {
  'type': heading ? 'heading' : 'paragraph',
  'attrs': {
    if (heading) 'level': 1,
    'paragraphFormat': {
      'inherited': {},
      'direct': {'after': 100, if (next) 'pageBreakBefore': true},
    },
  },
  'content': [
    {'type': 'text', 'text': text},
  ],
};

List<Map> _month(int index, Map introduction) {
  final increment = 100 * (index + 1);
  final month = _months[index];
  return [
    if (index == 0) introduction,
    _paragraph('$month operating review', heading: true, next: index != 0),
    _paragraph(
      'Net income was ${5000 - 2 * increment} dollars. Higher sales covered only part of the extra expenses.',
    ),
    {
      'type': 'table',
      'attrs': {
        'columnWidths': [3000, 2300, 2300],
      },
      'content': [
        for (final row in [
          ['Category', 'Planned', 'Actual'],
          for (var j = 1; j < _sheets.length; j++)
            [_sheets[j], '${_plan[j]}', '${_plan[j] + increment}'],
        ])
          {
            'type': 'tableRow',
            'content': [
              for (final cell in row)
                {
                  'type': 'tableCell',
                  'attrs': {'colspan': 1, 'rowspan': 1},
                  'content': [_paragraph(cell)],
                },
            ],
          },
      ],
    },
    _paragraph('Follow-up'),
    {
      'type': 'bulletList',
      'content': [
        for (final task in [
          'Confirm $month invoices.',
          'Review staffing costs.',
        ])
          {
            'type': 'listItem',
            'content': [_paragraph(task)],
          },
      ],
    },
  ];
}

Future<void> _editIntroduction(DesktopWorkflow app) async {
  final tester = app.tester;
  final screen = app.screen;
  final original = ClipboardServiceProvider.instance;
  ClipboardServiceProvider.setInstance(TestDocumentClipboard());
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => switch (call.method) {
      'Clipboard.getData' => {'text': ' the budget.'},
      'Clipboard.hasStrings' => {'value': true},
      _ => null,
    },
  );
  addTearDown(() {
    ClipboardServiceProvider.setInstance(original);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  final field = tester.state<q.QuillRawEditorState>(
    find.byType(q.QuillRawEditor),
  );
  final initial = field.renderEditor.getLocalRectForCaret(
    const TextPosition(offset: 0),
  );
  await tester.tapAt(
    field.renderEditor.localToGlobal(initial.center),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  app.type('We recieved');
  expect(await app.drive(screen.editor.clipboardPaste), isTrue);
  messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  screen.editor.formatText(3, 8, q.Attribute.bold);
  await app.drive(screen.flush);
  final before = screen.model.workspace['document'];
  expect(nodeText(before), 'We recieved the budget.');
  await app.drive(screen.proofreading.checkNow);
  await app.until(() => !screen.proofreading.busy);
  expect(screen.proofreading.error, isNull);
  expect(screen.proofreading.issues.map((i) => i.text), contains('recieved'));
  final raw = tester.state<q.QuillRawEditorState>(
    find.byType(q.QuillRawEditor),
  );
  final rect = raw.renderEditor.getLocalRectForCaret(
    const TextPosition(offset: 6),
  );
  await tester.tapAt(
    raw.renderEditor.localToGlobal(rect.center),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  final divider = find.byKey(const Key('proofreading-menu-divider'));
  expect(divider, findsOneWidget);
  expect(
    tester.getRect(divider).top,
    greaterThan(tester.getRect(find.text('received')).bottom),
  );
  expect(find.text('Cut'), findsNothing);
  expect(find.text('Copy'), findsNothing);
  expect(
    tester.getRect(divider).bottom,
    lessThanOrEqualTo(tester.getRect(find.text('Select All')).top),
  );
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.down(tester.getCenter(find.text('received')));
  await tester.pump();
  await mouse.up();
  await app.drive(screen.flush);
  final after = screen.model.workspace['document'];
  expect(nodeText(after), 'We received the budget.');
  await app.drive(() => screen.history(false));
  expect(screen.model.workspace['document'], before);
  await app.drive(() => screen.history(true));
  expect(screen.model.workspace['document'], after);
  expect(
    screen.editor.document.toDelta().toJson().any(
      (op) => op['insert'] == 'received' && op['attributes']?['bold'] == true,
    ),
    isTrue,
  );
}

Future<void> _report(DesktopWorkflow app) async {
  await _editIntroduction(app);
  final model = app.screen.model;
  final intro = model.workspace['document']['content'][0] as Map;
  await app.drive(
    () => model.mutate({
      'op': 'document',
      'document': {
        'type': 'doc',
        'content': [for (var i = 0; i < 12; i++) ..._month(i, intro)],
      },
    }, refreshDocument: true),
  );
  await app.drive(
    () => model.mutate({
      'op': 'documentComment',
      'workspaceId': model.workspace['id'],
      'baseRevision': model.revision,
      'action': 'add',
      'author': 'Reviewer',
      'text': 'Check the sales figures.',
      'start': 3,
      'end': 11,
    }, refreshDocument: true),
  );
  await app.drive(app.screen.flush);
}

Future<void> _checkReport(DesktopWorkflow app, {bool external = false}) async {
  String task(String month) => external && month == 'December'
      ? 'Confirm December invoices and receipts.'
      : 'Confirm $month invoices.';
  final model = app.screen.model;
  final raw = app.tester.state<q.QuillRawEditorState>(
    find.byType(q.QuillRawEditor),
  );
  expect(
    raw.widget.config.focusNode.hasFocus,
    isTrue,
    reason: 'Keyboard input should return to the report',
  );
  final doc = model.workspace['document'];
  expect(nodeText(doc), startsWith('We received the budget.'));
  final blocks = doc['content'] as List;
  expect(blocks.where((n) => n['type'] == 'table'), hasLength(12));
  // DOCX imports list items as paragraphs with explicit numbering metadata.
  final bullets = <String>[];
  for (final block in blocks) {
    if (block['type'] == 'bulletList') {
      for (final item in block['content']) {
        bullets.add(nodeText(item));
      }
    } else if (block['attrs']?['numbering'] case final Map numbering) {
      final level = numbering['levels'][numbering['level']];
      expect(level['format'], 'bullet');
      bullets.add(nodeText(block));
    }
  }
  expect(bullets, [
    for (final month in _months) ...[task(month), 'Review staffing costs.'],
  ]);
  final comments = documentComments(doc);
  expect(comments, hasLength(external ? 2 : 1));
  if (external) {
    final other = comments.singleWhere((c) => c['start'] != 3);
    expect(other['messages'][0]['author'], 'Finance');
    expect(other['messages'][0]['text'], 'Include receipts.');
    expect(other['end'] - other['start'], task('December').length);
  }
  final comment = comments.singleWhere((c) => c['start'] == 3);
  expect(comment['start'], 3);
  expect(comment['end'], 11);
  expect(comment['messages'][0]['text'], 'Check the sales figures.');
  final preview = await app.drive(
    () => model.core.call({'op': 'documentPagePreview'}),
  );
  final layout = DocumentPageLayout.build(preview);
  try {
    expect(layout.pages, hasLength(12));
    for (var i = 0; i < 12; i++) {
      final page = layout.pages[i].visibleText.replaceAll(RegExp(r'\s+'), ' ');
      expect(page, contains('${_months[i]} operating review'));
      expect(page, contains('• ${task(_months[i])}'));
      expect(page, contains('• Review staffing costs.'));
      expect('•'.allMatches(page), hasLength(2));
      expect(page, contains('${5000 - 200 * (i + 1)} dollars'));
    }
  } finally {
    layout.dispose();
  }
}

Future<void> _budget(DesktopWorkflow app) async {
  await app.command(WorkspaceFileCommand.newTab);
  final book = app.screen;
  final model = book.model;
  await app.drive(() => book.filesReady);
  await app.drive(() => book.switchMode(true));
  final ids = <String>[];
  for (final name in _sheets) {
    if (ids.isNotEmpty) await app.drive(() => model.mutate({'op': 'addSheet'}));
    final id = model.sheets.last['id'] as String;
    await app.drive(
      () => book.changeSheetStructure({
        'action': 'rename',
        'name': name,
      }, target: id),
    );
    ids.add(id);
  }
  final cells = <Map>[];
  void row(int sheet, int number, List<String> data) {
    for (var i = 0; i < data.length; i++) {
      cells.add({
        'sheetId': ids[sheet],
        'address': '${'ABCDE'[i]}$number',
        'value': data[i],
      });
    }
  }

  row(0, 1, ['Month', 'Plan', 'Actual', 'Variance']);
  for (var j = 1; j < _sheets.length; j++) {
    row(j, 1, ['Month', 'Plan', 'Actual']);
    for (var i = 1; i <= 12; i++) {
      // Enter Sales in reverse order. Sorting it must recalculate Summary.
      final month = j == 1 ? 13 - i : i;
      row(j, i + 1, ['$month', '${_plan[j]}', '${_plan[j] + month * 100}']);
    }
  }
  for (var i = 2; i <= 13; i++) {
    row(0, i, [
      _months[i - 2],
      for (final col in ['B', 'C'])
        '=Sales!$col$i-Payroll!$col$i-Facilities!$col$i-Other!$col$i',
      '=C$i-B$i',
    ]);
  }
  row(0, 14, ['Year', '=SUM(B2:B13)', '=SUM(C2:C13)', '=C14-B14']);
  await app.drive(() => model.mutate({'op': 'cells', 'cells': cells}));
  book.sheetId = ids[1];
  Future<void> action(String op, Map<String, dynamic> data) => app.drive(
    () => model.mutate({
      'op': op,
      'sheetId': ids[1],
      'baseRevision': model.revision,
      ...data,
    }, refreshDocument: true),
  );
  expect(model.snapshot['calculated'][ids.first]['C2'], 5900);
  await action('sortRange', {
    'range': 'A1:C13',
    'headers': true,
    'keys': [
      {'column': 0, 'descending': false},
    ],
  });
  expect(model.snapshot['calculated'][ids.first]['C2'], 4800);
  await action('autoFilter', {'action': 'enable', 'range': 'A1:C13'});
  await action('autoFilter', {
    'action': 'filter',
    'column': 0,
    'rule': {
      'kind': 'values',
      'values': ['1', '2', '3'],
      'blank': false,
    },
  });
  await action('dataValidation', {
    'action': 'set',
    'range': 'B2:B13',
    'rule': {
      'type': 'whole',
      'formula1': '1',
      'formula2': '100000',
      'showErrorMessage': true,
      'errorStyle': 'stop',
    },
  });
  await app.drive(book.flush);
}

Future<void> _checkBudget(DesktopWorkflow app, {bool external = false}) async {
  final book = app.screen;
  final model = book.model;
  expect(
    book.sheetKey.currentState!.gridFocus.hasPrimaryFocus,
    isTrue,
    reason: 'Keyboard input should return to the worksheet',
  );
  expect(model.sheets.map((sheet) => sheet['name']), _sheets);
  final summary = model.sheets.first;
  final sales = model.sheets[1];
  final calculated = model.snapshot['calculated'][summary['id']];
  for (var i = 1; i <= 12; i++) {
    final adjustment = external && i == 12 ? 100 : 0;
    expect(sales['cells']['A${i + 1}'], '$i');
    expect(sales['cells']['C${i + 1}'], '${20000 + i * 100 + adjustment}');
    expect(calculated['C${i + 1}'], 5000 - i * 200 + adjustment);
  }
  expect(calculated['B14'], 60000);
  expect(calculated['C14'], external ? 44500 : 44400);
  expect(calculated['D14'], external ? -15500 : -15600);
  if (external) {
    expect(sales['autoFilter']['filteredRows'], isEmpty);
    expect(sales['hiddenRows'] ?? [], isEmpty);
  } else {
    expect(sales['autoFilter']['filteredRows'], [
      for (var i = 5; i <= 13; i++) i,
    ]);
  }
  final version = model.revision;
  await app.drive(
    () => expectLater(
      model.core.call({
        'op': 'enterCell',
        'sheetId': sales['id'],
        'address': 'B2',
        'value': '-1',
        'baseRevision': version,
      }),
      throwsStateError,
    ),
  );
  final fresh = await app.drive(() => model.core.call({'op': 'get'}));
  expect(fresh['workspace']['revision'], version);
  expect(fresh['workspace']['sheets'][1]['cells']['B2'], '20000');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CoreBridge.initialize);
  testWidgets(
    'M1 Microsoft Open XML SDK copies restore review anchors, filters and uncached formulas',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final folder =
          Platform.environment['FOLIO_EDITED_INPUT'] ??
          'test/fixtures/daily-exchange';
      final report = File(
        '$folder/Edited.docx',
      ).copySync('${app.root.path}/Edited.docx');
      final budget = File(
        '$folder/Edited.xlsx',
      ).copySync('${app.root.path}/Edited.xlsx');
      final originalReport = report.readAsBytesSync();
      final originalBudget = budget.readAsBytesSync();
      app.picked = report.path;
      await app.command(WorkspaceFileCommand.open);
      expect(app.screen.activeWorkingFile?.path, report.path);
      await _checkReport(app, external: true);
      app.picked = budget.path;
      await app.command(WorkspaceFileCommand.openInNewTab);
      expect(app.screen.activeWorkingFile?.path, budget.path);
      await _checkBudget(app, external: true);
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      expect(report.readAsBytesSync(), originalReport);
      expect(budget.readAsBytesSync(), originalBudget);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );
  testWidgets(
    'M1 daily report and budget survive Save As, Quit, restart and Office reimport',
    (tester) async {
      final app = DesktopWorkflow(tester);
      await app.start();
      final report = '${app.root.path}/Report.docx';
      final budget = '${app.root.path}/Budget.xlsx';
      final pdf = '${app.root.path}/Report.pdf';
      await _report(app);
      await _checkReport(app);
      app.picked = report;
      await app.command(WorkspaceFileCommand.saveAs);
      expect(app.screen.activeWorkingFile?.path, report);
      await app.drive(() => exportDocumentPdf(app.screen.model, pdf));
      await _budget(app);
      await _checkBudget(app);
      app.picked = budget;
      await app.command(WorkspaceFileCommand.saveAs);
      expect(app.screen.activeWorkingFile?.path, budget);
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      await app.stop();
      await app.launch();
      expect(app.host.tabs, hasLength(2));
      expect(app.host.tabs.every((t) => !t.hasChanges), isTrue);
      expect(app.screen.activeWorkingFile?.path, budget);
      expect(app.screen.sheetId, app.screen.model.sheets[1]['id']);
      await _checkBudget(app);
      await app.select(0);
      expect(app.screen.activeWorkingFile?.path, report);
      await _checkReport(app);

      // Discard both tabs before importing. A session restore alone would
      // only test the recovery files and could hide an Office export failure.
      await app.command(WorkspaceFileCommand.closeTab);
      await app.command(WorkspaceFileCommand.newTab);
      await app.select(0);
      await app.command(WorkspaceFileCommand.closeTab);
      app.picked = report;
      await app.command(WorkspaceFileCommand.open);
      expect(app.screen.activeWorkingFile?.path, report);
      await _checkReport(app);
      app.picked = budget;
      await app.command(WorkspaceFileCommand.openInNewTab);
      expect(app.screen.activeWorkingFile?.path, budget);
      await _checkBudget(app);
      expect(await app.drive(app.host.prepareCloseAll), isTrue);
      final output = Platform.environment['FOLIO_DAILY_OUTPUT'];
      if (output != null && output.isNotEmpty) {
        final directory = Directory(output);
        expect(
          directory.existsSync(),
          isFalse,
          reason: 'Use a fresh output directory.',
        );
        directory.createSync(recursive: true);
        for (final file in [report, budget, pdf]) {
          File(file).copySync('$output/${File(file).uri.pathSegments.last}');
        }
      }
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
