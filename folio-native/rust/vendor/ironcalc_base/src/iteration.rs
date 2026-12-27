//! Folio: bounded numerical iteration for explicit workbook opt-in.
//!
//! The ordinary evaluator discovers real back edges first. Only reachable,
//! bounded, scalar numeric components with static dependencies can be solved.
//! A failed component retains its ordinary circular-reference result.
use crate::{
    calc_result::CalcResult,
    expressions::{parser::Node, types::CellReferenceIndex as At},
    functions::Function,
    types::{Cell, FormulaValue},
    Model,
};
use std::collections::{HashMap, HashSet};

const MAX_CELLS: usize = 4096;
const MAX_TERMS: usize = 65536;
const MAX_WORK: usize = 2_000_000;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Options {
    pub max_steps: u32,
    pub max_change: f64,
}

impl Options {
    pub fn valid(self) -> bool {
        (1..=32767).contains(&self.max_steps)
            && self.max_change.is_finite()
            && self.max_change >= 0.0
    }
}

#[derive(Clone, Debug, Default)]
pub struct Report {
    pub first: Option<At>,
    pub solved: usize,
    pub max_steps: u32,
    pub last_change: f64,
    pub hit_limit: bool,
    pub unsupported: bool,
    pub budget_exceeded: bool,
}

#[derive(Default)]
pub(crate) struct Iteration {
    options: Option<Options>,
    pending: HashSet<At>,
    report: Report,
    overflow: bool,
}

impl Iteration {
    pub(crate) fn reset(&mut self) {
        self.report = Report::default();
        self.clear_pending();
    }
    pub(crate) fn clear_pending(&mut self) {
        self.overflow = false;
        self.pending.clear();
    }
    pub(crate) fn encounter(&mut self, at: At) {
        self.report.first.get_or_insert(at);
        if self.options.is_some() {
            if self.pending.len() >= MAX_CELLS && !self.pending.contains(&at) {
                self.overflow = true;
                self.report.budget_exceeded = true;
            } else {
                self.pending.insert(at);
            }
        }
    }
    pub(crate) fn requested(&self) -> bool {
        self.options.is_some() && !self.pending.is_empty() && !self.overflow
    }
}

struct Vertex {
    deps: Vec<At>,
    cost: usize,
    eligible: bool,
}

fn key(at: &At) -> (u32, i32, i32) {
    (at.sheet, at.row, at.column)
}

// Iterative Kosaraju. Edges go from a formula to its inputs, so reverse the
// result to solve prerequisite components before formulas that use them.
fn groups(graph: &HashMap<At, Vertex>, roots: &[At]) -> Vec<Vec<At>> {
    let mut seen = HashSet::new();
    let mut order = Vec::new();
    let mut reverse: HashMap<At, Vec<At>> = HashMap::new();
    for &root in roots {
        let mut stack = vec![(root, false)];
        while let Some((at, expanded)) = stack.pop() {
            if expanded {
                order.push(at);
                continue;
            }
            if !seen.insert(at) {
                continue;
            }
            stack.push((at, true));
            for &dep in &graph[&at].deps {
                reverse.entry(dep).or_default().push(at);
                stack.push((dep, false));
            }
        }
    }
    let mut result = vec![];
    seen.clear();
    for root in order.into_iter().rev() {
        if seen.contains(&root) {
            continue;
        }
        let mut group = vec![];
        let mut stack = vec![root];
        while let Some(at) = stack.pop() {
            if seen.insert(at) {
                group.push(at);
                if let Some(parents) = reverse.get(&at) {
                    stack.extend(parents.iter().copied());
                }
            }
        }
        group.sort_unstable_by_key(key);
        result.push(group);
    }
    result.reverse();
    result
}

