use crate::model::{RenderContext, RenderedSegment, SessionInfo};

const LIST_SURFACE_BG: &str = "default";
/*
 * The first item's ">" is a powerline join the orange host segment points into the
 * session list: the arrow ink is the host pill color over the item-colored cell, so the
 * host flows straight on. (Not the "default" token: as fg it would be the bar text color.)
 */
const FIRST_ITEM_ARROW_FG: &str = "#{@GHC_SL_BG_PILL_HOST}";
const ACTIVE_BG: &str = "#{@GHC_SL_BG_SESSION_LIST_ACTIVE}";
const ACTIVE_FG: &str = "#{@GHC_SL_FG_SESSION_LIST_ACTIVE}";
const INACTIVE_NAME_BG: &str = "#{@GHC_SL_BG_SESSION_ITEM_NAME}";
const INACTIVE_NAME_FG: &str = "#{@GHC_SL_FG_SESSION_ITEM_NAME}";
const INACTIVE_NUM_BG: &str = "#{@GHC_SL_BG_SESSION_ITEM_NUM}";
const INACTIVE_NUM_FG: &str = "#{@GHC_SL_FG_SESSION_ITEM_NUM}";
const LAST_FG: &str = "#{@GHC_SL_FG_SESSION_ITEM_LAST}";
/*
 * Inactive items reference shared, styled state prefixes instead of repeating the
 * styles in every cached item; the active item draws plain symbols in its colours.
 */
const INACTIVE_WAIT_PREFIX: &str = "#{E:@GHC_SESSION_WAIT_PREFIX_FMT}";
const INACTIVE_BELL_PREFIX: &str = "#{E:@GHC_SESSION_BELL_PREFIX_FMT}";
const ACTIVE_WAIT_PREFIX: &str = " #{@GHC_SYM_PANE_WAIT}";
const ACTIVE_BELL_PREFIX: &str = " #{@GHC_SYM_WIN_BELL}";
// Background work is unstyled, so every item draws the same plain symbol.
const BACKGROUND_PREFIX: &str = " #{@GHC_SYM_PANE_BACKGROUND}";
const UNNAMED_SYMBOL: &str = "#{@GHC_SYM_SESSION_UNNAMED}";
const RANGE_CLOSE: &str = "#[norange]#[default]";
/*
 * The last item always pads one trailing cell so status-left-length stays constant
 * across the session-owned active variants.
 */
const LAST_RANGE_CLOSE: &str = "#[default]#[norange] #[default]";
const LAST_ITEM_CLOSE: &str = "#[default] #[default]";

/*
 * A status-left cache is embedded in a guarded tmux command. Keep the rendered
 * session-list payload comfortably below tmux's parser limit, leaving headroom
 * for the host segment, cache witness, command syntax, and quoting.
 */
const MAX_SESSION_LIST_RICH_BYTES: usize = 10 * 1024;
/*
 * Session names are user-controlled. Bound their format-expanded representation
 * so one pathological name cannot consume the entire list budget.
 */
const MAX_SESSION_NAME_FORMAT_BYTES: usize = 96;
const DISPLAY_LITERAL_WRAPPER_BYTES: usize = "#{l:}".len();
// Emit the percent after time expansion, at the literal's eventual evaluation depth.
const PERCENT_LITERAL_ESCAPE: &str = "}#{a:37}#{l:";
const OVERFLOW_LITERAL: &str = " … ";

/*
 * These placeholders mirror the arrow separator and unnamed-session glyphs in
 * rich_text. status-left-length uses literal_text as a tmux-width shadow, so
 * update them with the rich item shape.
 */
const ARROW_LITERAL: char = '\u{e0b0}';
const UNNAMED_LITERAL: char = '\u{f07e2}';
const STATE_LITERAL: char = '\u{00a4}';

/**
 * Rebuilds one session-owned cache and returns its visible slice, which layout
 * accounting reuses: overflow items contribute no sampled state width. Active
 * styling is baked for the owner to bound large groups. Last-focus remains
 * per-client because clients sharing a session may have different navigation
 * history.
 */
