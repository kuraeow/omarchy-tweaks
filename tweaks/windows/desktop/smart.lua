uncover = function(w, id, windows, batch)
  batch = batch or backgroundBatch(windows)
  local tile = bounds(w)
  for _, other in ipairs(windows) do
    if other.address ~= w.address and other.floating and not other.pinned and other.mapped and not other.hidden
        and other.class ~= "folio-chooser"
        and ((w.fullscreen or 0) == 0 or other.allowed_over_fullscreen)
        and other.workspace and tostring(other.workspace.id) == id then
      local box = bounds(other)
      if box.x < tile.r and box.r > tile.x and box.y < tile.b and box.b > tile.y then
        minimize(other, id, "background", {batch = batch})
      end
    end
  end
end
-- Follow-mouse focus also fires on hover and during internal layout moves.
-- Act on a real left press only, after Hyprland resolves its destination.
pointerPress = function(titleOnly)
  local monitor = hl.get_monitor_at_cursor()
  local ws = monitor and monitor.active_workspace
  if not ws or not M.isHybrid(ws.id) then return end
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
    -- A click inside an overlay can briefly focus the window below it.
    -- Test the click against visible floats before moving any of them.
    for _, other in ipairs(windows) do
      if other.address ~= w.address and other.floating and other.mapped and not other.hidden
          and (not owner or other.allowed_over_fullscreen) then
        local area = bounds(other)
        if p.x >= area.x and p.x < area.r and p.y >= area.y and p.y < area.b then return end
      end
    end
    uncover(w, id, windows)
  end, { type = "oneshot", timeout = 1 })
end

-- A direct focus request can bypass activate(). While a maximized float
-- covers the current workspace, ask Hyprland to exit maximization instead
-- of handing it to the tile (which makes Omarchy rearrange the split).
local guarded, released
syncOwner = function(active, changed)
  local ws = hl.get_active_workspace()
  local owner = ws and M.isHybrid(ws.id) and ws.fullscreen_window or nil
  if guarded and guarded ~= owner then
    if hl.get_config("misc:on_focus_under_fullscreen") == 2 then
      hl.config({misc = {on_focus_under_fullscreen = 1}})
    end
    -- A floating overlay can hold focus when a tile displaces the owner.
    if changed == guarded and not liveMode(guarded) then
      local old = guarded
      released = old
      -- Only a focus event in the same dispatch counts. Clicking the
      -- unmaximize button alone must leave the normal window visible.
      hl.timer(function() if released == old then released = nil end end, {type="oneshot", timeout=1})
    end
    guarded = nil
  end
  if owner and owner.floating and owner.fullscreen == 1 and not owner.pinned
      and hl.get_config("misc:on_focus_under_fullscreen") == 1 then
    guarded = owner
    hl.config({misc = {on_focus_under_fullscreen = 2}})
  end
  if not active or not released then return end
  local old = released
  released = nil
  if active.floating or not active.workspace or active.workspace.special or not old.workspace
      or old.workspace.id ~= active.workspace.id or active == old then return end
  local id = active.workspace.id
  hl.timer(function()
    if not M.isHybrid(id) or not old.mapped or not old.workspace or old.workspace.id ~= id or old.pinned
        or not old.floating or liveMode(old) or not active.mapped or not active.active
        or not active.workspace or active.workspace.id ~= id or active.floating
        or active.workspace.fullscreen_window then return end
    tag(old, "+" .. marker .. "maximized")
    minimize(old, tostring(id), "background")
  end, {type="oneshot", timeout=1})
end
hl.on("config.reloaded", function() syncOwner() end)
