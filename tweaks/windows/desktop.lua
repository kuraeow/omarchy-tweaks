-- Common restoration and focus fixes, shared by the dock and optional features.
-- desktop.sh assembles one Lua chunk so Hyprland reloads it atomically.
local M = {}
-- A saved Hybrid workspace is a valid Omarchy floating spec with one
-- additional field. Native choices (including Super+L) clear the opt-in.
local syncOwner
local hybrids, explicit, defaultHybrid = {}, {}, false
function M.hybridWorkspaces()
  return pairs(hybrids)
end
function M.isHybrid(id)
  id = tonumber(id)
  if not id or id <= 0 then return false end
  if explicit[id] ~= nil then return explicit[id] end
  return defaultHybrid
end

local function syncHybrid(id)
  if not id or id <= 0 then return end
  local enabled = M.isHybrid(id)
  if enabled == (hybrids[id] == true) then return end
  hybrids[id] = enabled or nil
  if M.syncHeaders then M.syncHeaders(id, enabled) end
  if o.kuraeowSyncMenu then o.kuraeowSyncMenu() end
  if not enabled and syncOwner then syncOwner() end
  if enabled then
    hl.workspace_rule({workspace = tostring(id), layout = "dwindle"})
  end
  hl.window_rule({
    name = "omatweaks-hybrid-" .. id, enabled = enabled,
    match = {workspace = tostring(id)}, tag = "+omatweaks-hybrid",
  })
end

-- A default applies to future numbered workspaces too, including IDs
-- outside the visible bar. Explicit native choices override inheritance.
hl.on("workspace.created", function(ws) syncHybrid(tonumber(ws.id)) end)
require("default.hypr.workspace-modes")
local nativeMode = o.workspace_mode
function o.workspace_mode(spec)
  local id = tonumber(spec.workspace)
  if spec.default then
    defaultHybrid = spec.default == "floating" and spec.hybrid == true
    for _, ws in ipairs(hl.get_workspaces()) do syncHybrid(tonumber(ws.id)) end
  elseif id and id > 0 then
    explicit[id] = spec.mode == "floating" and spec.hybrid == true
    syncHybrid(id)
  end
  return nativeMode(spec)
end

local uncover, pointerPress, startDrag, drop
local hidden = "special:minimized"
local marker = "kuraeow-desktop-"
local origin = "omarchy-minimized-from-"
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

local function raise(w)
  if w.floating then hl.dispatch(hl.dsp.window.alter_zorder({ window = w, mode = "top" })) end
end

local function focus(w)
  hl.dispatch(hl.dsp.focus({ window = w }))
  raise(w)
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
-- Compare outer edges. Clients in the same row can have different title bars.
local function frame(w, box)
  if o.has_tag(w, "omarchy-titlebar") and hl.plugin and hl.plugin.hyprbars
      and (not o.kuraeowHasHeader or o.kuraeowHasHeader(w)) then
    box.y = box.y - (hl.get_config("plugin:hyprbars:bar_height") or 0)
  end
  return box
end
local function clientRect(w)
  return { x = w.at.x, y = w.at.y, r = w.at.x + w.size.x, b = w.at.y + w.size.y }
end
local function bounds(w)
  return frame(w, clientRect(w))
end

local function remember(w)
  if w.floating or (w.fullscreen or 0) ~= 0 then return end
  local id
  for _, t in ipairs(w.tags or {}) do
    id = t:match("^omarchy%-minimized%-from%-(%d+)$")
    if id then break end
  end
  if not M.isHybrid(id) then return end
  local old = {}
  for _, v in ipairs(candidates(id, false)) do
    if not v.floating and v.workspace.tiled_layout == "dwindle" then
      old[v.stable_id] = bounds(v)
    end
  end
  if next(old) then slots[w.stable_id] = { id = id, box = bounds(w), peers = old } end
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
      table.insert(peers, { window = v, old = old, now = bounds(v) })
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
      local key = name == "default" and "default" or "mode"
      local mode = f:read("*a"):match(key .. '%s*=%s*"(%w+)"')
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

-- Hyprland resizes floats around their center. Keep both rectangles intact.
local function position(w, x, y)
  if w.at.x ~= x or w.at.y ~= y then
    hl.dispatch(hl.dsp.window.move({window = w, x = x, y = y, relative = false}))
  end
end

