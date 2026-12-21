-- Omarchy registers its buttons while loading workspace modes. Only intercept
-- that registration, keeping the theme, icons and other button actions intact.
local modes = require("default.hypr.workspace-modes")
local apply = modes.apply
-- Hyprland positions the client, excluding its title strip. Use the
-- source output, even if floating the tile changes focus or monitor.
local function floatArea(m)
  if not m or not m.width or not m.height then return end
  local scale = m.scale or 1
  local width, height = math.floor(m.width / scale), math.floor(m.height / scale)
  if (m.transform or 0) % 2 == 1 then width, height = height, width end
  local r = m.reserved or {}
  local inset = (hl.get_config("general:border_size") or 0) + 8
  local bar = hl.get_config("plugin:hyprbars:bar_height") or 0
  width = width - (r.left or 0) - (r.right or 0) - 2 * inset
  height = height - (r.top or 0) - (r.bottom or 0) - 2 * inset - bar
  if width < 1 or height < 1 then return end
  return { x = (m.x or 0) + (r.left or 0) + inset,
    y = (m.y or 0) + (r.top or 0) + inset + bar, width = width, height = height }
end

-- Chromium caps PiP size. Dwindle rejects a split larger than the cap,
-- even for an explicit tile request. Restore normal sizing immediately.
function o.kuraeowTileWindow(w)
  local win = hl.dsp.window
  local pip = w.title == "Картинка в картинке" or w.title == "Picture-in-Picture"
    or w.title == "Picture in Picture" or o.has_tag(w, "pip")
  if not pip then return hl.dispatch(win.float({ window = w, action = "off" })) end
  hl.dispatch(win.set_prop({ window = w, prop = "no_max_size", value = "1" }))
  local ok, err = pcall(hl.dispatch, win.float({ window = w, action = "off" }))
  hl.dispatch(win.set_prop({ window = w, prop = "no_max_size", value = "unset" }))
  if not ok then error(err) end
end

local function setFloating(w, floating)
  if w.floating == floating then return end
  local win = hl.dsp.window
  local area = floating and floatArea(w.monitor)
  if w.pinned then hl.dispatch(win.pin({ window = w })) end
  if floating then hl.dispatch(win.float({ window = w, action = "on" }))
  else o.kuraeowTileWindow(w) end
  if w.floating == floating then
    -- An explicit layout choice supersedes both workspace and dock defaults.
    if o.kuraeowDesktop and o.kuraeowDesktop.forgetMode then o.kuraeowDesktop.forgetMode(w) end
    if o.has_tag(w, "omarchy-mode-floated") then
      hl.dispatch(win.tag({window = w, tag = "-omarchy-mode-floated"}))
    end
  end
  if not area or not w.floating or (w.fullscreen or 0) > 0 then return end

  -- Fit a 16:10 client into a landscape or portrait work area.
  local width = math.floor(math.min(area.width * 0.84, area.height * 0.70 * 1.6))
  local height = math.floor(width / 1.6)
  hl.dispatch(win.resize({ window = w, relative = false, x = math.max(1, width), y = math.max(1, height) }))
  -- Clients may constrain their size. Keep their top edge reachable.
  hl.dispatch(win.move({ window = w, relative = false,
    x = math.floor(area.x + math.max(0, area.width - w.size.x) / 2),
    y = math.floor(area.y + math.max(0, area.height - w.size.y) / 2) }))
end

function o.kuraeowToggleTile(address)
  local w = hl.get_window("address:" .. address)
  if not w or not w.mapped or w.hidden or not w.workspace or w.workspace.special then return end
  setFloating(w, not w.floating)
end

local tileSize, preceding, gaps
modes.apply = function(...)
  local load_plugin = hl.plugin.load
  local bars, add_button
  hl.plugin.load = function(path, ...)
    local result = load_plugin(path, ...)
    if path:match("/omarchy%-hyprland%-titlebars/titlebars%.so$") and hl.plugin.hyprbars then
      bars = hl.plugin.hyprbars
      add_button = bars.add_button
      preceding, gaps, tileSize = 0, 0, nil
      bars.add_button = function(button)
        if button.shape == "tile" then
          tileSize = button.size
          button.action = [[hyprctl eval 'o.kuraeowToggleTile("%WINDOW%")']]
        elseif button.shape == "minimize" and o.kuraeowDesktop then
          button.action = o.kuraeowDesktop.minimizeCommand("%WINDOW%")
        elseif not tileSize then
          preceding, gaps = preceding + button.size, gaps + 1
        end
        return add_button(button)
      end
    end
    return result
  end
  local ok, err = pcall(apply, ...)
  hl.plugin.load = load_plugin
  if bars then bars.add_button = add_button end
  if not ok then error(err) end
  if not bars then return end

  -- An empty workspace tag also allows tiled windows. Keep PiP and HUDs bare.
  hl.config({ plugin = { hyprbars = { workspace_tag = "" } } })
  hl.window_rule({ match = { class = o.chromium_browsers }, ["hyprbars:no_bar"] = false })
  hl.window_rule({ match = { tag = "pip" }, ["hyprbars:no_bar"] = true })
