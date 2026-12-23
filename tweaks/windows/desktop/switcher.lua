-- Window switching for the Omarchy dock. Keep the selection in Hyprland so
-- even a tap shorter than one shell frame activates the intended window.
local session
local serial = 0
local function emit(data)
  hl.dispatch(hl.dsp.event("kuraeow-switch:" .. data))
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
function M.finish(cancel)
  if not session then return end
  local s = session
  session = nil
  emit("close")
  if cancel or workspace() ~= s.id then return end
  for _, w in ipairs(candidates(s.id, true)) do
    if w.address == s.addresses[s.index] and w.stable_id == s.ids[s.index] then
      M.restore(w, s.id)
      return
    end
  end
end

-- A fast Alt release may miss the modifier binding. Check once after the
-- input event settles, coalescing releases and ignoring old selections.
local function checkRelease()
  local s = session
  if not s or s.checkPending then return end
  s.checkPending = true
  hl.timer(function()
    s.checkPending = false
    if session == s and not hl.is_key_down("Alt_L") and not hl.is_key_down("Alt_R") then
      M.finish(false)
    end
  end, { type = "oneshot", timeout = 1 })
end

hl.on("input.keyboard.key", function(_, _, state)
  if session and state == 0 then checkRelease() end
end)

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
    checkRelease()
  end
  local s = session
  s.index = (s.index - 1 + delta) % #s.addresses + 1
  emit(s.index .. ":" .. table.concat(s.addresses, ",") .. s.group .. ":" .. serial)
end
o.rebind("ALT + TAB", "Switch windows", function() M.step(1) end)
o.rebind("ALT + SHIFT + TAB", "Switch windows backwards", function() M.step(-1) end)
for _, key in ipairs({ "Alt_L", "Alt_R" }) do
  hl.bind(key, checkRelease,
    { release = true, ignore_mods = true, non_consuming = true, transparent = true })
end
for _, chord in ipairs({ "ALT + Escape", "ALT + SHIFT + Escape" }) do
  hl.bind(chord, function() M.finish(true) end, { non_consuming = true })
end