local function ratio(node, window, first)
  local function set(value) layout(string.format("splitratio %.8f exact", value)) end
  set(node.ratio)
  -- Inner and outer gaps differ. Correct rounding against the actual
  -- client edge so repeated restores never accumulate that difference.
  local box = bounds(window)
  local delta = first and (node.edge - (node.horizontal and box.r or box.b))
    or (node.start - (node.horizontal and box.x or box.y))
  if delta ~= 0 and math.abs(delta) < node.span / 4 then
    set(node.ratio + 2 * delta / node.span)
  end
end

local function restore(w, id)
  -- Restore the normal size in the same dispatch as maximization so that
  -- unmaximizing later returns to the original floating rectangle.
  if w.floating then
    for _, t in ipairs(w.tags or {}) do
      local width, height = t:match("^kuraeow%-desktop%-normal%-(%d+)x(%d+)$")
      if width then
        resize(w, tonumber(width), tonumber(height))
        for _, mark in ipairs(w.tags or {}) do
          local x, y = mark:match("^kuraeow%-desktop%-pos%-(%-?%d+)x(%-?%d+)$")
          if x then position(w, tonumber(x), tonumber(y)); break end
        end
        break
      end
    end
  end
  if M.isHybrid(id) and w.floating and o.has_tag(w, "omarchy-mode-floated") and not floatingWorkspace(id) then
    tag(w, "-omarchy-mode-floated")
  end
  if not M.isHybrid(id) then move(w, id); return end
  local anchor, leaf, root = placement(w, id)
  if not anchor then move(w, id); return end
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

-- Hyprland has one fullscreen slot per workspace. Keep a displaced
-- window's intent on that window, including when it stays in the mosaic.
local function liveMode(w)
  if (w.fullscreen or 0) > 0 then return w.fullscreen == 1 and "maximized" or "fullscreen" end
end

local function savedMode(w)
  if o.has_tag(w, marker .. "maximized") then return "maximized" end
  if o.has_tag(w, marker .. "fullscreen") then return "fullscreen" end
end

function M.forgetMode(w)
  local mode = savedMode(w)
  if mode then tag(w, "-" .. marker .. mode) end
end

local function resumeMode(w, mode)
  if not mode or liveMode(w) then return end
  hl.dispatch(hl.dsp.window.fullscreen({mode = mode, action = "set", window = w}))
  if liveMode(w) then M.forgetMode(w) end
end

local function manualTile(w)
  return not w.floating and o.has_tag(w, "omarchy-floating-workspace")
end

-- Reloading the config runs Omarchy's workspace setup again. Snapshot
-- manual tiles before the saved layouts load, while their split still exists.
local reloadTiles = {}
for _, w in ipairs(hl.get_windows() or {}) do
  if w.mapped and w.workspace and w.workspace.id and w.workspace.id > 0 and manualTile(w) then
    local id = w.workspace.id
    reloadTiles[id] = reloadTiles[id] or {}
    table.insert(reloadTiles[id], {window = w, box = clientRect(w)})
  end
end

local function tileWindow(w)
  if o.kuraeowTileWindow then return o.kuraeowTileWindow(w) end
  hl.dispatch(hl.dsp.window.float({window = w, action = "off"}))
end

local function retile(w, id)
  if M.isHybrid(id) and w.mapped and w.workspace and w.workspace.id == id and w.floating and not w.pinned
      and not liveMode(w) and o.has_tag(w, "omarchy-mode-floated") then
    tag(w, "-omarchy-mode-floated")
    tileWindow(w)
  end
end

local function restoreTiles()
  if not next(reloadTiles) then return end
  local active = hl.get_active_window()
  for id, tiles in pairs(reloadTiles) do
    local a, b = tiles[1], tiles[2]
    -- Preferences and the titlebar plugin are loaded after the initial snapshot.
    local node = #tiles == 2 and a.window.mapped and b.window.mapped
      and split(frame(b.window, b.box), frame(a.window, a.box))
    if M.isHybrid(id) and node and workspace() == tostring(id) and a.window.mapped and b.window.mapped
        and a.window.floating and b.window.floating and not a.window.pinned and not b.window.pinned
        and a.window.workspace and b.window.workspace and a.window.workspace.id == id
        and b.window.workspace.id == id and (not a.window.workspace.fullscreen_window
          or a.window.workspace.fullscreen_window.fullscreen == 1) then
      -- Focusing the split while it is covered transfers maximization to
      -- a tile. Release the slot just for this synchronous layout rebuild.
      local owner = a.window.workspace.fullscreen_window
      if owner then
        hl.dispatch(hl.dsp.window.fullscreen({window = owner, mode = "maximized", action = "unset"}))
      end
      retile(a.window, id)
      if not a.window.floating then
        insertBeside(a.window, node.dir, function() retile(b.window, id) end)
        if not b.window.floating then
          focus(b.window)
          ratio(node, b.window, node.first)
        end
      end
      if owner and owner.mapped then resumeMode(owner, "maximized") end
      if active and active.mapped and active.workspace and active.workspace.id == id then focus(active) end
    end
    for _, entry in ipairs(tiles) do retile(entry.window, id) end
  end
  reloadTiles = {}
