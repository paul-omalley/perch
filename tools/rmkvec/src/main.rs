// Prints the postcard bytes of RMK key actions: one line per case, "name<TAB>hex".
// The first twelve cases are the original set (kept in the same order). The rest cover every key code, every Action variant and enough
// parameter values (layers, modifiers, user ids, morse profiles) for the Swift and C# codecs to be tested against.
mod tables;

use rmk_types::action::{Action, KeyAction};
use rmk_types::keycode::{ConsumerKey, HidKeyCode, KeyCode, SpecialKey};
use rmk_types::modifier::ModifierCombination;
use rmk_types::morse::{MorseMode, MorseProfile};

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn mods(m: ModifierCombination) -> String {
    let names = ["LCtrl", "LShift", "LAlt", "LGui", "RCtrl", "RShift", "RAlt", "RGui"];
    let bits = m.into_bits();
    let parts: Vec<&str> = (0..8).filter(|i| bits & (1 << i) != 0).map(|i| names[i]).collect();
    if parts.is_empty() { "none".to_string() } else { parts.join("+") }
}

fn m(bits: u8) -> ModifierCombination {
    ModifierCombination::from_bits(bits)
}

fn key_name(k: &KeyCode) -> String {
    match k {
        KeyCode::Hid(h) => format!("Hid({:?})", h),
        KeyCode::Consumer(c) => format!("Consumer({:?})", c),
        KeyCode::SystemControl(s) => format!("SystemControl({:?})", s),
        #[allow(unreachable_patterns)]
        _ => "?".to_string(),
    }
}

fn action_name(a: &Action) -> String {
    match a {
        Action::No => "No".to_string(),
        Action::Key(k) => format!("Key({})", key_name(k)),
        Action::Modifier(x) => format!("Modifier({})", mods(*x)),
        Action::KeyWithModifier(k, x) => format!("KeyWithModifier({:?}, {})", k, mods(*x)),
        Action::LayerOn(n) => format!("LayerOn({})", n),
        Action::LayerOnWithModifier(n, x) => format!("LayerOnWithModifier({}, {})", n, mods(*x)),
        Action::LayerOff(n) => format!("LayerOff({})", n),
        Action::LayerToggle(n) => format!("LayerToggle({})", n),
        Action::DefaultLayer(n) => format!("DefaultLayer({})", n),
        Action::LayerToggleOnly(n) => format!("LayerToggleOnly({})", n),
        Action::TriLayerLower => "TriLayerLower".to_string(),
        Action::TriLayerUpper => "TriLayerUpper".to_string(),
        Action::TriggerMacro(n) => format!("TriggerMacro({})", n),
        Action::OneShotLayer(n) => format!("OneShotLayer({})", n),
        Action::OneShotModifier(x) => format!("OneShotModifier({})", mods(*x)),
        Action::OneShotKey(k) => format!("OneShotKey({:?})", k),
        Action::Light(l) => format!("Light({:?})", l),
        Action::KeyboardControl(k) => format!("KeyboardControl({:?})", k),
        Action::Special(s) => format!("Special({:?})", s),
        Action::User(n) => format!("User({})", n),
        Action::PersistentDefaultLayer(n) => format!("PersistentDefaultLayer({})", n),
        #[allow(unreachable_patterns)]
        _ => "?".to_string(),
    }
}

fn opt_bool(b: Option<bool>) -> &'static str {
    match b { Some(true) => "T", Some(false) => "F", None => "-" }
}

fn opt_num(n: Option<u16>) -> String {
    n.map(|v| v.to_string()).unwrap_or_else(|| "-".to_string())
}

fn profile_name(p: &MorseProfile) -> String {
    let mode = match p.mode() { Some(x) => format!("{:?}", x), None => "-".to_string() };
    format!("P(uni={},flow={},mode={},hold={},gap={})", opt_bool(p.unilateral_tap()), opt_bool(p.enable_flow_tap()), mode, opt_num(p.hold_timeout_ms()), opt_num(p.gap_timeout_ms()))
}

fn name(k: &KeyAction) -> String {
    match k {
        KeyAction::No => "No".to_string(),
        KeyAction::Transparent => "Transparent".to_string(),
        KeyAction::Single(a) => format!("Single({})", action_name(a)),
        KeyAction::Tap(a) => format!("Tap({})", action_name(a)),
        KeyAction::TapHold(a, b, p) => format!("TapHold({}, {}, {})", action_name(a), action_name(b), profile_name(p)),
        KeyAction::Morse(n) => format!("Morse({})", n),
        #[allow(unreachable_patterns)]
        _ => "?".to_string(),
    }
}

