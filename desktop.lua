-- Window switching for the Omarchy dock. Keep the selection in Hyprland so
-- even a tap shorter than one shell frame activates the intended window.
local M = {}
local hidden = "special:minimized"
local marker = "kuraeow-desktop-"
local origin = "omarchy-minimized-from-"
local session
local serial = 0

-- Hide the floating surface before changing workspaces, including during
-- the focus animation triggered by clicking an inactive titlebar.
hl.window_rule({
  match = { tag = marker .. "parking" },
  no_anim = true, no_blur = true, no_shadow = true,
  opacity = "0.0 override 0.0 override 0.0 override",
})

local function tag(w, value)
  hl.dispatch(hl.dsp.window.tag({ window = w, tag = value }))
end

local function move(w, target)
  hl.dispatch(hl.dsp.window.move({ window = w, workspace = target, follow = false }))
end

local function focus(w)
  hl.dispatch(hl.dsp.focus({ window = w }))
  if w.floating then hl.dispatch(hl.dsp.window.alter_zorder({ window = w, mode = "top" })) end
end

local function workspace()
  local ws = hl.get_active_workspace()
  if ws and ws.id and ws.id > 0 then return tostring(ws.id) end
end

local function candidates(id, include_hidden)
  local list = {}
  for _, w in ipairs(hl.get_windows()) do
    local ws = w.workspace
    if ws and w.mapped and not w.hidden and
      (tostring(ws.id) == id or (include_hidden and ws.name == hidden and o.has_tag(w, origin .. id))) then
      table.insert(list, w)
    end
  end
  table.sort(list, function(a, b)
    local function rank(w)
      local n = w.focus_history_id
      return w.active and -1 or (n and n >= 0 and n or math.huge)
    end
    return rank(a) < rank(b)
  end)
  return list
end