end

-- Omarchy re-applies floating layout after fullscreen changes. Preserve a
-- manually tiled window, but never fight an explicit workspace change.
hl.on("window.fullscreen", function(w)
  if syncOwner then syncOwner(nil, w) end
  if not w or not w.workspace or w.workspace.special then return end
  if liveMode(w) then M.forgetMode(w); return end
  if not M.isHybrid(w.workspace.id) or not manualTile(w) then return end
  local id = w.workspace.id
  hl.timer(function() retile(w, id) end, { type = "oneshot", timeout = 10 })
end)

-- An individual restore (including a click on the dock) leaves the batch.
hl.on("window.move_to_workspace", function(w, dest)
  if not w or not dest then return end
  if dest.name == hidden then remember(w); return end
  slots[w.stable_id], batch_order[w.stable_id] = nil, nil
  -- "overlay" is the legacy marker on windows parked before an upgrade.
  if not (o.has_tag(w, marker .. "member") or o.has_tag(w, marker .. "manual")
      or o.has_tag(w, marker .. "background") or o.has_tag(w, marker .. "overlay")) then return end
  local keepTile = M.isHybrid(dest.id) and manualTile(w)
    and o.has_tag(w, origin .. tostring(dest.id))
  local batchOwner = o.has_tag(w, marker .. "batch-owner")
  local repin = o.has_tag(w, marker .. "pinned")
  local mode = (batchOwner or M.isHybrid(dest.id)) and savedMode(w)
  clear_marks(w)
  if mode then
    tag(w, "+" .. marker .. mode)
    waitForFrame(w)
  end
  if repin or mode or keepTile then
    hl.timer(function()
      if not w.mapped or not w.workspace or w.workspace.special or w.workspace.id ~= dest.id then return end
      -- Undo only a float imposed by the workspace, never a manual float.
      if keepTile then retile(w, dest.id) end
      if mode then
        -- Win+D can restore a background owner under a focused dialog.
        -- Never displace a different owner selected since the move.
        if savedMode(w) == mode and not liveMode(w) and not w.workspace.fullscreen_window then
          local active = hl.get_active_window()
          if w.active or (batchOwner and active and active.floating and active.workspace and active.workspace.id == dest.id) then
            resumeMode(w, mode)
            if batchOwner and active and active.address ~= w.address and active.floating and active.mapped then focus(active) end
          end
        end
      elseif repin and not w.pinned then
        hl.dispatch(hl.dsp.window.pin({ window = w }))
      end
    end, { type = "oneshot", timeout = keepTile and 10 or 1 })
  end
end)

-- A gesture gets one identifier. Tags survive config reloads and are cleared
-- by the move handler, so a closed or manually re-parked window cannot rejoin.
local sceneSerial = 0
local function backgroundBatch(windows)
  sceneSerial = sceneSerial + 1
  local prefix = marker .. "scene-" .. os.time() .. "-" .. sceneSerial .. "-"
  local tags = {}
  -- Moving the focused window changes focus history. Snapshot it first.
  for _, w in ipairs(windows) do
    if w.floating and not w.pinned then
      tags[w.address] = prefix .. math.max(0, w.focus_history_id or 0)
    end
  end
  return tags
end

