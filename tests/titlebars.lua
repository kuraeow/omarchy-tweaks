-- Run with lua tests/titlebars.lua from the repository root.
package.loaded["default.hypr.workspace-modes"] = { apply = function() end }
local w = { mapped = true, workspace = {id = 1}, floating = false }
local minWidth, minHeight = 0, 0
local forgotten, released = 0, 0
o = { has_tag = function(_, tag) return tag == "omarchy-mode-floated" end,
  kuraeowDesktop = {isHybrid = function() return true end, forgetMode = function(target) assert(target == w); forgotten = forgotten + 1 end} }
hl = {
  bind = function() end,
  get_window = function(selector) assert(selector == "address:test"); return w end,
  get_config = function(k) return k == "general:border_size" and 2 or 30 end,
  dispatch = function() end,
  dsp = {window = {
    tag = function(a)
      assert(a.window == w and a.tag == "-omarchy-mode-floated")
      released = released + 1
    end,
    float = function(a) w.floating = a.action == "on" end,
    resize = function(a)
      assert(a.window == w and w.floating and not a.relative)
      w.size = { x = math.max(a.x, minWidth), y = math.max(a.y, minHeight) }
    end,
    move = function(a)
      assert(a.window == w and w.floating and not a.relative)
      w.at = {x = a.x, y = a.y}
    end,
  }},
}
dofile("tweaks/titlebars/titlebars.lua")
local function check(width, height, scale, transform, x, y, logicalW, logicalH)
  local r = {top = 26, bottom = 44, left = 55, right = 12}
  w.monitor = {width = width, height = height, scale = scale, transform = transform,
    x = x, y = y, reserved = r}
  w.size = {x = 350, y = logicalH}
  o.kuraeowToggleTile("test")
  assert(w.floating)
  local left = w.at.x - x - r.left
  local top = w.at.y - 30 - y - r.top
  local right = x + logicalW - r.right - w.at.x - w.size.x
  local bottom = y + logicalH - r.bottom - w.at.y - w.size.y
  assert(math.min(left, top, right, bottom) >= 10)
  assert(math.abs(left-right) <= 1 and math.abs(top-bottom) <= 1)
  if minWidth == 0 then assert(math.abs(w.size.y - w.size.x / 1.6) < 1) end
  local at, size = w.at, w.size
  o.kuraeowToggleTile("test")
  assert(not w.floating and w.at == at and w.size == size)
end
check(2560,1440,1,0,0,0,2560,1440)
check(3840,2160,1.5,0,-2560,-300,2560,1440)
check(1920,1080,1,1,-1080,0,1080,1920)
check(1920,1080,1.25,3,2560,0,864,1536)
check(5120,1440,1,0,0,0,5120,1440)
check(1280,720,1,0,0,0,1280,720)
minWidth, minHeight = 1150, 580
check(1280,720,1,0,0,0,1280,720)
assert(forgotten == 14 and released == 14)

-- A PiP client may reject a split until its maximum size is lifted.
local limit, changes = true, 0
hl.dsp.window.set_prop = function(a)
  assert(a.window == w and a.prop == "no_max_size")
  limit = a.value == "unset"
  changes = changes + 1
end
hl.dsp.window.float = function(a)
  assert(a.action == "off" and a.window == w)
  if not limit then w.floating = false end
end
for _, title in ipairs({"Картинка в картинке", "Picture-in-Picture"}) do
  w.floating, w.title = true, title
  o.kuraeowToggleTile("test")
  assert(not w.floating and limit)
end
assert(changes == 4)
w.floating, w.title = true, "Картинка в картинке"
hl.dispatch = function(a) if a == "failed" then error("dispatch failed") end end
hl.dsp.window.float = function() return "failed" end
assert(not pcall(o.kuraeowToggleTile, "test") and limit and changes == 6)

-- Header clicks, dock previews and Super+right click must target the hit window,
-- even if a different window has keyboard focus.
local bindings, emitted = {}, nil
hl.bind = function(key, callback, opts)
  if key == "SUPER + mouse:273" then assert(opts.non_consuming) end
  bindings[key .. (opts.release and ":up" or "")] = callback
end
local ws = { id = 1 }
hl.get_monitor_at_cursor = function() return {active_workspace = ws, position = {x = 0, y = 0}} end
local x, tick = 50
hl.timer = function(callback) tick = callback end
hl.get_cursor_pos = function() return {x = x, y = 41} end
hl.get_workspace_windows = function() return {w} end
hl.dsp.event = function(data) emitted = data end
local onBar = true
hl.plugin = {kuraeow = {window_at = function() return "test", onBar end}}
w.address, w.at, w.class, w.stable_id = "test", {x = 10, y = 60}, "foot", "a"
w.workspace, w.floating, w.title = ws, false, "Test"
o.kuraeowDesktop.isHybrid = function(id) return id == 1 end
dofile("tweaks/titlebars/titlebars.lua")
bindings["mouse:273"]()
assert(emitted == "kuraeow-title:1:50:41:0:0:0:test:single:1:0:0")
emitted, onBar = nil, false
bindings["mouse:273"]()
assert(not emitted)
local down, up = bindings["SUPER + mouse:273"], bindings["SUPER + mouse:273:up"]
down()
x = 120
up()
assert(not emitted)
x = 50
down()
x = 80
tick()
x = 50
up()
assert(not emitted)
down()
for i = 1, 32 do tick() end
up()
assert(not emitted)
down()
assert(not emitted)
up()
assert(emitted:match(":test:single:1:0:0$"))
w.workspace = {id = -99, name = "special:minimized"}
o.kuraeowDockMenu("test")
assert(emitted:match(":test:single:1:1:1$"))
w.stable_id, emitted = "replacement", nil
o.kuraeowTitleAction(3, "dock")
assert(not emitted)
ws.id = 2
o.kuraeowDockMenu("test")
assert(not emitted)

-- Restoring from special:minimized can precede recomputation of dynamic tags.
local rules = {}
hl.window_rule = function(rule) if rule.name then rules[rule.name] = rule end end
hl.config = function() end
hl.plugin.hyprbars = {add_button = function() end}
hl.plugin.load = function() end
o.kuraeowDesktop.hybridWorkspaces = function() return pairs({[1] = true}) end
local modes = package.loaded["default.hypr.workspace-modes"]
modes.apply = function() hl.plugin.load("/omarchy-hyprland-titlebars/titlebars.so") end
dofile("tweaks/titlebars/titlebars.lua")
local open = io.open
io.open = function() return nil end
modes.apply()
io.open = open
local rule = assert(rules["omatweaks-header-1-steam"])
assert(rule.enabled and rule["hyprbars:no_bar"])
assert(rule.match.workspace == "1" and rule.match.class == "^steam$" and not rule.match.tag)
o.kuraeowDesktop.syncHeaders(1, false)
assert(rules["omatweaks-header-1-steam"].enabled == false)
