-- Run with lua tests/desktop.lua from the repository root.
package.loaded["default.hypr.workspace-modes"] = {}
local windows, event, pending, held
local handlers, buttons = {}, {}
o = { workspace_mode = function() end, rebind = function() end, has_tag = function(w, tag) return w.origin == tag end }
hl = {
  timer = function(callback) pending = callback end,
  is_key_down = function() return held end,
  workspace_rule = function() end, window_rule = function() end, bind = function(key, fn, opts)
    if key:match("^mouse:") then
      assert(opts.non_consuming and opts.transparent)
      buttons[key] = fn
    end
  end,
  on = function(name, fn) handlers[name] = fn end,
  get_active_workspace = function() return { id = 1 } end,
  get_windows = function() return windows end,
  dsp = { event = function(data) return data end },
  dispatch = function(data) if data then event = data end end,
}
local source = assert(io.popen("./tweaks/windows/desktop.sh --render switcher show-desktop smart snap"))
local module = assert(load(source:read("*a")))
assert(source:close())
module()
local switch = o.kuraeowDesktop
assert(not switch.isHybrid(1))
o.workspace_mode({workspace="1",mode="floating",hybrid=true})
assert(switch.isHybrid(1) and not switch.isHybrid(2))
local headerStates = {}
switch.syncHeaders = function(id, enabled) headerStates[id] = enabled end
for _, mode in ipairs({"floating", "scrolling", "dwindle"}) do
  o.workspace_mode({workspace="2", mode="floating", hybrid=true})
  assert(switch.isHybrid("2") and headerStates[2] == true)
  o.workspace_mode({workspace="2", mode=mode})
  assert(not switch.isHybrid(2) and switch.isHybrid(1))
  assert(headerStates[2] == false)
  for id in switch.hybridWorkspaces() do assert(id == 1) end
end
switch.syncHeaders = nil
local function window(name, rank, floating)
  return { address = name, focus_history_id = rank, active = rank == 0,
    mapped = true, floating = floating, at = {x = 0, y = 0}, size = {x = 500, y = 500}, workspace = { id = 1, name = "1" } }
end
local function step(delta, expected)
  switch.step(delta)
  assert(event:gsub(":%d+$", "") == "kuraeow-switch:" .. expected, event)
end

-- A more recently used floating or minimized app must not split the tile cycle.
for _, minimized in ipairs({false, true}) do
  local app = window("app", 1, true)
  if minimized then
    app.workspace = { name = "special:minimized" }
    app.origin = "omarchy-minimized-from-1"
  end
  windows = { app, window("B", 2, false), window("A", 0, false) }
  step(1, "2:A,B,app:1:2")
  step(1, "3:A,B,app:1:2")
  step(-1, "2:A,B,app:1:2")
  switch.finish(true)
end

windows = {window("A", 0, false), window("app", 1, true), window("B", 2, false), window("C", 3, false)}
step(1, "2:A,B,C,app:1:3")
step(1, "3:A,B,C,app:1:3")
step(1, "4:A,B,C,app:1:3")
switch.finish(true)

windows = {window("app", 0, true), window("A", 1, false), window("B", 2, false)}
step(1, "2:app,A,B:2:2")
switch.finish(true)

-- A single tile, like a mosaic, clears overlapping floats. A regular float never does.
local noop = function() end
hl.dsp.focus = noop
hl.dsp.window = {
  tag = noop, alter_zorder = noop,
  fullscreen = function(args) args.window.fullscreen = 0 end,
  move = function(args)
    assert(args.workspace == "special:minimized" and not args.window.pinned)
    args.window.workspace = { name = args.workspace }
  end,
}
local function commit()
  switch.step(1)
  switch.finish(false)
end
local chrome, vpn, pin = window("chrome", 0, true), window("vpn", 3, true), window("pin", 4, true)
chrome.fullscreen, pin.pinned = 1, true
windows = {chrome, window("A", 1, false), window("B", 2, false), vpn, pin}
commit()
assert(chrome.workspace.name == "special:minimized" and vpn.workspace.name == "special:minimized")
assert(pin.workspace.id == 1 and windows[2].workspace.id == 1 and windows[3].workspace.id == 1)
for _, tiles in ipairs({0, 1, 2}) do
  windows = {window("app", 0, true), window("vpn", 1, true)}
  for n = 1, tiles do table.insert(windows, window("tile"..n, n + 1, false)) end
  if tiles == 1 then windows[2].focus_history_id = 3 end
  commit()
  for _, w in ipairs(windows) do
    if tiles == 1 and w.floating then assert(w.workspace.name == "special:minimized")
    else assert(w.workspace.id == 1) end
  end
end