local function minimize(w, id, kind, opts)
  opts = opts or {}
  local mode = liveMode(w) or savedMode(w)
  clear_marks(w)
  for _, t in ipairs(w.tags or {}) do
    if t:sub(1, #origin) == origin and t ~= origin .. id then tag(w, "-" .. t) end
  end
  tag(w, "+" .. origin .. id)
  tag(w, "+" .. marker .. kind)
  if opts.focused then tag(w, "+" .. marker .. "focused") end
  if opts.batch and opts.batch[w.address] then tag(w, "+" .. opts.batch[w.address]) end
  local fullWidth, fullHeight, fullX, fullY
  -- Only one window can own fullscreen on the shared hidden workspace.
  if (w.fullscreen or 0) > 0 then
    if kind == "member" then tag(w, "+" .. marker .. "batch-owner") end
    if w.floating and hl.dsp.window.resize then
      fullWidth, fullHeight, fullX, fullY = w.size.x, w.size.y, w.at.x, w.at.y
    end
    hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset", window = w }))
  end
  if mode then tag(w, "+" .. marker .. mode) end
  if w.pinned then
    tag(w, "+" .. marker .. "pinned")
    hl.dispatch(hl.dsp.window.pin({ window = w }))
  end
  if w.floating then tag(w, "+" .. marker .. "parking") end
  if opts.nextFocus then focus(opts.nextFocus) end
  move(w, hidden)
  -- Keep the page laid out at full width while parked. A full-size Wayland
  -- surface can still contain a stale, half-width Chromium renderer frame.
  if fullWidth and w.workspace and w.workspace.name == hidden
      and (w.size.x ~= fullWidth or w.size.y ~= fullHeight) then
    tag(w, "+" .. marker .. "normal-" .. w.size.x .. "x" .. w.size.y)
    tag(w, "+" .. marker .. "pos-" .. math.floor(w.at.x) .. "x" .. math.floor(w.at.y))
    resize(w, fullWidth, fullHeight)
    position(w, fullX, fullY)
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
  if not M.isHybrid(id) then
    hl.exec_cmd("omarchy-hyprland-window-minimize " .. w.address)
    return
  end
  local next_focus
  if w.active and w.floating then
    for _, other in ipairs(candidates(id, false)) do
      if other.address ~= w.address and ((other.fullscreen or 0) > 0 or not next_focus) then
        next_focus = other
      end
    end
  end
  minimize(w, id, "manual", {nextFocus = next_focus})
  local current = hl.get_active_window()
  if not current or not current.workspace or current.workspace.name == hidden then
    hl.dispatch(hl.dsp.focus({ workspace = id }))
  end
end
local function tiled(w)
  return w.workspace.name ~= hidden and not w.floating
end
-- Only floats hidden together on this workspace belong to the same scene.
-- Use the app class, not the process (multiple processes can share an app).
local function scene(w)
  for _, t in ipairs(w.tags or {}) do
    local key, rank = t:match("^(kuraeow%-desktop%-scene%-%d+%-%d+)%-(%d+)$")
    if key then return key, tonumber(rank) end
  end
end

local function companions(w, id)
  if not uncover or not w.floating or w.workspace.name ~= hidden or not w.class or w.class == ""
      or not o.has_tag(w, origin .. id) then return {} end
  local key = scene(w)
  if not key then return {} end
  local peers, ranks, base = {}, {}, nil
  for _, other in ipairs(hl.get_windows()) do
    if other.address ~= w.address and other.class == w.class and other.mapped and not other.hidden
        and other.floating and not other.pinned and other.workspace and other.workspace.name == hidden
        and o.has_tag(other, origin .. id) then
      local group, rank = scene(other)
      if group == key then
        if savedMode(other) and not savedMode(w) and not base then
          base = other
        else
          ranks[other.address] = rank
          table.insert(peers, other)
        end
      end
    end
  end
  table.sort(peers, function(a, b) return ranks[a.address] > ranks[b.address] end)
  return peers, base
end

-- Restore a maximized base before its dialogs. Only the requested window
-- takes final focus. Never send a focus event to every background client.
local function restoreFloats(peers, id)
  for _, peer in ipairs(peers) do
    if peer.mapped and peer.workspace and peer.workspace.name == hidden then
      restore(peer, id)
      if peer.workspace and tostring(peer.workspace.id) == id then raise(peer) end
    end
  end
end

-- Make room for the target before changing focus. A displaced tile
-- keeps its slot in the mosaic and resumes its mode on the next activation.
local function prepareWorkspace(w, id, windows, needsMode, batch)
  local count = 0
  for _, other in ipairs(windows) do
    if tiled(other) then count = count + 1 end
  end
  local returning = w.workspace.name == hidden
  local rejoin = returning and not w.floating and placement(w, id)
  -- A dock click, notification and Alt+Tab must agree on whether the
  -- returning tile still belongs to this mosaic.
  local returningTile = returning and not w.floating and (rejoin or count < 2
    or o.has_tag(w, origin .. id))
  local mosaic = (tiled(w) and count >= 2) or (returningTile and count >= 1)
  local toTile = tiled(w) or returningTile
  if not toTile and not needsMode then return false end
  for _, other in ipairs(windows) do
    if not other.pinned and other.address ~= w.address and liveMode(other) then
      if other.floating or (needsMode and count == 1 and not toTile) then
        minimize(other, id, "background", {batch = batch, nextFocus = not returning and w or nil})
      elseif mosaic or needsMode then
        local mode = liveMode(other)
        hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "unset", window = other }))
        if not liveMode(other) then tag(other, "+" .. marker .. mode) end
      end
    end
  end
  return toTile
