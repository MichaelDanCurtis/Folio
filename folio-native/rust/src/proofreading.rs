use harper_core::linting::{Lint, LintGroup, LintKind, Suggestion};
use harper_core::parsers::PlainEnglish;
use harper_core::spell::{Dictionary, FstDictionary};
use harper_core::{Dialect, Document, TokenStringExt};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::sync::{Mutex, OnceLock};

struct Engine {
    dialect: Dialect,
    linter: LintGroup,
}
static ENGINE: OnceLock<Mutex<Engine>> = OnceLock::new();

pub fn check(request: &Value) -> Result<Value, String> {
    let text = request["text"].as_str().ok_or("Text is required")?;
    if text.encode_utf16().count() > 16000 {
        return Err("Check passages of at most 16,000 characters".into());
    }
    let dialect = match request["language"].as_str().unwrap_or("en-US") {
        "en-US" => Dialect::American,
        "en-GB" => Dialect::British,
        "en-CA" => Dialect::Canadian,
        "en-AU" => Dialect::Australian,
        "en-IN" => Dialect::Indian,
        _ => return Err("Built-in proofreading currently supports English only".into()),
    };
    let mut engine = ENGINE
        .get_or_init(|| {
            Mutex::new(Engine {
                dialect,
                linter: LintGroup::new_curated(FstDictionary::curated(), dialect),
            })
        })
        .lock()
        .map_err(|_| "Proofreading engine unavailable")?;
    if engine.dialect != dialect {
        engine.linter = LintGroup::new_curated(FstDictionary::curated(), dialect);
        engine.dialect = dialect;
    }
    let document = Document::new_curated(text, &PlainEnglish);
    let chars: Vec<char> = text.chars().collect();
    // Harper uses Unicode scalar positions. Flutter/Quill use UTF-16 positions.
    let mut offsets = vec![0];
    for c in &chars {
        offsets.push(offsets.last().unwrap() + c.len_utf16());
    }
    let grouped = engine.linter.organized_lints(&document);
    drop(engine);
    let mut lints = office_lints(grouped, &chars);
    check_agreement(&document, &mut lints);
    harper_core::remove_overlaps(&mut lints);
    lints.sort_by_key(|lint| lint.span.start);
    let truncated = lints.len() > 300;
    let issues: Vec<_> = lints
        .into_iter()
        .take(300)
        .filter_map(|lint| {
            if lint.span.end > chars.len() || lint.span.start >= lint.span.end {
                return None;
            }
            let original: String = chars[lint.span.start..lint.span.end].iter().collect();
            let suggestions: Vec<String> = lint
                .suggestions
                .iter()
                .take(6)
                .map(|s| match s {
                    Suggestion::ReplaceWith(v) => v.iter().collect(),
                    Suggestion::InsertAfter(v) => {
                        format!("{}{}", original, v.iter().collect::<String>())
                    }
                    Suggestion::Remove => String::new(),
                })
                .collect();
            let category = match lint.lint_kind {
                LintKind::Spelling => "spelling",
                LintKind::Style
                | LintKind::Enhancement
                | LintKind::Readability
                | LintKind::Redundancy => "style",
                _ => "grammar",
            };
            Some(
                json!({"start":offsets[lint.span.start],"end":offsets[lint.span.end],
            "text":original,"category":category,"rule":lint.lint_kind.to_string_key(),
            "message":lint.message,"suggestions":suggestions}),
            )
        })
        .collect();
    Ok(
        json!({"issues":issues,"truncated":truncated,"engine":"Harper 2.11.0","language":request["language"]}),
    )
}

