/*!
 * Scanning of rendered status formats, in place of the regular expressions the
 * shell-era tests used. Word boundaries follow `\b`: letters, digits and `_` are
 * word characters.
 */

use std::collections::BTreeSet;

/// Replaces clock times and session ages, which advance while a fixture runs.
pub fn normalized(value: &str) -> String {
    replace_ages(&replace_clocks(value))
}

/// Whether `value` shows an `HH:MM:SS` clock as a word of its own.
pub fn has_clock(value: &str) -> bool {
    let chars: Vec<char> = value.chars().collect();
    (0..chars.len()).any(|start| {
        is_clock(&chars[start..])
            && (start == 0 || !is_word(chars[start - 1]))
            && chars.get(start + 8).is_none_or(|next| !is_word(*next))
    })
}

/// Session ids of the `#[range=session|$N]` markers that are not escaped as `##[`, in order.
pub fn session_range_ids(format: &str) -> Vec<String> {
    const MARKER: &str = "#[range=session|$";
    format
        .match_indices(MARKER)
        .filter(|(start, _)| !format[..*start].ends_with('#'))
        .filter_map(|(start, _)| {
            let rest = &format[start + MARKER.len()..];
            let digits = rest.bytes().take_while(u8::is_ascii_digit).count();
            (digits > 0 && rest[digits..].starts_with(']')).then(|| format!("${}", &rest[..digits]))
        })
        .collect()
}

/// The widths of the session format's `#{e|>=:#{client_width},N}` guards.
pub fn width_thresholds(format: &str) -> BTreeSet<i64> {
    const GUARD: &str = "#{e|>=:#{client_width},";
    format
        .match_indices(GUARD)
        .filter_map(|(start, _)| {
            let rest = &format[start + GUARD.len()..];
            let digits = rest.bytes().take_while(u8::is_ascii_digit).count();
            (digits > 0 && rest[digits..].starts_with('}'))
                .then(|| rest[..digits].parse().expect("threshold"))
        })
        .collect()
}

fn is_word(ch: char) -> bool {
    ch.is_alphanumeric() || ch == '_'
}

/// Whether `chars` starts with `dd:dd:dd`.
fn is_clock(chars: &[char]) -> bool {
    chars.len() >= 8
        && chars[..8].iter().enumerate().all(|(index, ch)| {
            if index % 3 == 2 {
                *ch == ':'
            } else {
                ch.is_ascii_digit()
            }
        })
}

fn replace_clocks(value: &str) -> String {
    let chars: Vec<char> = value.chars().collect();
    let mut replaced = String::with_capacity(value.len());
    let mut index = 0;
    while index < chars.len() {
        if is_clock(&chars[index..]) {
            replaced.push_str("<clock>");
            index += 8;
        } else {
            replaced.push(chars[index]);
            index += 1;
        }
    }
    replaced
}

/// Replaces whole-word session ages: `1d 02h`, `1h 02m` or `2m`.
fn replace_ages(value: &str) -> String {
    let chars: Vec<char> = value.chars().collect();
    let mut replaced = String::with_capacity(value.len());
    let mut index = 0;
    while index < chars.len() {
        let starts_word = index == 0 || !is_word(chars[index - 1]);
        match starts_word.then(|| age_len(&chars[index..])).flatten() {
            Some(len) => {
                replaced.push_str("<age>");
                index += len;
            }
            None => {
                replaced.push(chars[index]);
                index += 1;
            }
        }
    }
    replaced
}

/// The length of a session age at the start of `chars` that also ends a word.
fn age_len(chars: &[char]) -> Option<usize> {
    let digits = chars.iter().take_while(|ch| ch.is_ascii_digit()).count();
    if digits == 0 {
        return None;
    }
    let rest = &chars[digits..];
    // `<digits><unit> <dd><suffix>`, e.g. the `d` and `h` of `1d 02h`.
    let with_suffix = |unit: char, suffix: char| {
        (rest.len() >= 5
            && rest[0] == unit
            && rest[1] == ' '
            && rest[2].is_ascii_digit()
            && rest[3].is_ascii_digit()
            && rest[4] == suffix)
            .then_some(digits + 5)
    };
    let minutes = (rest.first() == Some(&'m')).then_some(digits + 1);
    [with_suffix('d', 'h'), with_suffix('h', 'm'), minutes]
        .into_iter()
        .flatten()
        .find(|&len| chars.get(len).is_none_or(|next| !is_word(*next)))
}

#[test]
fn normalization_replaces_whole_word_clocks_and_ages() {
    assert_eq!(
        normalized("12:34:56 1d 02h 3h 04m 5m"),
        "<clock> <age> <age> <age>"
    );
    // A clock needs no word boundary, as in the original pattern; an age does.
    assert_eq!(normalized("123:45:678"), "1<clock>8");
    assert_eq!(normalized("x5m 5ms 1d 02hx"), "x5m 5ms 1d 02hx");
    assert_eq!(normalized("󰔟 10m│"), "󰔟 <age>│");
}

#[test]
fn clocks_must_stand_alone() {
    assert!(has_clock(" 12:34:56 "));
    assert!(has_clock("12:34:56"));
    assert!(!has_clock("a12:34:56"));
    assert!(!has_clock("12:34:567"));
}

#[test]
fn session_ranges_skip_escaped_markers() {
    assert_eq!(
        session_range_ids("#[range=session|$1]x##[range=session|$2]#[range=session|$10]"),
        ["$1", "$10"]
    );
    assert!(session_range_ids("#[range=session|$]").is_empty());
}

#[test]
fn thresholds_come_from_client_width_guards() {
    assert_eq!(
        width_thresholds("#{?#{e|>=:#{client_width},120},a,b}#{e|>=:#{client_width},80}x"),
        BTreeSet::from([80, 120])
    );
    assert!(width_thresholds("#{e|>=:#{client_width},}").is_empty());
}