pub fn session_list(context: &RenderContext) -> (RenderedSegment, &[SessionInfo]) {
    if context.group.sessions.is_empty() {
        return (RenderedSegment::empty(), &context.group.sessions);
    }

    let current_offset = context
        .group
        .sessions
        .iter()
        .position(|session| session.name == context.group.current_session_name)
        .unwrap_or_default();
    let mut start = current_offset;
    let mut end = current_offset + 1;
    let mut rendered = render_session_window(context, start, end);

    loop {
        let left = (start > 0)
            .then(|| render_session_window(context, start - 1, end))
            .filter(|candidate| candidate.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
        let right = (end < context.group.sessions.len())
            .then(|| render_session_window(context, start, end + 1))
            .filter(|candidate| candidate.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);

        match (left, right) {
            (Some(left), Some(right)) => {
                let left_count = current_offset - start;
                let right_count = end - current_offset - 1;
                if left_count <= right_count {
                    start -= 1;
                    rendered = left;
                } else {
                    end += 1;
                    rendered = right;
                }
            }
            (Some(left), None) => {
                start -= 1;
                rendered = left;
            }
            (None, Some(right)) => {
                end += 1;
                rendered = right;
            }
            (None, None) => break,
        }
    }

    debug_assert!(rendered.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
    (rendered, &context.group.sessions[start..end])
}

fn render_session_window(context: &RenderContext, start: usize, end: usize) -> RenderedSegment {
    let mut literal_text = String::new();
    let mut rich_text = String::new();
    let session_count = context.group.sessions.len();
    let entry_count = end - start + usize::from(start > 0) + usize::from(end < session_count);
    let mut entry_offset = 0;
    let mut previous_active: Option<bool> = None;

    if start > 0 {
        push_overflow_item(
            &mut literal_text,
            &mut rich_text,
            previous_active,
            entry_offset + 1 == entry_count,
        );
        previous_active = Some(false);
        entry_offset += 1;
    }

    for (offset, session) in context.group.sessions[start..end].iter().enumerate() {
        let index = start + offset + 1;
        let is_last = entry_offset + 1 == entry_count;
        let is_active = session.name == context.group.current_session_name;
        /*
         * tmux accepts `new-session -s ''`; such an item shows a symbol and its id.
         * It skips last-focus: `client_last_session` is also empty without a previous
         * session, so the comparison cannot tell the two apart.
         */
        let (title_literal, title, last_focus_session_name) = if session.name.is_empty() {
            (
                format!("{UNNAMED_LITERAL} {}", session.id),
                format!("{UNNAMED_SYMBOL} {}", session.id),
                None,
            )
        } else {
            let (display_name, name_was_truncated) = bounded_session_name(&session.name);
            let title = display_literal(&display_name);
            (
                display_name,
                title,
                (!name_was_truncated).then_some(session.name.as_str()),
            )
        };

        rich_text.push_str(&format!("#[range=session|{}]", session.id));
        literal_text.push(ARROW_LITERAL);
        match previous_active {
            Some(left_active) => rich_text.push_str(&render_join_separator(left_active, is_active)),
            None => rich_text.push_str(&render_left_edge(is_active)),
        }
        literal_text.push_str(&render_item_body_literal(&title_literal, index, is_active));
        rich_text.push_str(&render_item_body_with_last_focus(
            &title,
            &session.id,
            index,
            is_active,
            last_focus_session_name,
        ));
        if is_last {
            literal_text.push(ARROW_LITERAL);
            literal_text.push(' ');
            rich_text.push_str(&render_right_edge(is_active));
            rich_text.push_str(LAST_RANGE_CLOSE);
        } else {
            rich_text.push_str(RANGE_CLOSE);
        }
        previous_active = Some(is_active);
        entry_offset += 1;
    }

    if end < session_count {
        push_overflow_item(&mut literal_text, &mut rich_text, previous_active, true);
    }

    RenderedSegment {
        literal_text,
        rich_text,
    }
}

fn push_overflow_item(
    literal_text: &mut String,
    rich_text: &mut String,
    previous_active: Option<bool>,
    is_last: bool,
) {
    literal_text.push(ARROW_LITERAL);
    match previous_active {
        Some(left_active) => rich_text.push_str(&render_join_separator(left_active, false)),
        None => rich_text.push_str(&render_left_edge(false)),
    }
    literal_text.push_str(OVERFLOW_LITERAL);
    rich_text.push_str(&format!(
        "#[fg={INACTIVE_NAME_BG}#,bg={INACTIVE_NAME_FG}#,reverse] …#[fg={INACTIVE_NUM_BG}#,bg={INACTIVE_NUM_FG}] #[noreverse]"
    ));
    if is_last {
        literal_text.push(ARROW_LITERAL);
        literal_text.push(' ');
        rich_text.push_str(&render_right_edge(false));
        rich_text.push_str(LAST_ITEM_CLOSE);
    }
}

fn bounded_session_name(session_name: &str) -> (String, bool) {
    let body_budget = MAX_SESSION_NAME_FORMAT_BYTES - DISPLAY_LITERAL_WRAPPER_BYTES;
    let ellipsis_bytes = '…'.len_utf8();
    let mut display_name = String::new();
    let mut rendered_bytes = 0;
    let mut truncated = false;

    for character in session_name.chars() {
        let character_bytes = display_literal_character_bytes(character);
        if rendered_bytes + character_bytes > body_budget {
            truncated = true;
            break;
        }
        display_name.push(character);
        rendered_bytes += character_bytes;
    }

    if truncated {
        while rendered_bytes + ellipsis_bytes > body_budget {
            let character = display_name
                .pop()
                .expect("session-name budget always fits an ellipsis");
            rendered_bytes -= display_literal_character_bytes(character);
        }
        display_name.push('…');
    }

    (display_name, truncated)
}

fn display_literal_character_bytes(character: char) -> usize {
    match character {
        '#' => 4,
        '}' => 2,
        '%' => PERCENT_LITERAL_ESCAPE.len(),
        _ => character.len_utf8(),
    }
}

/**
 * Inactive foreground: orange last-focus ink when this item is the client's
 * `client_last_session`, otherwise the base item ink.
 * The compared name is a literal so a `,`/`#`/`}` in it cannot split the surrounding DSL.
 */
fn last_focus_fg(session_name: &str, base_fg: &str) -> String {
    let name = compare_literal(session_name);
    format!("#{{?#{{==:#{{client_last_session}},{name}}},{LAST_FG},{base_fg}}}")
}

/**
 * Protects a comparison value from format parsing and repeated time expansion.
 * The literal wrapper protects commas; hashes and closing braces survive one
 * format-unescape pass. Native percent fragments are inserted last so their
 * delimiters remain executable, including inside nested conditional branches.
 */
fn compare_literal(session_name: &str) -> String {
    let escaped = session_name
        .replace('#', "##")
        .replace('}', "#}")
        .replace('%', PERCENT_LITERAL_ESCAPE);
    format!("#{{l:{escaped}}}")
}

/**
 * Display text crosses format expansion and drawing, each of which folds hashes.
 * Escape hashes twice to preserve literal style-like names; closing braces only
 * need format escaping. Percent fragments are inserted last to produce literal
 * characters after time expansion, without escaping their native format syntax.
 */
fn display_literal(session_name: &str) -> String {
    let escaped = session_name
        .replace('#', "####")
        .replace('}', "#}")
        .replace('%', PERCENT_LITERAL_ESCAPE);
    format!("#{{l:{escaped}}}")
}

fn render_arrow(fg: &str, bg: &str, opaque_background: bool) -> String {
    // Reverse keeps item fills as opaque as separator glyphs in Ghostty.
    if opaque_background {
        return format!("#[fg={bg}#,bg={fg}#,reverse]#{{@GHC_SEP_ARROW_RIGHT}}#[noreverse]");
    }
    format!("#[fg={fg}#,bg={bg}]#{{@GHC_SEP_ARROW_RIGHT}}")
}

fn render_left_edge(first_active: bool) -> String {
    /*
     * The orange host segment points its ">" arrow into the first item: ink = host pill
     * color, bg = the owning session's statically selected item color.
     */
    render_arrow(
        FIRST_ITEM_ARROW_FG,
        if first_active {
            ACTIVE_BG
        } else {
            INACTIVE_NAME_BG
        },
        true,
    )
}

fn render_join_separator(left_active: bool, right_active: bool) -> String {
    /*
     * Powerline seam between two items: ink = left item's trailing (num) bg, bg = right
     * item's leading (name) bg.
     */
    let fg = if left_active {
        ACTIVE_BG
    } else {
        INACTIVE_NUM_BG
    };
    let bg = if right_active {
        ACTIVE_BG
    } else {
        INACTIVE_NAME_BG
    };
    render_arrow(fg, bg, true)
}

fn render_right_edge(last_active: bool) -> String {
    let fg = if last_active {
        ACTIVE_BG
    } else {
        INACTIVE_NUM_BG
    };
    render_arrow(fg, LIST_SURFACE_BG, false)
}

fn render_item_body_literal(title: &str, index: usize, is_active: bool) -> String {
    /*
     * Keep one state slot in the responsive-layout shadow so idle/single-state
     * metric thresholds remain stable. status-left-length separately reserves
     * the two further slots a session may show. The active body
     * separates title and index with " | ", one column wider than inactive.
     */
    let separator = if is_active { " | " } else { "  " };
    format!(" {STATE_LITERAL} {title}{separator}{index} ")
}

/**
 * `title` is draw-safe rich text; the last-focus name stays raw for comparison.
 */
fn render_item_body_with_last_focus(
    title: &str,
    session_id: &str,
    index: usize,
    is_active: bool,
    last_focus_session_name: Option<&str>,
) -> String {
    if is_active {
        return active_item_body(title, session_id, index);
    }
    inactive_item_body_with_last_focus(title, session_id, index, last_focus_session_name)
}

fn active_item_body(title: &str, session_id: &str, index: usize) -> String {
    let state_prefix = session_state_prefix(session_id, ACTIVE_WAIT_PREFIX, ACTIVE_BELL_PREFIX);

    // Reverse cells stay opaque in Ghostty; swapping colors preserves the theme.
    format!(
        "#[fg={ACTIVE_BG}#,bg={ACTIVE_FG}#,reverse#,bold]{state_prefix} {title} | {index} #[noreverse]"
    )
}

fn inactive_item_body_with_last_focus(
    title: &str,
    session_id: &str,
    index: usize,
    last_focus_session_name: Option<&str>,
) -> String {
    let name_fg = last_focus_session_name.map_or_else(
        || INACTIVE_NAME_FG.to_string(),
        |name| last_focus_fg(name, INACTIVE_NAME_FG),
    );
    let num_fg = last_focus_session_name.map_or_else(
        || INACTIVE_NUM_FG.to_string(),
        |name| last_focus_fg(name, INACTIVE_NUM_FG),
    );
    let state_prefix = session_state_prefix(session_id, INACTIVE_WAIT_PREFIX, INACTIVE_BELL_PREFIX);

    /*
     * The title style resumes after the space that follows the prefix: Ghostty draws a
     * Nerd Font icon across a following space in that cell's colour, so an icon coloured
     * only in its own cell renders half in the title colour.
     */
    format!(
        "#[fg={INACTIVE_NAME_BG}#,bg={name_fg}#,reverse]{state_prefix} #[fg={INACTIVE_NAME_BG}#,bg={name_fg}#,nobold]{title} #[fg={INACTIVE_NUM_BG}#,bg={num_fg}] {index} #[noreverse]"
    )
}

/**
 * Renders the set of sampled states before the title. The unstyled spinner and
 * background mark lead so they keep the item colours; the wait and bell prefixes
 * carry their own styles. The sampler publishes background only for a session with
 * no other state, so it never widens an item beyond one state.
 */
fn session_state_prefix(session_id: &str, wait_prefix: &str, bell_prefix: &str) -> String {
    format!(
        "#{{?#{{==:#{{@GHC_SL_SCHED_ACTIVE}},1}},#{{?#{{m:*|R{session_id}|*,#{{@GHC_SL_SESSION_STATES}}}},#{{=2:#{{E:@GHC_SESSION_RUNNING_PREFIX_FMT}}}},}}#{{?#{{m:*|G{session_id}|*,#{{@GHC_SL_SESSION_STATES}}}},{BACKGROUND_PREFIX},}}#{{?#{{m:*|W{session_id}|*,#{{@GHC_SL_SESSION_STATES}}}},{wait_prefix},}}#{{?#{{m:*|B{session_id}|*,#{{@GHC_SL_SESSION_STATES}}}},{bell_prefix},}},}}"
    )
}

#[cfg(test)]
mod tests {
    use super::{
        ACTIVE_BELL_PREFIX, ACTIVE_WAIT_PREFIX, INACTIVE_BELL_PREFIX, INACTIVE_WAIT_PREFIX,
        MAX_SESSION_LIST_RICH_BYTES, MAX_SESSION_NAME_FORMAT_BYTES, RenderedSegment,
        active_item_body, bounded_session_name, compare_literal, display_literal,
        inactive_item_body_with_last_focus, render_item_body_with_last_focus,
        render_join_separator, render_left_edge, render_right_edge, session_list,
        session_state_prefix,
    };
    use crate::model::{RenderContext, SessionInfo, TmuxSnapshot};
    use crate::test_support::{render_context, session as session_info, snapshot};
    use crate::util::width::display_width;

    #[test]
    fn item_body_bakes_the_owner_active_branch() {
        let active =
            render_item_body_with_last_focus(&display_literal("tmux"), "$2", 2, true, Some("tmux"));
        assert!(active.contains("@GHC_SL_FG_SESSION_LIST_ACTIVE"));
        assert!(!active.contains("client_last_session"));

        let inactive = render_item_body_with_last_focus(
            &display_literal("tmux"),
            "$2",
            2,
            false,
            Some("tmux"),
        );
        assert!(inactive.contains("@GHC_SL_FG_SESSION_ITEM_NAME"));
        assert!(inactive.contains("#{==:#{client_last_session},#{l:tmux}}"));
        assert!(inactive.contains("@GHC_SL_SESSION_STATES"));
    }

    #[test]
    fn active_branch_places_state_prefix_before_title() {
        let active = active_item_body(&display_literal("tmux"), "$2", 2);
        let state_prefix = active_state_prefix("$2");
        assert_eq!(
            active,
            format!(
                "#[fg=#{{@GHC_SL_BG_SESSION_LIST_ACTIVE}}#,bg=#{{@GHC_SL_FG_SESSION_LIST_ACTIVE}}#,reverse#,bold]{state_prefix} #{{l:tmux}} | 2 #[noreverse]"
            )
        );
        assert!(!active.contains("@GHC_SL_FG_SESSION_ITEM_LAST"));
    }

    #[test]
    fn inactive_branch_splits_name_and_number_with_last_focus_fg() {
        let inactive =
            inactive_item_body_with_last_focus(&display_literal("dev"), "$2", 2, Some("dev"));
        let name_fg = "#{?#{==:#{client_last_session},#{l:dev}},#{@GHC_SL_FG_SESSION_ITEM_LAST},#{@GHC_SL_FG_SESSION_ITEM_NAME}}";
        let state_prefix = session_state_prefix("$2", INACTIVE_WAIT_PREFIX, INACTIVE_BELL_PREFIX);
        assert_eq!(
            inactive,
            format!(
                "#[fg=#{{@GHC_SL_BG_SESSION_ITEM_NAME}}#,bg={name_fg}#,reverse]{state_prefix} #[fg=#{{@GHC_SL_BG_SESSION_ITEM_NAME}}#,bg={name_fg}#,nobold]#{{l:dev}} #[fg=#{{@GHC_SL_BG_SESSION_ITEM_NUM}}#,bg=#{{?#{{==:#{{client_last_session}},#{{l:dev}}}},#{{@GHC_SL_FG_SESSION_ITEM_LAST}},#{{@GHC_SL_FG_SESSION_ITEM_NUM}}}}] 2 #[noreverse]"
            )
        );
    }

    #[test]
    fn state_prefix_renders_every_sampled_state_independently() {
        assert_eq!(
            active_state_prefix("$2"),
            "#{?#{==:#{@GHC_SL_SCHED_ACTIVE},1},#{?#{m:*|R$2|*,#{@GHC_SL_SESSION_STATES}},#{=2:#{E:@GHC_SESSION_RUNNING_PREFIX_FMT}},}#{?#{m:*|G$2|*,#{@GHC_SL_SESSION_STATES}}, #{@GHC_SYM_PANE_BACKGROUND},}#{?#{m:*|W$2|*,#{@GHC_SL_SESSION_STATES}}, #{@GHC_SYM_PANE_WAIT},}#{?#{m:*|B$2|*,#{@GHC_SL_SESSION_STATES}}, #{@GHC_SYM_WIN_BELL},},}"
        );
    }

    #[test]
    fn compare_literal_escapes_for_the_format_expand_pass_only() {
        /*
         * `==` right-value never reaches format_draw, so a single `#{l:}` fold is enough:
         * `,` is brace-protected, `#`->`##`, `}`->`#}` (and the order keeps `#}`'s `#` intact).
         */
        assert_eq!(compare_literal("a,b"), "#{l:a,b}");
        assert_eq!(compare_literal("a#b"), "#{l:a##b}");
        assert_eq!(compare_literal("a}b"), "#{l:a#}b}");
        assert_eq!(compare_literal("a#}b"), "#{l:a###}b}");
    }

    #[test]
    fn display_literal_double_escapes_hash_for_the_draw_stage() {
        /*
         * Visible text crosses format-expand AND format_draw; each folds `##`->`#`, so `#`
         * must be quadrupled. `}` is not draw-special, so it still only needs `#}`.
         */
        assert_eq!(display_literal("a,b"), "#{l:a,b}");
        assert_eq!(display_literal("a#b"), "#{l:a####b}");
        assert_eq!(display_literal("a}b"), "#{l:a#}b}");
        // A draw-stage style introducer in the name is neutralised, not injected.
        assert_eq!(display_literal("a#[x]"), "#{l:a####[x]}");
    }

    #[test]
    fn item_bodies_use_draw_safe_display_and_expand_safe_compare() {
        let context = context_with_session_infos(
            "a#b",
            vec![session_info("$1", "a#b"), session_info("$2", "c#d")],
        );
        let segment = render_session_list(&context);

        // Display text takes the draw-safe (quadrupled) form in both branches...
        assert!(segment.rich_text.contains(" #{l:a####b} | 1 "));
        assert!(segment.rich_text.contains("nobold]#{l:c####d} "));
        // ...while the last-focus compare right-value keeps the expand-only (doubled) form.
        assert!(
            segment
                .rich_text
                .contains("#{==:#{client_last_session},#{l:c##d}}")
        );
    }

    #[test]
    fn unnamed_session_shows_symbol_and_id_without_last_focus() {
        let sessions = vec![session_info("$1", "main"), session_info("$2", "")];

        let on_main = render_session_list(&context_with_session_infos("main", sessions.clone()));
        assert!(
            on_main
                .rich_text
                .contains("nobold]#{@GHC_SYM_SESSION_UNNAMED} $2 ")
        );
        assert!(!on_main.rich_text.contains("#{l:}"));
        assert_eq!(
            on_main.literal_text,
            "\u{e0b0} ¤ main | 1 \u{e0b0} ¤ \u{f07e2} $2  2 \u{e0b0} "
        );

        let on_unnamed = render_session_list(&context_with_session_infos("", sessions));
        assert!(
            on_unnamed
                .rich_text
                .contains(" #{@GHC_SYM_SESSION_UNNAMED} $2 | 2 ")
        );
        assert_eq!(
            display_width(&on_main.literal_text),
            display_width(&on_unnamed.literal_text)
        );
    }

    #[test]
    fn join_separator_uses_baked_neighbor_states() {
        assert_eq!(
            render_join_separator(true, false),
            "#[fg=#{@GHC_SL_BG_SESSION_ITEM_NAME}#,bg=#{@GHC_SL_BG_SESSION_LIST_ACTIVE}#,reverse]#{@GHC_SEP_ARROW_RIGHT}#[noreverse]"
        );
        assert_eq!(
            render_join_separator(false, true),
            "#[fg=#{@GHC_SL_BG_SESSION_LIST_ACTIVE}#,bg=#{@GHC_SL_BG_SESSION_ITEM_NUM}#,reverse]#{@GHC_SEP_ARROW_RIGHT}#[noreverse]"
        );
        assert_eq!(
            render_join_separator(false, false),
            "#[fg=#{@GHC_SL_BG_SESSION_ITEM_NAME}#,bg=#{@GHC_SL_BG_SESSION_ITEM_NUM}#,reverse]#{@GHC_SEP_ARROW_RIGHT}#[noreverse]"
        );
    }

    #[test]
    fn left_edge_uses_baked_first_item_state() {
        assert_eq!(
            render_left_edge(true),
            "#[fg=#{@GHC_SL_BG_SESSION_LIST_ACTIVE}#,bg=#{@GHC_SL_BG_PILL_HOST}#,reverse]#{@GHC_SEP_ARROW_RIGHT}#[noreverse]"
        );
        assert_eq!(
            render_left_edge(false),
            "#[fg=#{@GHC_SL_BG_SESSION_ITEM_NAME}#,bg=#{@GHC_SL_BG_PILL_HOST}#,reverse]#{@GHC_SEP_ARROW_RIGHT}#[noreverse]"
        );
    }

    #[test]
    fn right_edge_uses_baked_last_item_state() {
        assert_eq!(
            render_right_edge(false),
            "#[fg=#{@GHC_SL_BG_SESSION_ITEM_NUM}#,bg=default]#{@GHC_SEP_ARROW_RIGHT}"
        );
    }

    #[test]
    fn literal_text_accounts_for_visible_session_list_glyphs() {
        let context = context_with_sessions("dev", [("$1", "dev"), ("$2", "yui")]);
        let segment = render_session_list(&context);

        assert_eq!(
            segment.literal_text,
            "\u{e0b0} ¤ dev | 1 \u{e0b0} ¤ yui  2 \u{e0b0} "
        );
    }

    #[test]
    fn session_owned_rich_text_bakes_a_different_active_item() {
        let on_dev = render_session_list(&context_with_sessions(
            "dev",
            [("$1", "dev"), ("$2", "yui")],
        ));
        let on_yui = render_session_list(&context_with_sessions(
            "yui",
            [("$1", "dev"), ("$2", "yui")],
        ));

        // The active separator moves with the owner; the width shadow does not.
        assert_eq!(
            display_width(&on_dev.literal_text),
            display_width(&on_yui.literal_text)
        );
        assert_ne!(on_dev.rich_text, on_yui.rich_text);
        assert!(on_dev.rich_text.contains(&active_state_prefix("$1")));
        assert!(on_yui.rich_text.contains(&active_state_prefix("$2")));
    }

    #[test]
    fn single_visible_session_still_renders_session_list() {
        let context = context_with_sessions("dev", [("$1", "dev")]);
        let segment = render_session_list(&context);

        assert!(segment.rich_text.contains("#[range=session|$1]"));
        assert!(segment.rich_text.contains("@GHC_SL_BG_SESSION_LIST_ACTIVE"));
        assert_eq!(segment.literal_text, "\u{e0b0} ¤ dev | 1 \u{e0b0} ");
    }

    #[test]
    fn empty_session_group_renders_empty_list() {
        let context = context_with_sessions("dev", []);
        let segment = render_session_list(&context);

        assert_eq!(segment, RenderedSegment::empty());
    }

    #[test]
    fn rendered_list_emits_per_client_last_focus_marker() {
        let context = context_with_sessions("dev", [("$1", "dev"), ("$2", "yui")]);
        let segment = render_session_list(&context);

        assert!(segment.rich_text.contains("@GHC_SL_FG_SESSION_ITEM_LAST"));
        assert!(
            segment
                .rich_text
                .contains("#{==:#{client_last_session},#{l:yui}}")
        );
        assert!(segment.rich_text.contains("#[range=session|$2]"));
        assert_eq!(
            segment.literal_text,
            "\u{e0b0} ¤ dev | 1 \u{e0b0} ¤ yui  2 \u{e0b0} "
        );
    }

    #[test]
    fn rendered_list_includes_independent_state_prefixes_and_literal_width() {
        let context = context_with_sessions("dev", [("$1", "dev"), ("$2", "yui")]);
        let segment = render_session_list(&context);

        assert!(segment.rich_text.contains("@GHC_SYM_WIN_BELL"));
        assert!(segment.rich_text.contains("|B$2|"));
        assert!(segment.rich_text.contains("|W$2|"));
        // Inactive items reference the shared styled prefixes instead of inlining them.
        assert!(segment.rich_text.contains("@GHC_SESSION_WAIT_PREFIX_FMT"));
        assert!(segment.rich_text.contains("@GHC_SESSION_BELL_PREFIX_FMT"));
        assert!(!segment.rich_text.contains("@GHC_SL_FG_SESSION_ITEM_BELL"));
        assert!(segment.rich_text.contains("#[range=session|$2]"));
        assert_eq!(
            segment.literal_text,
            "\u{e0b0} ¤ dev | 1 \u{e0b0} ¤ yui  2 \u{e0b0} "
        );
    }

    #[test]
    fn session_owned_cache_stays_bounded_and_keeps_current_global_index() {
        let sessions = (1..=40)
            .map(|index| session_info(&format!("${index}"), &format!("s{index:02}")))
            .collect();
        let context = context_with_session_infos("s20", sessions);

        let segment = render_session_list(&context);

        assert!(
            segment.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES,
            "session list cache grew to {} bytes",
            segment.rich_text.len()
        );
        assert!(segment.rich_text.contains("#{l:s20}"));
        assert!(segment.rich_text.contains(&active_state_prefix("$20")));
        assert!(segment.literal_text.starts_with("\u{e0b0} … "));
        assert!(segment.literal_text.contains("… \u{e0b0} "));
    }

    #[test]
    fn bounded_window_keeps_current_at_group_edges() {
        let sessions = (1..=40)
            .map(|index| session_info(&format!("${index}"), &format!("s{index:02}")))
            .collect::<Vec<_>>();

        let first = render_session_list(&context_with_session_infos("s01", sessions.clone()));
        let last = render_session_list(&context_with_session_infos("s40", sessions));

        assert!(first.rich_text.contains(&active_state_prefix("$1")));
        assert!(last.rich_text.contains(&active_state_prefix("$40")));
        assert!(first.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
        assert!(last.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
    }

    #[test]
    fn visible_sessions_match_the_rendered_ranges_after_bounding() {
        let sessions = (1..=40)
            .map(|index| session_info(&format!("${index}"), &format!("s{index:02}")))
            .collect();
        let context = context_with_session_infos("s20", sessions);
        let (segment, visible) = session_list(&context);

        assert!(visible.len() < context.group.sessions.len());
        assert!(visible.iter().any(|session| session.name == "s20"));
        for session in &context.group.sessions {
            assert_eq!(
                segment
                    .rich_text
                    .contains(&format!("#[range=session|{}]", session.id)),
                visible.iter().any(|item| item.id == session.id)
            );
        }
    }

    #[test]
    fn oversized_current_session_name_is_truncated_to_budget() {
        let long_name = "#".repeat(MAX_SESSION_LIST_RICH_BYTES * 2);
        let context = context_with_session_infos(&long_name, vec![session_info("$1", &long_name)]);

        let segment = render_session_list(&context);

        assert!(segment.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
        assert!(segment.literal_text.contains('…'));
        assert!(!segment.rich_text.contains(&long_name));
    }

    #[test]
    fn percent_names_fit_both_display_and_comparison_format_budgets() {
        for name in ["literal-%H", "rate-100%", "mix-%H#[],}中"] {
            let (display_name, truncated) = bounded_session_name(name);
            assert!(!truncated);
            assert_eq!(display_name, name);
            assert!(display_literal(&display_name).len() <= MAX_SESSION_NAME_FORMAT_BYTES);
            assert!(compare_literal(&display_name).len() <= MAX_SESSION_NAME_FORMAT_BYTES);
        }

        for pattern in ["%", "%H", "%#}中"] {
            let name = pattern.repeat(MAX_SESSION_NAME_FORMAT_BYTES);
            let (display_name, truncated) = bounded_session_name(&name);
            assert!(truncated);
            assert!(display_name.ends_with('…'));
            assert!(name.starts_with(display_name.trim_end_matches('…')));
            assert!(display_literal(&display_name).len() <= MAX_SESSION_NAME_FORMAT_BYTES);
            assert!(compare_literal(&display_name).len() <= MAX_SESSION_NAME_FORMAT_BYTES);
        }
    }

    #[test]
    fn oversized_inactive_name_drops_full_last_focus_comparison() {
        let long_name = "#".repeat(MAX_SESSION_LIST_RICH_BYTES * 2);
        let context = context_with_session_infos(
            "main",
            vec![session_info("$1", "main"), session_info("$2", &long_name)],
        );

        let segment = render_session_list(&context);

        assert!(segment.rich_text.len() <= MAX_SESSION_LIST_RICH_BYTES);
        assert!(segment.literal_text.contains('…'));
        assert!(!segment.rich_text.contains("client_last_session"));
    }

    fn render_session_list(context: &RenderContext) -> RenderedSegment {
        session_list(context).0
    }

    fn active_state_prefix(session_id: &str) -> String {
        session_state_prefix(session_id, ACTIVE_WAIT_PREFIX, ACTIVE_BELL_PREFIX)
    }

    fn context_with_sessions<const N: usize>(
        current_session_name: &str,
        sessions: [(&str, &str); N],
    ) -> RenderContext {
        let sessions = sessions
            .into_iter()
            .map(|(id, name)| session_info(id, name))
            .collect::<Vec<_>>();

        context_with_session_infos(current_session_name, sessions)
    }

    fn context_with_session_infos(
        current_session_name: &str,
        sessions: Vec<SessionInfo>,
    ) -> RenderContext {
        render_context(
            TmuxSnapshot {
                current_session_name: current_session_name.to_string(),
                sessions: sessions.clone(),
                ..snapshot()
            },
            sessions,
        )
    }
}