local function clear_marks(w)
  for _, t in ipairs(w.tags or {}) do
    if t:sub(1, #marker) == marker then tag(w, "-" .. t) end
  end
end

-- The move event already names the hidden workspace, but geometry still
-- describes the old split. Keep a snapshot until the window leaves the dock.
local slots, batch_order = {}, {}
local function rect(w)
  return { x = w.at.x, y = w.at.y, r = w.at.x + w.size.x, b = w.at.y + w.size.y }
end

local function remember(w)
  if w.floating or (w.fullscreen or 0) ~= 0 then return end
  local id
  for _, t in ipairs(w.tags or {}) do
    id = t:match("^omarchy%-minimized%-from%-(%d+)$")
    if id then break end
  end
  if not id then return end
  local old = {}
  for _, v in ipairs(candidates(id, false)) do
    if not v.floating and v.workspace.tiled_layout == "dwindle" then
      old[v.stable_id] = rect(v)
    end
  end
  if next(old) then slots[w.stable_id] = { id = id, box = rect(w), peers = old } end
end

hl.on("window.close", function(w)
  if w and w.stable_id then slots[w.stable_id], batch_order[w.stable_id] = nil, nil end
end)

local function union(a, b)
  return { x = math.min(a.x, b.x), y = math.min(a.y, b.y),
    r = math.max(a.r, b.r), b = math.max(a.b, b.b) }
end

local function near(a, b) return math.abs(a-b) <= 2 end
local function same(a, b)
  return near(a.x, b.x) and near(a.y, b.y) and near(a.r, b.r) and near(a.b, b.b)
end

-- Dwindle uses twice the leading child's share. Include the gap and titlebar
-- in both cells, since client sizes exclude them.
local function split(a, b)
  local horizontal = near(a.y, b.y) and near(a.b, b.b)
  local vertical = near(a.x, b.x) and near(a.r, b.r)
  if not horizontal and not vertical then return end
  local lo, hi = horizontal and "x" or "y", horizontal and "r" or "b"
  local first = a[lo] < b[lo]
  if not first then a, b = b, a end
  local gap = b[lo] - a[hi]
  if gap < 0 then return end
  return { dir = horizontal and (first and "l" or "r") or (first and "u" or "d"),
    ratio = 2 * (b[lo] - a[lo]) / (b[hi] - a[lo] + gap), first = first, horizontal = horizontal,
    span = b[hi] - a[lo] + gap, edge = a[hi], start = b[lo] }
end

local function placement(w, id)
  local s = slots[w.stable_id]
  if not s or s.id ~= id or w.floating or workspace() ~= id then return end
  local peers = {}
  for _, v in ipairs(candidates(id, false)) do
    if not v.floating then
      local old = s.peers[v.stable_id]
      if not old or v.workspace.tiled_layout ~= "dwindle" or (v.fullscreen or 0) ~= 0 then return end
      table.insert(peers, { window = v, old = old, now = rect(v) })
    end
  end
  for _, p in ipairs(peers) do
    if same(union(s.box, p.old), p.now) then
      local leaf = split(s.box, p.old)
      if leaf then return p.window, leaf end
    end
  end
  -- The large tile opposite a pair was removed. Recreate the pair as a
  -- branch, then lift the restored window to the root of the three tiles.
  if #peers ~= 2 then return end
  local a, b = peers[1], peers[2]
  local pair = union(a.old, b.old)
  local root, inner, now = split(s.box, pair), split(a.old, b.old), split(a.now, b.now)
  if not root or not inner or not now or not same(union(s.box, pair), union(a.now, b.now)) then return end
  if inner.first ~= now.first or inner.horizontal ~= now.horizontal then return end
  if not inner.first then a, b = b, a end
  return a.window, split(b.old, a.old), root
end

-- Omarchy tags windows it floated for an entire workspace. On a normal
-- move to a tiled workspace it retiles them on the next tick. A restore
-- from the dock must instead keep the window's own pre-minimize mode.
local function floatingWorkspace(id)
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then base = os.getenv("HOME") .. "/.local/state" end
  for _, name in ipairs({id, "default"}) do
    local f = io.open(base .. "/omarchy/workspace-layouts/" .. name .. ".lua")
    if f then
      local mode = f:read("*a"):match('mode%s*=%s*"(%w+)"')
      f:close()
      if mode then return mode == "floating" end
    end
  end
  return false
end

local function layout(msg) hl.dispatch(hl.dsp.layout(msg)) end

local function insertBeside(anchor, dir, insert)
  local previous = hl.get_config("dwindle:use_active_for_splits")
  -- Direct this one insertion at the sibling, independent of cursor position.
  if not previous then hl.config({ dwindle = { use_active_for_splits = true } }) end
  local ok, err = pcall(function()
    focus(anchor)
    layout("preselect " .. dir)
    insert()
  end)
  if not previous then hl.config({ dwindle = { use_active_for_splits = false } }) end
  layout("preselect none")
  if not ok then error(err) end
end

local function resize(w, width, height)
  hl.dispatch(hl.dsp.window.resize({ window = w, x = width, y = height, relative = false }))
end

local function restore(w, id)
  -- Restore the normal size in the same dispatch as maximization so that
  -- unmaximizing later returns to the original floating rectangle.
  if w.floating then
    for _, t in ipairs(w.tags or {}) do
      local width, height = t:match("^kuraeow%-desktop%-normal%-(%d+)x(%d+)$")
      if width then resize(w, tonumber(width), tonumber(height)); break end
    end
  end
  if w.floating and o.has_tag(w, "omarchy-mode-floated") and not floatingWorkspace(id) then
    tag(w, "-omarchy-mode-floated")
  end
  local anchor, leaf, root = placement(w, id)
  if not anchor then move(w, id); return end
  local function ratio(node, window, first)
    local function set(value) layout(string.format("splitratio %.8f exact", value)) end
    set(node.ratio)
    -- Inner and outer gaps differ. Correct rounding against the actual
    -- client edge so repeated restores never accumulate that difference.
    local box = rect(window)
    local delta = first and (node.edge - (node.horizontal and box.r or box.b))
      or (node.start - (node.horizontal and box.x or box.y))
    if delta ~= 0 and math.abs(delta) < node.span / 4 then
      set(node.ratio + 2 * delta / node.span)
    end
  end
  insertBeside(anchor, leaf.dir, function() move(w, id) end)
  if w.floating or not w.workspace or tostring(w.workspace.id) ~= id then return end
  focus(w)
  if root then
    layout("movetoroot address:" .. w.address .. (root.first and "" or " unstable"))
    if root.horizontal ~= leaf.horizontal then layout("togglesplit") end
    ratio(root, w, root.first)
    focus(anchor)
  end
  if root then ratio(leaf, anchor, true) else ratio(leaf, w, leaf.first) end
end

-- The layout target changes before the client submits a full-size frame.
-- At zero opacity Hyprland stops sending frame callbacks to Chromium.
local preparing = marker .. "preparing"
hl.window_rule({
  match = { tag = preparing },
  no_anim = true, no_blur = true, no_shadow = true,
  opacity = "0.01 override 0.01 override 0.01 override",
})
local waiting = {}
hl.on("config.reloaded", function()
  for _, w in ipairs(hl.get_windows()) do
    if o.has_tag(w, preparing) then tag(w, "-" .. preparing) end
  end
end)

local function waitForFrame(w)
  local plugin = hl.plugin and hl.plugin.kuraeow
  if not plugin or not plugin.surface_size or not w.stable_id then return end
  local key, token = w.stable_id, {}
  waiting[key] = token
  tag(w, "+" .. preparing)
  local function reveal()
    if waiting[key] ~= token then return end
    waiting[key] = nil
    if w.mapped and o.has_tag(w, preparing) then tag(w, "-" .. preparing) end
  end
  local function check()
    if waiting[key] ~= token then return end
    if not w.mapped or not w.active or not w.workspace or w.workspace.special
        or (w.fullscreen or 0) == 0 then return reveal() end
    local width, height = plugin.surface_size(w.address)
    if not width or not height or (width >= w.size.x-2 and height >= w.size.y-2) then
      return reveal()
    end
    hl.timer(check, { type = "oneshot", timeout = 10 })
  end
  -- Allow the existing mode restore (1 or 10 ms) to run first.
  hl.timer(check, { type = "oneshot", timeout = 16 })
  hl.timer(reveal, { type = "oneshot", timeout = 300 })
end

-- An individual restore (including a click on the dock) leaves the batch.
hl.on("window.move_to_workspace", function(w, dest)
  if not w or not dest then return end
  if dest.name == hidden then remember(w); return end
  slots[w.stable_id], batch_order[w.stable_id] = nil, nil
  if not o.has_tag(w, marker .. "member") and not o.has_tag(w, marker .. "overlay") then return end
  local keepTile = not w.floating and o.has_tag(w, "omarchy-floating-workspace")
    and o.has_tag(w, origin .. tostring(dest.id))
  local repin = o.has_tag(w, marker .. "pinned")
  local mode = o.has_tag(w, marker .. "maximized") and "maximized"
    or o.has_tag(w, marker .. "fullscreen") and "fullscreen"
  clear_marks(w)
  if mode then waitForFrame(w) end
  if repin or mode or keepTile then
    hl.timer(function()
      if not w.mapped or not w.workspace or w.workspace.special or w.workspace.id ~= dest.id then return end
      -- Undo only a float imposed by the workspace, never a manual float.
      if keepTile and w.floating and o.has_tag(w, "omarchy-mode-floated") then
        tag(w, "-omarchy-mode-floated")
        hl.dispatch(hl.dsp.window.float({window = w, action = "off"}))
      end
      -- Do not maximize over a tile selected in the meantime.
      if mode and not w.active and not repin then return end
      if mode and (w.fullscreen or 0) == 0 then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "set", window = w }))
      elseif not mode and repin and not w.pinned then
        hl.dispatch(hl.dsp.window.pin({ window = w }))
      end
    end, { type = "oneshot", timeout = keepTile and 10 or 1 })
  end
