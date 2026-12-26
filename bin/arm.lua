-- Runs inside Hyprland (hyprctl eval) while a Dragshot session is armed.
-- Claims the plain left button: a drag is reported to the shell as a
-- selection, a click is handed back through bin/clicker.py. Combinations with
-- a modifier, other buttons and scrolling are never touched.
--
-- dragshot_prepare() runs before the click helper connects and
-- dragshot_arm() after it, so the helper's own pointer can be told apart
-- and left out of the binds.

local NAMESPACE = "dragshot"
local THRESHOLD = 6

local function mice()
  local names = {}
  for _, device in ipairs(hl.get_devices()) do names[device.name] = true end
  return names
end

local function emit(message) hl.dispatch(hl.dsp.event("dragshot," .. message)) end

function dragshot_disarm()
  local session = dragshot
  dragshot = nil
  if not session then return end
  session.timer:set_enabled(false)
  for _, bind in ipairs(session.binds) do bind:unbind() end
  session.escape:unbind()
end

function dragshot_prepare() dragshot_mice = mice() end

function dragshot_arm()
  dragshot_disarm()
  local s = { binds = {}, down = false, dragging = false, x = 0, y = 0 }

  local ignored = {}
  for name in pairs(mice()) do
    if dragshot_mice and not dragshot_mice[name] then ignored[#ignored + 1] = name end
  end
  -- The bind would catch the helper's clicks and send them round forever.
  if #ignored == 0 then error("the click helper's pointer is missing") end

  local function position()
    local p = hl.get_cursor_pos()
    if not p then return s.x, s.y end
    return math.floor(p.x), math.floor(p.y)
  end

  local function track()
    if not s.down then return end
    local x, y = position()
    if not s.dragging and (math.abs(x - s.x) >= THRESHOLD or math.abs(y - s.y) >= THRESHOLD) then
      s.dragging = true
      s.escape:set_enabled(true)
      emit(("start,%d,%d"):format(s.x, s.y))
    end
    if s.dragging and (x ~= s.lastX or y ~= s.lastY) then
      s.lastX, s.lastY = x, y
      emit(("move,%d,%d"):format(x, y))
    end
  end

  local function finish()
    s.down, s.dragging, s.lastX, s.lastY = false, false, nil, nil
    s.timer:set_enabled(false)
    s.escape:set_enabled(false)
  end

  s.timer = hl.timer(track, { timeout = 12, type = "repeat" })
  s.timer:set_enabled(false)

  s.escape = hl.bind("Escape", function() finish(); emit("cancel") end, { description = "Dragshot: cancel selection" })
  s.escape:set_enabled(false)

  local device = { inclusive = false, list = ignored }

  s.binds[1] = hl.bind("mouse:272", function()
    -- Should the shell be gone, give the mouse back instead of holding it.
    if #hl.get_layers({ namespace = NAMESPACE }) == 0 then dragshot_disarm() return end
    s.x, s.y = position()
    s.down, s.dragging = true, false
    s.timer:set_enabled(true)
  end, { description = "Dragshot: drag to take a screenshot", device = device })

  s.binds[2] = hl.bind("mouse:272", function()
    if not s.down then return end
    track()
    local dragged = s.dragging
    finish()
    emit(dragged and "end" or "click")
  end, { release = true, ignore_mods = true, non_consuming = true, device = device })

  -- Paused while the card is open, so the card gets a normal mouse.
  function s.pause(paused)
    if paused and s.dragging then emit("cancel") end
    finish()
    for _, bind in ipairs(s.binds) do bind:set_enabled(not paused) end
  end

  dragshot = s
end
