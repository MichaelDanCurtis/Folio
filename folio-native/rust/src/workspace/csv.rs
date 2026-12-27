//! Calculated values from one worksheet. Nothing in a CSV binds the working
//! file or changes the document, workbook, or Undo history.
use super::{address, parse_address, text, Core};
use crate::data_validation::value_text;
use serde_json::{json, Value};

impl Core {
    pub(super) fn export_csv(&self, request: &Value) -> Result<Value, String> {
        if self.calculator.error.is_some() {
            return Err("Resolve the calculation error before exporting values.".into());
        }
        let id = text(request, "sheetId")?;
        let sheet = self.workspace["sheets"]
            .as_array()
            .unwrap()
            .iter()
            .find(|s| s["id"] == id)
            .ok_or("Sheet not found")?;
        if request
            .get("baseRevision")
            .is_some_and(|rev| *rev != self.workspace["revision"])
        {
            return Err("The workbook changed. Review it and export again.".into());
        }
        let delimiter = match request.get("delimiter").map(Value::as_str) {
            None | Some(Some(",")) => ',',
            Some(Some(";")) => ';',
            Some(Some("\t")) => '\t',
            _ => return Err("Choose comma, semicolon, or tab.".into()),
        };
        let csv = encode(
            &sheet["cells"],
            &self.calculator.values[id],
            delimiter,
            request["bom"] == true,
            request["protectText"] == true,
        )?;
        if request.get("path").is_some() {
            let path = text(request, "path")?;
            let ext = std::path::Path::new(path)
                .extension()
                .and_then(|v| v.to_str())
                .unwrap_or_default();
            if !ext.eq_ignore_ascii_case("csv") && !ext.eq_ignore_ascii_case("tsv") {
                return Err("Choose a .csv or .tsv filename.".into());
            }
            crate::office::write_bytes(path, csv.text.as_bytes())?;
            Ok(
                json!({"rows":csv.rows,"columns":csv.columns,"protected":csv.protected,
                "bytes":csv.text.len()}),
            )
        } else {
            Ok(
                json!({"text":csv.text,"rows":csv.rows,"columns":csv.columns,
                "protected":csv.protected}),
            )
        }
    }
}

struct Export {
    text: String,
    rows: usize,
    columns: usize,
    protected: usize,
}