// Limit number agreement to short, sentence-initial noun phrases. Skip
// uncertain readings such as "the staff", "the data", titles, proper names,
// coordinated subjects, measurements and intervening clauses.
fn check_agreement(document: &Document, output: &mut Vec<Lint>) {
    for sentence in document.iter_sentences() {
        let mut tokens = sentence.iter().filter(|token| !token.kind.is_whitespace());
        let (Some(det), Some(first), Some(next)) = (tokens.next(), tokens.next(), tokens.next())
        else {
            continue;
        };
        if !det.kind.is_word() || !first.kind.is_word() || !next.kind.is_word() {
            continue;
        }
        let determiner = document.get_span_content_str(&det.span);
        let (allow_plural, allow_singular) = match determiner.as_str() {
            "These" | "Those" | "Both" | "Several" => (true, false),
            "This" | "That" | "Each" | "Every" | "An" | "A" => (false, true),
            "The" | "Our" | "Their" | "Your" | "My" => (true, false),
            _ => continue,
        };
        let lower = |tok: &harper_core::Token| {
            document
                .get_span_content(&tok.span)
                .iter()
                .all(char::is_ascii_lowercase)
        };
        let (noun, verb) = if next.kind.is_plural_noun_only()
            && !first.kind.is_plural_noun()
            && lower(first)
            && (first.kind.is_adjective() || first.kind.is_noun())
        {
            let Some(verb) = tokens.next() else { continue };
            (next, verb)
        } else {
            (first, next)
        };
        if !lower(noun)
            || !lower(verb)
            || noun.kind.is_proper_noun()
            || noun.kind.is_mass_noun()
            || !noun.kind.is_countable_noun()
        {
            continue;
        }
        let plural = noun.kind.is_plural_noun_only();
        if !(plural && allow_plural || !noun.kind.is_plural_noun() && allow_singular) {
            continue;
        }
        let verb_text = document.get_span_content_str(&verb.span);
        let replacement = match (plural, verb_text.as_str()) {
            (true, "is") => "are",
            (true, "was") => "were",
            (true, "has") => "have",
            (false, "are") => "is",
            (false, "were") => "was",
            (false, "have") => "has",
            _ => continue,
        };
        // Require a predicate. This also avoids suggestions for isolated
        // labels and fragments that end at the verb.
        if !tokens.next().is_some_and(|token| token.kind.is_word()) {
            continue;
        }
        output.push(Lint {
            span: verb.span,
            lint_kind: LintKind::Agreement,
            message: format!(
                "Use “{replacement}” with “{}”.",
                document.get_span_content_str(&noun.span)
            ),
            suggestions: vec![Suggestion::ReplaceWith(replacement.chars().collect())],
            priority: 63,
        });
    }
}

// A token such as "forcast" can trigger both the spell checker and
// SplitWords. Harper discards one of the two when it resolves overlaps.
// Reconcile only identical spans, leaving sentence-level rules intact.
fn office_lints(mut groups: BTreeMap<String, Vec<Lint>>, chars: &[char]) -> Vec<Lint> {
    let mut spelling = BTreeMap::new();
    if let Some(words) = groups.remove("SpellCheck") {
        for lint in words {
            let span = lint.span;
            let Some(word) = chars.get(span.start..span.end) else {
                continue;
            };
            // Use the same column and row limits as the workbook, without
            // suppressing errors in nearby prose or a longer identifier.
            if word.len() <= 10
                && word.last().is_some_and(char::is_ascii_digit)
                && crate::formula::parse_address(
                    &word.iter().collect::<String>().to_ascii_uppercase(),
                )
                .is_ok()
            {
                continue;
            }
            spelling.insert((span.start, span.end), lint);
        }
    }
    let mut resolved = Vec::new();
    for (rule, lints) in groups {
        for mut lint in lints {
            let (a, b) = (lint.span.start, lint.span.end);
            let Some(word) = chars.get(a..b) else {
                continue;
            };
            if rule == "RegularIrregulars" && lint.suggestions.len() > 1 {
                rank_irregular_forms(&mut lint, &chars[..a]);
            }
            if rule == "AnA" && is_morning_time(chars, a, b) {
                continue;
            }
            if rule == "MissingPreposition" {
                // In "The team has good results", has is the main verb.
                // The rule ends its diagnostic before the supposed auxiliary.
                let verb: String = chars[b..]
                    .iter()
                    .skip_while(|c| c.is_whitespace())
                    .take_while(|c| c.is_alphabetic())
                    .take(5)
                    .collect();
                if matches!(verb.to_ascii_lowercase().as_str(), "has" | "have" | "had") {
                    continue;
                }
            }
            if rule == "PronounVerbAgreement"
                && lint.suggestions.is_empty()
                && word == ['i', 's']
                && previous_word(&chars[..a]).eq(['I'])
            {
                lint.suggestions
                    .push(Suggestion::ReplaceWith(vec!['a', 'm']));
            }
            if matches!(lint.lint_kind, LintKind::Typo | LintKind::BoundaryError) {
                if let Some(spell) = spelling.get(&(a, b)) {
                    lint.lint_kind = LintKind::Spelling;
                    if rule == "SplitWords" {
                        let close = spell.suggestions.iter().position(|s| {
                            matches!(s,
                            Suggestion::ReplaceWith(v) if one_edit_apart(word,v))
                        });
                        if let Some(index) = close {
                            lint.suggestions.insert(0, spell.suggestions[index].clone());
                            lint.message = spell.message.clone();
                        }
                    }
                    for alt in &spell.suggestions {
                        if !lint.suggestions.contains(alt) {
                            lint.suggestions.push(alt.clone());
                        }
                    }
                    // The specific boundary or typo rule wins over generic
                    // spelling, even if both diagnostics have equal priority.
                    lint.priority = lint.priority.min(spell.priority.saturating_sub(1));
                }
            }
            resolved.push(lint);
        }
    }
    resolved.extend(spelling.into_values());
    resolved
}

