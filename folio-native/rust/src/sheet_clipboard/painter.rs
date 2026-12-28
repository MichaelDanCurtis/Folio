//! Format Painter keeps the selected style IDs, workbook style resources
//! and conditional rules separately from the normal clipboard. It never
//! builds a text or HTML copy of the selection.
use super::*;
use std::sync::atomic::{AtomicU64, Ordering};

pub struct FormatBrush {
    pub token: String,
    pub(super) sheet: usize,
    pub(super) area: Area,
    pub(super) package: Package,
    pub(super) projection: Value,
    styles: Vec<usize>,
}

impl FormatBrush {
    pub fn capture(w: &Value, request: &Value, bytes: Vec<u8>) -> Result<Self, String> {
        static SERIAL: AtomicU64 = AtomicU64::new(1);
        let sheet = sheet_index(w, request)?;
        let area = selection(request)?;
        bounded(area)?;
        let mut package = Package::from_bytes(bytes)?;
        let mut projection = crate::xlsx::import(&package)?.0;
        let path = projection[sheet]["officePath"]
            .as_str()
            .ok_or("Worksheet source missing")?;
        guard(&package, path, area, false, true)?;
        let bases = crate::xlsx_styles::SheetStyleBases::read(&package, Some(path))?;
        let mut styles = Vec::new();
        for row in area.top..=area.bottom {
            for col in area.left..=area.right {
                styles.push(
                    bases
                        .at(&address(row, col))?
                        .parse()
                        .map_err(|_| "Invalid format in the selected cells")?,
                );
            }
        }
        crate::xlsx_styles::ensure(&mut package)?;
        package.original = Vec::new();
        package.entries.retain(|path, _| {
            matches!(
                path.as_str(),
                "xl/styles.xml" | "xl/theme/theme1.xml" | "xl/metadata.xml"
            )
        });
        for (index, item) in projection
            .as_array_mut()
            .ok_or("Missing worksheets")?
            .iter_mut()
            .enumerate()
        {
            item.as_object_mut()
                .ok_or("Invalid worksheet")?
                .retain(|key, _| {
                    key == "name"
                        || (index == sheet
                            && matches!(
                                key.as_str(),
                                "conditionalFormats" | "extendedConditionalFormats"
                            ))
                });
        }
        Ok(Self {
            token: format!("folio-painter-{}", SERIAL.fetch_add(1, Ordering::Relaxed)),
            sheet,
            area,
            package,
            projection,
            styles,
        })
    }

    pub(super) fn style_at(&self, row: usize, column: usize) -> String {
        self.styles[row * (self.area.right - self.area.left + 1) + column].to_string()
    }
}
