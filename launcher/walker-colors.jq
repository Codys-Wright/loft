# theme.json → walker colors.css (@define-color loft_*). Fallback until the
# theme engine renders walker.css itself; same names it will emit.
def rgba(hex; a):
  (hex | ltrimstr("#")) as $h
  | [($h[0:2]), ($h[2:4]), ($h[4:6])]
  | map(explode | map(if . >= 97 then . - 87 elif . >= 65 then . - 55 else . - 48 end) | .[0] * 16 + .[1])
  | "rgba(\(.[0]), \(.[1]), \(.[2]), \(a))";
def clamp(x; lo; hi): if x < lo then lo elif x > hi then hi else x end;

.palette as $p
| (.glass // {}) as $g
| ($g.neutral // {}) as $n
| [
    "@define-color loft_bg \($p.bg);",
    "@define-color loft_surface \($p.surface);",
    "@define-color loft_overlay \($p.overlay);",
    "@define-color loft_text \($p.text);",
    "@define-color loft_subtext \($p.subtext);",
    "@define-color loft_accent \($p.accent);",
    "@define-color loft_accent_text \($p.bg);",
    "@define-color loft_urgent \($p.urgent);",
    "@define-color loft_glass \(rgba($g.tint // $p.bg; clamp(($g.opacity // 0.45) * 1.6; 0; 0.92)));",
    "@define-color loft_glass_border \(rgba($g.border // "#ffffff"; $g.borderOpacity // 0.14));",
    "@define-color loft_selection \(rgba($p.text; 0.12));",
    # The neutral material (theme.json glass.neutral), as walker.css has it.
    "@define-color loft_menu_fill \(rgba($n.tint // "#181818"; $n.menuAlpha // 0.94));",
    "@define-color loft_menu_text \($n.text // "#ffffff");",
    "@define-color loft_menu_secondary \($n.secondary // "#dcdcdc");",
    "@define-color loft_menu_selection \($n.selection // $p.accent);",
    "@define-color loft_menu_on_selection \($n.onSelection // "#ffffff");",
    "@define-color loft_menu_separator \($n.separator // "#ffffff21");",
    "@define-color loft_menu_hairline \($n.hairline // "#ffffff26");",
    "@define-color loft_menu_edge_top \($n.edgeTop // "#ffffff6b");",
    "@define-color loft_menu_sheen \($n.sheen // "#ffffff0b");",
    "@define-color loft_menu_field \($n.field // "#141414");"
  ]
| join("\n")