// Harper builds this rule's alternatives from a set. Keep the menu and
// diagnostic stable across fresh sessions. A nearby auxiliary favors the
// participle. Preserve every option when the context is ambiguous.
fn rank_irregular_forms(lint: &mut Lint, before: &[char]) {
    let preceding = before
        .iter()
        .rev()
        .skip_while(|c| c.is_whitespace())
        .take_while(|c| c.is_alphabetic() || matches!(c, '\'' | '’'))
        .take(16)
        .count();
    let end = before
        .iter()
        .rposition(|c| !c.is_whitespace())
        .map_or(0, |i| i + 1);
    let previous = before[end - preceding..end]
        .iter()
        .collect::<String>()
        .to_ascii_lowercase();
    let perfect = matches!(
        previous.as_str(),
        "had"
            | "has"
            | "have"
            | "having"
            | "been"
            | "be"
            | "was"
            | "were"
            | "is"
            | "are"
            | "am"
            | "hadn't"
            | "hasn't"
            | "haven't"
    ) || previous.ends_with("'ve")
        || previous.ends_with("’ve");
    let dict = FstDictionary::curated();
    if !lint
        .suggestions
        .iter()
        .all(|s| matches!(s, Suggestion::ReplaceWith(_)))
    {
        return;
    }
    lint.suggestions.sort_by_cached_key(|s| {
        let Suggestion::ReplaceWith(word) = s else {
            unreachable!()
        };
        let preferred = dict.get_word_metadata(word).is_some_and(|m| {
            if perfect {
                m.is_verb_past_participle_form()
            } else {
                m.is_verb_simple_past_form()
            }
        });
        (!preferred, word.clone())
    });
    lint.message = "Choose the irregular form that fits this sentence.".to_owned();
}

fn previous_word(chars: &[char]) -> impl Iterator<Item = char> + '_ {
    chars
        .iter()
        .rev()
        .skip_while(|c| c.is_whitespace())
        .take_while(|c| c.is_alphabetic())
        .copied()
}

fn is_morning_time(chars: &[char], a: usize, b: usize) -> bool {
    b == a + 1
        && matches!(chars.get(a), Some('a' | 'A'))
        && chars.get(b) == Some(&'.')
        && matches!(chars.get(b + 1), Some('m' | 'M'))
        && chars.get(b + 2).is_none_or(|c| !c.is_alphanumeric())
        && chars[..a]
            .iter()
            .rev()
            .find(|c| !c.is_whitespace())
            .is_some_and(char::is_ascii_digit)
}