fn encode(
    raw: &Value,
    calculated: &Value,
    sep: char,
    bom: bool,
    protect: bool,
) -> Result<Export, String> {
    let mut rows = 0;
    let mut columns = 0;
    // Formula spills and array results need not have a raw input.
    for map in [raw, calculated].into_iter().filter_map(Value::as_object) {
        for (at, value) in map {
            if value.is_null() || value == "" {
                continue;
            }
            let (r, c) = parse_address(at)?;
            rows = rows.max(r + 1);
            columns = columns.max(c + 1);
        }
    }
    if rows.saturating_mul(columns) > 2_000_000 {
        return Err("CSV export exceeds two million cells. Use XLSX for sparse sheets.".into());
    }
    let mut text = String::new();
    if bom {
        text.push('\u{feff}');
    }
    let mut protected = 0;
    for r in 0..rows {
        if r > 0 {
            text.push_str("\r\n");
        }
        for c in 0..columns {
            if c > 0 {
                text.push(sep);
            }
            let value = &calculated[address(r, c)];
            let field = value_text(value);
            let quoted = field.contains([sep, '"', '\n', '\r']);
            if quoted {
                text.push('"');
            }
            // CSV has no text type. Prefix expression-looking *strings* on
            // request, while keeping numeric negatives numeric. This includes
            // text returned by a formula and ignores leading whitespace.
            if protect
                && value.is_string()
                && field
                    .trim_start_matches(|ch: char| {
                        ch.is_whitespace() || ch.is_control() || ch == '\u{feff}'
                    })
                    .starts_with(['=', '+', '-', '@'])
            {
                text.push('\'');
                protected += 1;
            }
            if field.contains('"') {
                text.push_str(&field.replace('"', "\"\""));
            } else {
                text.push_str(&field);
            }
            if quoted {
                text.push('"');
            }
            if text.len() > 128_000_000 {
                return Err("CSV exceeds 128 MB. Export a smaller sheet or use XLSX.".into());
            }
        }
    }
    Ok(Export {
        text,
        rows,
        columns,
        protected,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn values_and_text_are_quoted_independently_of_the_delimiter() {
        let cells = json!({"A1":"say \"hello\", José","B1":"first\r\nsecond","C1":"€4;5","E2":"😀\t示例",
            "A2":true,"B2":false,"C2":-3.75,"D2":"#DIV/0!"});
        let comma = encode(&cells, &cells, ',', false, false).unwrap();
        assert_eq!(comma.text,"\"say \"\"hello\"\", José\",\"first\r\nsecond\",€4;5,,\r\nTRUE,FALSE,-3.75,#DIV/0!,😀\t示例");
        let semi = encode(&cells, &cells, ';', true, false).unwrap();
        assert!(semi.text.starts_with('\u{feff}'));
        assert!(semi.text.contains(";\"€4;5\";;\r\n"));
        let tab = encode(&cells, &cells, '\t', false, false).unwrap();
        assert!(tab.text.ends_with("\t\"😀\t示例\""));
        assert!(encode(&json!({}), &json!({}), ',', false, true)
            .unwrap()
            .text
            .is_empty());
    }

    #[test]
    fn protection_is_explicit_and_keeps_negative_numbers_numeric() {
        let cells = json!({"A1":" =1+1","A2":"-4","A3":-4,"A4":"@name","A5":"+one",
                        "A6":"\t=3,4","A7":"ordinary","A8":"\u{feff}-2"});
        let safe = encode(&cells, &cells, ',', false, true).unwrap();
        assert_eq!(safe.protected, 6);
        assert_eq!(
            safe.text,
            "' =1+1\r\n'-4\r\n-4\r\n'@name\r\n'+one\r\n\"'\t=3,4\"\r\nordinary\r\n'\u{feff}-2"
        );
        let raw = encode(&cells, &cells, ',', false, false).unwrap();
        assert_eq!(raw.protected, 0);
        assert!(raw.text.starts_with(" =1+1\r\n-4\r\n-4"));
    }

    #[test]
    fn include_spilled_cells_beyond_the_input_bounds_and_reject_bad_requests() {
        let mut c = Core::new();
        c.dispatch(json!({"op":"new","blank":true})).unwrap();
        let id = c.workspace["sheets"][0]["id"].clone();
        c.dispatch(json!({"op":"cells","cells":[
            {"sheetId":id,"address":"A1","value":"=SEQUENCE(3,2)"},
            {"sheetId":id,"address":"C1","value":"=TRUE()"},
            {"sheetId":id,"address":"D1","value":"=1/0"}]}))
            .unwrap();
        let before = c.workspace.clone();
        let result = c.dispatch(json!({"op":"exportCsv","sheetId":id})).unwrap();
        assert_eq!(result["text"], "1,2,TRUE,#DIV/0!\r\n3,4,,\r\n5,6,,");
        assert_eq!(result["columns"], 4);
        assert_eq!(result["rows"], 3);
        assert_eq!(c.workspace, before);
        for r in [
            json!({"sheetId":"gone"}),
            json!({"sheetId":id,"baseRevision":9999}),
            json!({"sheetId":id,"delimiter":"|"}),
            json!({"sheetId":id,"path":"wrong.xlsx"}),
        ] {
            let mut r = r;
            r["op"] = json!("exportCsv");
            assert!(c.dispatch(r).is_err());
        }
        assert!(encode(&json!({"XFD500":"sparse"}), &json!({}), ',', false, true).is_err());
        assert_eq!(before, c.workspace);
    }
}