end)

local function minimize(w, id, kind, focused, next_focus)
  clear_marks(w)
  for _, t in ipairs(w.tags or {}) do
    if t:sub(1, #origin) == origin and t ~= origin .. id then tag(w, "-" .. t) end
  end
  tag(w, "+" .. origin .. id)
  tag(w, "+" .. marker .. kind)
  if focused then tag(w, "+" .. marker .. "focused") end
  local fullWidth, fullHeight
  -- Only one window can own fullscreen on the shared hidden workspace.
  if (w.fullscreen or 0) > 0 then
    local mode = w.fullscreen == 1 and "maximized" or "fullscreen"
    if w.floating and hl.dsp.window.resize then fullWidth, fullHeight = w.size.x, w.size.y end
    tag(w, "+" .. marker .. mode)
    hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset", window = w }))
  end
  if w.pinned then
    tag(w, "+" .. marker .. "pinned")
    hl.dispatch(hl.dsp.window.pin({ window = w }))
  end
  if w.floating then tag(w, "+" .. marker .. "parking") end
  if next_focus then focus(next_focus) end
  move(w, hidden)
  -- Keep the page laid out at full width while parked. A full-size Wayland
  -- surface can still contain a stale, half-width Chromium renderer frame.
  if fullWidth and w.workspace and w.workspace.name == hidden
      and (w.size.x ~= fullWidth or w.size.y ~= fullHeight) then
    tag(w, "+" .. marker .. "normal-" .. w.size.x .. "x" .. w.size.y)
    resize(w, fullWidth, fullHeight)
  end
  if w.workspace and w.workspace.name ~= hidden then clear_marks(w) end
end

-- Check dock visibility outside the compositor, then perform the move as one
-- operation on the window the user clicked, even if focus has changed.
function M.minimizeCommand(address)
  return [[test "$(omarchy-dock visibility)" != off && hyprctl eval "o.kuraeowDesktop.hide(']] .. address .. [[')"]]
end

function M.hide(address)
  local w = hl.get_window("address:" .. address)
  local id = workspace()
  if not id or not w or not w.mapped or not w.workspace or tostring(w.workspace.id) ~= id then return end
  local next_focus
  if w.active and w.floating then
    for _, other in ipairs(candidates(id, false)) do
      if other.address ~= w.address and ((other.fullscreen or 0) > 0 or not next_focus) then
        next_focus = other
      end
    end
  end
  minimize(w, id, "overlay", false, next_focus)
  local current = hl.get_active_window()
  if not current or not current.workspace or current.workspace.name == hidden then
    hl.dispatch(hl.dsp.focus({ workspace = id }))
  end
end

function M.desktop()
  local id = workspace()
  if not id then return end
  local batch, active = {}, nil
  for _, w in ipairs(candidates(id, true)) do
    if w.workspace.name == hidden and o.has_tag(w, marker .. "member") then
      table.insert(batch, w)
      if o.has_tag(w, marker .. "focused") then active = w end
    end
  end
  if #batch > 0 then
    -- Rebuild the splits in reverse removal order.
    table.sort(batch, function(a, b)
      return (batch_order[a.stable_id] or 0) < (batch_order[b.stable_id] or 0)
    end)
    for _, w in ipairs(batch) do restore(w, id) end
    focus(active or batch[1])
    return
  end

  local windows = candidates(id, false)
  -- Move the focused window last to keep it first in the focus history.
  for i = #windows, 1, -1 do
    local w = windows[i]
    batch_order[w.stable_id] = i
    minimize(w, id, "member", i == 1)
  end
  if #windows > 0 then hl.dispatch(hl.dsp.focus({ workspace = id })) end
end

local function emit(data)
  hl.dispatch(hl.dsp.event("kuraeow-switch:" .. data))
end

local function tiled(w)
  return w.workspace.name ~= hidden and not w.floating
end

-- Starting on a tile, visit its siblings before leaving the mosaic.
local function grouped(windows)
  local tiles, rest, first = {}, {}, nil
  for i, w in ipairs(windows) do
    if tiled(w) then
      first = first or i
      table.insert(tiles, w)
    else
      table.insert(rest, w)
    end
  end
  if #tiles < 2 then return windows, 0, 0 end
  for i, w in ipairs(tiles) do table.insert(rest, first + i - 1, w) end
  return rest, first, #tiles
end

-- Window coordinates exclude the Hyprbars title strip. Use the actual
-- tile after insertion, not the geometry from the minimized workspace.
local function bounds(w)
  local box = rect(w)
  if o.has_tag(w, "omarchy-titlebar") and hl.plugin and hl.plugin.hyprbars then
    box.y = box.y - (hl.get_config("plugin:hyprbars:bar_height") or 0)
  end
  return box
end

local function uncover(w, id, windows)
  local tile = bounds(w)
  for _, other in ipairs(windows) do
    if other.address ~= w.address and other.floating and not other.pinned and other.mapped and not other.hidden
        and other.class ~= "folio-chooser"
        and ((w.fullscreen or 0) == 0 or other.allowed_over_fullscreen)
        and other.workspace and tostring(other.workspace.id) == id then
      local box = bounds(other)
      if box.x < tile.r and box.r > tile.x and box.y < tile.b and box.b > tile.y then
        minimize(other, id, "overlay", false)
      end
    end
  end
end

local function activate(w, id)
  local windows = candidates(id, false)
  local count = 0
  for _, other in ipairs(windows) do
    if tiled(other) then count = count + 1 end
  end
  local returning = w.workspace.name == hidden
  local rejoin = returning and not w.floating and placement(w, id)
  -- A dock click, notification and Alt+Tab must agree on whether the
  -- returning tile still belongs to this mosaic.
  local returningTile = returning and not w.floating and (rejoin or count < 2
    or (o.has_tag(w, marker .. "member") and o.has_tag(w, origin .. id)))
  local mosaic = (tiled(w) and count >= 2) or (returningTile and count >= 1)
  -- Even a lone tile takes fullscreen from a floating owner on focus.
  -- A restored maximized window also needs the workspace's only slot.
  local restoringMode = returning and (o.has_tag(w, marker .. "maximized") and "maximized"
    or o.has_tag(w, marker .. "fullscreen") and "fullscreen")
  local toTile = tiled(w) or returningTile
  if toTile or restoringMode then
    for _, other in ipairs(windows) do
      if not other.pinned and other.address ~= w.address and (other.fullscreen or 0) > 0 then
        if other.floating or (restoringMode and count == 1 and not toTile) then
          minimize(other, id, "overlay", false, not returning and w or nil)
        elseif mosaic or restoringMode then
          local mode = other.fullscreen == 1 and "maximized" or "fullscreen"
          hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset", window = other }))
        end
      end
    end
  end
  if w.workspace.name == hidden then
    -- Avoid splitting an existing tile when restoring an unrelated window.
    if not w.floating and not toTile then
      hl.dispatch(hl.dsp.window.float({ action = "on", window = w }))
    end
    restore(w, id)
  end
  focus(w)
  -- Apply the saved mode before pointer focus can return to the tile
  -- beneath the old floating bounds. Batch restores still use the timer.
  if restoringMode and w.workspace and tostring(w.workspace.id) == id and (w.fullscreen or 0) == 0 then
    hl.dispatch(hl.dsp.window.fullscreen({ mode = restoringMode, action = "set", window = w }))
  end
  if (mosaic and tiled(w)) or (w.fullscreen or 0) > 0 then uncover(w, id, windows) end
end

function M.restore(w, id)
  if not w or not w.workspace or workspace() ~= id then return end
  if w.workspace.name == hidden or tostring(w.workspace.id) == id then
    activate(w, id)
  else
    focus(w)
  end
end

-- Notification clicks and external launchers may focus a minimized window
-- directly. Hyprland then exposes the entire transparent parking workspace.
-- Wait until focus settles: opening it can briefly focus a different client.
hl.on("window.active", function(w)
  if not w or not w.workspace or w.workspace.name ~= hidden then return end
  hl.timer(function()
    if not w.mapped or not w.active or not w.workspace or w.workspace.name ~= hidden then return end
    local monitor = hl.get_active_monitor()
    local special = monitor and monitor.active_special_workspace
    local id = workspace()
    if not id or not special or special.name ~= hidden then return end
    hl.dispatch(hl.dsp.workspace.toggle_special("minimized"))
    M.restore(w, id)
  end, { type = "oneshot", timeout = 1 })
end)

function M.finish(cancel)
  if not session then return end
  local s = session
  session = nil
  emit("close")
  if cancel or workspace() ~= s.id then return end
  for _, w in ipairs(candidates(s.id, true)) do
    if w.address == s.addresses[s.index] and w.stable_id == s.ids[s.index] then
      activate(w, s.id)
      return
    end
  end
end

-- A quick tap can release Alt before Tab. Hyprland may then skip the
-- modifier release binding. Only watch the keys during this selection.
local function watch_alt(s)
  hl.timer(function()
    if session ~= s then return end
    if hl.is_key_down("Alt_L") or hl.is_key_down("Alt_R") then
      watch_alt(s)
    else
      M.finish(false)
    end
  end, { type = "oneshot", timeout = 32 })
end

function M.pick(token, index)
  if not session or token ~= serial or not session.addresses[index] then return end
  session.index = index
  M.finish(false)
end

function M.step(delta)
  local id = workspace()
  if not id then return end
  if not session or session.id ~= id then
    local s = { id = id, index = 0, addresses = {}, ids = {} }
    local windows, first, count = grouped(candidates(id, true))
    s.group = ":" .. first .. ":" .. count
    for i, w in ipairs(windows) do
      s.addresses[i], s.ids[i] = w.address, w.stable_id
      if w.active then s.index = i end
    end
    if #s.addresses == 0 then return end
    if s.index == 0 and delta < 0 then s.index = 1 end
    serial = serial + 1
    session = s
    watch_alt(s)
  end
  local s = session
  s.index = (s.index - 1 + delta) % #s.addresses + 1
  emit(s.index .. ":" .. table.concat(s.addresses, ",") .. s.group .. ":" .. serial)
end

o.kuraeowDesktop = M
o.rebind("SUPER + M", "Minimize window to the dock", function()
  local w = hl.get_active_window()
  if w then hl.exec_cmd(M.minimizeCommand(w.address)) end
end)
o.rebind("SUPER + D", "Show desktop / restore windows", M.desktop)
o.rebind("ALT + TAB", "Switch windows", function() M.step(1) end)
o.rebind("ALT + SHIFT + TAB", "Switch windows backwards", function() M.step(-1) end)
for _, key in ipairs({ "Alt_L", "Alt_R" }) do
  hl.bind(key, function() M.finish(false) end,
    { release = true, ignore_mods = true, non_consuming = true, transparent = true })
end
for _, chord in ipairs({ "ALT + Escape", "ALT + SHIFT + Escape" }) do
  hl.bind(chord, function() M.finish(true) end, { non_consuming = true })
end

-- Hyprland 0.57 raises a maximized floating window on pointer press even
-- though the renderer still paints allowed floating windows above it.
-- Repair hit testing after the native press without consuming it or changing
-- focus. Lowering the owner preserves the relative order of all overlays.
local function repairOrder(owner, ws)
  if not owner.mapped or not owner.active or not owner.floating
      or (owner.fullscreen or 0) == 0 or not owner.workspace
      or owner.workspace.id ~= ws.id or not ws.active then return end
  for _, w in ipairs(hl.get_workspace_windows(tostring(ws.id))) do
    if w.address ~= owner.address and w.floating and w.mapped and not w.hidden
        and w.allowed_over_fullscreen and not w.pinned then
      hl.dispatch(hl.dsp.window.alter_zorder({ window = owner, mode = "bottom" }))
      return
    end
  end
end

local function keepOverlaysClickable()
  local monitor = hl.get_monitor_at_cursor()
  local ws = monitor and monitor.active_workspace
  local owner = ws and ws.fullscreen_window
  if not owner or not owner.floating or not ws.id or ws.id < 1 then return end
  hl.timer(function() repairOrder(owner, ws) end, { type = "oneshot", timeout = 1 })
end

-- Follow-mouse focus also fires on hover and during internal layout moves.
-- Act on a real left press only, after Hyprland resolves its destination.
local function pointerPress(titleOnly)
  local monitor = hl.get_monitor_at_cursor()
  local ws = monitor and monitor.active_workspace
  if not ws then return end
  local owner = ws.fullscreen_window
  if monitor.active_special_workspace or not ws.id or ws.id < 1 then return end
  local p = hl.get_cursor_pos()
  if not p then return end
  hl.timer(function()
    if owner then repairOrder(owner, ws) end
    local w = hl.get_active_window()
    if not w or not w.mapped or w.hidden or not w.workspace
        or w.workspace.id ~= ws.id or not ws.active or monitor.active_special_workspace then return end
    if owner then
      if not ws.fullscreen_window or ws.fullscreen_window.address ~= owner.address
          or w.address ~= owner.address or not w.active or (w.fullscreen or 0) == 0 then return end
    elseif w.floating or ws.fullscreen_window then return end
    local box = bounds(w)
    if p.x < box.x or p.x >= box.r or p.y < box.y or p.y >= box.b then return end
    if titleOnly and p.y >= w.at.y then return end
    local id = tostring(ws.id)
    local windows = hl.get_workspace_windows(id)
    if owner then
      -- A press inside an overlay can briefly focus the owner underneath.
      -- Never dismiss a window the user actually clicked.
      for _, other in ipairs(windows) do
        if other.address ~= w.address and other.floating and other.mapped and not other.hidden
            and other.allowed_over_fullscreen then
          local area = bounds(other)
          if p.x >= area.x and p.x < area.r and p.y >= area.y and p.y < area.b then return end
        end
      end
      return uncover(w, id, windows)
    end
    for _, other in ipairs(windows) do
      if other.address ~= w.address and other.mapped and not other.hidden and tiled(other) then
        uncover(w, id, windows)
        return
      end
    end
  end, { type = "oneshot", timeout = 1 })
end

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

local function startDrag(p)
  cancelDrag()
  local w = hl.get_active_window()
  if not p or not eligible(w) then return end
  local a = bounds(w)
  if p.x < a.x or p.x >= a.r or p.y < a.y or p.y >= a.b then return end
  drag = {w=w, x=w.at.x, y=w.at.y, width=w.size.x, height=w.size.y, px=p.x, py=p.y}
  track(drag)
end

local function drop(p)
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

-- Hyprbars consumes the press and release before ordinary binds see them.
-- Only treat a stationary release on the same title strip as a click.
local down
function M.titleClick(pressed)
  local p = hl.get_cursor_pos()
  if pressed then down = p; startDrag(p); return end
  drop(p)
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
  local f = io.open(path)
  if f then
    f:close()
    hl.plugin.load(path)
    for _, plugin in ipairs(hl.get_loaded_plugins()) do
      if plugin.name == "kuraeow-title-click" then hl.on("kuraeow.title_tap", M.titleClick) end
    end
  end
end

hl.bind("mouse:272", function() pointerPress(false) end, { non_consuming = true, transparent = true })
for _, button in ipairs({ "mouse:273", "mouse:274" }) do
  hl.bind(button, keepOverlaysClickable, { non_consuming = true, transparent = true })
end

-- A portal dialog can initially get focus and then lose both input and
-- permission to appear above the maximized window as mapping completes.
-- Repair that specific state once, after Hyprland finishes mapping it.
hl.on("window.open", function(w)
  if not w or w.class ~= "folio-chooser" or not w.workspace then return end
  local id = w.workspace.id
  hl.timer(function()
    if not w.mapped or w.hidden or not w.floating or not w.workspace
        or w.workspace.id ~= id or not w.workspace.active or w.workspace.special
        or (w.accepts_input and w.allowed_over_fullscreen) then return end
    local owner = w.workspace.fullscreen_window
    local active = hl.get_active_window()
    if not owner or (active and active.address ~= owner.address and active.address ~= w.address) then return end
    hl.dispatch(hl.dsp.window.alter_zorder({ window = w, mode = "top" }))
    hl.dispatch(hl.dsp.focus({ window = w }))
  end, { type = "oneshot", timeout = 20 })
end)

-- Omarchy's floating workspace mode unmaximizes the existing window in
-- window.open. Capture its owner before mapping, then put it back in the
-- same dispatch, before a frame can be drawn at the normal window size.
local opening = {}
hl.on("window.open_early", function(w)
  local ws = w and w.workspace
  local owner = ws and ws.fullscreen_window
  if not owner or not ws.id or ws.id < 1 or not ws.active or ws.special
      or owner.address == w.address or owner.fullscreen ~= 1
      or not o.has_tag(owner, "omarchy-floating-workspace") then return end
  opening[w.address] = { owner = owner, id = ws.id }
end)
hl.on("window.destroy", function(w)
  if w then opening[w.address] = nil end
end)

local function keepMaximized(w)
  if not w then return end
  local prior = opening[w.address]
  opening[w.address] = nil
  if not prior then return end
  local ws, owner = w.workspace, prior.owner
  if not ws or not ws.active or ws.id ~= prior.id or ws.fullscreen_window
      or not w.mapped or not w.floating or (w.fullscreen or 0) ~= 0
      or not owner.mapped or owner.hidden or not owner.workspace
      or owner.workspace.id ~= prior.id or (owner.fullscreen or 0) ~= 0 then return end
  local active = hl.get_active_window()
  hl.dispatch(hl.dsp.window.fullscreen({mode = "maximized", action = "set", window = owner}))
  if active and active.address ~= owner.address and active.mapped and active.floating
      and active.workspace and active.workspace.id == prior.id and not active.hidden then
    focus(active)
  end
end

-- User bindings are loaded before Omarchy registers its workspace callbacks.
local watchingOpen = false
local function watchOpen()
  if watchingOpen then return end
  watchingOpen = true
  hl.on("window.open", keepMaximized)
end
hl.on("config.reloaded", watchOpen)
hl.on("hyprland.start", watchOpen)