-- Dock, Alt+Tab and a pointer press only clear the selected tile. Touching
-- its edge is not overlap. A title strip alone can cover the tile.
do
  local left, right = window("left", 1, false), window("right", 2, false)
  right.at.x = 510
  local screen = { id = 1, active = true }
  hl.get_monitor_at_cursor = function() return { active_workspace = screen } end
  hl.get_workspace_windows = function() return windows end
  hl.get_active_window = function() return left end
  hl.get_cursor_pos = function() return {x = 100, y = 100} end
  hl.plugin = { hyprbars = {} }
  hl.get_config = function() return 30 end
  for _, kind in ipairs({"dock", "alt", "click", "outside"}) do
    local cover, edge = window("cover", 0, true), window("edge", 3, true)
    local strip, pinned = window("strip", 4, true), window("pinned", 5, true)
    edge.at.x, cover.at.x, strip.at.y = 500, 490, 520
    strip.origin, pinned.pinned = "omarchy-titlebar", true
    pinned.at.x = 300 -- Keep the test click on exposed tile content.
    windows = {left, right, cover, edge, strip, pinned}
    if kind == "dock" then switch.restore(left, "1")
    elseif kind == "alt" then commit()
    else
      if kind == "outside" then hl.get_cursor_pos = function() return {x = 505, y = 100} end end
      buttons["mouse:272"]()
      pending()
    end
    assert(edge.workspace.id == 1 and pinned.workspace.id == 1)
    assert((cover.workspace.name == "special:minimized") == (kind ~= "outside"))
    assert(strip.workspace.name == cover.workspace.name)
  end
  -- One ordinary tiled window fills the workspace without owning fullscreen.
  -- An overlay over it must not depend on a second tile or a specific app.
  for _, class in ipairs({"AmneziaVPN", "folio", "foot"}) do
    for _, action in ipairs({"content", "title", "dock", "inside", "pin", "chooser"}) do
      local only, float = window("only", 0, false), window("overlay", 1, true)
      only.at.y, only.origin, float.at.x = 60, "omarchy-titlebar", 200
      float.class = action == "chooser" and "folio-chooser" or class
      float.pinned = action == "pin"
      windows = {only, float}
      hl.get_active_window = function() return only end
      hl.get_cursor_pos = function()
        return {x = action == "inside" and 300 or 100, y = action == "title" and 45 or 100}
      end
      if action == "dock" then switch.restore(only, "1")
      else
        if action == "title" then switch.titleClick(true); switch.titleClick(false)
        else buttons["mouse:272"]() end
        pending()
      end
      local hide = action == "content" or action == "title" or action == "dock"
      assert((float.workspace.name == "special:minimized") == hide, class .. "/" .. action)
      assert(only.workspace.id == 1 and not only.floating)
    end
  end
  -- A file manager straddles both tiles. Hyprbars consumes ordinary mouse
  -- bindings here, so only the title press/release pair reaches the dock.
  for _, target in ipairs({left, right}) do
    target.origin = "omarchy-titlebar"
    target.at.y = 60
    local file = window("file", 0, true)
    file.at.x, file.at.y = 300, 120
    windows = {left, right, file}
    hl.get_active_window = function() return target end
    local x = target.at.x + 100
    hl.get_cursor_pos = function() return {x = x, y = 45} end
    hl.get_config = function(key)
      if key == "plugin:hyprbars:bar_height" then return 30 end
      return 8
    end
    pending = nil
    switch.titleClick(false)
    assert(not pending)
    switch.titleClick(true)
    x = x + 25
    switch.titleClick(false)
    assert(not pending)
    x = target.at.x + 485
    switch.titleClick(true)
    switch.titleClick(false)
    assert(not pending)
    x = target.at.x + 100
    switch.titleClick(true)
    switch.titleClick(false)
    pending()
    assert(file.workspace.name == "special:minimized")
  end
  hl.plugin = nil
end

local focused
hl.dsp.focus = function(args) focused = args.window.address end
windows = {window("A", 0, true), window("B", 1, true), window("C", 2, true)}
switch.step(1)
local stale = pending
local old = tonumber(event:match(":(%d+)$"))
pending()
assert(focused == "B" and event == "kuraeow-switch:close")
switch.step(1)
local token = tonumber(event:match(":(%d+)$"))
stale()
switch.pick(old, 1)
held = true
pending()
assert(event ~= "kuraeow-switch:close")
switch.pick(token, 3)
assert(focused == "C" and event == "kuraeow-switch:close")
switch.finish(false)
assert(focused == "C")

