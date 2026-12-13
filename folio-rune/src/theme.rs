use rune::Color;
use rune_accordion::AccordionTheme;
use rune_diagram::DiagramTheme;
use rune_ember_drawer::EmberTheme;
use rune_exchange::ui::ExchangeUiTheme;
use rune_ribbon::RibbonTheme;
use rune_sheet_layers::SheetLayersTheme;
use rune_stage::StageTheme;
use rune_theme::{ThemePreset, ThemeTokens, srgb_hex};

/// Resolved Folio Omni Suite theme palette built from `rune_theme::ThemeTokens` and
/// projected cleanly onto every `RUNE_components` widget theme struct.
#[derive(Clone, Copy, Debug)]
pub struct FolioTheme {
    pub dark: bool,
    pub chrome_bg: Option<u32>,
    pub chrome_ink: Option<u32>,
    pub bg: u32,
    pub panel: u32,
    pub paper: u32,
    pub paper_ink: u32,
    pub card: u32,
    pub tab_bg: u32,
    pub strip_bg: u32,
    pub surface_hover: u32,
    pub header_bg: u32,
    pub header_sel_bg: u32,
    pub subtotal_bg: u32,
    pub handle_bg: u32,
    pub border: u32,
    pub border_strong: u32,
    pub gridline: u32,
    pub ink: u32,
    pub muted: u32,
    pub code_bg: u32,
    pub code_ink: u32,
    pub write_accent: u32,
    pub sheet_accent: u32,
    pub stage_accent: u32,
    pub outlook_accent: u32,
    pub draw_accent: u32,
    pub ai_accent: u32,
    pub positive: u32,
    pub warning: u32,
    pub danger: u32,
    pub signal: u32,
    pub radius_sm: f32,
    pub radius_md: f32,
    pub radius_lg: f32,
}

impl FolioTheme {
    pub fn from_tokens(t: &ThemeTokens) -> Self {
        Self {
            dark: t.is_dark,
            chrome_bg: t.chrome_bg,
            chrome_ink: t.chrome_ink,
            bg: t.bg,
            panel: t.panel,
            paper: t.paper,
            paper_ink: t.paper_ink,
            card: t.card,
            tab_bg: t.tab_bg,
            strip_bg: t.strip_bg,
            surface_hover: t.surface_hover,
            header_bg: t.header_bg,
            header_sel_bg: t.header_sel_bg,
            subtotal_bg: t.subtotal_bg,
            handle_bg: t.handle_bg,
            border: t.border,
            border_strong: t.border_strong,
            gridline: t.gridline,
            ink: t.ink,
            muted: t.muted,
            code_bg: t.code_bg,
            code_ink: t.code_ink,
            write_accent: t.write_accent,
            sheet_accent: t.sheet_accent,
            stage_accent: t.stage_accent,
            outlook_accent: t.mail_accent,
            draw_accent: t.draw_accent,
            ai_accent: t.ai_accent,
            positive: t.positive,
            warning: t.warning,
            danger: t.danger,
            signal: t.signal,
            radius_sm: t.radius_sm,
            radius_md: t.radius_md,
            radius_lg: t.radius_lg,
        }
    }

    pub fn for_dark(dark: bool) -> Self {
        let preset = if dark {
            ThemePreset::OfficeDark
        } else {
            ThemePreset::OfficeLight
        };
        Self::from_tokens(&ThemeTokens::preset(preset))
    }

    pub fn ribbon_theme(&self) -> RibbonTheme {
        RibbonTheme {
            tab_bg: self.tab_bg,
            strip_bg: self.strip_bg,
            surface: self.panel,
            surface_hover: self.surface_hover,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            ai_accent: self.ai_accent,
            chrome_bg: self.chrome_bg,
            chrome_ink: self.chrome_ink,
        }
    }

    pub fn accordion_theme(&self) -> AccordionTheme {
        AccordionTheme {
            panel: self.panel,
            header_bg: self.header_bg,
            header_hover: self.surface_hover,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            handle_bg: self.handle_bg,
        }
    }

    pub fn sheet_theme(&self) -> SheetLayersTheme {
        SheetLayersTheme {
            bg: self.bg,
            panel: self.panel,
            cell_bg: self.panel,
            header_bg: self.header_bg,
            header_sel_bg: self.header_sel_bg,
            subtotal_bg: self.subtotal_bg,
            gridline: self.gridline,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            accent: self.sheet_accent,
            code_bg: self.code_bg,
            code_ink: self.code_ink,
            positive: self.positive,
            negative: self.danger,
        }
    }

    pub fn stage_theme(&self) -> StageTheme {
        StageTheme {
            bg: self.bg,
            panel: self.panel,
            canvas_bg: if self.dark { self.card } else { self.paper },
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            accent: self.stage_accent,
        }
    }

    pub fn diagram_theme(&self) -> DiagramTheme {
        DiagramTheme {
            bg: self.bg,
            panel: self.panel,
            card: self.card,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            accent: self.draw_accent,
            warning: self.warning,
            positive: self.positive,
        }
    }

    pub fn ember_theme(&self) -> EmberTheme {
        EmberTheme {
            panel: self.panel,
            card: self.card,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            accent: self.ai_accent,
            positive: self.positive,
        }
    }

    pub fn exchange_ui_theme(&self) -> ExchangeUiTheme {
        ExchangeUiTheme {
            bg: self.bg,
            panel: self.panel,
            card: self.card,
            border: self.border,
            ink: self.ink,
            muted: self.muted,
            accent: self.outlook_accent,
            positive: self.positive,
            danger: self.danger,
        }
    }

    pub fn c(&self, hex: u32, alpha: f32) -> Color {
        srgb_hex(hex, alpha)
    }
}
