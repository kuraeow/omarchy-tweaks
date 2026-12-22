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

local function hybrid(w)
  local desktop = o.kuraeowDesktop
  return w.workspace and desktop and desktop.isHybrid and desktop.isHybrid(w.workspace.id)
end

function o.kuraeowToggleTile(address)
  local w = hl.get_window("address:" .. address)
  if not w or not w.mapped or w.hidden or not w.workspace or w.workspace.special then return end
  if not hybrid(w) then return hl.exec_cmd("omarchy-hyprland-window-tile " .. address) end
  setFloating(w, not w.floating)
end

-- Explicit preferences override the conservative list of known custom frames.
local prefs = os.getenv("HOME") .. "/.config/hypr/omatweaks-titlebars.conf"
local headers = { chatgpt = false, steam = false }
local function configurable(class)
  return class and class ~= "" and #class <= 200 and not class:find("%c")
end
-- A restored window can acquire its dynamic Hybrid tag after Hyprbars
-- evaluates decorations. Match the destination workspace directly.
local function headerRule(id, enabled, class, show)
  local exact = "^" .. class:gsub("([%.%+%*%?%[%]%(%)%{%}%^%$|\\])", "\\%1") .. "$"
  hl.window_rule({ name = "omatweaks-header-" .. id .. "-" .. class, enabled = enabled,
    match = { class = exact, workspace = tostring(id) },
    ["hyprbars:no_bar"] = not show })
end
local function loadHeaders()
  local f = io.open(prefs, "r")
  if f then
    for line in f:lines() do
      local flag, class = line:match("^([01]) (.+)$")
      if configurable(class) then headers[class] = flag == "1" end
    end
    f:close()
  end
  local desktop = o.kuraeowDesktop
  if not desktop or not desktop.hybridWorkspaces then return end
  function desktop.syncHeaders(id, enabled)
    for class, show in pairs(headers) do headerRule(id, enabled, class, show) end
  end
  for id in desktop.hybridWorkspaces() do desktop.syncHeaders(id, true) end
end
local function setHeader(class, show)
  if not configurable(class) then return end
  local f = assert(io.open(prefs .. ".tmp", "w"))
  for name, value in pairs(headers) do
    if name ~= class then assert(f:write(value and "1 " or "0 ", name, "\n")) end
  end
  assert(f:write(show and "1 " or "0 ", class, "\n"))
  assert(f:close())
  assert(os.rename(prefs .. ".tmp", prefs))
  headers[class] = show
  for id in o.kuraeowDesktop.hybridWorkspaces() do headerRule(id, true, class, show) end
end
function o.kuraeowHasHeader(w)
  return headers[w.class] ~= false and not o.has_tag(w, "pip") and w.fullscreen ~= 2
end

modes.apply = function(...)
  local load_plugin = hl.plugin.load
  local bars, add_button
  hl.plugin.load = function(path, ...)
    local result = load_plugin(path, ...)
    if path:match("/omarchy%-hyprland%-titlebars/titlebars%.so$") and hl.plugin.hyprbars then
      bars = hl.plugin.hyprbars
      add_button = bars.add_button
      bars.add_button = function(button)
        if button.shape == "tile" then
          button.action = [[hyprctl eval 'o.kuraeowToggleTile("%WINDOW%")']]
        elseif button.shape == "minimize" and o.kuraeowDesktop then
          button.action = o.kuraeowDesktop.minimizeCommand("%WINDOW%")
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
  hl.window_rule({ match = { class = o.chromium_browsers, tag = "omatweaks-hybrid" }, ["hyprbars:no_bar"] = false })
  hl.window_rule({ match = { float = false, tag = "negative:omatweaks-hybrid" }, ["hyprbars:no_bar"] = true })
  loadHeaders()
  hl.window_rule({ match = { tag = "pip" }, ["hyprbars:no_bar"] = true })
end

