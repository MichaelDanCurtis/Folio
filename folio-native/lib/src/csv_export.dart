import 'package:flutter/material.dart';

class CsvOptions {
  const CsvOptions({
    required this.delimiter,
    required this.bom,
    required this.protect,
  });
  final String delimiter;
  final bool bom;
  final bool protect;
  String get extension => delimiter == '\t' ? 'tsv' : 'csv';
}

Future<CsvOptions?> chooseCsvOptions(BuildContext context, String sheet) {
  var delimiter = ',';
  var bom = true;
  var protect = true;
  return showDialog<CsvOptions>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Export sheet as text'),
        content: SizedBox(
          width: 430,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  sheet,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Only this sheet’s calculated values will be exported, including hidden and filtered rows. '
                  'Dates use serial numbers. Other sheets, formulas, formatting, and comments stay in the workbook.',
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  key: const Key('csv-delimiter'),
                  initialValue: delimiter,
                  decoration: const InputDecoration(labelText: 'Separator'),
                  items: const [
                    DropdownMenuItem(value: ',', child: Text('Comma (.csv)')),
                    DropdownMenuItem(
                      value: ';',
                      child: Text('Semicolon (.csv)'),
                    ),
                    DropdownMenuItem(value: '\t', child: Text('Tab (.tsv)')),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => delimiter = value);
                  },
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  key: const Key('csv-encoding'),
                  value: bom,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include UTF-8 signature for Excel'),
                  subtitle: const Text('Clear for plain UTF-8.'),
                  onChanged: (value) => update(() => bom = value ?? true),
                ),
                CheckboxListTile(
                  key: const Key('csv-text'),
                  value: protect,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Protect text that looks like a formula'),
                  subtitle: const Text(
                    'Add an apostrophe before text beginning with =, +, - or @. Numeric values stay numeric.',
                  ),
                  onChanged: (value) => update(() => protect = value ?? true),
                ),
                if (!protect)
                  const Text(
                    'Spreadsheet apps may interpret untrusted text as formulas.',
                    style: TextStyle(color: Color(0xffa3312a)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('export-delimited'),
            onPressed: () => Navigator.pop(
              context,
              CsvOptions(delimiter: delimiter, bom: bom, protect: protect),
            ),
            child: const Text('Choose file…'),
          ),
        ],
      ),
    ),
  );
}
