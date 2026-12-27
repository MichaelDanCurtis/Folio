//! Formula dependencies are inspected before the destination is built. Only
//! expressions with a known binding can travel between workbooks.
use super::*;
use ironcalc_base::{
    expressions::{
        lexer::{Lexer, LexerMode},
        token::TokenType,
    },
    language::get_default_language,
    locale::get_default_locale,
};

#[derive(Default)]
pub(super) struct Uses {
    pub sheets: BTreeSet<String>,
    pub names: BTreeSet<String>,
    pub tables: BTreeSet<String>,
}

impl Uses {
    pub fn collect(&mut self, text: &str) -> Result<(), String> {
        if text.is_empty() {
            return Ok(());
        }
        if crate::xlsx_names::refers_elsewhere(text) {
            return Err("This formula links to a different file. External workbook links cannot be transferred yet.".into());
        }
        if !crate::sheet_spans::protect(text).1.is_empty() {
            return Err("A 3-D reference spans several sheets. Copy the range instead.".into());
        }
        for r in crate::table_refs::references(text)? {
            if !r.table.is_empty() {
                self.tables.insert(r.table.to_lowercase());
            }
        }
        let (protected, tables) = crate::table_refs::protect(text)?;
        let offsets: Vec<_> = protected
            .char_indices()
            .map(|(at, _)| at)
            .chain([protected.len()])
            .collect();
        let mut lex = Lexer::new(
            &protected,
            LexerMode::A1,
            get_default_locale(),
            get_default_language(),
        );
        loop {
            let start = lex.get_position();
            let token = lex.next_token();
            if token == TokenType::EOF {
                break;
            }
            let end = lex.get_position();
            if end <= start || end as usize >= offsets.len() {
                return Err("Could not read a formula safely.".into());
            }
            match token {
                TokenType::Reference {
                    sheet: Some(sheet), ..
                }
                | TokenType::Range {
                    sheet: Some(sheet), ..
                } => {
                    self.sheets.insert(sheet.to_lowercase());
                }
                TokenType::Ident(name) => {
                    let function = protected[offsets[end as usize]..]
                        .trim_start()
                        .starts_with('(');
                    let lower = name.to_lowercase();
                    if function
                        && matches!(
                            lower.rsplit('.').next(),
                            Some("indirect" | "evaluate" | "hyperlink")
                        )
                    {
                        return Err("A formula builds a reference from text. Folio cannot check where it would point after transfer.".into());
                    }
                    if name.contains('!') {
                        return Err(
                            "A formula qualifies a name with a worksheet. Copy a range instead."
                                .into(),
                        );
                    }
                    // A LAMBDA with a defined name is also a dependency.
                    if function || !tables.iter().any(|(n, _)| n == &name) {
                        self.names.insert(lower);
                    }
                }
                TokenType::Illegal(_) | TokenType::Bang | TokenType::Colon => {
                    return Err(
                        "A formula has reference syntax that cannot be transferred safely.".into(),
                    );
                }
                _ => {}
            }
        }
        Ok(())
    }

    pub fn xml(&mut self, xml: &str) -> Result<(), String> {
        let doc = parse(xml)?;
        for node in doc.descendants().filter(|n| n.is_element()) {
            if is_expression(node) {
                self.collect(node.text().unwrap_or(""))?;
            }
            if let Some(value) = formula_attribute(node) {
                self.collect(value.value())?;
            }
        }
        Ok(())
    }
}

pub(super) fn formula_attribute<'a, 'i>(
    n: roxmltree::Node<'a, 'i>,
) -> Option<roxmltree::Attribute<'a, 'i>> {
    if n.has_tag_name((S, "cfvo")) && attr(n, "type") == Some("formula") {
        n.attribute_node("val")
    } else {
        None
    }
}

pub(super) fn is_expression(n: roxmltree::Node) -> bool {
    n.is_element()
        && matches!(
            n.tag_name().name(),
            "f" | "formula"
                | "formula1"
                | "formula2"
                | "calculatedColumnFormula"
                | "totalsRowFormula"
        )
}