local target, serial = nil, 0
local function openMenu(w, p, m, dock)
  if not o.kuraeowDesktop or not w or not w.mapped or w.hidden or not w.workspace or not p or not m then return end
  local ws = m.active_workspace
  if not ws or not o.kuraeowDesktop.isHybrid(ws.id) or m.active_special_workspace then return end
  local parked = w.workspace.name == "special:minimized"
  if not (dock and parked) and w.workspace.id ~= ws.id then return end
  local layout = "single"
  if not parked and not w.floating then
    for _, other in ipairs(hl.get_workspace_windows(tostring(w.workspace.id))) do
      if other.address ~= w.address and other.mapped and not other.hidden and not other.floating then
        layout = w.workspace.tiled_layout == "dwindle" and "split" or "swap"
        break
      end
    end
  end
  serial = serial + 1
  target = { address = w.address, stable = w.stable_id, workspace = w.workspace.id, origin = ws.id }
  local header = configurable(w.class) and not o.has_tag(w, "pip") and (headers[w.class] == false and 0 or 1) or -1
  hl.dispatch(hl.dsp.event(table.concat({ "kuraeow-title", serial,
    math.floor(p.x - m.position.x), math.floor(p.y - m.position.y),
    w.floating and 1 or 0, w.pinned and 1 or 0, w.fullscreen or 0, w.address, layout,
    header, dock and 1 or 0, parked and 1 or 0 }, ":")))
end

function o.kuraeowDockMenu(address)
  openMenu(hl.get_window("address:" .. address), hl.get_cursor_pos(), hl.get_monitor_at_cursor(), true)
end

local function pointerMenu(titleOnly)
  local p, m = hl.get_cursor_pos(), hl.get_monitor_at_cursor()
  if not o.kuraeowDesktop or not p or not m or not m.active_workspace or not o.kuraeowDesktop.isHybrid(m.active_workspace.id) then return end
  local plugin = hl.plugin and hl.plugin.kuraeow
  local w, title
  if plugin and plugin.window_at then
    local address
    address, title = plugin.window_at(p.x, p.y)
    if address then w = hl.get_window("address:" .. address) end
  else
    -- Without the optional native helper, only act inside the focused window.
    w = hl.get_active_window()
    if not w or p.x < w.at.x or p.x >= w.at.x + w.size.x or p.y >= w.at.y + w.size.y then return end
    title = p.y < w.at.y
  end
  if not w or (titleOnly and not title) then return end
  if title and (not o.kuraeowHasHeader(w) or w.at.y - p.y > hl.get_config("plugin:hyprbars:bar_height")) then return end
  openMenu(w, p, m, false)
end
hl.bind("mouse:273", function() pointerMenu(true) end, { non_consuming = true })
-- Observe the existing resize binding without replacing it. Hyprland's
-- click flag misses releases during a mouse resize. Reject out-and-back
-- drags too, and expire an interrupted press even if Super goes up first.
local press
local function moved(start)
  local p = hl.get_cursor_pos()
  return not p or math.abs(start.x - p.x) > 3 or math.abs(start.y - p.y) > 3
end
local function watch(start, remaining)
  if press ~= start then return end
  if remaining == 0 or moved(start) then press = nil; return end
  hl.timer(function() watch(start, remaining - 1) end, { type = "oneshot", timeout = 16 })
end
local menuDown = hl.bind("SUPER + mouse:273", function()
  press = hl.get_cursor_pos()
  if press then watch(press, 32) end
end, { non_consuming = true })
local menuUp = hl.bind("SUPER + mouse:273", function()
  local start = press
  press = nil
  if start and not moved(start) then pointerMenu(false) end
end, { release = true, non_consuming = true, description = "Window menu" })
if menuDown and menuUp then
  function o.kuraeowSyncMenu()
    press = nil
    local ws = hl.get_active_workspace()
    local enabled = not not (ws and o.kuraeowDesktop and o.kuraeowDesktop.isHybrid(ws.id))
    menuDown:set_enabled(enabled)
    menuUp:set_enabled(enabled)
  end
  for _, event in ipairs({"workspace.active", "monitor.focused", "config.reloaded", "hyprland.start"}) do
    hl.on(event, o.kuraeowSyncMenu)
  end
end

local directions = { left = "l", right = "r", up = "u", down = "d" }
function o.kuraeowTitleAction(token, action)
  if not target or token ~= serial then return end
  local t = target
  target = nil
  local w = hl.get_window("address:" .. t.address)
  if not w or not w.mapped or w.hidden or w.stable_id ~= t.stable
      or not w.workspace or w.workspace.id ~= t.workspace or not o.kuraeowDesktop.isHybrid(t.origin) then return end
  if action == "header" then
    setHeader(w.class, headers[w.class] == false)
    return
  end
  if action == "dock" then
    hl.dispatch(hl.dsp.event("kuraeow-dock-menu:" .. w.address))
    return
  end
  if w.workspace.name == "special:minimized" and action ~= "close" then
    o.kuraeowDesktop.restore(w, tostring(t.origin))
    return
  end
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
