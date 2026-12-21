-- A seam belongs to two tiles. Prefer the shorter neighbour at a T,
-- otherwise split the wider one so the other side keeps its dimensions.
local function snapZone(p, monitor)
  local ws = monitor and monitor.active_workspace
  if not p or not ws or not ws.id or ws.id < 1 or ws.tiled_layout ~= "dwindle" or ws.fullscreen_window
      or monitor.active_special_workspace then return end
  local tiles, area = {}, nil
  for _, w in ipairs(hl.get_workspace_windows(tostring(ws.id))) do
    if w.mapped and not w.hidden and tiled(w) then
      local a = bounds(w)
      area = area and union(area, a) or a
      a.window = w
      tiles[#tiles+1] = a
    end
  end
  if not area then return end
  local best
  local function consider(a, dir, lo, hi, start, stop, edge)
    local vertical = dir == "l" or dir == "r"
    local across, along = p.x, p.y
    if not vertical then across, along = p.y, p.x end
    if along < start-12 or along > stop+12 or stop <= start then return end
    local distance = math.abs(across - (lo+hi)/2)
    if edge then
      distance = math.max(0, (across-lo) * ((dir=="l" or dir=="u") and 1 or -1))
    end
    if distance > (edge and 18 or (hi-lo)/2+10) or (best and best.distance <= distance) then return end
    local x, y, r, b = a.x, a.y, a.r, a.b
    if dir == "l" then r = (x+r)/2-6 elseif dir == "r" then x = (x+r)/2+6
    elseif dir == "u" then b = (y+b)/2-6 else y = (y+b)/2+6 end
    local mx, my = monitor.position.x, monitor.position.y
    local stripe = math.max(4, hi-lo)
    local sx, sy, sw, sh = lo, start, stripe, stop-start
    if not vertical then sx, sy, sw, sh = start, lo, stop-start, stripe end
    if edge and dir == "r" then sx = sx-sw end
    if edge and dir == "d" then sy = sy-sh end
    local data = table.concat({monitor.name,x-mx,y-my,r-x,b-y,sx-mx,sy-my,sw,sh}, ":")
    best = {window=a.window, dir=dir, distance=distance, data=data,
      key=a.window.address .. ":" .. dir .. ":" .. data}
  end
  for _, a in ipairs(tiles) do
    if a.x == area.x then consider(a,"l",a.x,a.x,a.y,a.b,true) end
    if a.r == area.r then consider(a,"r",a.r,a.r,a.y,a.b,true) end
    if a.y == area.y then consider(a,"u",a.y,a.y,a.x,a.r,true) end
    if a.b == area.b then consider(a,"d",a.b,a.b,a.x,a.r,true) end
    for _, b in ipairs(tiles) do
      local aw, ah, bw, bh = a.r-a.x, a.b-a.y, b.r-b.x, b.b-b.y
      if b.x >= a.r and b.x-a.r <= 64 then
        local left = ah < bh or (ah == bh and aw > bw)
        consider(left and a or b,left and "r" or "l",a.r,b.x,math.max(a.y,b.y),math.min(a.b,b.b))
      end
      if b.y >= a.b and b.y-a.b <= 64 then
        local top = aw < bw or (aw == bw and ah > bh)
        consider(top and a or b,top and "d" or "u",a.b,b.y,math.max(a.x,b.x),math.min(a.r,b.r))
      end
    end
  end
  return best
end

local drag
local function preview(data)
  hl.dispatch(hl.dsp.event("kuraeow-snap:" .. data))
end
local function cancelDrag()
  if drag and drag.armed then preview("close") end
  drag = nil
end

local function eligible(w)
  return w and w.mapped and not w.hidden and w.floating and not w.pinned
    and (w.fullscreen or 0) == 0 and w.workspace and (w.workspace.id or 0) > 0
end

local function track(d)
  if drag ~= d then return end
  local w, p = d.w, hl.get_cursor_pos()
  if not eligible(w) or not p or not w.workspace.active or w.size.x ~= d.width or w.size.y ~= d.height then return cancelDrag() end
  if not d.moving then
    local dx, dy = w.at.x-d.x, w.at.y-d.y
    d.moving = math.abs(dx)+math.abs(dy) >= 6 and dx*(p.x-d.px)+dy*(p.y-d.py) > 0
  end
  if d.moving and hl.is_key_down("Escape") then return cancelDrag() end
  if d.moving and (p.x ~= d.lastX or p.y ~= d.lastY) then
    d.lastX, d.lastY = p.x, p.y
    local zone = snapZone(p, hl.get_monitor_at_cursor())
    if (zone and zone.key) ~= d.key then
      if d.armed then preview("close") end
      d.armed, d.key, d.zone = false, zone and zone.key, zone
      if zone then
        hl.timer(function()
          if drag ~= d or d.zone ~= zone or not eligible(w) then return end
          local now = snapZone(hl.get_cursor_pos(), hl.get_monitor_at_cursor())
          if now and now.key == zone.key then d.armed = true; preview(zone.data) end
        end, {type="oneshot", timeout=260})
      end
    end
  end
  hl.timer(function() track(d) end, {type="oneshot", timeout=24})
end

startDrag = function(p)
  cancelDrag()
  local w = hl.get_active_window()
  if not p or not eligible(w) then return end
  local a = bounds(w)
  if p.x < a.x or p.x >= a.r or p.y < a.y or p.y >= a.b then return end
  drag = {w=w, x=w.at.x, y=w.at.y, width=w.size.x, height=w.size.y, px=p.x, py=p.y}
  track(drag)
end

drop = function(p)
  local d = drag
  cancelDrag()
  if not d or not d.armed or not p then return end
  -- Wait for Hyprbars to finish the native move before changing layout.
  hl.timer(function()
    local w = d.w
    if drag or not eligible(w) then return end
    local zone = snapZone(p, hl.get_monitor_at_cursor())
    if not zone or zone.key ~= d.key or zone.window.workspace.id ~= w.workspace.id then return end
    insertBeside(zone.window, zone.dir, function()
      hl.dispatch(hl.dsp.window.float({window=w, action="off"}))
    end)
    if not w.floating then tag(w,"-omarchy-mode-floated") end
    focus(w)
  end, {type="oneshot", timeout=12})
end
