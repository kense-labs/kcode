#[kani::proof]
fn ask_cannot_inherit_write_access() {
    let access = kani::any();
    let (policy, sandbox) = permissions(access, true);
    assert!(policy == "never" && sandbox_policy_type(sandbox) == "readOnly");
    assert!(approvals_reviewer(access, true).is_none());
}

#[kani::proof]
fn notification_priority_and_deduplication() {
    let s: SessionNotificationState = kani::any();
    let prev = kani::any();
    let pending = kani::any();
    let ping = s.ping_since(&prev, pending);
    let changed = s.indicator != prev.indicator;
    let error = changed && s.indicator == Indicator::Errored;
    let request = changed && s.indicator == Indicator::AwaitingInput;
    let new_turn = s.last_completed_turn.is_some() && s.last_completed_turn != prev.last_completed_turn;
    assert!((ping == Some(Ping::Attention)) == error);
    assert!((ping == Some(Ping::Request)) == request);
    assert!((ping == Some(Ping::Done)) == (!error && !request && new_turn && s.fresh && !pending));
    assert!(s.ping_since(&s, pending).is_none());
}

#[kani::proof]
fn claude_exact_or_absent() {
    let (i,c,w): (Option<u64>,Option<u64>,Option<u64>) = kani::any();
    let report = prompt_usage(i,c,w);
    let raw = i.unwrap_or(0) as u128 + w.unwrap_or(0) as u128;
    let sum = raw + c.unwrap_or(0) as u128;
    assert!(report.is_some() == ((i.is_some() || c.is_some() || w.is_some()) && sum <= u64::MAX as u128));
    if let Some(u) = report {
        let b = u.breakdown.unwrap();
        assert!(u.tokens.unwrap() as u128 == sum && b.input as u128 == raw);
        assert!(b.cached_input == c.unwrap_or(0));
    }
}

#[kani::proof]
fn pi_exact_or_absent() {
    let (i,c,w,o,window) = kani::any();
    let report = pi(i,c,w,o,window);
    let raw = i as u128 + w as u128;
    let sum = raw + c as u128 + o as u128;
    assert!(report.is_some() == (sum <= u64::MAX as u128));
    if let Some(u) = report {
        let b = u.breakdown.unwrap();
        assert!(u.tokens.unwrap() as u128 == sum && b.input as u128 == raw);
        assert!(b.cached_input == c && b.output == o && u.window == window);
    }
}

#[kani::proof]
fn codex_disjoint_subtotals() {
    let (i,o,t,c,r,w) = kani::any();
    let report = normalize(i,o,t,c,r,w);
    let has_input = i.is_some();
    let (i,o,c,r) = (i.unwrap_or(0),o.unwrap_or(0),c.unwrap_or(0),r.unwrap_or(0));
    let sum = i as u128 + o as u128;
    // Missing input is unknown, so output alone cannot establish a total.
    let total = t.or_else(|| if has_input { u64::try_from(sum).ok() } else { None });
    let window = w.filter(|x| *x > 0);
    let valid = sum > 0 && sum <= total.unwrap_or(0) as u128 && c <= i && r <= o;
    assert!(report.is_some() == (total.is_some() || window.is_some()));
    if let Some(AgentEvent::ContextUsage { tokens, window: actual }) = report {
        assert!(tokens == total && actual == window);
    }
    assert!(matches!(report, Some(AgentEvent::ContextReport {..})) == valid);
    if let Some(AgentEvent::ContextReport {usage}) = report {
        let b = usage.breakdown.unwrap();
        assert!(b.cached_input == c && b.reasoning == r);
        assert!(b.input as u128 + c as u128 == i as u128);
        assert!(b.output as u128 + r as u128 == o as u128);
        assert!(usage.tokens == Some(t.unwrap_or(sum as u64)));
        assert!(usage.window == w.filter(|x| *x != 0));
    }
}

#[kani::proof]
#[kani::unwind(15)]
fn context_snapshot_is_idempotent() {
    let (old, update) = kani::any();
    let next = merge(old, update);
    assert!(merge(next, update) == next);
    assert!(next.tokens == update.tokens.or(old.tokens));
    assert!(next.window == update.window.filter(|x| *x != 0).or(old.window));
    if let Some(total) = update.tokens {
        assert!(next.breakdown == update.breakdown.filter(|b| b.fits(total)));
    } else {
        assert!(next.breakdown == old.breakdown);
    }
}

