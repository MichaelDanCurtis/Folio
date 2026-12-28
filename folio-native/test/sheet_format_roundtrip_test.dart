import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/core.dart';
import 'package:folio_native/src/sheet_borders.dart';
import 'package:folio_native/src/sheet_fills.dart';

/// scripts/verification/verify_cell_formats.py reads both exports independently.
void main() {
  test(
    'Folio and XLSX retain the ribbon catalog across engine restarts',
    () async {
      final folder = Directory(
        '${Directory.current.path}/build/verification/cell-formats',
      );
      await folder.create(recursive: true);
      await CoreBridge.initialize();
      final core = CoreBridge();
      final blank = await core.call({'op': 'new', 'blank': true});
      final id = blank['workspace']['sheets'][0]['id'];
      final specs = <Object>[
        for (final pattern in fillPatterns.keys)
          {
            'type': 'pattern',
            'pattern': pattern,
            'foreground': '#00506A',
            'background': '#D1F1F4',
          },
        for (final type in ['linear', 'path'])
          {
            'type': type,
            if (type == 'linear')
              'degree': 37.5
            else ...{
              'left': .25,
              'right': .75,
              'top': .125,
              'bottom': .875,
            },
            'stops': [
              {'position': 0.0, 'color': '#051224'},
              {'position': .375, 'color': '#FFEEDD'},
              {'position': 1.0, 'color': '#008855'},
            ],
          },
      ];
      for (var i = 0; i < specs.length; i++) {
        await core.call({
          'op': 'formatCells',
          'sheetId': id,
          'addresses': ['A${i + 1}', 'B${i + 1}'],
          'style': {'fill': specs[i], 'numFmt': '0.0000', 'italic': true},
        });
        if (i < borderLineStyles.length) {
          await core.call({
            'op': 'borderCells',
            'sheetId': id,
            'range': 'A${i + 1}:B${i + 1}',
            'preset': 'bottom',
            'line': borderLineStyles[i].$1,
            'color': '#AB196A',
          });
        }
      }
      Future<void> export(String name) async {
        await core.call({
          'op': 'exportOffice',
          'format': 'xlsx',
          'path': '${folder.path}/$name.xlsx',
        });
      }

      void verify(Map state) {
        final styles = state['workspace']['sheets'][0]['cellStyles'];
        for (var i = 0; i < specs.length; i++) {
          for (final column in ['A', 'B']) {
            final style = styles['$column${i + 1}'];
            expect(style['fill'], specs[i]);
            expect(style['numFmt'], '0.0000');
            expect(style['italic'], true);
            if (i < borderLineStyles.length) {
              expect(style['border']['bottom'], {
                'style': borderLineStyles[i].$1,
                'color': '#AB196A',
              });
            }
          }
        }
      }

      final path = '${folder.path}/styles.folio';
      await core.call({'op': 'save', 'path': path});
      await core.call({'op': 'new', 'blank': true});
      verify(await core.call({'op': 'load', 'path': path}));
      await export('catalog');
      await core.call({'op': 'new', 'blank': true});
      verify(
        await core.call({
          'op': 'importOffice',
          'path': '${folder.path}/catalog.xlsx',
        }),
      );
      // An unrelated edit in a decorated cell must keep all original fill stops.
      await core.call({
        'op': 'formatCells',
        'sheetId': 'office-1',
        'addresses': ['A19'],
        'style': {'bold': true},
      });
      await export('edited');
      await core.call({'op': 'new', 'blank': true});
      verify(
        await core.call({
          'op': 'importOffice',
          'path': '${folder.path}/edited.xlsx',
        }),
      );
    },
  );
}
