uncover = function(w, id, windows)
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
-- Follow-mouse focus also fires on hover and during internal layout moves.
-- Act on a real left press only, after Hyprland resolves its destination.
pointerPress = function(titleOnly)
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
