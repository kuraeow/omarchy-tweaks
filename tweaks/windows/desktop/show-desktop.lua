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
    minimize(w, id, "member", {focused = i == 1})
  end
  if #windows > 0 then hl.dispatch(hl.dsp.focus({ workspace = id })) end
end
o.rebind("SUPER + D", "Show desktop / restore windows", M.desktop)