/// An insertion between the endpoints of an existing 3-D formula would
/// silently start counting values from another workbook.
pub(super) fn guard_insertion(
    pkg: &Package,
    workspace: &Value,
    names: &[String],
    position: usize,
) -> Result<(), String> {
    if position == 0 || position == names.len() {
        return Ok(());
    }
    let check = |text: &str| -> Result<(), String> {
        if !text.contains('!') || !text.contains(':') {
            return Ok(());
        }
        let index = |value: &str| {
            names
                .iter()
                .position(|s| s.to_lowercase() == value.to_lowercase())
        };
        for (_, span, _) in crate::sheet_spans::protect(text).1 {
            if let (Some(a), Some(b)) = (index(&span.first), index(&span.last)) {
                if a.min(b) < position && position <= a.max(b) {
                    return Err(format!(
                        "Inserting here would change the destination’s 3-D reference {}. Choose a position outside that span, such as the end.",
                        span.text()
                    ));
                }
            }
        }
        Ok(())
    };
    let check_part = |part: &str| -> Result<(), String> {
        let xml = pkg.text(part)?;
        if !xml.contains('!') && !xml.contains("&#") {
            return Ok(());
        }
        let doc = parse(xml)?;
        for node in doc.descendants().filter(|n| n.is_element()) {
            if is_expression(node) {
                check(node.text().unwrap_or_default())?;
            }
            if let Some(value) = formula_attribute(node) {
                check(value.value())?;
            }
        }
        Ok(())
    };
    for (_, _, expr) in crate::xlsx::defined_names(&parse(pkg.text(BOOK)?)?) {
        check(&expr)?;
    }
    for sheet in workspace["sheets"].as_array().unwrap() {
        let path = path(sheet)?;
        check_part(path)?;
        for (_, kind, part) in crate::xlsx_structure::relationships(pkg, path)? {
            if kind == "table" {
                check_part(&part)?;
            }
        }
    }
    Ok(())
}

pub(super) fn guard_removal(
    pkg: &Package,
    workspace: &Value,
    index: usize,
    source: &Value,
) -> Result<(), String> {
    let sheets = workspace["sheets"].as_array().unwrap();
    if sheets.len() < 2 {
        return Err(
            "Keep at least one worksheet in the source workbook. Choose Copy instead.".into(),
        );
    }
    fn contains_link(node: &Value, sheet: &Value) -> bool {
        (node["type"] == "workbookBlock" && node["attrs"]["sheetId"] == sheet["id"])
            || node["content"]
                .as_array()
                .is_some_and(|items| items.iter().any(|n| contains_link(n, sheet)))
    }
    if contains_link(&workspace["document"], source) {
        return Err(
            "The document uses this worksheet. Choose Copy to keep the document linked.".into(),
        );
    }
    let wb = parse(pkg.text(BOOK)?)?;
    if !wb
        .descendants()
        .filter(|n| n.has_tag_name((S, "sheet")))
        .enumerate()
        .any(|(i, s)| i != index && matches!(attr(s, "state"), None | Some("visible")))
    {
        return Err("Keep a visible worksheet in the source workbook. Choose Copy instead.".into());
    }
    let name = source["name"].as_str().unwrap().to_lowercase();
    let tables = table_names(source);
    let mut uses = Uses::default();
    for (i, s) in sheets.iter().enumerate().filter(|(i, _)| *i != index) {
        let path = path(s)?;
        let xml = pkg.text(path)?;
        uses.xml(xml)
            .map_err(|e| format!("Check {} before moving. {e}", s["name"].as_str().unwrap()))?;
        for link in parse(xml)?
            .descendants()
            .filter(|n| n.has_tag_name((S, "hyperlink")))
        {
            if let Some(loc) = attr(link, "location") {
                uses.collect(loc)?;
            }
        }
        for (_, kind, part) in crate::xlsx_structure::relationships(pkg, path)? {
            if kind == "table" {
                uses.xml(pkg.text(&part)?)?;
            }
        }
        if uses.sheets.contains(&name) {
            return Err(format!(
                "{} still refers to this worksheet. Choose Copy to keep the formulas working.",
                sheets[i]["name"].as_str().unwrap()
            ));
        }
    }
    for (key, scope, expression) in crate::xlsx::defined_names(&wb) {
        if scope == Some(index as u32) {
            continue;
        }
        let mut definition = Uses::default();
        definition.collect(&expression)?;
        if definition.sheets.contains(&name)
            || definition
                .tables
                .iter()
                .chain(&definition.names)
                .any(|n| tables.contains(n))
        {
            return Err(format!("The name {key} still refers to this worksheet. Choose Copy or update the name first."));
        }
    }
    for part in pkg
        .entries
        .keys()
        .filter(|p| p.starts_with("xl/charts/") && p.ends_with(".xml"))
    {
        uses.xml(pkg.text(part)?)?;
    }
    if uses.sheets.contains(&name)
        || uses
            .tables
            .iter()
            .chain(&uses.names)
            .any(|n| tables.contains(n))
    {
        return Err(
            "A chart or formula still uses this sheet or one of its tables. Choose Copy instead."
                .into(),
        );
    }
    Ok(())
}

impl Plan {
    pub(super) fn rewrite(&self, text: &str) -> Result<String, String> {
        let mut new = if self.old == self.name {
            text.to_owned()
        } else {
            crate::sheet_duplicate::retarget(text, &self.old, &self.name)
        };
        for (old, name) in &self.tables {
            if old != name {
                new = crate::table_refs::rename_table(&new, old, name)?;
            }
        }
        Ok(new)
    }
}
