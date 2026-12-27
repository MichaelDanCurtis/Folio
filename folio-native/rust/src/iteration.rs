//! Workbook calculation preferences. The OOXML package is authoritative and
//! the workspace projection lets temporary calculators use the same settings.
use crate::office::{parse, replace_ranges, Package};
use ironcalc_base::iteration::{Options, Report};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

const NS: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const FILE: &str = "xl/workbook.xml";

#[derive(Serialize, Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Settings {
    pub enabled: bool,
    pub max_steps: u32,
    pub max_change: f64,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub invalid: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            enabled: false,
            max_steps: 100,
            max_change: 0.001,
            invalid: false,
        }
    }
}

impl Settings {
    pub fn options(self) -> Option<Options> {
        let opts = Options {
            max_steps: self.max_steps,
            max_change: self.max_change,
        };
        (self.enabled && !self.invalid && opts.valid()).then_some(opts)
    }
    pub fn request(r: &Value) -> Result<Self, String> {
        let settings = Self {
            enabled: r["enabled"]
                .as_bool()
                .ok_or("Choose whether to enable iteration.")?,
            max_steps: r["maxSteps"]
                .as_u64()
                .and_then(|n| n.try_into().ok())
                .filter(|n| (1..=32767).contains(n))
                .ok_or("Use 1 to 32,767 iterations.")?,
            max_change: r["maxChange"]
                .as_f64()
                .filter(|n| n.is_finite() && *n >= 0.0)
                .ok_or("Enter a nonnegative maximum change.")?,
            invalid: false,
        };
        Ok(settings)
    }
    pub fn from_workspace(workspace: &Value) -> Self {
        workspace["officeWorkbook"]
            .get("iteration")
            .and_then(|v| serde_json::from_value(v.clone()).ok())
            .unwrap_or_default()
    }
    pub fn status(self, report: &Report, sheets: &Value) -> Value {
        let first=report.first.map(|at|{
            let source=&sheets[at.sheet as usize];
            json!({"sheetId":source["id"],"name":source["name"],"address":crate::formula::address((at.row-1) as usize,(at.column-1) as usize)})
        });
        json!({"settings":self,"first":first,"solved":report.solved,
            "steps":report.max_steps,"lastChange":report.last_change,
            "hitLimit":report.hit_limit,"unsupported":report.unsupported,"budgetExceeded":report.budget_exceeded})
    }
}

fn parse_settings(xml: &str) -> Option<Settings> {
    let doc = parse(xml).ok()?;
    let Some(props) = doc
        .root_element()
        .children()
        .find(|n| n.has_tag_name((NS, "calcPr")))
    else {
        return Some(Settings::default());
    };
    let enabled = match props.attribute("iterate").unwrap_or("0") {
        "0" | "false" => false,
        "1" | "true" => true,
        _ => return None,
    };
    let max_steps: u32 = props
        .attribute("iterateCount")
        .unwrap_or("100")
        .parse()
        .ok()?;
    let max_change: f64 = props
        .attribute("iterateDelta")
        .unwrap_or("0.001")
        .parse()
        .ok()?;
    if !(Options {
        max_steps,
        max_change,
    })
    .valid()
    {
        return None;
    }
    Some(Settings {
        enabled,
        max_steps,
        max_change,
        invalid: false,
    })
}

pub(crate) fn hydrate(workbook: &mut Value, pkg: &Package) {
    let settings = pkg
        .text(FILE)
        .ok()
        .and_then(parse_settings)
        .unwrap_or(Settings {
            invalid: true,
            ..Settings::default()
        });
    if settings == Settings::default() {
        if let Some(o) = workbook.as_object_mut() {
            o.remove("iteration");
        }
    } else {
        workbook["iteration"] = json!(settings);
    }
}

pub(crate) fn write(pkg: &mut Package, settings: Settings) -> Result<(), String> {
    crate::xlsx::force_recalculation(pkg)?;
    let xml = pkg.text(FILE)?;
    let doc = parse(xml)?;
    let props = doc
        .root_element()
        .children()
        .find(|n| n.has_tag_name((NS, "calcPr")))
        .ok_or("Cannot update calculation preferences for this workbook.")?;
    let updated = crate::xlsx_tables::attributes(
        xml,
        props,
        &[
            ("iterate", Some(u8::from(settings.enabled).to_string())),
            ("iterateCount", Some(settings.max_steps.to_string())),
            ("iterateDelta", Some(settings.max_change.to_string())),
        ],
    );
    let out = replace_ranges(xml, vec![(props.range(), updated)]);
    if parse_settings(&out) != Some(settings) {
        return Err("Could not verify calculation preferences.".into());
    }
    pkg.set(FILE, out);
    Ok(())
}