fn key(h: HidKeyCode) -> Action {
    Action::Key(KeyCode::Hid(h))
}

fn main() {
    let mut cases: Vec<KeyAction> = vec![
        KeyAction::No,
        KeyAction::Transparent,
        KeyAction::Single(key(HidKeyCode::A)),
        KeyAction::Single(Action::LayerOn(1)),
        KeyAction::Single(Action::LayerToggle(2)),
        KeyAction::Single(Action::TriggerMacro(3)),
        KeyAction::Single(Action::Special(SpecialKey::Repeat)),
        KeyAction::Single(Action::Special(SpecialKey::GraveEscape)),
        KeyAction::Single(Action::User(5)),
        KeyAction::Tap(key(HidKeyCode::B)),
        KeyAction::Morse(4),
        KeyAction::Single(Action::KeyWithModifier(HidKeyCode::A, ModifierCombination::new_from(false, false, false, false, true))),
    ];

    // Every key code of the three key families.
    for (_, h) in tables::HID { cases.push(KeyAction::Single(key(*h))); }
    for (_, c) in tables::CONSUMER { cases.push(KeyAction::Single(Action::Key(KeyCode::Consumer(*c)))); }
    for (_, s) in tables::SYSTEM { cases.push(KeyAction::Single(Action::Key(KeyCode::SystemControl(*s)))); }

    // Unit-like families: every light action, keyboard action and special key.
    for (_, l) in tables::LIGHT { cases.push(KeyAction::Single(Action::Light(*l))); }
    for (_, k) in tables::KEYBOARD { cases.push(KeyAction::Single(Action::KeyboardControl(*k))); }
    for (_, s) in tables::SPECIAL { cases.push(KeyAction::Single(Action::Special(*s))); }

    // Actions with a number: layers, macros, user ids.
    let layers: [u8; 8] = [0, 1, 2, 7, 15, 16, 31, 255];
    for n in layers {
        cases.push(KeyAction::Single(Action::LayerOn(n)));
        cases.push(KeyAction::Single(Action::LayerOff(n)));
        cases.push(KeyAction::Single(Action::LayerToggle(n)));
        cases.push(KeyAction::Single(Action::DefaultLayer(n)));
        cases.push(KeyAction::Single(Action::LayerToggleOnly(n)));
        cases.push(KeyAction::Single(Action::OneShotLayer(n)));
        cases.push(KeyAction::Single(Action::PersistentDefaultLayer(n)));
    }
    for n in [0u8, 1, 3, 31, 127, 128, 255] { cases.push(KeyAction::Single(Action::TriggerMacro(n))); }
    for n in [0u8, 1, 5, 0x7F, 0x80, 0x81, 0x82, 0x83, 0x84, 0x90, 0x91, 0x9F, 0xAF, 0xB0, 0xB1, 0xB2, 0xB3, 0xFF] { cases.push(KeyAction::Single(Action::User(n))); }
    cases.push(KeyAction::Single(Action::TriLayerLower));
    cases.push(KeyAction::Single(Action::TriLayerUpper));
    cases.push(KeyAction::Single(Action::No));

    // Modifiers: single, combined, both hands, none, all.
    let mod_bits: [u8; 14] = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x03, 0x05, 0x0F, 0xF0, 0xFF];
    for b in mod_bits {
        cases.push(KeyAction::Single(Action::Modifier(m(b))));
        cases.push(KeyAction::Single(Action::OneShotModifier(m(b))));
        cases.push(KeyAction::Single(Action::KeyWithModifier(HidKeyCode::C, m(b))));
        cases.push(KeyAction::Single(Action::LayerOnWithModifier(2, m(b))));
    }
    for k in [HidKeyCode::A, HidKeyCode::Space, HidKeyCode::Kc1, HidKeyCode::Enter, HidKeyCode::LeftBracket, HidKeyCode::F12, HidKeyCode::LCtrl, HidKeyCode::RGui] {
        cases.push(KeyAction::Single(Action::OneShotKey(k)));
        cases.push(KeyAction::Single(Action::KeyWithModifier(k, ModifierCombination::LSHIFT)));
    }
    for n in [0u8, 1, 15, 255] {
        cases.push(KeyAction::Single(Action::LayerOnWithModifier(n, ModifierCombination::LCTRL | ModifierCombination::LSHIFT)));
    }

    // Tap on its own.
    for h in [HidKeyCode::A, HidKeyCode::Space, HidKeyCode::MouseBtn1, HidKeyCode::RGui] { cases.push(KeyAction::Tap(key(h))); }
    cases.push(KeyAction::Tap(Action::User(0x90)));
    cases.push(KeyAction::Tap(Action::LayerOn(1)));
    cases.push(KeyAction::Tap(Action::No));

    // Morse references.
    for n in [0u8, 1, 4, 31, 127, 128, 255] { cases.push(KeyAction::Morse(n)); }

    // Tap-hold: mod-tap, layer-tap, action pairs, with and without a profile.
    let profiles: Vec<MorseProfile> = vec![
        MorseProfile::default(),
        MorseProfile::new(None, None, Some(200), None),
        MorseProfile::new(None, None, Some(1), None),
        MorseProfile::new(None, None, Some(8191), None),
        MorseProfile::new(None, None, Some(9000), None),
        MorseProfile::new(None, None, None, Some(150)),
        MorseProfile::new(Some(true), None, None, None),
        MorseProfile::new(Some(false), None, None, None),
        MorseProfile::new(None, Some(MorseMode::Normal), None, None),
        MorseProfile::new(None, Some(MorseMode::HoldOnOtherPress), None, None),
        MorseProfile::new(None, Some(MorseMode::PermissiveHold), None, None),
        MorseProfile::new(Some(true), Some(MorseMode::PermissiveHold), Some(250), Some(120)),
        MorseProfile::new(Some(false), Some(MorseMode::HoldOnOtherPress), Some(180), Some(8191)),
        MorseProfile::default().with_enable_flow_tap(Some(true)),
        MorseProfile::default().with_enable_flow_tap(Some(false)),
        MorseProfile::default().with_enable_flow_tap(Some(true)).with_mode(Some(MorseMode::Normal)).with_hold_timeout_ms(Some(300)).with_gap_timeout_ms(Some(100)),
        MorseProfile::from(0xFFFF_FFFFu32),
        MorseProfile::from(0x0000_0080u32),
        MorseProfile::from(0x8000_0000u32),
    ];
    for p in &profiles {
        cases.push(KeyAction::TapHold(key(HidKeyCode::A), Action::Modifier(ModifierCombination::LCTRL), *p));
    }
    let p0 = MorseProfile::default();
    for b in [0x01u8, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x03, 0x0F] {
        cases.push(KeyAction::TapHold(Action::KeyWithModifier(HidKeyCode::Kc0, ModifierCombination::LSHIFT), Action::Modifier(m(b)), p0));
        cases.push(KeyAction::TapHold(key(HidKeyCode::Space), Action::Modifier(m(b)), p0));
    }
    for n in [0u8, 1, 3, 15, 31] { cases.push(KeyAction::TapHold(key(HidKeyCode::Space), Action::LayerOn(n), p0)); }
    cases.push(KeyAction::TapHold(key(HidKeyCode::Escape), key(HidKeyCode::LCtrl), p0));
    cases.push(KeyAction::TapHold(Action::User(0x90), Action::LayerOn(2), p0));
    cases.push(KeyAction::TapHold(Action::User(0xB0), Action::Modifier(ModifierCombination::LSHIFT), profiles[1]));
    cases.push(KeyAction::TapHold(Action::Key(KeyCode::Consumer(ConsumerKey::PlayPause)), Action::LayerToggle(1), p0));
    cases.push(KeyAction::TapHold(Action::TriggerMacro(2), Action::OneShotModifier(ModifierCombination::LGUI), p0));
    cases.push(KeyAction::TapHold(Action::No, Action::No, p0));

    // A name appears once (two cases can come out the same, for example a timeout above the largest one the profile can hold).
    let mut seen = std::collections::HashSet::new();
    for k in cases {
        let mut buf = [0u8; 64];
        let out = postcard::to_slice(&k, &mut buf).unwrap();
        let line = format!("{}\t{}", name(&k), hex(out));
        if seen.insert(line.clone()) { println!("{}", line); }
    }
}