end

local function activate(w, id)
  if not M.isHybrid(id) then
    if w.workspace.name == hidden then move(w, id) end
    focus(w)
    return
  end
  local windows = candidates(id, false)
  local peers, base = companions(w, id)
  local restoringMode = savedMode(w)
  local batch = uncover and backgroundBatch(windows)
  local toTile = prepareWorkspace(w, id, windows, restoringMode or base, batch)
  if base then
    local mode = savedMode(base)
    restore(base, id)
    if base.workspace and tostring(base.workspace.id) == id then resumeMode(base, mode) end
  end
  if not restoringMode then restoreFloats(peers, id) end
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
    resumeMode(w, restoringMode)
  end
  -- A lone tile fills the work area without setting a fullscreen flag.
  if uncover and (tiled(w) or (w.fullscreen or 0) > 0) then uncover(w, id, windows, batch) end
  if restoringMode and #peers > 0 then
    restoreFloats(peers, id)
    focus(w)
  end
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
  if syncOwner then syncOwner(w) end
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
o.kuraeowDesktop = M
o.rebind("SUPER + M", "Minimize window to the dock", function()
  local w = hl.get_active_window()
  if w then hl.exec_cmd(M.minimizeCommand(w.address)) end
end)
-- Hyprland 0.57 raises a maximized floating window on pointer press even
-- though the renderer still paints allowed floating windows above it.
-- Repair hit testing after the native press without consuming it or changing
-- focus. Lowering the owner preserves the relative order of all overlays.
local function repairOrder(owner, ws)
  if not M.isHybrid(ws.id) or not owner.mapped or not owner.active or not owner.floating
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
-- A portal dialog can initially get focus and then lose both input and
-- permission to appear above the maximized window as mapping completes.
-- Repair that specific state once, after Hyprland finishes mapping it.
hl.on("window.open", function(w)
  if not w or w.class ~= "folio-chooser" or not w.workspace or not M.isHybrid(w.workspace.id) then return end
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
  if not ws or not ws.active or ws.special or not M.isHybrid(ws.id) then return end
  local plugin = hl.plugin and hl.plugin.kuraeow
  local popup
  if w.xwayland and plugin and plugin.popup_geometry then
    local x, y, width, height = plugin.popup_geometry(w.address)
    if x then popup = { x = x, y = y, width = width, height = height } end
  end
  local mode = owner and owner.address ~= w.address and liveMode(owner)
  if mode or popup then
    opening[w.address] = { owner = owner, id = ws.id, mode = mode, popup = popup }
  end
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
  if not ws or not ws.active or ws.id ~= prior.id or not w.mapped then return end
  -- XWayland override-redirect menus belong above their owner without
  -- taking keyboard focus. Undo the mode's cascade even on a normal tile.
  local popup = prior.popup
  if popup and w.floating and not w.hidden then
    if prior.mode == "maximized" and owner.mapped and not owner.hidden and owner.workspace
        and owner.workspace.id == prior.id and not ws.fullscreen_window then
      resumeMode(owner, prior.mode)
    end
    resize(w, popup.width, popup.height)
    hl.dispatch(hl.dsp.window.move({ window = w, x = popup.x, y = popup.y, relative = false }))
    hl.dispatch(hl.dsp.window.alter_zorder({ window = w, mode = "top" }))
    return
  end
  if not prior.mode or not owner.mapped or owner.hidden or not owner.workspace
      or owner.workspace.id ~= prior.id or liveMode(owner) then return end
  local active = hl.get_active_window()
  if not w.floating or liveMode(w) or ws.fullscreen_window then
    -- A new tile can inherit maximization from the previous owner before
    -- window.open. Leave the new app's requested state alone.
    tag(owner, "+" .. marker .. prior.mode)
    return
  end
  if prior.mode ~= "maximized" or not o.has_tag(owner, "omarchy-floating-workspace") then
    tag(owner, "+" .. marker .. prior.mode)
    return
  end
  resumeMode(owner, prior.mode)
  if active and active.address ~= owner.address and active.mapped and active.floating
      and active.workspace and active.workspace.id == prior.id and not active.hidden then
    focus(active)
  end
end

-- User bindings are loaded before Omarchy registers its workspace callbacks.
local watchingOpen = false
local function watchOpen()
  restoreTiles()
  if watchingOpen then return end
  watchingOpen = true
  hl.on("window.open", keepMaximized)
end
hl.on("config.reloaded", watchOpen)
hl.on("hyprland.start", watchOpen)
