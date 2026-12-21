-- begin kuraeow.dock minimize
-- Hyprland may still draw a floating window over a maximized one on the
-- dock's hidden workspace. Normal opacity returns when the dock restores it.
hl.window_rule({
  match = { workspace = "special:minimized" },
  opacity = "0.0 override 0.0 override 0.0 override",
  no_blur = true,
  no_shadow = true,
})
-- end kuraeow.dock minimize
