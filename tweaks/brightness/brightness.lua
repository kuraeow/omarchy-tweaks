-- begin kuraeow.monitor
for _, key in ipairs({
  {"XF86MonBrightnessUp", "Brightness up", "up", "+1%"},
  {"XF86MonBrightnessDown", "Brightness down", "down", "1%-"},
  {"ALT + XF86MonBrightnessUp", "Brightness up precise", "up", "+1%"},
  {"ALT + XF86MonBrightnessDown", "Brightness down precise", "down", "1%-"},
  {"SHIFT + XF86MonBrightnessUp", "Brightness maximum", "max", "100%"},
  {"SHIFT + XF86MonBrightnessDown", "Brightness minimum", "min", "1%"},
}) do
  local cmd = 'level=$(omarchy-shell omarchy.monitor nudge ' .. key[3] .. ') && [ "$level" != unavailable ] || omarchy-brightness-display ' .. key[4]
  o.rebind(key[1], key[2], cmd, { locked = true, repeating = true })
end
-- end kuraeow.monitor