end

-- Hyprbars handles left presses itself. Match its centered button box using
-- the registered sizes and the current logical (not physical pixel) padding.
local target, serial = nil, 0
hl.bind("mouse:273", function()
  if not tileSize then return end
  local w, p = hl.get_active_window(), hl.get_cursor_pos()
  if not w or not p or not w.mapped or w.hidden or w.fullscreen == 2 or o.has_tag(w, "pip") then return end
  local dy = w.at.y - p.y
  if dy <= 0 then return end
  local h = hl.get_config("plugin:hyprbars:bar_height")
  local inset = math.floor((h - tileSize) / 2)
  if dy > h - inset or dy < h - inset - tileSize then return end
  local padding = hl.get_config("plugin:hyprbars:bar_padding")
  local gap = hl.get_config("plugin:hyprbars:bar_button_padding")
  local offset = padding + preceding + gaps * gap
  if w.size.x < offset + tileSize + gap + padding then return end
  local dx = hl.get_config("plugin:hyprbars:bar_buttons_alignment") == "left"
    and p.x - w.at.x or w.at.x + w.size.x - p.x
  if dx < offset or dx > offset + tileSize then return end
  local m = hl.get_monitor_at_cursor()
  if not m or not w.workspace then return end
  local layout = "single"
  if not w.floating then
    for _, other in ipairs(hl.get_workspace_windows(tostring(w.workspace.id))) do
      if other.address ~= w.address and other.mapped and not other.hidden and not other.floating then
        layout = w.workspace.tiled_layout == "dwindle" and "split" or "swap"
        break
      end
    end
  end
  serial = serial + 1
  target = { address = w.address, stable = w.stable_id, workspace = w.workspace.id }
  hl.dispatch(hl.dsp.event(table.concat({ "kuraeow-title", serial,
    math.floor(p.x - m.position.x), math.floor(p.y - m.position.y),
    w.floating and 1 or 0, w.pinned and 1 or 0, w.fullscreen or 0, w.address, layout }, ":")))
end, { non_consuming = true })

local directions = { left = "l", right = "r", up = "u", down = "d" }
function o.kuraeowTitleAction(token, action)
  if not target or token ~= serial then return end
  local t = target
  target = nil
  local w = hl.get_window("address:" .. t.address)
  if not w or not w.mapped or w.hidden or w.stable_id ~= t.stable
      or not w.workspace or w.workspace.id ~= t.workspace then return end
  local win = hl.dsp.window
  local function run(dispatcher) hl.dispatch(dispatcher) end
  if action == "split" or directions[action] or tonumber(action) then
    run(hl.dsp.focus({ window = w }))
    local active = hl.get_active_window()
    if not active or active.address ~= w.address then return end
    if action == "split" then
      run(hl.dsp.layout("togglesplit"))
    elseif directions[action] then
      run(win.swap({ direction = directions[action] }))
    elseif tonumber(action) >= 1 and tonumber(action) <= 10 then
      o.workspaces.move_window(tonumber(action))()
    end
  elseif action == "tile" or action == "float" then
    setFloating(w, action == "float")
  elseif action == "pin" or action == "unpin" then
    if not w.floating then setFloating(w, true) end
    if w.pinned ~= (action == "pin") then run(win.pin({ window = w })) end
  elseif action == "maximize" or action == "restore" or action == "full" then
    run(win.fullscreen({ window = w, mode = action == "full" and "fullscreen" or "maximized",
      action = action == "restore" and "unset" or "set" }))
  elseif action == "minimize" then
    hl.exec_cmd(o.kuraeowDesktop and o.kuraeowDesktop.minimizeCommand(w.address)
      or "omarchy-hyprland-window-minimize " .. w.address)
  elseif action == "close" then
    run(win.close({ window = w }))
  end
end