-- Releasing Tab while holding Alt must not poll or commit. A stale key
-- release cannot finish a later session, even if it reuses the same address.
do
  local saved, release = hl.timer, handlers["input.keyboard.key"]
  local queue = {}
  hl.timer = function(fn) table.insert(queue, fn) end
  local function tick()
    assert(#queue == 1)
    table.remove(queue, 1)()
    assert(#queue == 0)
  end
  held, focused = true, nil
  switch.step(1)
  tick()
  release(23, 0, 1)
  assert(#queue == 0)
  release(23, 1, 0)
  release(23, 2, 0)
  tick()
  assert(not focused)
  release(64, 3, 0)
  switch.finish(true)
  switch.step(1)
  held = false
  table.remove(queue, 1)()
  assert(not focused)
  tick()
  assert(focused == "B")
  release(64, 4, 0)
  assert(#queue == 0)

  -- The target can close, get replaced or move before Alt is released.
  for _, change in ipairs({"close", "replace", "move", "cancel", "workspace"}) do
    local current = hl.get_active_workspace
    windows = {window("A", 0, true), window("B", 1, true)}
    windows[2].stable_id = 42
    focused, held = nil, true
    switch.step(1)
    tick()
    if change == "close" then windows[2].mapped = false
    elseif change == "replace" then windows[2].stable_id = 43
    elseif change == "move" then windows[2].workspace = {id = 2}
    elseif change == "workspace" then hl.get_active_workspace = function() return {id = 2} end
    end
    held = false
    release(108, 5, 0)
    if change == "cancel" then switch.finish(true) end
    tick()
    assert(not focused and event == "kuraeow-switch:close", change)
    hl.get_active_workspace = current
  end
  hl.timer = saved
end

-- Simulate Hyprland's move event before the remaining tile expands.
local ws = { id = 1, name = "1", tiled_layout = "dwindle" }
local hidden = { id = -99, name = "special:minimized" }
local function tile(name, x, width)
  local w = window(name, 1, false)
  w.workspace, w.stable_id = ws, name
  w.at, w.size = {x = x, y = 50}, {x = width, y = 900}
  return w
end
local use_active = false
hl.get_config = function() return use_active end
hl.config = function(opts) use_active = opts.dwindle.use_active_for_splits end
for _, scenario in ipairs({"normal", "closed", "moved", "replaced", "resized"}) do
  local left, right = tile("left", 10, 650), tile("right", 670, 330)
  windows = {left, right}
  right.workspace, right.tags = hidden, {"omarchy-minimized-from-1"}
  handlers["window.move_to_workspace"](right, hidden)
  left.size.x = 990
  if scenario == "closed" then windows = {right}
  elseif scenario == "moved" then left.workspace = {id = 2}
  elseif scenario == "replaced" then windows[1] = tile("new", 10, 990)
  elseif scenario == "resized" then left.size.x = 720 end
  local commands = {}
  hl.dsp.layout = function(msg) table.insert(commands, msg) end
  hl.dsp.window.move = function(args)
    assert(args.window == right and args.workspace == "1")
    right.workspace = ws
    handlers["window.move_to_workspace"](right, ws)
  end
  switch.restore(right, "1")
  assert(not use_active and focused == "right" and right.workspace == ws)
  if scenario == "normal" then
    assert(commands[1] == "preselect r" and commands[3] == "splitratio 1.32000000 exact")
  else
    assert(#commands == 0, scenario)
  end
end

-- A dock click must clear the maximized owner before focusing a visible
-- tile. Hyprland otherwise transfers that state to the selected tile.
local browser = window("browser", 0, true)
local chat, music = window("chat", 1, false), window("music", 2, false)
browser.fullscreen = 1
windows = {browser, chat, music}
hl.dsp.focus = function(args)
  assert(browser.fullscreen == 0)
  focused = args.window.address
end
hl.dsp.window.move = function(args)
  assert(args.workspace == hidden.name)
  args.window.workspace = hidden
end
switch.restore(music, "1")
assert(browser.workspace == hidden and focused == "music")
assert(chat.workspace.id == 1 and music.workspace.id == 1)

-- A single tile also steals the floating owner's mode. Round-trip both
-- windows through the real move handler, keeping non-overlapping floats visible.
do
  local oldTag, oldHas, oldFull = hl.dsp.window.tag, o.has_tag, hl.dsp.window.fullscreen
  local normal = window("normal", 2, true)
  normal.at.x = 510
  windows = {browser, chat, normal}
  browser.stable_id, chat.stable_id = "browser", "chat"
  browser.workspace, chat.workspace = ws, ws
  local tags = {}
  hl.dsp.window.tag = function(a)
    tags[a.window] = tags[a.window] or {}
    tags[a.window][a.tag:sub(2)] = a.tag:sub(1,1) == "+"
    a.window.tags = {}
    for name, present in pairs(tags[a.window]) do
      if present then table.insert(a.window.tags, name) end
    end
  end
  o.has_tag = function(w, key) return tags[w] and tags[w][key] end
  local normalWidth
  hl.dsp.window.resize = function(a)
    assert(a.window == browser and a.window.workspace == hidden and not a.relative)
    a.window.at.x = a.window.at.x + (a.window.size.x - a.x) / 2
    a.window.size = {x = a.x, y = a.y}
  end
  hl.dsp.window.fullscreen = function(a)
    if a.window == browser then
      if a.action == "set" then normalWidth = browser.size.x end
      browser.size.x = a.action == "unset" and 250 or 500
    end
    a.window.fullscreen = a.action == "unset" and 0 or (a.mode == "maximized" and 1 or 2)
  end
  hl.dsp.window.move = function(a)
    local w = a.window
    if a.x then w.at = {x=a.x,y=a.y}; return end
    w.workspace = a.workspace == hidden.name and hidden or ws
    if w.workspace == ws then handlers["window.move_to_workspace"](w, ws) end
  end
  hl.dsp.focus = function(a)
    for _, w in ipairs(windows) do w.active = w == a.window end
  end
  browser.fullscreen = 1
  local left = browser.at.x
  switch.restore(chat, "1")
  assert(browser.at.x == left)
  assert(browser.workspace == hidden and chat.active and normal.workspace.id == 1)
  assert(browser.size.x == 500 and o.has_tag(browser, "kuraeow-desktop-normal-250x500"))
  chat.fullscreen = 2
  switch.restore(browser, "1")
  assert(browser.fullscreen == 1)
  pending()
  assert(browser.active and browser.fullscreen == 1 and chat.workspace == hidden)
  assert(normalWidth == 250 and not o.has_tag(browser, "kuraeow-desktop-normal-250x500"))
  switch.restore(chat, "1")
  pending()
  assert(chat.active and chat.fullscreen == 2 and browser.workspace == hidden)
  assert(normal.workspace.id == 1)
  -- A client can keep its half-width buffer after the compositor has
  -- maximized it. An older timeout must never reveal a newer restore.
  local oldTimer, oldPlugin = hl.timer, hl.plugin
  local timers, width = {}, 250
  hl.timer = function(fn, opts) timers[opts.timeout] = fn end
  hl.plugin = {kuraeow = {surface_size = function() return width, 500 end}}
  local preparing = "kuraeow-desktop-preparing"
  switch.restore(browser, "1")
  assert(browser.fullscreen == 1)
  timers[1]()
  timers[16]()
  assert(o.has_tag(browser, preparing))
  local stale = timers[300]
  switch.restore(chat, "1")
  timers[1]()
  switch.restore(browser, "1")
  assert(browser.fullscreen == 1)
  timers[1]()
  stale()
  timers[16]()
  assert(o.has_tag(browser, preparing))
  width = 500
  timers[10]()
  assert(not o.has_tag(browser, preparing))
  switch.restore(chat, "1")
  timers[1]()
  timers[300]()
  assert(not o.has_tag(chat, preparing))
  hl.dsp.window.resize = nil
  hl.timer, hl.plugin = oldTimer, oldPlugin
  hl.dsp.window.tag, o.has_tag, hl.dsp.window.fullscreen = oldTag, oldHas, oldFull
end

-- Hide an inactive floating window by address without stealing focus.
local overlay = window("overlay", 1, true)
local owner = window("owner", 0, true)
windows = {owner, overlay}
hl.get_active_window = function() return owner end
hl.get_window = function(selector)
  assert(selector == "address:overlay")
  return overlay
end
local parked = false
hl.dsp.window.tag = function(args)
  if args.tag == "+kuraeow-desktop-parking" then parked = true end
end
hl.dsp.window.move = function(args)
  assert(parked and args.window == overlay)
  overlay.workspace = hidden
end
hl.dsp.focus = function() error("inactive minimize stole focus") end
switch.hide("overlay")
assert(overlay.workspace == hidden and owner.workspace.id == 1)
switch.hide("overlay")

-- Hyprland raises the clicked owner after the binding runs. Repair only if
-- it is still maximized, focused and covered at the end of the event.
owner.fullscreen = 1
overlay.workspace = owner.workspace
overlay.allowed_over_fullscreen = true
local screen = { id = 1, active = true, fullscreen_window = owner }
hl.get_monitor_at_cursor = function() return { active_workspace = screen } end
hl.get_workspace_windows = function() return {owner, overlay} end
local repairs = 0
hl.dsp.window.alter_zorder = function(args)
  assert(args.window == owner and args.mode == "bottom")
  repairs = repairs + 1
end
for _, key in ipairs({"mouse:272", "mouse:273", "mouse:274"}) do
  buttons[key]()
  pending()
end
assert(repairs == 3)
buttons["mouse:272"]()
owner.active = false
pending()
owner.active = true
overlay.allowed_over_fullscreen = false
buttons["mouse:272"]()
pending()
overlay.allowed_over_fullscreen = true
buttons["mouse:272"]()
owner.fullscreen = 0
pending()
assert(repairs == 3)

-- A real click on exposed maximized content dismisses an overlapping
-- float, but a click inside the overlay, a pin, or a chooser must survive.
do
  owner.fullscreen = 1
  overlay.at.x = 200
  local x = 300
  hl.get_cursor_pos = function() return {x=x, y=100} end
  for _, kind in ipairs({"inside", "pinned", "chooser", "behind", "outside"}) do
    overlay.pinned = kind == "pinned"
    overlay.class = kind == "chooser" and "folio-chooser" or "folio"
    overlay.allowed_over_fullscreen = kind ~= "behind"
    buttons["mouse:272"]()
    pending()
    assert(owner.workspace.id == 1 and owner.fullscreen == 1)
    assert((overlay.workspace == hidden) == (kind == "outside"), kind)
    x = 50
  end
  overlay.workspace = owner.workspace
end

-- During mapping the portal can lose input after its initial focus. Raise
-- first so that pointer refocus does not steal the final keyboard focus.
local picker = window("picker", 0, true)
picker.class = "folio-chooser"
picker.workspace = screen
owner.fullscreen = 1
local activeWindow, calls = nil, {}
hl.get_active_window = function() return activeWindow end
hl.dsp.window.alter_zorder = function(args)
  assert(args.window == picker and args.mode == "top")
  table.insert(calls, "raise")
end
hl.dsp.focus = function(args)
  assert(args.window == picker)
  table.insert(calls, "focus")
end
local function mapped(input, active)
  activeWindow = active
  calls = {}
  picker.accepts_input, picker.allowed_over_fullscreen = true, true
  handlers["window.open"](picker)
  picker.accepts_input, picker.allowed_over_fullscreen = input, input
  pending()
  return table.concat(calls, ",")
end
assert(mapped(false, nil) == "raise,focus")
assert(mapped(false, owner) == "raise,focus")
assert(mapped(true, nil) == "")
assert(mapped(false, overlay) == "")
screen.fullscreen_window = nil
assert(mapped(false, nil) == "")

-- Neither a foreign tile nor an automatically floated window from another
-- workspace may split an existing pair when restored from the dock.
do
  local has, open = o.has_tag, io.open
  io.open = function() return nil end
  o.has_tag = function(w, t) return w.flags and w.flags[t] end
  for _, floating in ipairs({true, false}) do
    local app = window("returning", 2, floating)
    app.stable_id, app.workspace = "returning", hidden
    app.flags = {["omarchy-mode-floated"] = floating, ["omarchy-minimized-from-2"] = true}
    windows = {window("first", 0, false), window("second", 1, false), app}
    hl.dsp.window.tag = function(a) a.window.flags[a.tag:sub(2)] = a.tag:sub(1,1) == "+" end
    hl.dsp.window.float = function(a) a.window.floating = a.action == "on" end
    hl.dsp.window.move = function(a)
      assert(a.window == app and app.floating and not app.flags["omarchy-mode-floated"])
      app.workspace = ws
    end
    hl.dsp.focus = function(a) assert(a.window == app) end
    hl.dsp.window.alter_zorder = noop
    switch.restore(app, "1")
    assert(app.workspace == ws and app.floating)
  end
  -- Global layout files use "default", workspace overrides use "mode".
  io.open = function(path)
    if path:match("/default.lua$") then
      return {read = function() return 'o.workspace_mode({default = "floating"})' end, close = noop}
    end
  end
  local auto = window("auto", 1, true)
  auto.workspace, auto.flags = hidden, {["omarchy-mode-floated"]=true}
  windows = {auto}
  hl.dsp.window.move = function(a) a.window.workspace = ws end
  hl.dsp.focus = noop
  switch.restore(auto, "1")
  assert(auto.flags["omarchy-mode-floated"])
  local tile = window("manual", 1, false)
  tile.stable_id = "manual"
  tile.flags = {["omarchy-floating-workspace"] = true, ["omarchy-minimized-from-1"] = true,
                ["kuraeow-desktop-overlay"] = true}
  handlers["window.move_to_workspace"](tile, ws)
  tile.floating, tile.flags["omarchy-mode-floated"] = true, true
  pending()
  assert(not tile.floating and not tile.flags["omarchy-mode-floated"])
  io.open, o.has_tag = open, has
end

-- A notification can expose the hidden workspace before the final target
-- gets focus. Never toggle another special workspace or restore stale focus.
local requested = window("notification", 0, true)
requested.workspace = hidden
local monitor = { active_special_workspace = hidden }
hl.get_active_monitor = function() return monitor end
local actions = {}
hl.dsp.workspace = { toggle_special = function(name)
  assert(name == "minimized")
  table.insert(actions, "close")
  monitor.active_special_workspace = nil
end }
local originalRestore = switch.restore
switch.restore = function(w, id)
  assert(w == requested and id == "1")
  table.insert(actions, "restore")
end
local onFocus = handlers["window.active"]
onFocus(requested)
requested.active = false
pending()
requested.active = true
onFocus(requested)
monitor.active_special_workspace = { name = "special:scratchpad" }
pending()
monitor.active_special_workspace = hidden
onFocus(requested)
requested.workspace = ws
pending()
assert(#actions == 0)
requested.workspace = hidden
onFocus(requested)
pending()
assert(table.concat(actions, ",") == "close,restore")

-- A drag must move the client, dwell, and release over the same live seam.
do
  local a, b, f = window("a",1,false), window("b",2,false), window("f",0,true)
  b.at.x = 514
  f.workspace.active = true
  local timers, x, selected, direction = {}, 100
  local screen = {name="test",position={x=0,y=0},active_workspace={id=1,tiled_layout="dwindle"}}
  hl.get_monitor_at_cursor = function() return screen end
  hl.get_workspace_windows = function() return {a,b,f} end
  hl.get_active_window = function() return f end
  hl.get_cursor_pos = function() return {x=x,y=200} end
  hl.is_key_down = function() return false end
  hl.timer = function(fn, opts) timers[opts.timeout] = fn end
  hl.dispatch = function(data) if data then event = data end end
  hl.get_config = function() return true end
  hl.dsp.focus = function(args) selected = args.window end
  hl.dsp.layout = function(msg) direction = msg end
  hl.dsp.window.float = function(args)
    assert(selected == b and direction == "preselect l" and args.window == f and args.action == "off")
    f.floating = false
  end
  hl.dsp.window.tag = function() end
  -- A special workspace can have no numeric ID between drag callbacks.
  switch.titleClick(true)
  x, f.at.x = 507, 407
  timers[24]()
  timers[260]()
  local original = f.workspace
  f.workspace = {name="special:minimized"}
  timers[24]()
  assert(event == "kuraeow-snap:close")
  switch.titleClick(false)
  assert(not timers[12])
  f.workspace = original
  for _, mode in ipairs({"content", "quick", "away", "changed", "drop"}) do
    timers, event, f.at.x, x = {}, nil, 0, 100
    switch.titleClick(true)
    x = 507
    if mode ~= "content" then f.at.x = 407 end
    timers[24]()
    if mode == "content" then assert(not timers[260])
    elseif mode ~= "quick" then
      timers[260]()
      assert(event:match("^kuraeow%-snap:test:"))
      if mode == "away" then x = 650; timers[24]() end
    end
    switch.titleClick(false)
    if mode == "quick" then timers[260](); assert(not event) end
    if mode == "changed" then b.at.x = 530 end
    if timers[12] then timers[12]() end
    b.at.x = 514
    assert(f.floating == (mode ~= "drop"), mode)
    assert(not event or event == "kuraeow-snap:close")
  end
end

-- Omarchy clears the owner's maximized state between open_early and open.
-- This also runs for windows opened by launchers other than the dock.
do
  o.workspace_mode({workspace="2",mode="floating",hybrid=true})
  handlers["hyprland.start"]()
  local afterOpen = handlers["window.open"]
  local fs, focused
  hl.dsp.window.fullscreen = function(args)
    assert(args.mode == "maximized" and args.action == "set")
    fs = args.window
    args.window.fullscreen = 1
  end
  hl.dsp.focus = function(args) focused = args.window end
  hl.dsp.window.alter_zorder = function(args) assert(args.window == focused) end
  for _, kind in ipairs({"normal", "background", "tiled", "full", "switched", "closed", "other", "unchanged", "no-tag"}) do
    local ws = {id = 2, active = true}
    local old, new = window("owner", 1, true), window("new", 0, true)
    old.workspace, new.workspace, ws.fullscreen_window = ws, ws, old
    old.fullscreen = kind == "full" and 2 or 1
    old.tags = kind == "no-tag" and {} or {"omarchy-floating-workspace"}
    o.has_tag = function(w, name) return w.tags[1] == name end
    fs, focused = nil, nil
    hl.get_active_window = function() return kind == "background" and old or new end
    handlers["window.open_early"](new)
    if kind ~= "unchanged" then old.fullscreen, ws.fullscreen_window = 0, nil end
    if kind == "other" then ws.fullscreen_window = new end
    if kind == "switched" then ws.active = false end
    if kind == "closed" then old.mapped = false end
    if kind == "tiled" then new.floating = false end
    afterOpen(new)
    assert(fs == ((kind == "normal" or kind == "background") and old or nil), kind)
    assert(focused == (kind == "normal" and new or nil), kind)
    fs = nil
    old.fullscreen = 0
    afterOpen(new)
    assert(not fs)
  end

  -- A popup keeps its requested rectangle and stacks above the owner.
  local plugin, dsp = hl.plugin, hl.dsp.window
  local resize, move, raise = dsp.resize, dsp.move, dsp.alter_zorder
  for _, maximized in ipairs({true, false}) do
    local owner, menu = window("owner", 0, true), window("menu", 1, true)
    local ws = {id = 2, active = true, fullscreen_window = maximized and owner or nil}
    owner.workspace, menu.workspace, menu.xwayland = ws, ws, true
    owner.fullscreen, owner.tags = maximized and 1 or 0, {"omarchy-floating-workspace"}
    hl.get_active_window = function() return owner end
    hl.plugin = {kuraeow = {popup_geometry = function(address)
      assert(address == menu.address)
      return 8, 80, 504, 516
    end}}
    local sized, moved, raised
    dsp.resize = function(a) sized = a.window == menu and a.x == 504 and a.y == 516 and not a.relative end
    dsp.move = function(a) moved = a.window == menu and a.x == 8 and a.y == 80 and not a.relative end
    dsp.alter_zorder = function(a) raised = a.window == menu and a.mode == "top" end
    fs, focused = nil, nil
    handlers["window.open_early"](menu)
    owner.fullscreen, ws.fullscreen_window = 0, nil
    afterOpen(menu)
    assert(sized and moved and raised and not focused)
    assert(fs == (maximized and owner or nil))
  end
  hl.plugin, dsp.resize, dsp.move, dsp.alter_zorder = plugin, resize, move, raise
end

switch.restore = originalRestore
hl.timer = function(fn) pending = fn end
-- A maximized tile stays in the split while its sibling is in front.
-- The saved mode belongs to the original window, even after a new launch.
do
  local a, b = tile("a", 0, 495), tile("b", 505, 495)
  windows = {a,b}
  ws.active = true
  local active = a
  hl.get_active_window = function() return active end
  hl.dsp.focus = function(args) active = args.window end
  local tags = {}
  o.has_tag = function(w, name) return tags[w] and tags[w][name] end
  hl.dsp.window.tag = function(args)
    local w = args.window
    tags[w] = tags[w] or {}
    tags[w][args.tag:sub(2)] = args.tag:sub(1,1) == "+"
    w.tags = {}
    for key, on in pairs(tags[w]) do if on then table.insert(w.tags, key) end end
  end
  hl.dsp.window.fullscreen = function(args)
    local w = args.window
    w.fullscreen = args.action == "unset" and 0 or (args.mode == "maximized" and 1 or 2)
    ws.fullscreen_window = w.fullscreen > 0 and w or nil
    handlers["window.fullscreen"](w)
  end
  for _, mode in ipairs({1,2}) do
    a.fullscreen, ws.fullscreen_window = mode, a
    switch.restore(b,"1")
    assert(a.fullscreen == 0 and active == b and not a.floating)
    switch.restore(a,"1")
    assert(active == a and a.fullscreen == mode)
    handlers["window.open_early"](b)
    a.fullscreen, b.fullscreen, ws.fullscreen_window = 0, 1, b
    handlers["window.open"](b)
    switch.restore(a,"1")
    assert(a.fullscreen == mode and b.fullscreen == 0)
    -- Explicit unmaximize cancels the previous choice.
    hl.dsp.window.fullscreen({window=a, action="unset"})
    switch.restore(a,"1")
    assert(a.fullscreen == 0)
    tags[b] = {}
  end
  -- A manual tile on a floating desktop survives Omarchy's async arrange.
  tags[a] = {["omarchy-floating-workspace"]=true}
  hl.dsp.window.float = function(args) args.window.floating = args.action == "on" end
  handlers["window.fullscreen"](a)
  a.floating, tags[a]["omarchy-mode-floated"] = true, true
  pending()
  assert(not a.floating)
  handlers["window.fullscreen"](a)
  a.floating = true
  pending()
  assert(a.floating, "manual float must win")
end

-- Win+D can park an actual maximized owner and a tile with deferred
-- maximization together. Only the owner resumes under a focused float.
do
  local dialog, owner, other = window("dialog",0,true), window("owner",1,true), tile("other",0,500)
  dialog.workspace, owner.workspace = ws, ws
  dialog.stable_id, owner.stable_id = "dialog", "owner"
  owner.fullscreen, ws.fullscreen_window = 1, owner
  windows = {dialog, owner, other}
  hl.dsp.window.tag({window=other,tag="+kuraeow-desktop-maximized"})
  local current = dialog
  hl.dsp.window.alter_zorder = noop
  hl.get_active_window = function() return current end
  hl.dsp.focus = function(a)
    current = a.window
    for _, w in ipairs(windows) do w.active = w == current end
  end
  hl.dsp.window.move = function(a)
    local w = a.window
    w.workspace = a.workspace == hidden.name and hidden or ws
    handlers["window.move_to_workspace"](w, w.workspace)
  end
  local queue = {}
  hl.timer = function(fn) table.insert(queue, fn) end
  switch.desktop()
  assert(dialog.workspace == hidden and owner.workspace == hidden and other.workspace == hidden)
  switch.desktop()
  for _, fn in ipairs(queue) do fn() end
  assert(current == dialog and owner.fullscreen == 1 and (other.fullscreen or 0) == 0)
  assert(o.has_tag(other,"kuraeow-desktop-maximized"))
end

-- An external focus request bypasses the dock. Only the immediate handoff
-- to a tile should preserve maximization, never a manual unmaximize.
for _, covered in ipairs({false, true}) do
  local browser, target = window("browser",0,true), tile("target",0,500)
  browser.workspace, target.workspace = ws, ws
  browser.stable_id = "browser"
  windows = {browser,target}
  local policy, queue = 1, {}
  hl.get_active_workspace = function() return ws end
  hl.get_active_window = function() return browser.active and browser or target end
  hl.get_config = function(key)
    if key == "misc:on_focus_under_fullscreen" then return policy end
  end
  hl.config = function(opts) policy = opts.misc.on_focus_under_fullscreen end
  hl.timer = function(fn) table.insert(queue, fn) end
  local function drain()
    while #queue > 0 do table.remove(queue,1)() end
  end
  local function release()
    browser.active, target.active = true, false
    hl.dsp.window.fullscreen({window=browser,mode="maximized",action="set"})
    assert(policy == 2)
    -- A floating overlay may own focus when the tile is selected.
    if covered then browser.active = false end
    hl.dsp.window.fullscreen({window=browser,mode="maximized",action="unset"})
    assert(policy == 1)
  end
  local function focusTile()
    browser.active, target.active = false, true
    handlers["window.active"](target)
    drain()
  end
  release()
  drain()
  focusTile()
  assert(browser.workspace == ws and not o.has_tag(browser,"kuraeow-desktop-maximized"))
  release()
  focusTile()
  assert(browser.workspace == hidden and o.has_tag(browser,"kuraeow-desktop-maximized"))
  assert(not target.floating and (target.fullscreen or 0) == 0)
end

-- An automatic hide groups only the same app and gesture. A later manual
-- minimize, a different app and another workspace never follow the target.
do
  local target = tile("editor",0,500)
  local function float(name, rank, class)
    local w = window(name,rank,true)
    w.class, w.stable_id, w.workspace = class or "example", name, ws
    w.at = {x=100,y=100}
    return w
  end
  local main, dialog, extra = float("main",3), float("dialog",1), float("extra",2)
  local manual, other = float("manual",4), float("other",5,"another")
  local pinned, outside = float("pin",6), float("outside",7)
  pinned.pinned, outside.at.x = true, 750
  windows = {target,dialog,extra,main,manual,other,pinned,outside}
  local current, order = target, {}
  ws.fullscreen_window = nil
  hl.timer = noop
  hl.get_active_window = function() return current end
  hl.get_window = function(selector)
    for _, w in ipairs(windows) do if selector == "address:" .. w.address then return w end end
  end
  hl.dsp.focus = function(args)
    current = args.window
    for _, w in ipairs(windows) do w.active = w == current end
  end
  hl.dsp.window.alter_zorder = function(args) table.insert(order, args.window.address) end
  switch.hide("manual")
  switch.restore(target,"1")
  assert(o.has_tag(manual,"kuraeow-desktop-manual"))
  assert(main.workspace == hidden and dialog.workspace == hidden and extra.workspace == hidden)
  assert(other.workspace == hidden and pinned.workspace == ws and outside.workspace == ws)
  outside.at.x = 100
  switch.restore(target,"1")
  -- Alt+Tab resolves the same batch as the dock, keeping the selection on top.
  switch.step(1)
  assert(event:match("^kuraeow%-switch:2:editor,dialog,"),event)
  switch.finish(false)
  assert(table.concat(order,",") == "main,extra,dialog")
  assert(current == dialog and other.workspace == hidden and manual.workspace == hidden and outside.workspace == hidden)
  switch.hide("extra")
  switch.restore(target,"1")
  switch.restore(main,"1")
  assert(dialog.workspace == ws and current == main and extra.workspace == hidden)
  main.fullscreen, ws.fullscreen_window = 1, main
  switch.restore(target,"1")
  assert(main.workspace == hidden and dialog.workspace == hidden)
  switch.restore(dialog,"1")
  assert(current == dialog and main.workspace == ws and main.fullscreen == 1)
  assert(manual.workspace == hidden and extra.workspace == hidden and other.workspace == hidden)
  switch.restore(target,"1")
  hl.dsp.window.tag({window=main,tag="-omarchy-minimized-from-1"})
  hl.dsp.window.tag({window=main,tag="+omarchy-minimized-from-2"})
  switch.restore(dialog,"1")
  assert(main.workspace == hidden and dialog.workspace == ws)
end

-- Defaults and numbered workspace files can load in either order.
switch.syncHeaders = function(id, enabled) headerStates[id] = enabled end
hl.get_workspaces = function() return {{id=2}, {id=7}, {id=-99}} end
o.workspace_mode({workspace="2",mode="floating"})
o.workspace_mode({default="floating",hybrid=true})
assert(not switch.isHybrid(2) and switch.isHybrid(7) and not switch.isHybrid(-99))
handlers["workspace.created"]({id=95})
assert(switch.isHybrid(95) and headerStates[95])
o.workspace_mode({workspace="95",mode="scrolling"})
assert(not switch.isHybrid(95) and not headerStates[95])
o.workspace_mode({default="dwindle"})
assert(not switch.isHybrid(7) and switch.isHybrid(1))