// One insertion, removal, substitution or swap of neighboring letters.
// No distance matrix or quadratic scan for a long unbroken word.
fn one_edit_apart(left: &[char], right: &[char]) -> bool {
    if left.len().abs_diff(right.len()) > 1 {
        return false;
    }
    let n = left.iter().zip(right).take_while(|(a, b)| a == b).count();
    let (a, b) = (&left[n..], &right[n..]);
    match a.len().cmp(&b.len()) {
        std::cmp::Ordering::Less => a == &b[1..],
        std::cmp::Ordering::Greater => &a[1..] == b,
        std::cmp::Ordering::Equal => {
            (!a.is_empty() && a[1..] == b[1..])
                || (a.len() >= 2 && a[0] == b[1] && a[1] == b[0] && a[2..] == b[2..])
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn detects_spelling_grammar_and_utf16_ranges() {
        let text = "😀 This is an test. We recieved the the letter.";
        let result = check(&json!({"text":text,"language":"en-US"})).unwrap();
        let issues = result["issues"].as_array().unwrap();
        assert!(issues
            .iter()
            .any(|i| i["category"] == "spelling" && i["text"] == "recieved"));
        assert!(issues.iter().any(|i| i["category"] == "grammar"));
        let units: Vec<u16> = text.encode_utf16().collect();
        for i in issues {
            let a = i["start"].as_u64().unwrap() as usize;
            let b = i["end"].as_u64().unwrap() as usize;
            assert_eq!(
                String::from_utf16(&units[a..b]).unwrap(),
                i["text"].as_str().unwrap()
            );
        }
    }
    fn issues(text: &str) -> Vec<Value> {
        check(&json!({"text":text,"language":"en-US"})).unwrap()["issues"]
            .as_array()
            .unwrap()
            .clone()
    }

    #[test]
    fn spelling_keeps_both_word_and_split_choices() {
        for (before, first, second) in [
            ("Check the adress.", "address", "a dress"),
            ("The forcast shows growth.", "forecast", "for cast"),
            ("The ammount was correct.", "amount", "am mount"),
            ("The results are consistant.", "consistent", "consist ant"),
        ] {
            let found = issues(before);
            let item = found.iter().find(|i| i["category"] == "spelling").unwrap();
            assert_eq!(item["suggestions"][0], first, "{before}");
            assert_eq!(item["suggestions"][1], second, "{before}");
        }
        for (text, fix) in [
            ("We have alot to do.", "a lot"),
            ("I want to thankyou.", "thank you"),
            ("Read teh report.", "the"),
        ] {
            let found = issues(text);
            assert!(
                found
                    .iter()
                    .any(|i| i["category"] == "spelling" && i["suggestions"][0] == fix),
                "{text} {found:?}"
            );
        }
        for (a, b, expected) in [
            ("at", "cat", true),
            ("cat", "at", true),
            ("cat", "cot", true),
            ("teh", "the", true),
            ("cat", "cat", false),
            ("cat", "hatchet", false),
            ("cat", "dot", false),
            ("", "", false),
            ("", "a", true),
            ("çé", "éç", true),
        ] {
            assert_eq!(
                one_edit_apart(
                    &a.chars().collect::<Vec<_>>(),
                    &b.chars().collect::<Vec<_>>()
                ),
                expected
            );
        }
    }

    #[test]
    fn office_text_skips_addresses_and_times_but_checks_neighboring_words() {
        for text in [
            "The figures in B12:C34 are correct.",
            "Use AA7 and XFD1048576.",
            "Use b12 and aA33.",
            "Our meeting starts at 10 a.m.",
            "The train leaves at 8 A.M.",
            "The company has excellent benefits.",
            "The report has interesting news.",
        ] {
            let found = issues(text);
            assert!(
                !found.iter().any(|i| i["category"] != "style"),
                "{text} {found:?}"
            );
        }
        let found = issues("😀 I recieved a invoice at 10 a.m. for B12.");
        assert!(found.iter().any(|i| i["text"] == "recieved"));
        assert!(found
            .iter()
            .any(|i| i["text"] == "a" && i["suggestions"][0] == "an"));
        assert!(!found.iter().any(|i| i["text"] == "B12"));
        assert!(issues("Check XFE1048576.")
            .iter()
            .any(|i| i["text"] == "XFE1048576"));
        assert!(issues("Check XFD1048577.")
            .iter()
            .any(|i| i["text"] == "XFD1048577"));
    }

    #[test]
    fn agreement_uses_sentence_subject_and_leaves_ambiguous_phrases_alone() {
        for (text, before, after) in [
            ("These documents was signed.", "was", "were"),
            ("The figures is correct.", "is", "are"),
            ("Our team members has arrived.", "has", "have"),
            ("This report are complete.", "are", "is"),
            ("I is ready.", "is", "am"),
            ("They left. I is ready.", "is", "am"),
        ] {
            let found = issues(text);
            assert!(
                found.iter().any(|i| i["rule"] == "Agreement"
                    && i["text"] == before
                    && i["suggestions"][0] == after),
                "{text} {found:?}"
            );
        }
        for text in [
            "The data is ready.",
            "The staff are here.",
            "The news is good.",
            "The price of the books is low.",
            "The report and budget are ready.",
            "The reports are available.",
            "Our team members have arrived.",
            "The United States is a country.",
            "The cost savings are real.",
            "This is the first report.",
            "Each of the documents was signed.",
        ] {
            let doc = Document::new_curated(text, &PlainEnglish);
            let mut proposed = Vec::new();
            check_agreement(&doc, &mut proposed);
            assert!(proposed.is_empty(), "{text} {proposed:?}");
        }
    }
    #[test]
    fn irregular_forms_are_stable_and_keep_both_choices() {
        for (sentence, first, other) in [
            ("We goed home.", "went", "gone"),
            ("We have goed home.", "gone", "went"),
            ("He had goed home.", "gone", "went"),
            ("They goed home.", "went", "gone"),
        ] {
            let found = issues(sentence);
            let issue = found.iter().find(|v| v["text"] == "goed").unwrap();
            assert_eq!(issue["suggestions"], json!([first, other]), "{sentence}");
        }
    }

    #[test]
    fn validates_language_limits_and_dialect() {
        assert!(check(&json!({"text":"Bonjour","language":"fr"})).is_err());
        assert!(check(&json!({"text":"a".repeat(16001)})).is_err());
        assert_eq!(check(&json!({"text":""})).unwrap()["issues"], json!([]));
        let us = check(&json!({"text":"The colour is blue.","language":"en-US"})).unwrap();
        let gb = check(&json!({"text":"The colour is blue.","language":"en-GB"})).unwrap();
        assert!(us["issues"]
            .as_array()
            .unwrap()
            .iter()
            .any(|i| i["text"] == "colour"));
        assert!(!gb["issues"]
            .as_array()
            .unwrap()
            .iter()
            .any(|i| i["text"] == "colour"));
    }
}
