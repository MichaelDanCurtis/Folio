//! A move follows the cells being moved, including absolute references.
//! Replace only the affected tokens so literals, spaces, structured references
//! and function names survive without round-tripping a parsed expression.
use super::Move;
use crate::{formula::address, tables::Area};
use ironcalc_base::{
    expressions::{
        lexer::{Lexer, LexerMode},
        token::TokenType,
        types::ParsedReference,
    },
    language::get_default_language,
    locale::get_default_locale,
};

fn qualified(sheet: &str) -> String {
    format!("'{}'!", sheet.replace('\'', "''"))
}

fn coordinates(p: &ParsedReference) -> Result<(usize, usize), String> {
    let row = usize::try_from(p.row).ok().and_then(|n| n.checked_sub(1));
    let col = usize::try_from(p.column)
        .ok()
        .and_then(|n| n.checked_sub(1));
    row.zip(col)
        .ok_or_else(|| "Could not read a reference. Nothing moved.".into())
}

impl Move<'_> {
    fn translated(&self, p: &ParsedReference) -> Result<String, String> {
        let (r, c) = coordinates(p)?;
        let (row, col) = self.offset(r, c);
        let a = address(row, col);
        let i = a.find(|c: char| c.is_ascii_digit()).unwrap();
        Ok(format!(
            "{}{}{}{}",
            if p.absolute_column { "$" } else { "" },
            &a[..i],
            if p.absolute_row { "$" } else { "" },
            &a[i..]
        ))
    }

    fn reference(
        &self,
        text: &str,
        origin: usize,
        owner: usize,
        sheet: Option<&str>,
        left: &ParsedReference,
        right: Option<&ParsedReference>,
    ) -> Result<Option<String>, String> {
        let source = self.name(self.source);
        let on_source = sheet.map_or(origin == self.source, |s| {
            s.to_lowercase() == source.to_lowercase()
        });
        if on_source {
            let (r, c) = coordinates(left)?;
            let (r2, c2) = coordinates(right.unwrap_or(left))?;
            if self.from.contains(r, c) && self.from.contains(r2, c2) {
                let mut result = if sheet.is_some() || owner != self.target {
                    qualified(self.name(self.target))
                } else {
                    String::new()
                };
                result.push_str(&self.translated(left)?);
                if let Some(right) = right {
                    result.push(':');
                    result.push_str(&self.translated(right)?);
                }
                return Ok(Some(result));
            }
        }
        // A moved formula still reads its original neighbours. Do not turn a
        // reference to e.g. A7 into a reference to A7 on the receiving sheet.
        if origin != owner && sheet.is_none() {
            return Ok(Some(qualified(self.name(origin)) + text));
        }
        Ok(None)
    }

    pub(super) fn rewrite(
        &self,
        expression: &str,
        origin: usize,
        owner: usize,
    ) -> Result<String, String> {
        if expression.is_empty() {
            return Ok(String::new());
        }
        let (no_spans, spans) = crate::sheet_spans::protect(expression);
        for (_, span, _) in &spans {
            let index = |name: &str| {
                self.sheets
                    .iter()
                    .position(|s| s["name"].as_str().unwrap().to_lowercase() == name.to_lowercase())
            };
            if let (Some(first), Some(last)) = (index(&span.first), index(&span.last)) {
                if (first.min(last)..=first.max(last)).contains(&self.source)
                    && Area::parse(&span.reference).is_ok_and(|a| self.encloses(a))
                {
                    return Err("A 3-D formula uses the cut range. Nothing moved.".into());
                }
            }
        }
        let (text, tables) = crate::table_refs::protect(&no_spans)?;
        let offsets: Vec<_> = text
            .char_indices()
            .map(|(n, _)| n)
            .chain([text.len()])
            .collect();
        let mut lex = Lexer::new(
            &text,
            LexerMode::A1,
            get_default_locale(),
            get_default_language(),
        );
        let mut edits = Vec::new();
        loop {
            let start = lex.get_position() as usize;
            let token = lex.next_token();
            if token == TokenType::EOF {
                break;
            }
            let end = lex.get_position() as usize;
            if end <= start || end >= offsets.len() {
                return Err("Could not read a formula safely. Nothing moved.".into());
            }
            let raw = &text[offsets[start]..offsets[end]];
            let token_text = raw.trim();
            let begin = offsets[start] + raw.len() - raw.trim_start().len();
            let function = text[offsets[end]..].trim_start().starts_with('(');
            let changed = match token {
                TokenType::Reference {
                    sheet,
                    row,
                    column,
                    absolute_row,
                    absolute_column,
                } => {
                    if sheet.is_none() && function {
                        continue;
                    }
                    self.reference(
                        token_text,
                        origin,
                        owner,
                        sheet.as_deref(),
                        &ParsedReference {
                            row,
                            column,
                            absolute_row,
                            absolute_column,
                        },
                        None,
                    )?
                }
                TokenType::Range { sheet, left, right } => self.reference(
                    token_text,
                    origin,
                    owner,
                    sheet.as_deref(),
                    &left,
                    Some(&right),
                )?,
                TokenType::Ident(name) if origin != owner && !function && !name.contains('!') => {
                    let local = |idx| self.locals.contains(&(idx, name.to_lowercase()));
                    if local(origin) {
                        Some(qualified(self.name(origin)) + token_text)
                    } else if local(owner) {
                        let sheet = self.name(owner);
                        return Err(format!("A local name on {sheet} would change the meaning of {name}. Nothing moved."));
                    } else {
                        None
                    }
                }
                TokenType::Illegal(_) | TokenType::Colon | TokenType::Bang => {
                    return Err(
                        "A formula uses reference syntax Folio cannot move safely. Nothing moved."
                            .into(),
                    )
                }
                _ => None,
            };
            if let Some(replacement) = changed {
                edits.push((begin..begin + token_text.len(), replacement));
            }
        }
        if edits.is_empty() {
            return Ok(expression.to_string());
        }
        let updated = crate::table_refs::restore(crate::table_refs::replace(&text, edits), tables);
        Ok(crate::table_refs::restore(
            updated,
            crate::sheet_spans::as_written(spans),
        ))
    }
}