impl Model<'_> {
    pub fn set_iteration_options(&mut self, options: Option<Options>) -> Result<(), String> {
        if options.is_some_and(|o| !o.valid()) {
            return Err(
                "Iteration needs 1 to 32,767 steps and a finite, nonnegative change.".into(),
            );
        }
        self.iteration.options = options;
        Ok(())
    }
    pub fn iteration_report(&self) -> &Report {
        &self.iteration.report
    }

    fn iteration_cell(&self, at: At) -> Option<&Cell> {
        self.workbook
            .worksheets
            .get(at.sheet as usize)?
            .cell(at.row, at.column)
    }

    fn iteration_vertex(&self, at: At, budget: &mut usize) -> Option<Vertex> {
        let mut v = Vertex {
            deps: vec![],
            cost: 0,
            eligible: false,
        };
        let Some(Cell::CellFormula { f, .. }) = self.iteration_cell(at) else {
            return Some(v);
        };
        let mut pending = vec![&self.parsed_formulas[at.sheet as usize][*f as usize].0];
        let start = *budget;
        while let Some(n) = pending.pop() {
            *budget = budget.checked_sub(1)?;
            match n {
                Node::NumberKind(_) => {}
                Node::UnaryKind { right, .. } => pending.push(right),
                Node::OpSumKind { left, right, .. }
                | Node::OpProductKind { left, right, .. }
                | Node::OpPowerKind { left, right } => {
                    pending.push(left);
                    pending.push(right);
                }
                Node::FunctionKind {
                    kind:
                        Function::Sum
                        | Function::Min
                        | Function::Max
                        | Function::Round
                        | Function::Roundup
                        | Function::Rounddown
                        | Function::Abs
                        | Function::Average
                        | Function::Sqrt
                        | Function::Power
                        | Function::Product
                        | Function::Int
                        | Function::Mod
                        | Function::Trunc,
                    args,
                } => pending.extend(args),
                Node::ReferenceKind {
                    sheet_index,
                    row,
                    column,
                    absolute_row,
                    absolute_column,
                    ..
                } => {
                    let input = At {
                        sheet: *sheet_index,
                        row: if *absolute_row {
                            *row
                        } else {
                            at.row.checked_add(*row)?
                        },
                        column: if *absolute_column {
                            *column
                        } else {
                            at.column.checked_add(*column)?
                        },
                    };
                    match self.iteration_cell(input) {
                        Some(Cell::CellFormula { .. }) => v.deps.push(input),
                        Some(Cell::ArrayFormula { .. } | Cell::SpillCell { .. }) => return Some(v),
                        _ => (),
                    }
                }
                // No volatile functions, names, conditional branches, spills,
                // computed addresses or ranges with unknown execution cost.
                _ => return Some(v),
            }
        }
        v.eligible = true;
        v.cost = start - *budget;
        Some(v)
    }

    fn iteration_graph(&self, roots: &[At]) -> Option<HashMap<At, Vertex>> {
        let mut graph = HashMap::new();
        let mut remaining = MAX_TERMS;
        let mut stack = roots.to_vec();
        while let Some(at) = stack.pop() {
            if graph.contains_key(&at) {
                continue;
            }
            if graph.len() >= MAX_CELLS {
                return None;
            }
            let vertex = self.iteration_vertex(at, &mut remaining)?;
            stack.extend(vertex.deps.iter().copied());
            graph.insert(at, vertex);
        }
        Some(graph)
    }

    fn swap_formula_value(&mut self, at: At, value: FormulaValue) -> FormulaValue {
        let Some(Cell::CellFormula { v, .. }) =
            self.workbook.worksheets[at.sheet as usize].cell_mut(at.row, at.column)
        else {
            unreachable!("iteration only writes prevalidated scalar numeric cells")
        };
        std::mem::replace(v, value)
    }

    fn step_cycle(&mut self, at: At) -> Option<f64> {
        let Some(Cell::CellFormula { f, .. }) = self.iteration_cell(at) else {
            return None;
        };
        let expr = self.parsed_formulas[at.sheet as usize][*f as usize]
            .0
            .clone();
        // Dependencies are static. Keep a single pass's trace, even for a
        // workbook requesting tens of thousands of iterations.
        self.support.remove(&at);
        match self.with_read_budget(|m| m.evaluate_node_in_context(&expr, at))? {
            CalcResult::Number(n) if n.is_finite() => Some(n),
            _ => None,
        }
    }

    fn iterate_group(
        &mut self,
        group: &[At],
        cost: usize,
        budget: &mut usize,
        options: Options,
    ) -> bool {
        let previous: Vec<_> = group
            .iter()
            .map(|&at| self.swap_formula_value(at, FormulaValue::Number(0.0)))
            .collect();
        let mut values = vec![0.0; group.len()];
        let mut ok = false;
        'steps: for step in 1..=options.max_steps {
            if cost > *budget {
                self.iteration.report.budget_exceeded = true;
                break;
            }
            *budget -= cost;
            let mut largest = 0.0f64;
            for (i, &at) in group.iter().enumerate() {
                let Some(next) = self.step_cycle(at) else {
                    break 'steps;
                };
                let delta = (next - values[i]).abs();
                if !delta.is_finite() {
                    break 'steps;
                }
                largest = largest.max(delta);
                values[i] = next;
                self.swap_formula_value(at, FormulaValue::Number(next));
            }
            let converged = largest == 0.0 || largest < options.max_change;
            if converged || step == options.max_steps {
                let report = &mut self.iteration.report;
                report.max_steps = report.max_steps.max(step);
                report.last_change = report.last_change.max(largest);
                report.hit_limit |= !converged;
                report.solved += group.len();
                ok = true;
                break;
            }
        }
        if !ok {
            for (&at, old) in group.iter().zip(previous) {
                self.swap_formula_value(at, old);
            }
        }
        ok
    }

    pub(crate) fn solve_cycles(&mut self) -> Vec<At> {
        let Some(options) = self.iteration.options else {
            return vec![];
        };
        let mut roots: Vec<_> = self.iteration.pending.iter().copied().collect();
        roots.sort_unstable_by_key(key);
        let Some(graph) = self.iteration_graph(&roots) else {
            self.iteration.report.budget_exceeded = true;
            return vec![];
        };
        let mut budget = MAX_WORK;
        let mut fixed = vec![];
        let mut blocked = HashSet::new();
        for group in groups(&graph, &roots) {
            let first = group[0];
            let cyclic = group.len() > 1 || graph[&first].deps.contains(&first);
            if group
                .iter()
                .any(|at| !graph[at].eligible || graph[at].deps.iter().any(|n| blocked.contains(n)))
            {
                blocked.extend(group);
                continue;
            }
            if !cyclic {
                // A formula on the path between two cycles must see the
                // completed inputs of the first before the second is solved.
                if !fixed.is_empty() {
                    self.cells.remove(&key(&first));
                    self.support.remove(&first);
                    self.evaluate_cell(first);
                }
                continue;
            }
            let cost = group.iter().map(|a| graph[a].cost).sum();
            if self.iterate_group(&group, cost, &mut budget, options) {
                fixed.extend(group);
            } else {
                blocked.extend(group);
            }
        }
        self.iteration.report.unsupported = roots.iter().any(|at| blocked.contains(at));
        fixed
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test::util::new_empty_model;

    fn numeric(model: &Model, row: i32, col: i32) -> f64 {
        match model.get_cell_value_by_index(0, row, col).unwrap() {
            crate::cell::CellValue::Number(n) => n,
            v => panic!("{row},{col} expected a number, got {v:?}"),
        }
    }

    fn enable(model: &mut Model, max_steps: u32, max_change: f64) {
        model
            .set_iteration_options(Some(Options {
                max_steps,
                max_change,
            }))
            .unwrap();
        model.evaluate();
    }

    #[test]
    fn two_cell_cycle_recalculates_direct_and_indirect_dependents_and_disables() {
        let mut m = new_empty_model();
        m._set("D4", "5");
        m._set("E4", "=D4+1");
        m._set("E5", "=0.1*(E4+E6)");
        m._set("E6", "=E4+E5");
        m._set("A1", "=IFERROR(E5+1,77)");
        m._set("A2", "=E6+1");
        m._set("A3", "=A2*2");
        m._set("B1", "=E5*SEQUENCE(2)");
        m.evaluate();
        assert_eq!(m._get_text("E5"), "#CIRC!");
        assert_eq!(numeric(&m, 1, 1), 77.0);
        enable(&mut m, 100, 0.001);
        let r = m.iteration_report();
        assert_eq!(r.solved, 2, "{r:?}");
        assert!(r.max_steps > 1 && r.max_steps < 100 && r.last_change < 0.001 && !r.hit_limit);
        let a = numeric(&m, 5, 5);
        assert!((a - 4.0 / 3.0).abs() < 0.001, "{a}");
        assert_eq!(numeric(&m, 6, 5), 6.0 + a);
        assert_eq!(numeric(&m, 1, 1), 1.0 + a);
        assert_eq!(numeric(&m, 3, 1), (6.0 + a + 1.0) * 2.0);
        assert_eq!(numeric(&m, 2, 2), 2.0 * a);
        m._set("D4", "8");
        m.evaluate();
        assert!((numeric(&m, 5, 5) - 2.0).abs() < 0.001);
        m.set_iteration_options(None).unwrap();
        m.evaluate();
        assert_eq!(m._get_text("E5"), "#CIRC!");
        assert_eq!(numeric(&m, 1, 1), 77.0);
    }

    #[test]
    fn limits_are_reported_without_leaking_results_into_another_run() {
        let mut m = new_empty_model();
        m._set("B1", "=B1+1");
        m._set("A1", "=B1*2");
        m._set("C1", "=(C1+2)/2");
        enable(&mut m, 4, 0.0001);
        assert_eq!(numeric(&m, 1, 1), 8.0);
        assert_eq!(numeric(&m, 1, 2), 4.0);
        assert_eq!(numeric(&m, 1, 3), 1.875);
        assert!(m.iteration_report().hit_limit);
        m.evaluate();
        assert_eq!(numeric(&m, 1, 2), 4.0);
        m._set("B1", "=1");
        m._set("C1", "=B1+1");
        m.evaluate();
        assert_eq!(m.iteration_report().solved, 0);
        assert!(m.iteration_report().first.is_none());
        assert_eq!(numeric(&m, 1, 1), 2.0);
        for (n, d) in [
            (0, 1.0),
            (32768, 1.0),
            (1, -0.001),
            (1, f64::NAN),
            (1, f64::INFINITY),
        ] {
            assert!(m
                .set_iteration_options(Some(Options {
                    max_steps: n,
                    max_change: d
                }))
                .is_err());
        }
    }

    #[test]
    fn cycles_are_solved_in_dependency_order_across_sheets() {
        let mut m = new_empty_model();
        m.add_sheet("Inputs").unwrap();
        m._set("A1", "=(A1+B1)/2");
        m._set("B1", "=Inputs!B1*2");
        m.set_user_input(1, 1, 2, "=Sheet1!C1/2".into()).unwrap();
        m._set("C1", "=Inputs!B1+4");
        enable(&mut m, 128, 1e-11);
        assert_eq!(m.iteration_report().solved, 3, "{:?}", m.iteration_report());
        for c in 1..=3 {
            assert!((numeric(&m, 1, c) - 8.0).abs() < 1e-9, "{c}");
        }
    }

    #[test]
    fn skip_volatile_dynamic_and_invalid_cycles_without_changing_other_results() {
        let mut m = new_empty_model();
        m._set("A1", "=A1+RAND()");
        m._set("B1", "=SUM(B1:B2)");
        m._set("C1", "=C1/0");
        m._set("D1", "=ROUND((D1+6)/2,3)");
        m._set("E1", "=IF(FALSE,E1+1,9)");
        m._set("F1", "=IFERROR(A1,44)");
        m._set("G1", "=IFERROR(G1,2)");
        m._set("H1", "=INDIRECT(\"H1\")");
        m.evaluate();
        let before = ["A1", "B1", "C1", "E1", "F1", "G1", "H1"].map(|a| m._get_text(a));
        enable(&mut m, 100, 0.0);
        assert_eq!(
            before,
            ["A1", "B1", "C1", "E1", "F1", "G1", "H1"].map(|a| m._get_text(a))
        );
        assert_eq!(numeric(&m, 1, 4), 6.0);
        assert!(m.iteration_report().unsupported);
        assert_eq!(m.iteration_report().solved, 1);
    }

    #[test]
    fn work_budget_rolls_back_partial_results() {
        let mut m = new_empty_model();
        m._set("A1", &format!("=A1{}", "+1".repeat(40)));
        enable(&mut m, 32767, 0.0);
        assert!(m.iteration_report().budget_exceeded);
        assert_eq!(m._get_text("A1"), "#CIRC!");
    }
}
