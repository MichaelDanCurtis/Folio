//! Folio: GETPIVOTDATA reads a saved, rectangular PivotTable view. No
//! aggregation, cache refresh, network access, or guesswork about totals.
use crate::{
    calc_result::CalcResult,
    constants::{LAST_COLUMN, LAST_ROW},
    expressions::{parser::Node, token::Error, types::CellReferenceIndex},
    model::{CellOrRange, Model},
};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct PivotField {
    pub name: String,
    pub caption: Option<String>,
}
impl PivotField {
    fn matches(&self, text: &str) -> bool {
        self.name.to_lowercase() == text
            || self
                .caption
                .as_ref()
                .is_some_and(|c| c.to_lowercase() == text)
    }
    fn valid(&self) -> bool {
        !self.name.is_empty()
            && self.name.len() <= 1024
            && self
                .caption
                .as_ref()
                .is_none_or(|s| !s.is_empty() && s.len() <= 1024)
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct PivotAxis {
    pub field: PivotField,
    pub has_total: bool,
}

/// Sheet index is zero based. All worksheet coordinates are one based.
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct PivotView {
    #[serde(skip)]
    pub sheet: u32,
    pub top: i32,
    pub left: i32,
    pub bottom: i32,
    pub right: i32,
    pub data_row: i32,
    pub data_col: i32,
    pub rows: Option<PivotAxis>,
    pub columns: Option<PivotAxis>,
    pub measure: PivotField,
}

impl PivotView {
    pub fn valid(&self) -> bool {
        fn axis_valid(
            start: i32,
            data: i32,
            end: i32,
            limit: i32,
            axis: &Option<PivotAxis>,
        ) -> bool {
            1 <= start
                && start <= data
                && data <= end
                && end <= limit
                && match axis {
                    Some(a) => a.field.valid() && (!a.has_total || data < end),
                    None => data == end,
                }
        }
        self.measure.valid()
            && axis_valid(self.top, self.data_row, self.bottom, LAST_ROW, &self.rows)
            && axis_valid(
                self.left,
                self.data_col,
                self.right,
                LAST_COLUMN,
                &self.columns,
            )
            && (self.rows.is_none() || self.left < self.data_col)
            && (self.columns.is_none() || self.top < self.data_row)
            && self.bottom - self.data_row + self.right - self.data_col <= 100_000
    }
}

fn item_matches(actual: &CalcResult, requested: &CalcResult) -> bool {
    match (actual, requested) {
        (CalcResult::String(a), CalcResult::String(b)) => a.to_lowercase() == b.to_lowercase(),
        (CalcResult::Boolean(a), CalcResult::Boolean(b)) => a == b,
        (CalcResult::Number(a), CalcResult::Number(b)) => a == b,
        _ => false,
    }
}

impl Model<'_> {
    pub fn set_pivot_views(&mut self, views: Vec<PivotView>) {
        self.pivot_views = views
            .into_iter()
            .filter(|view| view.valid() && (view.sheet as usize) < self.workbook.worksheets.len())
            .collect();
    }

    fn pivot_index(
        &mut self,
        view: &PivotView,
        rows: bool,
        item: Option<CalcResult>,
    ) -> Option<i32> {
        let (axis, start, end) = if rows {
            (&view.rows, view.data_row, view.bottom)
        } else {
            (&view.columns, view.data_col, view.right)
        };
        let Some(axis) = axis else { return Some(start) };
        let Some(item) = item else {
            return axis.has_total.then_some(end);
        };
        // Only the visible field labels participate. A missing or duplicate
        // label is ambiguous, and a grand total is never an ordinary item.
        let mut found = None;
        for i in start..=end - i32::from(axis.has_total) {
            let value = self.evaluate_cell(CellReferenceIndex {
                sheet: view.sheet,
                row: if rows { i } else { view.data_row - 1 },
                column: if rows { view.data_col - 1 } else { i },
            });
            if item_matches(&value, &item) && found.replace(i).is_some() {
                return None;
            }
        }
        found
    }

    pub(crate) fn fn_getpivotdata(
        &mut self,
        args: &[Node],
        cell: CellReferenceIndex,
    ) -> CalcResult {
        if !(2..=254).contains(&args.len()) || args.len() % 2 != 0 {
            return CalcResult::new_args_number_error(cell);
        }
        let missing = || {
            CalcResult::new_error(
                Error::REF,
                cell,
                "No unique matching value in a supported saved PivotTable".into(),
            )
        };
        let measure = match self.get_string(&args[0], cell) {
            Ok(s) => s.to_lowercase(),
            Err(e) => return e,
        };
        let (left, right) = match self.evaluate_node_with_reference(&args[1], cell) {
            CalcResult::Range { left, right } if left.sheet == right.sheet => (left, right),
            e @ CalcResult::Error { .. } => return e,
            _ => return missing(),
        };
        let mut matching = self.pivot_views.iter().filter(|p| {
            p.sheet == left.sheet
                && left.row <= p.bottom
                && right.row >= p.top
                && left.column <= p.right
                && right.column >= p.left
        });
        let Some(view) = matching.next().cloned() else {
            return missing();
        };
        if matching.next().is_some() || !view.measure.matches(&measure) {
            return missing();
        }
        self.support
            .entry(cell)
            .or_default()
            .push(CellOrRange::Range((
                view.sheet,
                view.top,
                view.left,
                view.bottom,
                view.right,
            )));
        let mut row = None;
        let mut col = None;
        for pair in args[2..].chunks_exact(2) {
            let field = match self.get_string(&pair[0], cell) {
                Ok(s) => s.to_lowercase(),
                Err(e) => return e,
            };
            let slot = match (
                view.rows.as_ref().is_some_and(|a| a.field.matches(&field)),
                view.columns
                    .as_ref()
                    .is_some_and(|a| a.field.matches(&field)),
            ) {
                (true, false) if row.is_none() => &mut row,
                (false, true) if col.is_none() => &mut col,
                _ => return missing(),
            };
            let value = self.evaluate_node_in_context(&pair[1], cell);
            if value.is_error() {
                return value;
            }
            *slot = Some(value);
        }
        let Some(row) = self.pivot_index(&view, true, row) else {
            return missing();
        };
        let Some(column) = self.pivot_index(&view, false, col) else {
            return missing();
        };
        self.evaluate_cell(CellReferenceIndex {
            sheet: view.sheet,
            row,
            column,
        })
    }
}