#[kani::proof]
fn child_buffer_conserves_bytes() {
    let (total, child, bytes): (usize, usize, usize) = kani::any();
    kani::assume(child <= total && total <= MAX_PENDING_BYTES);
    let mut q = Queue { pending_bytes: total };
    let mut pending = Child { bytes: child };
    let accepted = q.push(&mut pending, bytes);
    assert!(accepted == (bytes <= MAX_PENDING_BYTES - total));
    assert!(q.pending_bytes <= MAX_PENDING_BYTES);
    assert!(pending.bytes == child + if accepted { bytes } else { 0 });
    q.drain(pending);
    assert!(q.pending_bytes == total - child);
}

#[kani::proof]
#[kani::unwind(14)]
fn requested_notification_policy() {
    let (enabled, background_only, focused, desktop) = kani::any();
    let action = asked_outcome(enabled, background_only, focused, desktop);
    assert!((action == "posted") == (desktop && enabled && (!focused || !background_only)));
    assert!((action == "unavailable") == !desktop);
    assert!((action == "off") == (desktop && !enabled));
    assert!((action == "held") == (desktop && enabled && focused && background_only));
}

#[kani::proof]
#[kani::unwind(16)]
fn decoded_action_policy_is_turn_scoped() {
    let access: AccessMode = kani::any();
    let title_only: bool = kani::any();
    let kind: u8 = kani::any();
    let action = match kind {
        0 => Some(("ask", "task")),
        1 => Some(("debug", "task")),
        2 => Some(("multi", "task")),
        _ => None,
    };
    let (policy, sandbox, reviewer) = turn_policy(action, access, title_only);
    if kind == 0 || title_only {
        assert!(policy == "never");
        assert!(sandbox == SandboxLevel::ReadOnly);
        assert!(reviewer.is_none());
    } else {
        assert!((policy, sandbox) == permissions(access, false));
        assert!(reviewer == approvals_reviewer(access, false));
    }
}

#[kani::proof]
#[kani::unwind(16)]
fn k_project_action_refuses_vendor_and_enforces_allowlist() {
    let idx: u8 = kani::any();
    let (action, expected) = match idx {
        0 => ("init", true),
        1 => ("new", true),
        2 => ("add", true),
        3 => ("remove", true),
        4 => ("lock", true),
        5 => ("install", true),
        6 => ("tree", true),
        7 => ("verify", true),
        8 => ("audit", true),
        9 => ("fetch", true),
        10 => ("vendor", false),
        11 => ("vendor-copy", false),
        _ => ("unknown", false),
    };
    let ok = k_project_action_allowed(action);
    assert!(ok == expected);
    assert!(!k_project_action_allowed("vendor"));
}

#[kani::proof]
#[kani::unwind(16)]
fn klang_toolchain_precedence_and_no_shim_recursion() {
    let (env_ok, bundled_ok, data_builtin_ok, k_home_ok, user_klang_ok, path_ok, is_shim): (
        bool, bool, bool, bool, bool, bool, bool,
    ) = kani::any();
    let dir_name = if is_shim { "cli-shim" } else { "bin" };
    let src = resolve_klang_source(
        env_ok,
        bundled_ok,
        data_builtin_ok,
        k_home_ok,
        user_klang_ok,
        path_ok,
        dir_name,
    );
    if env_ok {
        assert!(src == 1);
    } else if bundled_ok {
        assert!(src == 2);
    } else if data_builtin_ok {
        assert!(src == 3);
    } else if k_home_ok {
        assert!(src == 4);
    } else if user_klang_ok {
        assert!(src == 5);
    } else if path_ok && !is_shim {
        assert!(src == 6);
    } else {
        assert!(src == 0);
    }
    assert!(!(src == 6 && is_shim));
}

#[kani::proof]
fn builtin_skills_merge_preserves_user_and_project_precedence() {
    let (has_project, has_user, has_builtin): (bool, bool, bool) = kani::any();
    let winner = merge_skill_origin(has_project, has_user, has_builtin);
    if has_project {
        assert!(winner == Some(SkillOrigin::Project));
    } else if has_user {
        assert!(winner == Some(SkillOrigin::User));
    } else if has_builtin {
        assert!(winner == Some(SkillOrigin::Builtin));
    } else {
        assert!(winner.is_none());
    }
}

#[kani::proof]
fn k_default_stack_directive_present_across_all_modes() {
    let (use_cli, sandboxed_bridge, allow_external, waits, side_chats_only): (
        bool, bool, bool, bool, bool,
    ) = kani::any();
    assert!(mode_carries_k_default_stack(
        use_cli,
        sandboxed_bridge,
        allow_external,
        waits,
        side_chats_only
    ));
}
