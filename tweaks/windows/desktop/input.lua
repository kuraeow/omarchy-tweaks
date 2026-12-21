-- Hyprbars consumes the press and release before ordinary binds see them.
-- Only treat a stationary release on the same title strip as a click.
local down
function M.titleClick(pressed)
  local p = hl.get_cursor_pos()
  if pressed then
    down = p
    if startDrag then startDrag(p) end
    return
  end
  if drop then drop(p) end
  if not pointerPress then return end
  local start = down
  down = nil
  if not start or not p or math.abs(start.x-p.x) > 3 or math.abs(start.y-p.y) > 3 then return end
  local w = hl.get_active_window()
  if not w or not w.mapped or (w.floating and (w.fullscreen or 0) == 0) or w.hidden or p.y >= w.at.y then return end
  local box = bounds(w)
  if start.y < box.y or start.y >= w.at.y or start.x < box.x or start.x >= box.r then return end
  local padding = hl.get_config("plugin:hyprbars:bar_padding")
  local gap = hl.get_config("plugin:hyprbars:bar_button_padding")
  local dx = hl.get_config("plugin:hyprbars:bar_buttons_alignment") == "left"
    and p.x - box.x or box.r - p.x
  if dx < padding + 4 * 20 + 3 * gap then return end
  pointerPress(true)
end

if hl.plugin and hl.plugin.load and hl.version then
  local surface = os.getenv("HOME") .. "/.local/lib/kuraeow.dock/surface-size-" .. hl.version() .. ".so"
  local module = io.open(surface)
  if module then module:close(); hl.plugin.load(surface) end
  local path = os.getenv("HOME") .. "/.local/lib/kuraeow.dock/title-click-" .. hl.version() .. ".so"
  local f = (pointerPress or startDrag) and io.open(path)
  if f then
    f:close()
    hl.plugin.load(path)
    for _, plugin in ipairs(hl.get_loaded_plugins()) do
      if plugin.name == "kuraeow-title-click" then hl.on("kuraeow.title_tap", M.titleClick) end
    end
  end
end

hl.bind("mouse:272", pointerPress and function() pointerPress(false) end or keepOverlaysClickable, { non_consuming = true, transparent = true })
for _, button in ipairs({ "mouse:273", "mouse:274" }) do
  hl.bind(button, keepOverlaysClickable, { non_consuming = true, transparent = true })
end
