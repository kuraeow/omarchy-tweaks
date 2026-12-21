-- Run with lua tests/titlebars.lua from the repository root.
package.loaded["default.hypr.workspace-modes"] = { apply = function() end }
local w = { mapped = true, workspace = {id = 1}, floating = false }
local minWidth, minHeight = 0, 0
o = {}
hl = {
  bind = function() end,
  get_window = function(selector) assert(selector == "address:test"); return w end,
  get_config = function(k) return k == "general:border_size" and 2 or 30 end,
  dispatch = function() end,
  dsp = {window = {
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
