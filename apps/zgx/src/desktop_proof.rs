// Bounded state exploration using the app's Luau VM and source, with synchronous state cells.
use zgx_script::{ScriptHost, testing::TestApp};

fn section<'a>(text: &'a str, from: &str, until: &str) -> &'a str {
    let start = text.find(from).unwrap_or_else(|| panic!("missing {from}"));
    let (body, _) = text[start..]
        .split_once(until)
        .unwrap_or_else(|| panic!("missing {until}"));
    body
}

#[test]
fn desktop_bounded_transitions() {
    let ui = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("ui");
    let tmp = tempfile::tempdir().unwrap();
    let templates = tmp.path().join("templates");
    super::plugins::live::sync_kcode(&ui, &templates).unwrap();
    super::plugins::live::compose(
        &templates,
        super::plugins::live::BUILTIN,
        &Default::default(),
        false,
    )
    .unwrap();
    let entry = templates
        .join(super::plugins::live::LIVE)
        .join("bounded.luau");
    let split = include_str!("../ui/screens/shell/split.luau");
    let mut program = include_str!("../../../verification/desktop/bounded.luau").to_owned();
    for (marker, src, begin, end) in [
        (
            "LEAVES",
            split,
            "local function leaf(",
            "local function normalize(",
        ),
        (
            "KEYS",
            split,
            "local function key_of(",
            "local function keyed(",
        ),
        (
            "TABS",
            split,
            "local function preview(",
            "ui.effect(function()\n\tlocal list = trees:get()",
        ),
        (
            "CHECKOUTS",
            include_str!("../ui/screens/shell/sidebar.luau"),
            "local function checkouts_of(",
            "local function oldest_checkout(",
        ),
        (
            "REMOVE",
            include_str!("../ui/screens/shell/sidebar.luau"),
            "local going: { string } = { id }",
            "for _, gone in going do",
        ),
        (
            "ORDER",
            include_str!("../ui/ds/sidebar.luau"),
            "local function ranked(all: { Session })",
            "if #stored > 0 then",
        ),
        (
            "SHELF",
            include_str!("../ui/screens/shell/activity.luau"),
            "local UNDER_WAY",
            "function M.waiting_on(",
        ),
        (
            "APPEARANCE",
            include_str!("../ui/screens/shell/appearance.luau"),
            "M.showing =",
            "function M.effect_now",
        ),
        (
            "LABELS",
            include_str!("../ui/screens/plugins/settings.luau"),
            "local option_keys:",
            "local displayed =",
        ),
        (
            "COUNTS",
            include_str!("../ui/ds/context_usage.luau"),
            "type Part =",
            "function M.Card",
        ),
        (
            "COMMAND",
            include_str!("../ui/ds/composer.luau"),
            "local mode, args = string.match(text,",
            "if warning then",
        ),
        (
            "EDIT",
            include_str!("../ui/ds/composer_actions.luau"),
            "local function mode_prefix(",
            "return ui.popover(",
        ),
        (
            "MAP",
            include_str!("../ui/ds/code_minimap.luau"),
            "local function geometry(",
            "return ui.div {",
        ),
        (
            "SKILL_I18N",
            include_str!("../ui/screens/chat/invocations.luau"),
            "local BUILTIN_SKILL_I18N:",
            "function M.items(",
        ),
    ] {
        let key = format!("--@{marker}");
        assert_eq!(program.matches(&key).count(), 1);
        program = program.replace(&key, section(src, begin, end));
    }
    std::fs::write(&entry, program).unwrap();
    let mut app =
        TestApp::new(move |rt| ScriptHost::new(rt, &entry).limits(super::script_limits()));
    app.frames(2);
    assert_eq!(app.error(), None);
    assert!(app.tree().contains("bounded_ok"), "{}", app.tree());
    eprintln!("{}", app.tree());
}
