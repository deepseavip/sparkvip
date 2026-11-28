--[[
  spark.lua - DEGRADE / Roblox visual + camera aim assistant
  Executor: Solara (Luau)  |  Target: DEGRADE [BETA], place 129437813830973
  UI: vector-external layout remake (dark navy, sidebar, cards)
  Build: cbae

  Public AC notes (Nov 2026): DEGRADE is early-beta survival. The only publicly
  reported detection vector in circulating scripts is movement (infinite jump).
  No public signature exists for Drawing-based ESP. That is why this build:
    * keeps ESP in Drawing (executor renderer, not the DataModel);
    * keeps the GUI in gethui(), never PlayerGui;
    * parents chams outside the character, randomizes instance names, and offers
      a material mode that creates no new instances;
    * never touches remotes or movement, and only lerps Camera.CFrame;
    * humanizes aim (FOV, smoothing, reaction delay, jitter, part variation).
  Highlight instances still live in the DataModel; a client-side scan can
  find them. That is the honest limit of visual chams in Roblox.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
  return warn("[spark] LocalPlayer not ready; re-execute.")
end

local type_of = typeof or type
local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function bind_is_mouse(bind)
  if not bind then return false end
  local ok, enum_name = pcall(function()
    return tostring(bind.EnumType)
  end)
  return ok and enum_name == "Enum.UserInputType"
end

local function bind_name(bind)
  if not bind then return "None" end
  return bind.Name or tostring(bind)
end

local function bind_matches(input, bind)
  if not bind then return false end
  if bind_is_mouse(bind) then
    return input.UserInputType == bind
  end
  return input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == bind
end

local function bind_down(bind)
  if not bind then return false end
  local ok, down = pcall(function()
    if bind_is_mouse(bind) then
      if UserInputService.IsMouseButtonPressed then
        return UserInputService:IsMouseButtonPressed(bind)
      end
      for _, btn in ipairs(UserInputService:GetMouseButtonsPressed()) do
        if btn == bind then return true end
      end
      return false
    end
    return UserInputService:IsKeyDown(bind)
  end)
  return ok and down and true or false
end

-- live down-state tracked from InputBegan/InputEnded. polling the executor's
-- IsMouseButtonPressed is unreliable on several executors (and the game can
-- swallow the press), so binds are tracked by signal instead and only fall
-- back to polling. gameProcessed is deliberately ignored: InputBegan fires
-- for every input regardless, which is exactly what a mouse bind needs.
local bind_state = {}

local function track_bind(input, down)
  local t = input and input.UserInputType
  if not t then return end
  if t == Enum.UserInputType.Keyboard then
    local k = input.KeyCode
    if k and k ~= Enum.KeyCode.Unknown then bind_state[k] = down end
  elseif t == Enum.UserInputType.MouseButton1
    or t == Enum.UserInputType.MouseButton2
    or t == Enum.UserInputType.MouseButton3 then
    bind_state[t] = down
  end
end

local function clear_bind_state()
  for k in pairs(bind_state) do bind_state[k] = nil end
end

local function bind_live(bind)
  if not bind then return false end
  if bind_state[bind] then return true end
  return bind_down(bind)
end

local function text_focused()
  local ok, box = pcall(function()
    if UserInputService.GetFocusedTextBox then
      return UserInputService:GetFocusedTextBox()
    end
    return nil
  end)
  return ok and box ~= nil
end

local function random_string(n)
  local pool = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  local out = {}
  for i = 1, n do
    local idx = math.random(1, #pool)
    out[i] = pool:sub(idx, idx)
  end
  return table.concat(out)
end

math.randomseed((os.time() + math.floor(os.clock() * 1000)) % 2147483647)

local Theme = {
  bg = Color3.fromRGB(9, 11, 16),
  sidebar = Color3.fromRGB(12, 15, 21),
  panel = Color3.fromRGB(15, 18, 25),
  panel2 = Color3.fromRGB(17, 20, 28),
  card = Color3.fromRGB(17, 20, 29),
  track = Color3.fromRGB(31, 36, 47),
  stroke = Color3.fromRGB(26, 31, 42),
  card_stroke = Color3.fromRGB(27, 32, 44),
  text = Color3.fromRGB(237, 241, 247),
  subtext = Color3.fromRGB(124, 135, 152),
  dim = Color3.fromRGB(96, 104, 120),
  accent = Color3.fromRGB(56, 189, 248),
  accent2 = Color3.fromRGB(74, 210, 255),
  on = Color3.fromRGB(216, 226, 238),
  off = Color3.fromRGB(38, 44, 56),
  good = Color3.fromRGB(61, 220, 151),
  danger = Color3.fromRGB(255, 90, 106),
  chip = Color3.fromRGB(24, 29, 39),
  brand = Color3.fromRGB(48, 116, 214),
  brand2 = Color3.fromRGB(94, 158, 236),
  online = Color3.fromRGB(56, 189, 248),
  avatar = Color3.fromRGB(28, 35, 48),
  bg_art = Color3.fromRGB(13, 16, 23),
  nav_active = Color3.fromRGB(20, 25, 35),
}
local Palette = {
  { name = "Cyan", color = Color3.fromRGB(41, 184, 255) },
  { name = "Sky", color = Color3.fromRGB(74, 210, 255) },
  { name = "Green", color = Color3.fromRGB(61, 220, 151) },
  { name = "Red", color = Color3.fromRGB(255, 90, 106) },
  { name = "Orange", color = Color3.fromRGB(255, 160, 70) },
  { name = "Yellow", color = Color3.fromRGB(255, 220, 90) },
  { name = "Pink", color = Color3.fromRGB(255, 120, 200) },
  { name = "White", color = Color3.fromRGB(240, 240, 245) },
  { name = "Gray", color = Color3.fromRGB(122, 131, 148) },
  { name = "Black", color = Color3.fromRGB(18, 18, 22) },
  { name = "Blue", color = Color3.fromRGB(80, 120, 255) },
  { name = "Teal", color = Color3.fromRGB(60, 220, 200) },
}

local function default_config()
  return {
    aimbot = {
      enabled = false,
      key = Enum.KeyCode.Q,
      key_mode = "Hold",
      fov = 140,
      show_fov = true,
      fov_color = Color3.fromRGB(132, 92, 255),
      smoothness = 35,
      max_distance = 600,
      target_part = "Head",
      visible_only = true,
      team_check = false,
      prediction = 0.25,
      humanize = true,
      reaction_ms = 120,
      switch_delay_ms = 250,
      jitter = 2,
    },
    esp = {
      enabled = false,
      box = true,
      name = true,
      equip = true,
      health = true,
      hp = true,
      distance = true,
      tracer = false,
      tracer_origin = "Bottom",
      skeleton = false,
      head_dot = true,
      team_check = false,
      visible_only = false,
      max_distance = 800,
      update_rate = 30,
      box_color = Color3.fromRGB(132, 92, 255),
      name_color = Color3.fromRGB(236, 236, 244),
      health_color = Color3.fromRGB(90, 220, 140),
      tracer_color = Color3.fromRGB(132, 92, 255),
      skeleton_color = Color3.fromRGB(88, 202, 255),
      thickness = 1,
      text_size = 13,
    },
    chams = {
      enabled = false,
      mode = "Highlight",
      parent = "Camera",
      team_check = false,
      max_distance = 800,
      update_rate = 10,
      fill_color = Color3.fromRGB(132, 92, 255),
      outline_color = Color3.fromRGB(88, 202, 255),
      hidden_fill_color = Color3.fromRGB(255, 92, 104),
      hidden_outline_color = Color3.fromRGB(255, 92, 104),
      fill_transparency = 0.35,
      outline_transparency = 0,
      visible_check = true,
      depth_mode = "Always",
    },
    freecam = {
      enabled = false,
      key = Enum.KeyCode.F,
      speed = 80,
      sensitivity = 0.25,
    },
    zoom = {
      enabled = false,
      key = Enum.KeyCode.Z,
      fov = 35,
      smoothness = 30,
    },
    recoil = {
      enabled = false,
      strength = 100,
      window = 250,
    },
    misc = {
      full_bright = false,
    },
    ui = {
      key = Enum.KeyCode.RightShift,
      auto_save = true,
    },
  }
end

local Config = default_config()
local dirty = false
local unloaded = false
local function mark_dirty()
  dirty = true
end

local connections = {}
local function connect(signal, fn)
  if not signal then return nil end
  local ok, conn = pcall(function()
    return signal:Connect(fn)
  end)
  if ok and conn then
    connections[#connections + 1] = conn
    return conn
  end
  return nil
end

local function disconnect_all()
  for _, conn in ipairs(connections) do
    pcall(function()
      conn:Disconnect()
    end)
  end
  connections = {}
end

local genv = getgenv and getgenv() or _G
if genv.spark and genv.spark.unload then
  pcall(genv.spark.unload)
end

local function make(class, props, parent)
  local inst = Instance.new(class)
  if props then
    for k, v in pairs(props) do
      inst[k] = v
    end
  end
  if parent then
    inst.Parent = parent
  end
  return inst
end

local function corner(inst, radius)
  local c = Instance.new("UICorner")
  c.CornerRadius = UDim.new(0, radius or 6)
  c.Parent = inst
  return c
end

local function stroke(inst, color, thickness, transparency)
  local s = Instance.new("UIStroke")
  s.Color = color or Theme.stroke
  s.Thickness = thickness or 1
  s.Transparency = transparency or 0.45
  s.Parent = inst
  return s
end

local function get_hui()
  local ok, hui = pcall(function()
    if gethui then return gethui() end
    return nil
  end)
  if ok and hui then return hui end
  local ok2, cg = pcall(function()
    return game:GetService("CoreGui")
  end)
  if ok2 and cg then return cg end
  local ok3, pg = pcall(function()
    return LocalPlayer:WaitForChild("PlayerGui")
  end)
  if ok3 and pg then return pg end
  return nil
end

local function get_camera()
  return workspace.CurrentCamera
end

-- what a player is holding: tools equip into the character, not the backpack
local function equipped_name(char)
  if not char then return "-" end
  local tool = nil
  pcall(function()
    if char.FindFirstChildOfClass then
      tool = char:FindFirstChildOfClass("Tool")
    end
  end)
  if not tool then
    pcall(function()
      if char.FindFirstChildWhichIsA then
        tool = char:FindFirstChildWhichIsA("Tool")
      end
    end)
  end
  if not tool or not tool.Name or tool.Name == "" then return "-" end
  return tool.Name
end

local function get_character(player)
  local char = player.Character
  if not char or not char.Parent then return nil end
  local hum = char:FindFirstChildOfClass("Humanoid")
  if not hum or hum.Health <= 0 then return nil end
  local root = char:FindFirstChild("HumanoidRootPart")
    or char:FindFirstChild("UpperTorso")
    or char:FindFirstChild("Torso")
  if not root then return nil end
  return char, hum, root
end

local function passes_team(player, check)
  if not check then return true end
  local my_team = LocalPlayer.Team
  if not my_team then return true end
  return player.Team ~= my_team
end

local ray_params = RaycastParams.new()
ray_params.FilterType = Enum.RaycastFilterType.Exclude
ray_params.IgnoreWater = true

local function set_ray_filter()
  local char = LocalPlayer.Character
  ray_params.FilterDescendantsInstances = char and { char } or {}
end

local function is_visible(part)
  local cam = get_camera()
  if not cam or not part or not part.Parent then return false end
  set_ray_filter()
  local origin = cam.CFrame.Position
  local dir = part.Position - origin
  if dir.Magnitude < 0.1 then return true end
  local ok, result = pcall(function()
    return workspace:Raycast(origin, dir, ray_params)
  end)
  if not ok then return true end
  if not result then return true end
  return result.Instance:IsDescendantOf(part.Parent)
end

local function project(cam, pos)
  if not cam then return nil end
  local sp, on_screen = cam:WorldToViewportPoint(pos)
  if sp.Z <= 0 then return nil end
  return Vector2.new(sp.X, sp.Y), on_screen
end

local AIM_CANDIDATES = { "Head", "UpperTorso", "Torso", "HumanoidRootPart" }

local aim_state = {
  target = nil,
  part = nil,
  since = 0,
  random_target = nil,
  random_part = nil,
}

local esp_cache = {}
local cham_cache = {}
local hooked_tools = setmetatable({}, { __mode = "k" })







local fps_smooth = 60
local fov_circle = nil


local gui = nil
local main = nil


local tab_list = {}
local tab_buttons = {}

local refreshers = {}



local keybind_capture = nil
local input_suppress_until = 0
local aim_held = false
local aim_toggle = false
local gui_open = true















-- module state grouped: the top-level local budget is capped, and this keeps
-- freecam and zoom state in one place each.
-- more grouped module state: recoil, popup, full-bright and mouse deltas
local RECOIL = { ["until"] = 0, prev_pitch = nil, prev_yaw = nil, debt = 0 }
local MOUSE_ACC = { dx = 0, dy = 0 }
local POPUP = { frame = nil, overlay = nil, cleanup = nil }
local BRIGHT = { applied = false, backup = nil }
-- grouped timers/counters so the top-level local budget stays under Luau's cap
local RATE = { esp = 0, chams = 0, targets = 0, dirty = 0, status = 0 }
local STATUS = { text = nil, ["until"] = 0 }
-- more grouped state: keeps the top-level local count under Luau's 200 cap
local RATE_NAMES = { last_shot = -10, render_name = random_string(18) }
local TAB_STATE = { active = "Aimbot" }
local THEME_LIVE = { accent2 = Theme.accent2 }
local STATUS_UI = { left = nil, right = nil }
local FC = {
  active = false, pos = Vector3.new(0, 0, 0), yaw = 0, pitch = 0,
  saved_type = nil, saved_mouse = nil, saved_icon = nil, saved_speed = nil,
  saved_jump_power = nil, saved_jump_height = nil,
}
local ZM = {
  active = false, restoring = false, base_fov = nil,
  restore_start = 0, prev_key = false, last_set = nil,
}







local save_config
local load_config
local reset_config
local refresh_all
local clear_chams
local toggle_gui
local close_popup
local start_freecam
local stop_freecam
local toggle_freecam
local update_recoil
local update_zoom
local function ui_text(parent, text, size, color, font, pos, sz, xalign)
  local label = make("TextLabel", {
    BackgroundTransparency = 1,
    Text = text,
    TextSize = size or 13,
    TextColor3 = color or Theme.text,
    Font = font or Enum.Font.Gotham,
    TextXAlignment = xalign or Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Center,
    Position = pos,
    Size = sz,
  }, parent)
  return label
end

local TweenService = game:GetService("TweenService")

-- motion constants (Vector/Toasty style: short, quad, reused)
local TWEEN_HOVER = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_PRESS = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_SLOW = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function safe_tween(inst, tween, props)
  if not inst then return end
  pcall(function()
    TweenService:Create(inst, tween, props):Play()
  end)
end

-- hover/press feedback on any button-like instance
local function hover_fx(btn, base_bg, hover_bg, base_fg, hover_fg)
  if not btn then return end
  btn.MouseEnter:Connect(function()
    safe_tween(btn, TWEEN_HOVER, { BackgroundColor3 = hover_bg or base_bg })
    if hover_fg then
      safe_tween(btn, TWEEN_HOVER, { TextColor3 = hover_fg })
    end
  end)
  btn.MouseLeave:Connect(function()
    safe_tween(btn, TWEEN_HOVER, { BackgroundColor3 = base_bg })
    if base_fg then
      safe_tween(btn, TWEEN_HOVER, { TextColor3 = base_fg })
    end
  end)
end

-- row highlight: the row stays invisible until hovered, then tints in
local function row_hover(row)
  if not row then return end
  pcall(function()
    row.BackgroundTransparency = 1
    row.BackgroundColor3 = Theme.panel2
  end)
  row.MouseEnter:Connect(function()
    safe_tween(row, TWEEN_HOVER, { BackgroundTransparency = 0.9 })
  end)
  row.MouseLeave:Connect(function()
    safe_tween(row, TWEEN_HOVER, { BackgroundTransparency = 1 })
  end)
end

local function ui_button(parent, text, pos, sz, bg, fg, radius)
  local btn = make("TextButton", {
    BackgroundColor3 = bg or Theme.panel2,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = text,
    TextSize = 12,
    Font = Enum.Font.GothamMedium,
    TextColor3 = fg or Theme.text,
    Position = pos,
    Size = sz,
  }, parent)
  corner(btn, radius or 5)
  stroke(btn, Theme.stroke, 1, 0.45)
  hover_fx(btn, bg or Theme.panel2, Theme.track, fg or Theme.text, nil)
  return btn
end

-- pure-Lua base64 decoder: no dependency on an executor global
local function b64decode(data)
  local digits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local lookup = {}
  for i = 1, #digits do lookup[digits:byte(i)] = i - 1 end
  local out = {}
  local buffer = 0
  local nbits = 0
  for i = 1, #data do
    local value = lookup[data:byte(i)]
    if value then
      buffer = buffer * 64 + value
      nbits = nbits + 6
      if nbits >= 8 then
        nbits = nbits - 8
        out[#out + 1] = string.char(math.floor(buffer / 2 ^ nbits) % 256)
        buffer = buffer % 2 ^ nbits
      end
    end
  end
  return table.concat(out)
end

-- pure-Lua base64 decoder: no dependency on an executor global
local function b64decode(data)
  local digits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local lookup = {}
  for i = 1, #digits do lookup[digits:byte(i)] = i - 1 end
  local out = {}
  local buffer = 0
  local nbits = 0
  for i = 1, #data do
    local value = lookup[data:byte(i)]
    if value then
      buffer = buffer * 64 + value
      nbits = nbits + 6
      if nbits >= 8 then
        nbits = nbits - 8
        out[#out + 1] = string.char(math.floor(buffer / 2 ^ nbits) % 256)
        buffer = buffer % 2 ^ nbits
      end
    end
  end
  return table.concat(out)
end

-- ---- embedded image assets -------------------------------------------
-- real PNGs, not procedural frames. written to spark/assets on first run
-- and bound with getcustomasset; every icon falls back to the drawn
-- primitives if the executor has no writefile/getcustomasset support.
local ASSET_DIR = "spark/assets"
local ASSET_B64 = {
  Aimbot = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAVMSURBVHhe7Zwt0B01FIYrkZWVyEpkZSUSifwkEllZhwRXiWGmCGbAIZHISiSyEok7Yd723c7e99tk/5I9yeU8M1fd7G425+T8JdknT4Lg" ..
    "KCml5ymllymlL/S/oDFm9m2aYWbfa5ugEdT8R5jZl9o2aIBq/4zX2jZoAAZaR56EAK4gBOBMCMCZEIAzIQBnQgDOhACcCQE4EwJwJgTgTAjAmR" ..
    "CAMyEAZ0IAzoQALiSl9Cyl9GBmv5rZOx3xJczsbzP7g+sGn+s9gxUwaGb2DQZRB/cIFBxmzXN9VjAD2m5mP+oA1oRCjUX8OSmlp1hUN7N/dcBa" ..
    "AZMW5unj4L8ys390gK4Cgk8pfab9unvw0tTCQ8Cu09FOvz+1zVZ47TPt491CJ7spogGMaqCpL/VeS3Dbymsz+0vvlQPP+F/4BjN7sdXkmNmbs4" ..
    "MCYVMYq8+kD/pK73E3QIO3ONoWDnKno3/Q64eHZqeohbTrL/TamjDUfavPnkMhbTJ3Q0CHW7THHJTLohEketqHOVSWqrPQjQ3RjksNhyYxOyup" ..
    "NE/1uqFAnK8vNsfMvtZrrgROfkUIb/WaYaC9LTm9V3qNB4h8tGPCqUjMDcbui/SmWaWZikRN23cPo55F7WcSdpnD3cpKdDRWfrDieLuc0swV3m" ..
    "tnAZRG23dL7gQL6M30KIXDH2CMWZCzpzRJXRe9mLPkZkHXyvOJXGVylIN0CI2174Dhane+6wYWv3IMsSTIWbCYG3R/EDCX4iOr1LY9k4uIsGSq" ..
    "bbuisJBevdzQ8qB2yQxp264oOLBqVU5uU7kxEXTw1TJrmqHFPKbrQEJ7OqHtjmJmv+u95zAAqOIoc8FEixn3AU7pB+6h2f0zsx+0pwDLffqsI+" ..
    "T8i2Jm3+m1R8gJ28x+0nff8cP4PhbgSgJyilq1lIJJWOK0mWi5R+kmJC9lrjVAWeLmzQ4ArdH7rnA6a6XGNuNTSLt1ah+lRuh2oI+no64Dz9zL" ..
    "xz4ylGtGjRT+QB9PL6y3ngE3fcw5nBogN7h5swMgstH7rnA66+a2mCYsRmuccuq1N/8uiII2DQiUSa89QiEb/lnffc+PAU+VUPmGnJYietG2Ry" ..
    "hVKieYoJ2OgEAuq6+ZVFZHM9QZVQaFiyaL4SHNaJXngMK79LtdJbfnE+ZN256Buxk+mExM6dpamXP6zEXqm49aIAvVToMajvhKCu9Rxb80A5qo" ..
    "nZ4xzCYn7pZe4nR425xc52EqtG2PrChRNR/TjFy4yAimX/tJcjs6hjGjOQcGep8FqM9onydqBxJNKURDXc+CQr+739FxQ2m/Za+7I3LLkKD3mb" ..
    "tIYUUJnC4X1wS1o1zi1fuszVKq4XNKP14ZcoDZ9WLkBobU/olcRAH40q5pPetLizUfwEMa42n/xAbtel+7jLAV9q00+DBJp8va7pTsK4A5uvqk" ..
    "DPuUVQzQ/S64PZTi64mrPhsAYZcUAgxt93Ns2XnBU/FNZgMP5WVNzgQyeb32bshVGRUmRFXO6rJ0nQ0G5tTYQNA9NAGb9vhwRqC2tEsYDIH3fi" ..
    "/i/sxODmplcXlRYcSEL6NgrXZaY0XGPa21vuH/Reeq0B90lRheAo+xlrLl5nCGdJEQugHt22MqagCtb7Y7YVT4ob5dZmkv9D0wWcOszl0KSwPV" ..
    "vpg4wS+xQOPHKSl7Ay2dvhmqA7oFOuT4dmgtuNKGZOoXHWxgZr9NbcK2N4Q2fInTO6KDDYQAnAkBOBMCcCYE4EwIwJkQgDMhAGdCAM6EAJwJAT" ..
    "gTAnAmBOBMCMCZ3FcZQwAXUTiB0/8BuntBv22x+O2FoC3zg9qjDv5/Lg1q7cF3UI4AAAAASUVORK5CYII=",
  Visuals = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAATnSURBVHhe7ZshjNVAEIaRSBxIJBJ5EoEgqJNIJBJFTh4JyUkk8hxIJALBOSQSSUJITiCQJJDOkp/8JWXSbmfb7rR9N1/y3NttOzM7OzM7" ..
    "e+1aEARBEARBEARBEARBEARBEARBEARBEARBS0rpRkrpXs/vlv5vMAMRORKRJyJyLiKfUwH4P8c9hXL03EEPsGAITEQ+aIEugYh8TCmdppRu62" ..
    "dfaUTkkYi81QKriYh8wuq6sm6L1v5SRH5o4XhD5d/V73iQcAM9FZGfWhBrgz3jYN1TR/CzLZ7u40PPDz5+NgeniJTS4ymCxxgReceNE2HmdT33" ..
    "EHApUyMowBV6oufdFfTzEKAZEbkUkVdLh454Fwi0VBlcVXf0fJun1OppqQ/0PDVgfoHnmfahXa0G+PoSq1/T33YiMasisBpWeVcTWKoi8kW/eB" ..
    "9rCl5Togi6yCM9x+rAZ1tczpZ9KhUBw8gCRSF51ONXg/4+az178qPMzC3GdKbHuoOX0C+m2bLVD2GN4JhFm8PjRTEu1/WtZAbG1Q1F+SphTPh8" ..
    "6cd63B5h2Hqpv7GLqxIMwof/XDSRWhtEbCiB6G/t4qIEg/ARhu7K31thjpMtm1dVgkH4sJAbelwtUO9hjci1lGyQw/JKYEFsEC/hM9nrtUJ8uF" ..
    "eSZFDCGz1mMimlY/2ALo7CH41IAEPjZS2whzElLJL30OIGkxIv4fP40AwqqnqOGgytxpZZBUZuOoO1HS/h0whGLb+H6pEYVlouYaPxTgtKmqa5" ..
    "0BO2cGKXYtrULgkYj56rBlTC4Glc0zTfig01pZQTPqyxunUBfJx+fiEuRsI8YTBZa5rmqx4ziIg81BN0Qe+OHlMLRDX6+YUc6zlrwYrwoKsUke" ..
    "d6TC88EuylaZr3+v81Kd18ezjVc9ZERF7oF+hwof/fi4g80yNbWAt3ibUBogj9DoW41aNYQc0FLa/1mEFGQk88xKWjjO0sc3DJkrkRDwYLIvJL" ..
    "RG7qcYNQm9/1RC3c9asnOyBnVTmwWvVctcCRpn5+i4j8Tind12NGYRk2t6mc6zE1mOGG5meiBsb2qVnHl/ChesIujkoYS/v/AytUz1EDg3zmH0" ..
    "jllhfwUEJJu4tX+4hB+O/0mMnkNhjgoQSQa/jyPPgfc4vswCvLfnPQAsdOhFyUAJj04PYLGn5db8FA+CN7Y50yjVUJXtHRGrDhd0z49UJfoxLg" ..
    "rpZbfhvBsBfWFX6LUQnwgcsvwxUwngX7CL/FqAT097uVLWpg7IbwFX6LUQlukcnS5CKuFpag/YXfwhpIdnmCPbUnFrQlwvhcamKjjG1QYA+rwW" ..
    "L1AF0Pm4v2xkK0FlqO20GJBeYV2WSzg+sZQxH8kMGjuS5bUESJ4HkWMr2w5gU3Z3PxbA1F4HlWwYM97WH/YMpuWg2AYWu1y3psbzkrfKfN71tZ" ..
    "SldDC+9iQRmotU8K83g1FZYOoWfD5T52afVDUBDFQmih/8VteDQMoE8Vv5NuUY6FOVy2w/8mnaIBKt+t88OVuYqoSSv4zYWXNWC8PdlKl4RxP1" ..
    "bQ4Qtew43afGt9SRgF4VTr4Cq3xbD9BKtisMdyCeD+6Ga2UULYIoyccOSHTRUb6mhpoI9246Z7wR2HgyiPrwLCQUY8fxWT+UHQuLZ0GOFjEARB" ..
    "EARBEARBEARBEARBEARBEARBsFv+AHuLn319je8TAAAAAElFTkSuQmCC",
  Miscellaneous = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAIISURBVHhe7dqhTgNBFEbhSiQSiUQikUgeAYlEIisrSJA8ApJH4BGQSCQSiUSQ/JdMMgmbm3a3O53pXOB8yThY4KZsZ7ZnsQAAAAAAAAAA" ..
    "AABqMrNjMzsfrBP/NWhA0oWkF1tD0quZXfnvQQVmdijpwQ99HUlPZnbkr4FCaZiS3vygx0j64LZUiaRHP+BtSHr218JMki79YGda+muGkf5F05" ..
    "uWma2irnwrKSbp019zYqV5nPpZVSfpxv+y+CHp3s+smvzKx4S05fWzq0LStf9hWGvlZ1dFPjliWrtDXT6sYIO0hTWzAz+3qvKtyO8CQq28iykm" ..
    "6UvSrb/u2MoblLbD/y3yUIqlxxf+mpghvRI3PXybIuk9PUPy18RM6WBUcitqto38jySd5cfNk9Irn+E3kG9Hd37gQ/mRNbed1tJZJu9W0pv0Mp" ..
    "9t2LkAQAdUCp1QKXRCpdARlUJnVAod/elKYd9KqogOlcK+F1VEBFQRATR7okoVsTWqiM7aHSKpIsaFrSJKPhocKqkU9r1CVxH5lyxGpbAjKoUA" ..
    "qBQCoFIIgEohECoFAMCuqCs6oa7ohLqiI+qKzqgrOqKuKKwiaq3AdQVVRARUEQE0e4JLFbE1qojO2h3+qCLGha0iaq2SjzSHWtYVoauIWvIfW4" ..
    "y6YkfUFQFQVwRAXREAdUUg1BUAAAAAAAAAACCqb9EvK9vzh5s3AAAAAElFTkSuQmCC",
  Scripts = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAR8SURBVHhe7ZwviBVRFMY3GjcabW40bhQsi2kxbTSKySQbDYIGZW0WQQVxbRZBmzYRg2DZuNEgYlNcme/KgTMwfs7/e9+8c9bzg1feO/fO" ..
    "982d++fN/bOxEQRBEARBEARBEARBEARBEARBk5TSuZTSxRGfc5w2GEFK6azewFsADgG8BfApZSDpNZ9DyTcKqEFKaRPAHoDHAL7zzVslcj0t5G" ..
    "v/XYHoTX/NN2WdADjSwthkvacCfdrvAPjC5i0B4KfUyFNVK+TJsn7jGSkI7TPOsB83iHgAL9ncXAAca4c6+OG0c9FBgM9mSUcek9C2WApNRkI7" ..
    "MmrhfKdQD121Fj4E8J6vOYTLQgBwg420IU2TjoL2ljIpNTOltKsFcsya2gBwwPmYpqqqb2yiiYyC5KZzunUAYFsfAmn3WwHwe6kHJBsAl9lAjV" ..
    "bnrGZlVaSUtvqGxwDucxqTAHjK4gUAXz2MKgB8Zu3KO441CYBHrFwA8IZjLZJSesLaBQCvONYkOn7+BwC3OdYiXfpTSnc51iQ9Bm5xrEW863dv" ..
    "wLt+9wa863dvwLt+9wa863dvwLt+9wa863dvwLt+9wa8659tQF5h64SKTAme5d+noFOgB5rfnSlvMufqN8McA3KzmoE6T7DNcWPQt5pHlN8nju" ..
    "tijn5TzDHQNjGiE+TXOLYPnWjpWuIyqhbM0W+KOQa02WlFZq7GvMbuuW7UAKXTgLT5PU+u3ECZy23tF7S975z813wvcLou5ug3xVwDMoHetxSx" ..
    "rV9oa++b6G9bzTRDzNVvhhwDupSlczVFs18YaO8lVmrFqHa/SY5+E5QwMLSqAsBH/o4YfS2mhP61UsqArufpfMLb0PhdzmsKpfSvjZIGhvqFJn" ..
    "Pa+zZK6l8LpQ0M9QvC3Pa+jdL6F2dVBnr6hax8mVXpX4xVGgBwBcAPyQzACYCbHJPLKvUvwhIGAFzi70qxhP6V4t2Ad/3uDXjX796Ad/3uDXjX" ..
    "796Ad/3uDXjX796Ad/3uDXjXn2VAZ7dGb54bi25xlfdJrbNqTXL0myDHQN/ccAlkmQpfk8nRb4IcA0vsqOdrMjn6TZBjoOQu9zakKeJrMjn6TZ" ..
    "BjYGiSPQed1N/hazI5+k3g3YB3/e4NeNfv3oB3/e4NeNcvI5kHrFwA8IJjLQLgHmsXADzjWJN0rWCQ0Q3HWqRnKOzmrIjrrLxGNktwvCVSSler" ..
    "qvrFugUAzzneJLqO54QN1OhZnibOCqqR/wd9R9UIAM5zOrPwjpc29I+RbCMa/HO0CmTJekppf8yLv6qqPnB60+h6/0FjTbTtlRHIboklhk10ia" ..
    "OcQSdn0b2csuZUY4vqWQQ1PakQGNmYoRvt6qOHm5/medF//dY4+njyIX1NdDn8WmpoEbQm9LatVtFFwaN31phGO7ms2rAU2uTss4dTgcVzo2u0" ..
    "ubo6ZkOge7R/kMNUJ3WIpdHjM2XVtb9OtiR6dqcUSL27vXihaIcuU577Vo/ONIc8mV0jnb6PnsRbpzv9TUoQBEEQBEEQBEEQBEEQBIFp/gDeYQ" ..
    "JnrsrM1gAAAABJRU5ErkJggg==",
  Settings = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAbLSURBVHhe7Z09yCRFEIYvNLxMQ0NDQ8MLDAwNDQ0NDQ3FxETQQFBMzkBUMDARzBRMRFTEQA4VFBM18CcRFaSr5f2oOZp3u6prdmd3ZpZ6" ..
    "YDnYr3ump6q7/rpn79atJEmSJEmSJEmSJIlSa32k1nqn1voo/y05MyLybG0QkZe5TXImdOYfICJPcNvkDPDsb3ie2yZnAIJmySupgEuQCliZVM" ..
    "DKpAJWJhWwMqmAlUkFDEBCJCIf41NrfY7/fiqXVECt9cnmWZ7mv28OCJ+lIiJ3ud0pXEoBxn0Wn1CLIiKf8ojBKUrQFfWazsR/+NoMxoD7ichT" ..
    "tdYH+HoRDOHj2r9w200hIl/xoCeiSqi13obwROQdEfmTrzMXEXlfRJ6ptT7E9+phCR9gAnD7TSEiL/KgW0ZKQJ0Hs4z7LQGEp+O7zfed8IQPoE" ..
    "zusymw5L1VAHpKUGf3I7c9B1hVUHRnDCPhY3yhVbQqakJCStC2H/LfL4GI3ENpW8cREf7D/KybJaiE90ZtLCAQEflW//2+lPI1t4mgq+Et/r5l" ..
    "d8KfiCghggoJDhlRjWm/J9ScIWo62ZfsVvgTpygB/SB0vuYcsF8Mx8nXjrB74U/MVYLO3EWzTmzeWzlKj6sR/oQq4Rt+UAab68cmTxGc7cz7iM" ..
    "ivVyV8AAWUUr7jh50opfy39Ky3wGoopfzFY5gopfx7dUddvFBTREqt9XHuc04QforI3zyWCTVBQ4e/CxCV8ANO6My/qPAnROTBUsrvPKaJqzhr" ..
    "pJmxGQ4eG+XAROipuJuPiDzGbSLoSujWm7Twt/3M18NzeqjLcHsPFTSqnKbAkC9gxXFfj14JfWLXq0Ajn+7s1+9D0Y5e5y5fw0NDzpsyQ4RBrr" ..
    "BPh4yohp+kITRLdS+gq8QRakJCGyiasHX3GpBVc/tdYEU+SMq4bY9RgSyKzu7hatMc5ABERNx286jz7c6oyOzXus9iRPwNHK4z5n2ZISv0jGzp" ..
    "qSCGZmfaLNdP1zETd/hejLVql95vPjuW0+xtxjAayZhYu1rYdvQUocmVa4p06/KAqNncDLrZccDoDL+1coDW/t14X+N6r+jmzmTUgLhDw4HSN4" ..
    "tjS0czsDv79XohO+yZsIhDtSbPnLD2LOibKQgtEZ2YHxF5iUcORvZ/4Ljdmct4K2kkSD2E1eNNftbOB/IJTZRZeBltlJEdhXnhPkCV4q6cHs4e" ..
    "hFt1tfzXHBbNoK13suYiIp/ztVusksCxR0GcIzLuaiqlvMEdjmHk78JYkcFcRivAypwjkVMPZ9yuAkTkbe5wJO59wmjF8WRKKV/ytVssuw3HzG" ..
    "0jqE3u4QpGbf0SuKZuFk6CEqaU8hlft8VSdCRy6WEV2LAyuG0Laj/cZy4aCs/2Wy66pNnrH3xE5BUeEBgJEnE292kYli9aEM87EZV7LUdxOD90" ..
    "8Lz80YBlWeHPhQc/we0YKwTUuD68OeJcZxhROYnc8uHluXASITeTdRznTTQ0Eh6wqppgFFENcpHwBFgdaxljiXLbFhWAlYlCgPcsJWoG3J35IJ" ..
    "JNW1XYkfncHNZMHoWiwErIWlTBsLmInGB3I+8SuMoHVhK2u02ZQVFreOjJSaKOAnad78Ho6usqcbGk6pJYziySpqswrFLCLKLHDK1yS8RxbxI1" ..
    "EQdEbDE4ZjOe0UkwFL4q3AocjkoEV8erIY2ikRZklJZpGDC0+RPYvOfODW7esGms+r4SfjCNcHDmf6gIZO1WpNTDS9oiQcOm8Ta6o6aI0Sipl4" ..
    "GGXuBoUTPnhb37c76MlxiVUn5eM8EppXzCY5qYYyY3jefggIjggOzFo4xa6xc8FmL26twseq6za4pAKeWnS60EfVfhIx4DETpRtytE5AN+yhZd" ..
    "JWeddepwTZsPSik/cL/dY+UEDFaJ+oxFVwNMHGZ1JIoCx+7CbZKo8FtUUOg3K6rpoXmE6YMsrkIJxwi/Rd8Rnn75JKyM5l3hk37+YNdKGAlfRH" ..
    "7j70boOVBsjyLuf1VEXhCR15uKaOgnbVpE5A/+rmWXSggI/6ZAptFRyC6fCZQghu8x70oJUeE37ZEteyWLxdGVcr9ccTVKsHaUJlj4Laf8rEAU" ..
    "/fmDbnkhooQ5Bb5VsPYAgCf8FjVLkR2uMKrY4TmdkRIwJu6zKazBR4XPNL8XNyuaoehpVpnDUwIcPLffFD37f6zwmcZpd3/fR0TeXep/1LCUsP" ..
    "nNGS283d/P1ZBx6az2QMnKovaZd+TUjIVzkavlUgpIDFIBK5MKWJlUwMqkAlYmFbAyqYCVcQ5RpQIugfUqU6TWkywEv7N2lneyEp/pnbVNvJOV" ..
    "JEmSJEmSJEkS5H9MhfTbHLAuRAAAAABJRU5ErkJggg==",
  Search = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAR8SURBVHhe7Z0tbBVBEMcrK5GVlchKJBJZiaxEViKfQyKRlcgmmJomSCQJBldkcUjUzZI/mWuOP+9u5u7dx9y9+SUvIW3n3t7O7nzt3HFy" ..
    "kiRJkiRJkiRJkiRJkiQLU0p5Xkp5WX9E5AX/TTICpZRnIvJaRD6KyOfiQES+isidiLwppZzzNRODUsoZJg+TyJM7BCiklLLDruHvShroan8nIr" ..
    "95EscCOyl3BVFKORWRaxH5xRM2BVAwFA2F81iODnWgP3iS5gAKh3/hMR0N6iQXR0Te89g2j4h84IlYEhG5PQqTpI7WFU52ISKPuE7j853/pi96" ..
    "je06aHW2gyZfJ/namiAouJRypXlD72hK/dE2d0Jfs6NOEpM+eEI0iUMe4EYXySlfa9XoRLqYIkzUxO6Rv6sNLBa+xmrReo0LXa2dZmYo6n/gbF" ..
    "1g0fA1VofafdfK08mZfOvr7jJRH3LB8qvCa3rm3vJw1DyGfWBRsOxq0KKaWV5Y6ia9O2G1uwAZJt8JozZ/crPThhbnOkFUxHLh0dXfGYfr7ydx" ..
    "uF7UR5lhqoi8YtnQlFLe8k3sYcdySwATwwNjsFNYLjQi8oVvoolGRouZHsYKT9WXhRlvJzA/fANMtBjbswuQz7BcSKwQT21/uNVk+YK5Q+XBOL" ..
    "bzHctEQM+NW0GhjmVC4jjhumKZCKC1hQe6h9HqU5PBI97DGctEwVE2id1ZYTlgRBMsEwnrvCJ8PmBFEzh1YplIiMgNj5kIaT6fwArhETeJ6oBr" ..
    "HPWhEMljK44Q9IZlIuHI4GMrAEeAPOImS1U+vVihaHgFWKdfKFGwTCQsH4CjTZYJBaqbPOgm0ZMZR0PwJcuEg0e8h3BliBpHOSL+cwhWMhM1lr" ..
    "ZyGGXR8wsXjlJ0yKKW1auKIiLLhMSKJKL6Acv+R4/gnrCyYRDNlnqOUMNnwU2simi0jNjTQBC5iPgfzj7Q2UM67DzE+trse6ulE3P1r64zwkrI" ..
    "wNwtKW1lhqqqHvhnTLQjVBdWaRfMFRF5FkQb0RoI3HicMZgjvbeOSbtY5eqvcXaeoR190uTMCgramNtMjo7HwQFVwmQ7wWMOW5g9UBgdb4c0mO" ..
    "qJxT5jqKmq6hNfZ7V4TFGNZqSj1lx0J/7k7+pCRO5XbX6aaBNsZ42I0dr8QcnPoa8/0MWwGSWcW5XSffR98wk9KWk+n2CxNSVcHDIp6KpQh4qC" ..
    "304VU/8bmW2vXeZla0rATjj4weq52ZoSYJs7y78R2ZQSgLNoNxlVVd2LyDf+eRebU4K+smYS290GMuP6VTW6GzvPgpnNKQEg65zaN+hLPpCU/T" ..
    "N5qYQGGkKO6h90clGObm0vTyUQOiH1GxN7h6598weQSuig8a7Qyzr2b360LfLgd4imEgKQSghAKiEAqYQApBICkEoIQCohAKmEAKQSApBKCEAq" ..
    "IQBDlcDXSQ5goBIma0I7SvoqIforG1ZJXyWwfDICXiXgZI5lk5HwKGGu5yKOli4lbPr/KIgE4n3tS/17nKot+GjDyclPkiRJkiRJkiSJyh9LSo" ..
    "pwMAIw8QAAAABJRU5ErkJggg==",
  Logo = "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAYAAADimHc4AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqG" ..
    "QAAAWDSURBVHhe7Z0tkNYwEIaRSCQSiUQikUgkEolEnjx3EolEIpFIJBKJRCKRuA2z37zfTG6vSZPtbpqmeWZOwNefNNvuz5s0ffRoMplMJhpC" ..
    "CE9CCK9CCE/lbxNHuMOJ6FOIIKKvIYRnctuJISGExyGEGyL6G3f+FSL6R0R3/GTIfScbIaLXRPRbdvoSRPQnhPBOHmOiIITwnIi+yU4ugYh+EN" ..
    "FLecxJAexGiOij7FQNRPRlBuoKiOhDys9r4fgQQrjlOCLPNwGcUhLRL9l5KeCaeB++w4tAfHgjz31qOH1EGlkEgvG9ToQhfsptUxDR9xDCi/gY" ..
    "pwN+/g7uYRW4pZucGyGi97jLi0A9cb74wGmiV0dpDSuPMyScFnJ6KDshBbZVuQq4tuIUluMP1xvyOEMA+aAqWBLRW3kcDSjiaoP7c3mcQwL54L" ..
    "bCHZimi/FxatNb1CHHlTU4U6n086YFE1zQvaeotsBjg3Fgj4/RPeyzkeYVgfTxlTzOFvjOz8WPHtpozpJMnAN+3uXuitxe1pXhKS0S+ZhuZe+c" ..
    "TCzxlo0xSHO5a+VvS6zJ3JKo/VnjNkGZYbjdQfDxl7hDRJ/l7znwBH+WbU5hmalVUysTt8qxY0mDsx75ewmaWqWZ7K3MIlQdUQvHE3HuTZ3Cd/" ..
    "eeWdwDoLMU+UmmZR6NJ1LWGpvPraxjsnpVNUjpatxNU6UR7bsXh/jfcrstKBRbTls33wAXUJmusiQTt2DJJbI7kNtZUCN71yYBSdYCUolM7AUb" ..
    "XLYHuKqbJbK32VOYK1SQtvkFngxIGxc7oUXGdZW95bmvcL/JfVSkDNDiInOsSAk2/rcAzrbkyRl3A3gWVGvA5S3CT4Xc3hPuB9kGZlgDoFBKpo" ..
    "Wcrch9PDmVAZByptpz5Vbu58mpDFCo1TRNhU9jAB7Ilw1I0Lpd4xsAleiqDMLbyH29Gd4A0ejWKiyZyP29OYMBiqQQhmUJub83QxvgOrpVyh4D" ..
    "JMMaIB7dqqD5fJ5hDVAj/zJcnMljtGBIA8jRrRI4UMvjtGA4AyRGt1aBTs8Bu/pvy/DlUAZYGt3yBqN96rGMoQywNLrlCeoLdeczwxggM7rlgt" ..
    "W47RAGyI1ueYBr2tz5zBAGWBndMgXXY9b2wxsgN7plDQQ902Lt0AZYG92yBJ1vPl/psAYoHN0yAUZ2md9/WAMUjm5tBtPJ3WZwHNIAnPXIarTk" ..
    "TxmsXVdOOaQBtNTMUQWunc+cxgCIGTUBu8nsiDMZoLhS5imDcn8vTmOA0qBtNiu5kDMZYFWq8JqWnuMUBkhNgI3ZKitrOYUBkIYmsZCVtZzCAL" ..
    "m3UqxkZS3DGyB1gQzatlvnM6n2DWOA1AA92tWkDTnOYIAH1a+HrKxlaAMsVb9esrKW0Q1wr/r1lJW1DG2AuPr1lpW1jG6AuPp1VzY17GYA/L/b" ..
    "60Ci+u2185NvzlsaIDtTDYMk5hlJVP02kZVrwDSa7ORhSwMUzVazXh2F76yWsnIJNaunmL0uyz4u5YYkVusD4ZxNZeU1atYPMk+V0SEPCqIUW1" ..
    "fI2mv9iSU0K2iZdn5Mb2vEedLtGnLwg5pVBs3igyeHub6e1gm14pDriGpWod3yRooHeCun6hp6k0Sud09RlsC4rzJYgHIVyH6f4po8mcF2XHA1" ..
    "H04cejX1Pb8XsIYykzOv9JvQUw7dupbpipJVBmNqvhmzxnVxvQq3uNsqkK7s0RF7Gr5b4AqySmIM5+W1rgCub1EmXqL1ar9doPxyXjYYaoK/55" ..
    "jGIbBIB4+U/naJsiC6yN41MjHTQwHYLYoPQxTd8UzTDy0cnVpRLMcRRMAuqZWFJbvJxKNRK3szXcjEowHZOytrIK3tSyYejaWsx2oywKQQxAf+" ..
    "JvEnTF+ffn4yORz/Ac3ppqri3ktzAAAAAElFTkSuQmCC",
}

local ASSET_IMAGE = {}
local assets_tried = false

local function install_assets()
  if assets_tried then return end
  assets_tried = true
  if type(writefile) ~= "function" then return end
  for name, b64 in pairs(ASSET_B64) do
    local path = ASSET_DIR .. "/" .. name .. ".png"
    local ok = pcall(function()
      if makefolder then pcall(makefolder, ASSET_DIR) end
      writefile(path, b64decode(b64))
    end)
    if ok and type(getcustomasset) == "function" then
      local ok2, id = pcall(getcustomasset, path)
      if ok2 and type(id) == "string" and #id > 0 then
        ASSET_IMAGE[name] = id
      end
    end
  end
end

local function asset_of(name)
  if not assets_tried then install_assets() end
  return ASSET_IMAGE[name]
end

local function ui_image(parent, image, size, pos, tint, z)
  if not image then return nil end
  local label = make("ImageLabel", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = size,
    Position = pos,
    Image = image,
    ImageColor3 = tint or Color3.new(1, 1, 1),
    ScaleType = Enum.ScaleType.Fit,
    ZIndex = z or 2,
  }, parent)
  return label
end
local function vbar(parent, x, y, len, thick, rot, color, z)
  local b = make("Frame", {
    BackgroundColor3 = color,
    BorderSizePixel = 0,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromOffset(x, y),
    Size = UDim2.fromOffset(len, thick),
    Rotation = rot,
    ZIndex = z or 3,
  }, parent)
  corner(b, thick / 2)
  return b
end

local function vring(parent, x, y, size, color, z)
  local r = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromOffset(x, y),
    Size = UDim2.fromOffset(size, size),
    ZIndex = z or 3,
  }, parent)
  corner(r, size / 2)
  stroke(r, color, 1.5, 0.05)
  return r
end

local function vdot(parent, x, y, size, color, z)
  local d = make("Frame", {
    BackgroundColor3 = color,
    BorderSizePixel = 0,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromOffset(x, y),
    Size = UDim2.fromOffset(size, size),
    ZIndex = z or 3,
  }, parent)
  corner(d, size / 2)
  return d
end

local function icon_aimbot(parent, cx, cy, color)
  vbar(parent, cx, cy, 15, 1.6, 0, color)
  vbar(parent, cx, cy, 1.6, 15, 0, color)
  vdot(parent, cx, cy, 3.2, color)
end

local function icon_visuals(parent, cx, cy, color)
  vring(parent, cx, cy - 1, 17, color)
  vdot(parent, cx, cy - 1, 4.6, color)
end

local function icon_misc(parent, cx, cy, color)
  vbar(parent, cx - 4, cy - 5, 13, 1.6, 0, color)
  vbar(parent, cx - 4, cy, 10, 1.6, 0, color)
  vbar(parent, cx - 4, cy + 5, 12, 1.6, 0, color)
  vdot(parent, cx + 5, cy - 5, 2.6, color)
  vdot(parent, cx + 4, cy, 2.6, color)
  vdot(parent, cx + 5, cy + 5, 2.6, color)
end

local function icon_scripts(parent, cx, cy, color)
  vbar(parent, cx - 3, cy - 4, 6, 1.6, 50, color)
  vbar(parent, cx - 3, cy + 4, 6, 1.6, -50, color)
  vbar(parent, cx + 3, cy - 4, 6, 1.6, -50, color)
  vbar(parent, cx + 3, cy + 4, 6, 1.6, 50, color)
end

local function icon_settings(parent, cx, cy, color)
  vring(parent, cx, cy, 13, color)
  vdot(parent, cx, cy, 4.4, color)
  vbar(parent, cx, cy - 8, 1.6, 4, 0, color)
  vbar(parent, cx, cy + 8, 1.6, 4, 0, color)
  vbar(parent, cx - 8, cy, 4, 1.6, 0, color)
  vbar(parent, cx + 8, cy, 4, 1.6, 0, color)
end

local NAV_ICONS = {
  Aimbot = icon_aimbot,
  Visuals = icon_visuals,
  Miscellaneous = icon_misc,
  Scripts = icon_scripts,
  Settings = icon_settings,
}

local function draw_logo(parent, cx, cy, r, col)
  local c = col or Theme.brand
  local t = math.max(3, r * 0.12)
  for i = 0, 5 do
    local a1 = math.rad(60 * i)
    local a2 = math.rad(60 * (i + 1))
    local x1, y1 = cx + r * math.cos(a1), cy - r * math.sin(a1)
    local x2, y2 = cx + r * math.cos(a2), cy - r * math.sin(a2)
    local dx, dy = x2 - x1, y2 - y1
    vbar(parent, (x1 + x2) / 2, (y1 + y2) / 2, math.sqrt(dx * dx + dy * dy), t,
      math.deg(math.atan(dy, dx)), c, 3)
  end
  local pts = { 0.30, -0.56, -0.02, 0.05, 0.12, 0.05, -0.30, 0.56 }
  for i = 1, 3 do
    local x1, y1 = cx + r * pts[(i - 1) * 2 + 1], cy + r * pts[(i - 1) * 2 + 2]
    local x2, y2 = cx + r * pts[i * 2 + 1], cy + r * pts[i * 2 + 2]
    local dx, dy = x2 - x1, y2 - y1
    vbar(parent, (x1 + x2) / 2, (y1 + y2) / 2, math.sqrt(dx * dx + dy * dy),
      t * 1.45, math.deg(math.atan(dy, dx)), Theme.brand2, 4)
  end
end

-- icons are real PNGs when the executor can install them, drawn primitives otherwise
local function place_icon(parent, name, size, pos, tint, z)
  local image = asset_of(name)
  if image then
    return ui_image(parent, image, size, pos, tint, z)
  end
  local host = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = size,
    Position = pos,
    ZIndex = z or 2,
  }, parent)
  local fn = NAV_ICONS[name]
  if fn then
    pcall(function()
      fn(host, size.X.Offset / 2, size.Y.Offset / 2, tint or Color3.new(1, 1, 1))
    end)
  end
  return host
end

local function place_logo(parent, size, pos, tint, z)
  local image = asset_of("Logo")
  if image then
    return ui_image(parent, image, size, pos, tint, z)
  end
  local host = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = size,
    Position = pos,
    ZIndex = z or 2,
  }, parent)
  pcall(function()
    draw_logo(host, size.X.Offset / 2, size.Y.Offset / 2,
      math.floor(size.X.Offset * 0.42), tint or Theme.brand)
  end)
  return host
end

local function add_refresher(fn)
  refreshers[#refreshers + 1] = fn
end

-- ---- UI core -------------------------------------------------------------
-- library-grade primitives: auto-sizing lists, measured text, safe writes.
-- nothing in this file hand-places a row any more.
local TextService = game:GetService("TextService")

local UI = {}
UI.z = 4

function UI.safe(inst, prop, value)
  if not inst then return inst end
  pcall(function()
    inst[prop] = value
  end)
  return inst
end

-- measure real text width so a label can never clip or overflow
function UI.measure(text, font, size, cap)
  if type(text) ~= "string" then return 0 end
  local ok, vec = pcall(function()
    return TextService:GetTextSize(text, size or 12, font or Enum.Font.Gotham, cap or 1000)
  end)
  if ok and vec then return vec.X end
  return #text * (size or 12) * 0.6
end

function UI.list(parent, gap, horizontal)
  local l = make("UIListLayout", {
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding = UDim.new(0, gap or 6),
    FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
  }, parent)
  UI.safe(l, "HorizontalAlignment", Enum.HorizontalAlignment.Left)
  return l
end

function UI.padding(parent, l, r, t, b)
  return make("UIPadding", {
    PaddingLeft = UDim.new(0, l or 0),
    PaddingRight = UDim.new(0, r or 0),
    PaddingTop = UDim.new(0, t or 0),
    PaddingBottom = UDim.new(0, b or 0),
  }, parent)
end

function UI.autosize(inst, axis)
  return UI.safe(inst, "AutomaticSize", axis or Enum.AutomaticSize.Y)
end

-- glue the scroll canvas to the content where AutomaticCanvasSize is missing
function UI.sync_canvas(tab)
  local frame = tab.frame
  if not frame then return end
  if tab.auto_canvas then return end
  local layout = nil
  if frame.FindFirstChildOfClass then
    layout = frame:FindFirstChildOfClass("UIListLayout")
  end
  local content = layout and layout.AbsoluteContentSize
  local h = content and content.Y or 0
  if h > 0 then
    UI.safe(frame, "CanvasSize", UDim2.fromOffset(0, h + 30))
  end
end

local function new_tab(name)
  local frame = make("ScrollingFrame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.fromScale(1, 1),
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = Theme.accent,
    ScrollingDirection = Enum.ScrollingDirection.Y,
    ClipsDescendants = true,
    Visible = false,
  })
  local ok = pcall(function()
    frame.AutomaticCanvasSize = Enum.AutomaticSize.Y
  end)
  local tab = {
    name = name, frame = frame, rows = {},
    card = nil, card_entry = nil, card_order = 0, auto_canvas = ok,
  }
  UI.list(frame, 10)
  UI.padding(frame, 0, 0, 2, 2)
  tab_list[#tab_list + 1] = tab
  return tab
end

local search_text = ""

local function row_base(tab, class, props, h, label)
  props.BackgroundTransparency = 1
  props.BorderSizePixel = 0
  props.Size = UDim2.new(1, 0, 0, h)
  props.Parent = tab.card or tab.frame
  if tab.card then
    tab.card_order = tab.card_order + 1
    props.LayoutOrder = tab.card_order
  else
    props.LayoutOrder = #tab.rows + 1
  end
  local f = make(class, props)
  local entry = { frame = f, h = h, label = label or "", kind = "row", group = tab.card_entry }
  tab.rows[#tab.rows + 1] = entry
  if tab.card_entry then
    tab.card_entry.members[#tab.card_entry.members + 1] = entry
  end
  return f
end

local card_close

local function card_open(tab, title, icon_key)
  -- a card must never be nested inside another: close whatever is open first
  if tab.card then card_close(tab) end
  local card = make("Frame", {
    BackgroundColor3 = Theme.card,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 0, 0),
    LayoutOrder = #tab.rows + 1,
  }, tab.frame)
  UI.autosize(card)
  corner(card, 8)
  stroke(card, Theme.card_stroke, 1, 0.5)
  UI.list(card, 0)
  UI.padding(card, 12, 12, 10, 10)

  local header = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 0, 22),
    LayoutOrder = 1,
  }, card)
  tab.card_order = 1
  if icon_key then
    local icon = place_icon(header, icon_key, UDim2.fromOffset(22, 22),
      UDim2.fromOffset(0, 0), Theme.accent, 1)
    if icon then
      icon.LayoutOrder = 1
    end
  end
  local title_w = UI.measure(title, Enum.Font.GothamBold, 13) + 8
  ui_text(header, title, 13, Theme.text, Enum.Font.GothamBold,
    UDim2.fromOffset(30, 1), UDim2.fromOffset(title_w, 20))

  tab.card = card
  local entry = { frame = card, label = title, kind = "group", members = {} }
  tab.rows[#tab.rows + 1] = entry
  tab.card_entry = entry
  return card
end

card_close = function(tab)
  tab.card = nil
  tab.card_entry = nil
end

local function row_matches(entry, text)
  if text == "" then return true end
  return string.find(string.lower(entry.label or ""), string.lower(text), 1, true) ~= nil
end

-- the layout engine does all the work; filtering is just visibility
local function apply_filter()
  local text = string.lower(search_text or "")
  for _, tab in ipairs(tab_list) do
    local open_group = nil
    for _, e in ipairs(tab.rows) do
      if e.kind == "group" then
        local any = false
        for _, mem in ipairs(e.members) do
          if row_matches(mem, text) then any = true break end
        end
        if any or row_matches(e, text) or #e.members == 0 then
          e.frame.Visible = true
          open_group = e
        else
          e.frame.Visible = false
          open_group = nil
        end
      else
        e.frame.Visible = open_group ~= nil and row_matches(e, text)
      end
    end
  end
end
local function row_toggle(tab, label_text, get, set, bind_get)
  local bind_w = bind_get and 74 or 0
  local row = row_base(tab, "TextButton", {
    AutoButtonColor = false,
    Text = "",
    Size = UDim2.new(1, -24, 0, 26),
  }, 26, label_text)
  row_hover(row)
  ui_text(row, label_text, 12, Theme.text, Enum.Font.Gotham,
    UDim2.fromOffset(4, 0), UDim2.new(1, -48 - bind_w, 1, 0))
  if bind_get then
    local chip = make("Frame", {
      BackgroundColor3 = Theme.chip,
      BorderSizePixel = 0,
      Position = UDim2.new(1, -104, 0.5, -10),
      Size = UDim2.fromOffset(64, 20),
    }, row)
    corner(chip, 4)
    stroke(chip, Theme.stroke, 1, 0.7)
    local chip_text = ui_text(chip, bind_name(bind_get()), 10, Theme.subtext, Enum.Font.Gotham,
      UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
    add_refresher(function()
      chip_text.Text = bind_name(bind_get())
    end)
  end
  local pill = make("Frame", {
    BackgroundColor3 = Theme.off,
    BorderSizePixel = 0,
    Position = UDim2.new(1, -42, 0.5, -8),
    Size = UDim2.fromOffset(34, 16),
  }, row)
  corner(pill, 8)
  local knob = make("Frame", {
    BackgroundColor3 = Theme.subtext,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(2, 2),
    Size = UDim2.fromOffset(12, 12),
  }, pill)
  corner(knob, 6)
  local function refresh()
    local on = get() and true or false
    pill.BackgroundColor3 = on and Theme.on or Theme.off
    knob.BackgroundColor3 = on and Theme.bg or Theme.subtext
    knob.Position = UDim2.fromOffset(on and 20 or 2, 2)
  end
  row.MouseButton1Click:Connect(function()
    set(not get())
    refresh()
    mark_dirty()
  end)
  refresh()
  add_refresher(refresh)
end

local function row_check(tab, label_text, get, set)
  local row = row_base(tab, "TextButton", {
    AutoButtonColor = false,
    Text = "",
    Size = UDim2.new(1, -24, 0, 24),
  }, 24, label_text)
  row_hover(row)
  local box = make("Frame", {
    BackgroundColor3 = Theme.off,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(4, 5),
    Size = UDim2.fromOffset(14, 14),
  }, row)
  corner(box, 4)
  stroke(box, Theme.stroke, 1, 0.9)
  local mark = ui_text(box, "", 11, Theme.bg, Enum.Font.GothamBold,
    UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
  ui_text(row, label_text, 12, Theme.text, Enum.Font.Gotham,
    UDim2.fromOffset(26, 0), UDim2.new(1, -32, 1, 0))
  local function refresh()
    local on = get() and true or false
    box.BackgroundColor3 = on and Theme.on or Theme.off
    mark.Text = on and "o" or ""
  end
  row.MouseButton1Click:Connect(function()
    set(not get())
    refresh()
    mark_dirty()
  end)
  refresh()
  add_refresher(refresh)
end

local function row_slider(tab, label_text, min, max, step, get, set, fmt)
  local row = row_base(tab, "Frame", { Size = UDim2.new(1, -24, 0, 42) }, 42, label_text)
  row_hover(row)
  ui_text(row, label_text, 12, Theme.text, Enum.Font.Gotham,
    UDim2.fromOffset(4, 0), UDim2.new(1, -84, 0, 18))
  local value_label = ui_text(row, "", 11, Theme.dim, Enum.Font.Gotham,
    UDim2.new(1, -80, 0, 0), UDim2.fromOffset(76, 18), Enum.TextXAlignment.Right)
  local track = make("TextButton", {
    BackgroundColor3 = Theme.track,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = "",
    Position = UDim2.fromOffset(4, 26),
    Size = UDim2.new(1, -8, 0, 4),
  }, row)
  corner(track, 2)
  local fill = make("Frame", {
    BackgroundColor3 = Theme.accent,
    BorderSizePixel = 0,
    Size = UDim2.fromScale(0, 1),
  }, track)
  corner(fill, 2)
  local knob = make("Frame", {
    BackgroundColor3 = Theme.accent2,
    BorderSizePixel = 0,
    Size = UDim2.fromOffset(10, 10),
    Position = UDim2.new(0, -5, 0.5, -5),
  }, track)
  corner(knob, 5)
  local dragging = false
  local function format_value(v)
    if fmt == "dec" then
      return string.format("%.2f", v)
    elseif fmt == "dec1" then
      return string.format("%.1f", v)
    end
    return string.format("%d", math.floor(v + 0.5))
  end
  local function refresh()
    local value = clamp(get(), min, max)
    local rel = (max > min) and ((value - min) / (max - min)) or 0
    value_label.Text = format_value(value)
    fill.Size = UDim2.fromScale(rel, 1)
    knob.Position = UDim2.new(rel, -5, 0.5, -5)
  end
  local function set_from_x(x)
    local abs = track.AbsolutePosition
    local width = track.AbsoluteSize.X
    if width <= 0 then return end
    local rel = clamp((x - abs.X) / width, 0, 1)
    local value = min + (max - min) * rel
    if step and step > 0 then
      value = math.floor(value / step + 0.5) * step
    end
    value = clamp(value, min, max)
    set(value)
    refresh()
    mark_dirty()
  end
  track.InputBegan:Connect(function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
      dragging = true
      set_from_x(input.Position.X)
    end
  end)
  connect(UserInputService.InputChanged, function(input)
    local t = input.UserInputType
    if dragging and (t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch) then
      set_from_x(input.Position.X)
    end
  end)
  connect(UserInputService.InputEnded, function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
      dragging = false
    end
  end)
  refresh()
  add_refresher(refresh)
end
close_popup = function()
  if POPUP.cleanup then
    pcall(POPUP.cleanup)
  end
  if POPUP.frame then
    POPUP.frame:Destroy()
  end
  if POPUP.overlay then
    POPUP.overlay:Destroy()
  end
  POPUP.frame, POPUP.overlay, POPUP.cleanup = nil, nil, nil
end

local function open_popup(anchor, width, height, builder)
  close_popup()
  if not main then return end
  POPUP.overlay = make("TextButton", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = "",
    Size = UDim2.fromScale(1, 1),
    ZIndex = 60,
  }, main)
  POPUP.overlay.MouseButton1Click:Connect(function()
    close_popup()
  end)
  POPUP.frame = make("Frame", {
    BackgroundColor3 = Theme.panel2,
    BorderSizePixel = 0,
    Size = UDim2.fromOffset(width, height),
    ZIndex = 61,
  }, main)
  corner(POPUP.frame, 6)
  stroke(POPUP.frame, Theme.stroke, 1, 0.25)
  local ap = anchor.AbsolutePosition - main.AbsolutePosition
  local ay = ap.Y + anchor.AbsoluteSize.Y + 3
  if ay + height > main.AbsoluteSize.Y - 8 then
    ay = ap.Y - height - 3
  end
  POPUP.frame.Position = UDim2.fromOffset(ap.X, ay)
  builder(POPUP.frame)
end

local function color_hex(c)
  return string.format("#%02X%02X%02X",
    math.floor(clamp(c.R, 0, 1) * 255 + 0.5),
    math.floor(clamp(c.G, 0, 1) * 255 + 0.5),
    math.floor(clamp(c.B, 0, 1) * 255 + 0.5))
end

local function row_dropdown(tab, label_text, options, get, set)
  local row = row_base(tab, "Frame", { Size = UDim2.new(1, -24, 0, 28) }, 28, label_text)
  local btn = ui_button(row, "", UDim2.new(1, -124, 0.5, -11), UDim2.fromOffset(122, 22), Theme.chip, Theme.subtext
    , 5)
  btn.TextSize = 11
  btn.TextXAlignment = Enum.TextXAlignment.Left
  local chevron = ui_text(btn, "v", 9, Theme.dim, Enum.Font.GothamBold,
    UDim2.new(1, -16, 0, 0), UDim2.fromOffset(12, 22), Enum.TextXAlignment.Center)
  local function refresh()
    btn.Text = tostring(get())
    chevron.Text = "v"
  end
  btn.MouseButton1Click:Connect(function()
    local width = 150
    local height = #options * 24 + 8
    open_popup(btn, width, height, function(frame)
      for i, option in ipairs(options) do
        local opt = make("TextButton", {
          BackgroundColor3 = (tostring(option) == tostring(get())) and Theme.accent or Theme.panel2,
          BorderSizePixel = 0,
          AutoButtonColor = false,
          Text = tostring(option),
          TextSize = 11,
          Font = Enum.Font.Gotham,
          TextColor3 = Theme.text,
          TextXAlignment = Enum.TextXAlignment.Left,
          Position = UDim2.fromOffset(4, 4 + (i - 1) * 24),
          Size = UDim2.new(1, -8, 0, 22),
          ZIndex = 62,
        }, frame)
        corner(opt, 4)
        opt.MouseButton1Click:Connect(function()
          set(option)
          refresh()
          mark_dirty()
          close_popup()
        end)
      end
    end)
  end)
  refresh()
  add_refresher(refresh)
end

local function row_color(tab, label_text, get, set)
  local row = row_base(tab, "Frame", { Size = UDim2.new(1, -24, 0, 28) }, 28, label_text)
  local btn = ui_button(row, "", UDim2.new(1, -124, 0.5, -11), UDim2.fromOffset(122, 22), Theme.chip, Theme.subtext, 5)
  btn.TextSize = 10
  local swatch = make("Frame", {
    BackgroundColor3 = get(),
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(6, 5),
    Size = UDim2.fromOffset(12, 12),
    ZIndex = 2,
  }, btn)
  corner(swatch, 3)
  btn.TextXAlignment = Enum.TextXAlignment.Right
  local function refresh()
    local c = get()
    swatch.BackgroundColor3 = c
    btn.Text = "  " .. color_hex(c) .. "  "
  end
  btn.MouseButton1Click:Connect(function()
    open_popup(btn, 196, 118, function(frame)
      local cols = 4
      local cell_w = 46
      for i, entry in ipairs(Palette) do
        local col = (i - 1) % cols
        local row_i = math.floor((i - 1) / cols)
        local cell = make("TextButton", {
          BackgroundColor3 = entry.color,
          BorderSizePixel = 0,
          AutoButtonColor = false,
          Text = "",
          Position = UDim2.fromOffset(6 + col * cell_w, 6 + row_i * 34),
          Size = UDim2.fromOffset(42, 30),
          ZIndex = 62,
        }, frame)
        corner(cell, 4)
        stroke(cell, Theme.stroke, 1, 0.6)
        cell.MouseButton1Click:Connect(function()
          set(entry.color)
          refresh()
          mark_dirty()
          close_popup()
        end)
      end
    end)
  end)
  refresh()
  add_refresher(refresh)
end

local function row_keybind(tab, label_text, get, set, allow_mouse)
  local row = row_base(tab, "Frame", { Size = UDim2.new(1, -24, 0, 28) }, 28, label_text)
  local btn = ui_button(row, "", UDim2.new(1, -124, 0.5, -11), UDim2.fromOffset(122, 22), Theme.chip, Theme.subtext, 5)
  btn.TextSize = 11
  btn.TextXAlignment = Enum.TextXAlignment.Center
  local function refresh()
    btn.Text = bind_name(get())
  end
  btn.MouseButton1Click:Connect(function()
    keybind_capture = {
      get = get,
      set = set,
      refresh = refresh,
      button = btn,
      allow_mouse = allow_mouse == true,
    }
    btn.Text = allow_mouse and "key or mouse..." or "press key..."
  end)
  refresh()
  add_refresher(refresh)
end

local function row_action(tab, label_text, button_text, callback)
  local row = row_base(tab, "Frame", { Size = UDim2.new(1, -24, 0, 28) }, 28, label_text)
  local btn = ui_button(row, button_text, UDim2.new(1, -124, 0.5, -11), UDim2.fromOffset(122, 22),
    Theme.chip, Theme.accent2, 5)
  btn.TextSize = 11
  btn.TextXAlignment = Enum.TextXAlignment.Center
  btn.MouseButton1Click:Connect(callback)
end

local function row_note(tab, text)
  local label = ui_text(tab.frame, text, 11, Theme.dim, Enum.Font.Gotham,
    UDim2.fromOffset(4, 0), UDim2.new(1, 0, 0, 34))
  label.TextWrapped = true
  label.TextYAlignment = Enum.TextYAlignment.Top
  label.LayoutOrder = #tab.rows + 1
  tab.rows[#tab.rows + 1] = {
    frame = label, h = 34, label = text, kind = "row", group = nil
  }
end

-- ---- toast notifications (Badge + Modal pattern, stacked, auto-dismiss) ----
local toast_host = nil
local toast_list = {}
local TOAST_MAX = 4
local TOAST_TTL = 3.5

local TOAST_COLORS = {
  info = nil,
  ok = nil,
  warn = nil,
  err = nil,
}

local function toast_refresh_colors()
  TOAST_COLORS.info = Theme.accent
  TOAST_COLORS.ok = Theme.good
  TOAST_COLORS.warn = Color3.fromRGB(255, 176, 60)
  TOAST_COLORS.err = Theme.danger
end

local function toast_dismiss(entry)
  if entry.dead then return end
  entry.dead = true
  local i = table.find(toast_list, entry)
  if i then table.remove(toast_list, i) end
  safe_tween(entry.frame, TWEEN_SLOW, {
    Position = UDim2.new(1, 24, 0, entry.frame.Position.Y.Offset),
    BackgroundTransparency = 1,
  })
  for _, child in ipairs(entry.frame:GetDescendants()) do
    if child.ClassName == "TextLabel" or child.ClassName == "Frame" then
      pcall(function()
        safe_tween(child, TWEEN_SLOW, {
          TextTransparency = child.ClassName == "TextLabel" and 1 or nil,
          BackgroundTransparency = child.ClassName == "Frame" and 1 or nil,
        })
      end)
    end
  end
  task.delay(0.3, function()
    pcall(function() entry.frame:Destroy() end)
  end)
  -- reflow remaining toasts upward
  local y = 12
  for _, t in ipairs(toast_list) do
    safe_tween(t.frame, TWEEN_SLOW, { Position = UDim2.new(1, -232, 0, y) })
    y = y + t.h + 8
  end
end

-- ---- live accent theming (ThemeProvider pattern: repaint + persist) ----
local ACCENT_FILE = "spark/accent.txt"
local theme_accent = Theme.accent


local COLOR_PROPS = {
  "BackgroundColor3", "TextColor3", "ScrollBarImageColor3", "Color",
  "FillColor", "OutlineColor", "ImageColor3", "PlaceholderColor3",
}

local function lighten_color(c, amount)
  return Color3.new(
    math.clamp(c.R + amount, 0, 1),
    math.clamp(c.G + amount, 0, 1),
    math.clamp(c.B + amount, 0, 1)
  )
end

local function color_near(a, b)
  if not a or not b then return false end
  return math.abs(a.R - b.R) < 0.004 and math.abs(a.G - b.G) < 0.004 and math.abs(a.B - b.B) < 0.004
end

local function repaint_accent(old1, old2, new1, new2)
  if not gui then return end
  local swaps = { { old1, new1 } }
  if old2 and new2 then swaps[#swaps + 1] = { old2, new2 } end
  local swapped = 0
  for _, inst in ipairs(gui:GetDescendants()) do
    for _, prop in ipairs(COLOR_PROPS) do
      local ok, cur = pcall(function() return inst[prop] end)
      if ok and cur ~= nil and cur.R ~= nil then
        for _, pair in ipairs(swaps) do
          if color_near(cur, pair[1]) then
            pcall(function() inst[prop] = pair[2] end)
            swapped = swapped + 1
            break
          end
        end
      end
    end
  end
  return swapped
end

local function accent_save(color)
  pcall(function()
    if makefolder then pcall(makefolder, "spark") end
    writefile(ACCENT_FILE, color_hex(color))
  end)
end

local function accent_load()
  local ok, data = pcall(function()
    return readfile(ACCENT_FILE)
  end)
  if ok and data and type(data) == "string" and #data >= 4 then
    local hex = data:gsub("#", "")
    local r = tonumber(hex:sub(1, 2), 16)
    local g = tonumber(hex:sub(3, 4), 16)
    local b = tonumber(hex:sub(5, 6), 16)
    if r and g and b then
      return Color3.fromRGB(r, g, b)
    end
  end
  return nil
end

set_accent = function(color)
  if typeof(color) ~= "Color3" then return end
  local old1, old2 = theme_accent, THEME_LIVE.accent2
  Theme.accent = color
  Theme.accent2 = lighten_color(color, 0.08)
  theme_accent = color
  THEME_LIVE.accent2 = Theme.accent2
  Theme.online = color
  repaint_accent(old1, old2, color, Theme.accent2)
  -- refresh rows so chips/pills/track fills pick it up
  if refresh_all then refresh_all() end
  toast_refresh_colors()
  accent_save(color)
end

local function notify(title, message, kind)
  toast_refresh_colors()
  if not toast_host then return end
  while #toast_list >= TOAST_MAX do
    toast_dismiss(toast_list[1])
  end
  kind = kind or "info"
  local accent = TOAST_COLORS[kind] or Theme.accent

  local frame = make("Frame", {
    BackgroundColor3 = Theme.panel2,
    BorderSizePixel = 0,
    Position = UDim2.new(1, 24, 0, 12 + (#toast_list * 66)),
    Size = UDim2.fromOffset(216, 58),
    ZIndex = 80,
  }, toast_host)
  corner(frame, 8)
  stroke(frame, Theme.card_stroke, 1, 0.3)

  local bar = make("Frame", {
    BackgroundColor3 = accent,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(0, 0),
    Size = UDim2.fromOffset(3, 58),
  }, frame)
  corner(bar, 2)

  local dot = make("Frame", {
    BackgroundColor3 = accent,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(13, 23),
    Size = UDim2.fromOffset(8, 8),
  }, frame)
  corner(dot, 4)

  ui_text(frame, title, 12, Theme.text, Enum.Font.GothamBold,
    UDim2.fromOffset(30, 10), UDim2.new(1, -40, 0, 16))
  local body = ui_text(frame, message, 10, Theme.subtext, Enum.Font.Gotham,
    UDim2.fromOffset(30, 26), UDim2.new(1, -40, 0, 26))
  body.TextWrapped = true
  body.TextYAlignment = Enum.TextYAlignment.Top

  local entry = { frame = frame, h = 58, dead = false }
  toast_list[#toast_list + 1] = entry

  -- slide in from the right
  frame.Position = UDim2.new(1, 24, 0, frame.Position.Y.Offset)
  safe_tween(frame, TWEEN_SLOW, {
    Position = UDim2.new(1, -232, 0, frame.Position.Y.Offset),
  })

  local conn
  conn = task.delay(TOAST_TTL, function()
    toast_dismiss(entry)
  end)
  entry.timer = conn
  return entry
end

local nav_repaint = function() end

-- card entrance motion: colour/edge fade staggered down the column. uses colour
-- and stroke transparency rather than object transparency so a card can never
-- blink out of existence mid-tween.
local function reveal_cards(tab_obj)
  if not tab_obj then return end
  local i = 0
  for _, e in ipairs(tab_obj.rows) do
    if e.kind == "group" then
      i = i + 1
      local card = e.frame
      pcall(function()
        card.BackgroundColor3 = Theme.panel2
      end)
      local st = nil
      if card.FindFirstChildOfClass then
        st = card:FindFirstChildOfClass("UIStroke")
      end
      if st then pcall(function() st.Transparency = 1 end) end
      task.delay(i * 0.04, function()
        if not card.Parent then return end
        safe_tween(card, TWEEN_SLOW, { BackgroundColor3 = Theme.card })
        if st then safe_tween(st, TWEEN_SLOW, { Transparency = 0.5 }) end
      end)
    end
  end
end

local function find_tab_obj(name)
  for _, t in ipairs(tab_list) do
    if t.name == name then return t end
  end
  return nil
end

local function switch_tab(name)
  TAB_STATE.active = name
  for _, tab in ipairs(tab_list) do
    tab.frame.Visible = (tab.name == name)
  end
  for _, entry in ipairs(tab_buttons) do
    local on = (entry.name == name)
    entry.button.BackgroundColor3 = on and Theme.nav_active or Theme.chip
    entry.button.TextColor3 = on and Theme.accent or Theme.dim
    local icon = entry.icon_host
    if icon then
      if icon.ClassName == "ImageLabel" then
        icon.ImageColor3 = on and Theme.accent or Theme.dim
      else
        local icon_fn = NAV_ICONS[entry.name]
        if icon_fn then
          pcall(function()
            icon_fn(icon, 8, 8, on and Theme.accent or Theme.dim)
          end)
        end
      end
    end
    if entry.label then
      entry.label.Font = on and Enum.Font.GothamBold or Enum.Font.Gotham
    end
  end
  if nav_repaint then pcall(nav_repaint) end
  close_popup()
  reveal_cards(find_tab_obj(name))
end

-- ---- full bright (Lighting restore-on-disable, never leaked) ----

local function apply_full_bright()
  if BRIGHT.applied then return end
  BRIGHT.backup = {
    Brightness = Lighting.Brightness,
    Ambient = Lighting.Ambient,
    OutdoorAmbient = Lighting.OutdoorAmbient,
    GlobalShadow = Lighting.GlobalShadow,
    ClockTime = Lighting.ClockTime,
  }
  pcall(function() Lighting.Brightness = 2 end)
  pcall(function() Lighting.Ambient = Color3.fromRGB(255, 255, 255) end)
  pcall(function() Lighting.OutdoorAmbient = Color3.fromRGB(255, 255, 255) end)
  pcall(function() Lighting.GlobalShadow = false end)
  pcall(function() Lighting.ClockTime = 14 end)
  BRIGHT.applied = true
end

local function restore_full_bright()
  if not BRIGHT.applied or not BRIGHT.backup then return end
  pcall(function() Lighting.Brightness = BRIGHT.backup.Brightness end)
  pcall(function() Lighting.Ambient = BRIGHT.backup.Ambient end)
  pcall(function() Lighting.OutdoorAmbient = BRIGHT.backup.OutdoorAmbient end)
  pcall(function() Lighting.GlobalShadow = BRIGHT.backup.GlobalShadow end)
  pcall(function() Lighting.ClockTime = BRIGHT.backup.ClockTime end)
  BRIGHT.applied = false
  BRIGHT.backup = nil
end

local function set_full_bright(on)
  if on then
    apply_full_bright()
  else
    restore_full_bright()
  end
end

local function build_gui()
  local hui = get_hui()
  if not hui then
    return warn("[spark] no GUI container")
  end
  gui = make("ScreenGui", {
    Name = random_string(14),
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    DisplayOrder = 999999,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
  }, hui)

  main = make("Frame", {
    Name = random_string(10),
    BackgroundColor3 = Theme.bg,
    BorderSizePixel = 0,
    Position = UDim2.new(0.5, -310, 0.5, -235),
    Size = UDim2.fromOffset(620, 470),
    Active = true,
  }, gui)
  corner(main, 8)
  stroke(main, Theme.stroke, 1, 0.4)

  main.Size = UDim2.fromOffset(740, 480)
  main.Position = UDim2.new(0.5, -370, 0.5, -240)

  local topbar = make("Frame", {
    BackgroundColor3 = Theme.panel,
    BorderSizePixel = 0,
    Size = UDim2.new(1, 0, 0, 52),
    ClipsDescendants = true,
  }, main)
  corner(topbar, 8)
  local accent_line = make("Frame", {
    BackgroundColor3 = Theme.accent,
    BorderSizePixel = 0,
    Position = UDim2.new(0, 16, 0, 49),
    Size = UDim2.new(1, -32, 0, 2),
  }, topbar)
  corner(accent_line, 1)

  local logo_host = place_logo(topbar, UDim2.fromOffset(30, 30),
    UDim2.fromOffset(18, 11), Theme.brand, 4)

  ui_text(topbar, "Spark", 15, Theme.text, Enum.Font.GothamBold,
    UDim2.fromOffset(56, 9), UDim2.fromOffset(140, 18))
  ui_text(topbar, "degrade  /  solara", 9, Theme.dim, Enum.Font.Gotham,
    UDim2.fromOffset(56, 27), UDim2.fromOffset(160, 12))

  local online_x = 232
  vdot(topbar, online_x - 12, 26, 6, Theme.online, 4)
  local online_label = ui_text(topbar, (#Players:GetPlayers()) .. " Online Now", 11, Theme.dim, Enum.Font.Gotham,
    UDim2.fromOffset(online_x, 17), UDim2.fromOffset(140, 18))

  -- the magnifier lives in its own box so it can never sit on the text
  local search_host = make("Frame", {
    BackgroundColor3 = Theme.chip,
    BorderSizePixel = 0,
    Position = UDim2.new(1, -206, 0.5, -14),
    Size = UDim2.fromOffset(190, 28),
  }, topbar)
  corner(search_host, 6)
  stroke(search_host, Theme.stroke, 1, 0.7)
  local mag = asset_of("Search")
  if mag then
    ui_image(search_host, mag, UDim2.fromOffset(16, 16),
      UDim2.fromOffset(11, 6), Theme.dim, 4)
  else
    vring(search_host, 15, 15, 10, Theme.dim, 4)
    vbar(search_host, 19, 19, 6, 1.4, 45, Theme.dim, 4)
  end
  local search = make("TextBox", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Font = Enum.Font.Gotham,
    PlaceholderText = "Search...",
    PlaceholderColor3 = Theme.dim,
    Text = "",
    TextColor3 = Theme.text,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    Position = UDim2.fromOffset(26, 0),
    Size = UDim2.new(1, -32, 1, 0),
  }, search_host)
  local search_ok = pcall(function()
    search:GetPropertyChangedSignal("Text"):Connect(function()
      local t = search.Text or ""
      if t == "Search..." then t = "" end
      search_text = t
      apply_filter()
    end)
  end)

  local min_btn = make("TextButton", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = "-",
    TextSize = 16,
    Font = Enum.Font.GothamBold,
    TextColor3 = Theme.dim,
    Position = UDim2.new(1, -34, 0, 12),
    Size = UDim2.fromOffset(26, 26),
  }, topbar)
  local close_btn = make("TextButton", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = "X",
    TextSize = 15,
    Font = Enum.Font.GothamBold,
    TextColor3 = Theme.dim,
    Position = UDim2.new(1, -64, 0, 12),
    Size = UDim2.fromOffset(26, 26),
  }, topbar)

  local sidebar = make("Frame", {
    BackgroundColor3 = Theme.sidebar,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(14, 62),
    Size = UDim2.new(0, 198, 0, 344),
  }, main)
  corner(sidebar, 8)
  stroke(sidebar, Theme.stroke, 1, 0.6)
  ui_text(sidebar, "NAVIGATION", 9, Theme.dim, Enum.Font.GothamBold,
    UDim2.fromOffset(14, 12), UDim2.new(1, -20, 0, 12))

  local tab_bar = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(8, 30),
    Size = UDim2.new(1, -16, 1, -40),
  }, sidebar)

  local content_host = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(222, 62),
    Size = UDim2.new(1, -236, 0, 344),
  }, main)

  local user_card = make("Frame", {
    BackgroundColor3 = Theme.sidebar,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(14, 414),
    Size = UDim2.fromOffset(198, 52),
  }, main)
  corner(user_card, 8)
  stroke(user_card, Theme.stroke, 1, 0.6)
  local avatar = place_logo(user_card, UDim2.fromOffset(28, 28),
    UDim2.fromOffset(10, 12), Theme.online, 2)
  if avatar then
    corner(avatar, 14)
  end
  ui_text(user_card, LocalPlayer.DisplayName or LocalPlayer.Name, 12, Theme.text,
    Enum.Font.GothamBold, UDim2.fromOffset(46, 12), UDim2.new(1, -56, 0, 16))
  ui_text(user_card, "Lifetime", 10, Theme.dim, Enum.Font.Gotham,
    UDim2.fromOffset(46, 29), UDim2.new(1, -56, 0, 12))

  local status_panel = make("Frame", {
    BackgroundColor3 = Theme.sidebar,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(222, 414),
    Size = UDim2.new(1, -236, 0, 52),
  }, main)
  corner(status_panel, 8)
  stroke(status_panel, Theme.stroke, 1, 0.6)
  STATUS_UI.left = ui_text(status_panel, "cbae / degrade", 10, Theme.dim, Enum.Font.Gotham,
    UDim2.fromOffset(14, 10), UDim2.new(0.6, 0, 0, 16))
  STATUS_UI.right = ui_text(status_panel, "fps --  |  targets 0", 10, Theme.dim, Enum.Font.Gotham,
    UDim2.new(0.4, 0, 10, 0), UDim2.new(0.6, -14, 0, 16), Enum.TextXAlignment.Right)

  -- toast stack host, top-right under the header
  toast_host = make("Frame", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.new(1, -232, 0, 58),
    Size = UDim2.fromOffset(232, 300),
    ZIndex = 80,
  }, main)
  local aim_tab = new_tab("Aimbot")
  local vis_tab = new_tab("Visuals")
  local misc_tab = new_tab("Miscellaneous")
  local scripts_tab = new_tab("Scripts")
  local settings_tab = new_tab("Settings")
  for _, tab in ipairs(tab_list) do
    tab.frame.Parent = content_host
  end

  card_open(aim_tab, "General", "Aimbot")
  row_toggle(aim_tab, "Enabled", function() return Config.aimbot.enabled end, function(v)
    Config.aimbot.enabled = v
    if not v then
      aim_held = false
      aim_toggle = false
      aim_state.target = nil
      aim_state.part = nil
    end
  end, function() return Config.aimbot.key end)
  row_keybind(aim_tab, "Aim key", function() return Config.aimbot.key end, function(v) Config.aimbot.key = v; aim_held = false; aim_toggle = false end, true)
  row_dropdown(aim_tab, "Key mode", { "Hold", "Toggle" }, function() return Config.aimbot.key_mode end, function(v) Config.aimbot.key_mode = v end)
  card_open(aim_tab, "Targeting", "Aimbot")
  row_slider(aim_tab, "FOV", 10, 600, 1, function() return Config.aimbot.fov end, function(v) Config.aimbot.fov = v end, "int")
  row_dropdown(aim_tab, "Target part", { "Head", "Torso", "Random" }, function() return Config.aimbot.target_part end, function(v) Config.aimbot.target_part = v; aim_state.target = nil; aim_state.random_target = nil; aim_state.random_part = nil end)
  row_slider(aim_tab, "Max distance", 50, 1500, 10, function() return Config.aimbot.max_distance end, function(v) Config.aimbot.max_distance = v end, "int")
  row_check(aim_tab, "Visible only", function() return Config.aimbot.visible_only end, function(v) Config.aimbot.visible_only = v end)
  row_check(aim_tab, "Team check", function() return Config.aimbot.team_check end, function(v) Config.aimbot.team_check = v end)
  row_slider(aim_tab, "Prediction", 0, 1, 0.05, function() return Config.aimbot.prediction end, function(v) Config.aimbot.prediction = v end, "dec")
  row_slider(aim_tab, "Reaction ms", 0, 500, 10, function() return Config.aimbot.reaction_ms end, function(v) Config.aimbot.reaction_ms = v end, "int")
  row_slider(aim_tab, "Switch delay ms", 0, 1000, 10, function() return Config.aimbot.switch_delay_ms end, function(v) Config.aimbot.switch_delay_ms = v end, "int")
  card_open(aim_tab, "Humanize", "Aimbot")
  row_slider(aim_tab, "Smoothness", 0, 100, 1, function() return Config.aimbot.smoothness end, function(v) Config.aimbot.smoothness = v end, "int")
  row_toggle(aim_tab, "Humanize", function() return Config.aimbot.humanize end, function(v) Config.aimbot.humanize = v end)
  row_slider(aim_tab, "Jitter", 0, 10, 0.5, function() return Config.aimbot.jitter end, function(v) Config.aimbot.jitter = v end, "dec1")
  row_toggle(aim_tab, "Show FOV", function() return Config.aimbot.show_fov end, function(v) Config.aimbot.show_fov = v end)
  row_color(aim_tab, "FOV color", function() return Config.aimbot.fov_color end, function(v) Config.aimbot.fov_color = v end)

  card_close(aim_tab)
  card_open(vis_tab, "Chams", "Visuals")
  row_toggle(vis_tab, "Enabled", function() return Config.esp.enabled end, function(v) Config.esp.enabled = v end)
  card_open(vis_tab, "Elements", "Visuals")
  row_toggle(vis_tab, "Box", function() return Config.esp.box end, function(v) Config.esp.box = v end)
  row_toggle(vis_tab, "Name", function() return Config.esp.name end, function(v) Config.esp.name = v end)
  row_toggle(vis_tab, "Equipped", function() return Config.esp.equip end, function(v) Config.esp.equip = v end)
  row_toggle(vis_tab, "Health", function() return Config.esp.health end, function(v) Config.esp.health = v end)
  row_toggle(vis_tab, "HP number", function() return Config.esp.hp end, function(v) Config.esp.hp = v end)
  row_toggle(vis_tab, "Distance", function() return Config.esp.distance end, function(v) Config.esp.distance = v end)
  row_toggle(vis_tab, "Tracer", function() return Config.esp.tracer end, function(v) Config.esp.tracer = v end)
  row_toggle(vis_tab, "Skeleton", function() return Config.esp.skeleton end, function(v) Config.esp.skeleton = v end)
  row_toggle(vis_tab, "Head dot", function() return Config.esp.head_dot end, function(v) Config.esp.head_dot = v end)
  card_open(vis_tab, "Filters", "Visuals")
  row_check(vis_tab, "Team check", function() return Config.esp.team_check end, function(v) Config.esp.team_check = v end)
  row_check(vis_tab, "Visible only", function() return Config.esp.visible_only end, function(v) Config.esp.visible_only = v end)
  row_slider(vis_tab, "Max distance", 50, 2000, 10, function() return Config.esp.max_distance end, function(v) Config.esp.max_distance = v end, "int")
  row_slider(vis_tab, "Update rate", 10, 60, 1, function() return Config.esp.update_rate end, function(v) Config.esp.update_rate = v end, "int")
  card_open(vis_tab, "Chams style", "Visuals")
  row_color(vis_tab, "Box color", function() return Config.esp.box_color end, function(v) Config.esp.box_color = v end)
  row_color(vis_tab, "Name color", function() return Config.esp.name_color end, function(v) Config.esp.name_color = v end)
  row_color(vis_tab, "Health color", function() return Config.esp.health_color end, function(v) Config.esp.health_color = v end)
  row_color(vis_tab, "Tracer color", function() return Config.esp.tracer_color end, function(v) Config.esp.tracer_color = v end)
  row_color(vis_tab, "Skeleton color", function() return Config.esp.skeleton_color end, function(v) Config.esp.skeleton_color = v end)
  row_dropdown(vis_tab, "Tracer origin", { "Bottom", "Mouse", "Center" }, function() return Config.esp.tracer_origin end, function(v) Config.esp.tracer_origin = v end)
  row_slider(vis_tab, "Thickness", 1, 4, 1, function() return Config.esp.thickness end, function(v) Config.esp.thickness = v end, "int")
  row_slider(vis_tab, "Text size", 10, 20, 1, function() return Config.esp.text_size end, function(v) Config.esp.text_size = v end, "int")

  card_open(vis_tab, "Chams", "Visuals")
  row_toggle(vis_tab, "Enabled", function() return Config.chams.enabled end, function(v) Config.chams.enabled = v end)
  row_dropdown(vis_tab, "Mode", { "Highlight", "Material" }, function() return Config.chams.mode end, function(v) Config.chams.mode = v; clear_chams() end)
  row_dropdown(vis_tab, "Parent", { "Lighting", "Camera" }, function() return Config.chams.parent end, function(v) Config.chams.parent = v; clear_chams() end)
  row_check(vis_tab, "Team check", function() return Config.chams.team_check end, function(v) Config.chams.team_check = v end)
  row_slider(vis_tab, "Max distance", 50, 2000, 10, function() return Config.chams.max_distance end, function(v) Config.chams.max_distance = v end, "int")
  row_slider(vis_tab, "Update rate", 5, 30, 1, function() return Config.chams.update_rate end, function(v) Config.chams.update_rate = v end, "int")
  card_open(vis_tab, "Chams style", "Visuals")
  row_color(vis_tab, "Fill color", function() return Config.chams.fill_color end, function(v) Config.chams.fill_color = v end)
  row_color(vis_tab, "Outline color", function() return Config.chams.outline_color end, function(v) Config.chams.outline_color = v end)
  row_color(vis_tab, "Hidden fill", function() return Config.chams.hidden_fill_color end, function(v) Config.chams.hidden_fill_color = v end)
  row_color(vis_tab, "Hidden outline", function() return Config.chams.hidden_outline_color end, function(v) Config.chams.hidden_outline_color = v end)
  row_slider(vis_tab, "Fill transparency", 0, 1, 0.05, function() return Config.chams.fill_transparency end, function(v) Config.chams.fill_transparency = v end, "dec")
  row_slider(vis_tab, "Outline transparency", 0, 1, 0.05, function() return Config.chams.outline_transparency end, function(v) Config.chams.outline_transparency = v end, "dec")
  row_check(vis_tab, "Visible check", function() return Config.chams.visible_check end, function(v) Config.chams.visible_check = v end)
  row_dropdown(vis_tab, "Depth mode", { "Always", "Occluded" }, function() return Config.chams.depth_mode end, function(v) Config.chams.depth_mode = v end)

  card_close(vis_tab)
  card_open(misc_tab, "Freecam", "Miscellaneous")
  row_toggle(misc_tab, "Enabled", function() return Config.freecam.enabled end, function(v)
    Config.freecam.enabled = v
    if v then
      start_freecam()
    else
      stop_freecam()
    end
  end, function() return Config.freecam.key end)
  row_keybind(misc_tab, "Freecam key", function() return Config.freecam.key end, function(v) Config.freecam.key = v; stop_freecam() end)
  row_slider(misc_tab, "Speed", 10, 300, 5, function() return Config.freecam.speed end, function(v) Config.freecam.speed = v end, "int")
  row_slider(misc_tab, "Sensitivity", 0.05, 1, 0.05, function() return Config.freecam.sensitivity end, function(v) Config.freecam.sensitivity = v end, "dec")
  row_note(misc_tab, "WASD moves, Space/Ctrl up/down, Shift boosts. Character movement locks while freecam is active.")

  card_open(misc_tab, "Zoom", "Miscellaneous")
  row_toggle(misc_tab, "Enabled", function() return Config.zoom.enabled end, function(v) Config.zoom.enabled = v end, function() return Config.zoom.key end)
  row_keybind(misc_tab, "Zoom key", function() return Config.zoom.key end, function(v) Config.zoom.key = v end, true)
  row_slider(misc_tab, "Zoom FOV", 10, 80, 1, function() return Config.zoom.fov end, function(v) Config.zoom.fov = v end, "int")
  row_slider(misc_tab, "Smoothness", 0, 100, 1, function() return Config.zoom.smoothness end, function(v) Config.zoom.smoothness = v end, "int")

  card_open(misc_tab, "Recoil", "Miscellaneous")
  row_toggle(misc_tab, "No recoil", function() return Config.recoil.enabled end, function(v) Config.recoil.enabled = v; RECOIL["until"] = 0 end)
  row_slider(misc_tab, "Strength", 0, 100, 5, function() return Config.recoil.strength end, function(v) Config.recoil.strength = v end, "int")
  row_slider(misc_tab, "Window ms", 50, 500, 10, function() return Config.recoil.window end, function(v) Config.recoil.window = v end, "int")
  row_note(misc_tab, "No recoil cancels camera pitch/yaw kick after a shot. Server-side spread is untouched.")

  card_open(misc_tab, "World", "Miscellaneous")
  row_toggle(misc_tab, "Full bright", function() return Config.misc.full_bright end, function(v)
    Config.misc.full_bright = v
    set_full_bright(v)
  end)
  row_note(misc_tab, "Locks Lighting.Brightness/Ambient/OutdoorAmbient and disables GlobalShadow. Original values are restored when you turn it off.")

  card_close(misc_tab)
  card_open(settings_tab, "Interface", "Settings")
  row_keybind(settings_tab, "Menu key", function() return Config.ui.key end, function(v) Config.ui.key = v end)
  row_toggle(settings_tab, "Auto-save", function() return Config.ui.auto_save end, function(v) Config.ui.auto_save = v end)
  row_color(settings_tab, "Accent color", function() return theme_accent end, function(v)
    set_accent(v)
  end)
  row_note(settings_tab, "Accent is live - it repaints the whole menu and is remembered in spark/accent.txt.")
  card_close(settings_tab)
  card_open(scripts_tab, "Config", "Scripts")
  row_action(scripts_tab, "Save now", "save", function()
    if not save_config then return end
    notify("Config saved", "spark/config.json written", save_config(true) and "ok" or "err")
  end)
  row_action(scripts_tab, "Load file", "load", function()
    if not load_config then return end
    local ok = load_config(true)
    notify("Config " .. (ok and "loaded" or "missing"), ok and "spark/config.json read back" or "no config file found", ok and "ok" or "warn")
  end)
  row_action(scripts_tab, "Reset defaults", "reset", function()
    if not reset_config then return end
    reset_config()
    notify("Defaults restored", "every module back to factory settings", "warn")
  end)
  card_open(scripts_tab, "Session", "Scripts")
  row_action(scripts_tab, "Disable all modules", "disable", function()
    Config.aimbot.enabled = false
    Config.esp.enabled = false
    Config.chams.enabled = false
    
    Config.freecam.enabled = false
    Config.zoom.enabled = false
    Config.recoil.enabled = false
    aim_held = false
    aim_toggle = false
    aim_state.target = nil
    aim_state.part = nil
    RECOIL["until"] = 0
    stop_freecam()
    refresh_all()
    mark_dirty()
    notify("Modules disabled", "aimbot, esp, chams, freecam, zoom and recoil are off", "warn")
  end)
  row_action(scripts_tab, "Unload script", "unload", function()
    notify("Spark unloaded", "the script is gone from this session", "err")
    if genv.spark and genv.spark.unload then genv.spark.unload() end
  end)
  row_note(scripts_tab, "Solara / DEGRADE. ESP is Drawing-only; chams are client-visible and can be scanned by a determined AC. Movement is untouched.")

  card_close(scripts_tab)
  UI.list(tab_bar, 4)
  UI.padding(tab_bar, 0, 0, 0, 0)
  for _, tab in ipairs(tab_list) do
    local btn = make("TextButton", {
      BackgroundColor3 = Theme.chip,
      BorderSizePixel = 0,
      AutoButtonColor = false,
      Text = "",
      LayoutOrder = #tab_buttons + 1,
      Size = UDim2.new(1, 0, 0, 28),
    }, tab_bar)
    corner(btn, 6)
    hover_fx(btn, Theme.chip, Theme.nav_active, Theme.dim, Theme.subtext)
    local icon_host = place_icon(btn, tab.name, UDim2.fromOffset(16, 16),
      UDim2.fromOffset(9, 6), Theme.dim, 2)
    ui_text(btn, tab.name, 11, Theme.dim, Enum.Font.Gotham,
      UDim2.fromOffset(32, 0), UDim2.new(1, -36, 1, 0))
    tab_buttons[#tab_buttons + 1] = {
      name = tab.name,
      button = btn,
      icon_host = icon_host,
      label = btn:FindFirstChild("TextLabel"),
    }
    btn.MouseButton1Click:Connect(function()
      switch_tab(tab.name)
    end)
  end

  local minimized = false
  local minimized_size = UDim2.fromOffset(740, 52)
  local full_size = UDim2.fromOffset(740, 480)
  local function set_minimized(state)
    if minimized == state then return end
    minimized = state
    local target = state and minimized_size or full_size
    sidebar.Visible = not state
    content_host.Visible = not state
    user_card.Visible = not state
    status_panel.Visible = not state
    min_btn.Text = state and "+" or "-"
    safe_tween(main, TWEEN_SLOW, { Size = target })
    task.delay(state and 0 or 0.16, function()
      if main.Parent and not unloaded then
        main.Size = target
      end
    end)
  end
  min_btn.MouseButton1Click:Connect(function()
    set_minimized(not minimized)
  end)
  close_btn.MouseButton1Click:Connect(function()
    if genv.spark and genv.spark.unload then genv.spark.unload() end
  end)

  local dragging = false
  local drag_offset = Vector2.new(0, 0)
  topbar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
      dragging = true
      local pos = Vector2.new(input.Position.X, input.Position.Y)
      drag_offset = pos - main.AbsolutePosition
    end
  end)
  connect(UserInputService.InputChanged, function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
      local pos = Vector2.new(input.Position.X, input.Position.Y)
      main.Position = UDim2.fromOffset(pos.X - drag_offset.X, pos.Y - drag_offset.Y)
    end
  end)
  connect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
      dragging = false
    end
  end)

  switch_tab("Aimbot")
  refresh_all = function()
    for _, fn in ipairs(refreshers) do
      pcall(fn)
    end
  end
  toggle_gui = function()
    gui_open = not gui_open
    if gui_open then
      -- ease in instead of a hard cut, then bring the cards up
      main.Visible = true
      main.Size = UDim2.fromOffset(706, 446)
      main.BackgroundTransparency = 0.4
      safe_tween(main, TWEEN_SLOW, { Size = full_size, BackgroundTransparency = 0 })
      reveal_cards(find_tab_obj(TAB_STATE.active))
    else
      main.Visible = false
      close_popup()
    end
  end
  return gui
end

local function ensure_fov()
  if fov_circle then return fov_circle end
  if not Drawing then return nil end
  local ok, circle = pcall(function()
    return Drawing.new("Circle")
  end)
  if not ok or not circle then return nil end
  circle.Visible = false
  circle.Thickness = 1
  circle.Transparency = 0.5
  circle.Color = Theme.accent
  fov_circle = circle
  return circle
end

local function aimbot_active()
  if unloaded or not Config.aimbot.enabled or FC.active then return false end
  if text_focused() then return false end
  -- keyboard binds keep hold/toggle; mouse binds are tracked by signal
  if not bind_is_mouse(Config.aimbot.key) then
    if Config.aimbot.key_mode == "Toggle" then
      return aim_toggle
    end
    if aim_held then return true end
  end
  return bind_live(Config.aimbot.key)
end

local function aim_part_for(player, char, root)
  local mode = Config.aimbot.target_part
  if mode == "Torso" then
    return char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso") or root
  end
  if mode == "Random" then
    if aim_state.random_target ~= player or not aim_state.random_part or not aim_state.random_part.Parent then
      local pick = char:FindFirstChild(AIM_CANDIDATES[math.random(1, #AIM_CANDIDATES)])
      aim_state.random_target = player
      aim_state.random_part = pick or root
    end
    return aim_state.random_part
  end
  return char:FindFirstChild("Head") or root
end

local function find_aim_target()
  local cam = get_camera()
  if not cam then return nil end
  local center = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
  local best_player, best_part, best_score = nil, nil, Config.aimbot.fov
  for _, player in ipairs(Players:GetPlayers()) do
    if player ~= LocalPlayer and passes_team(player, Config.aimbot.team_check) then
      local char, hum, root = get_character(player)
      if char and hum and root then
        local dist = (root.Position - cam.CFrame.Position).Magnitude
        if dist <= Config.aimbot.max_distance then
          local part = aim_part_for(player, char, root)
          if part and part.Parent then
            local screen = project(cam, part.Position)
            if screen then
              local score = (screen - center).Magnitude
              if score <= best_score then
                if not Config.aimbot.visible_only or is_visible(part) then
                  best_player, best_part, best_score = player, part, score
                end
              end
            end
          end
        end
      end
    end
  end
  return best_player, best_part
end

local function update_aimbot(dt)
  if dt <= 0 then dt = 1 / 60 end
  if not Config.aimbot.enabled then
    if fov_circle then fov_circle.Visible = false end
    aim_state.target = nil
    aim_state.part = nil
    return
  end
  if FC.active then
    if fov_circle then fov_circle.Visible = false end
    aim_state.target = nil
    aim_state.part = nil
    return
  end
  local cam = get_camera()
  local circle = ensure_fov()
  local active = aimbot_active()
  if circle and cam then
    circle.Visible = Config.aimbot.show_fov and true or false
    circle.Position = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
    circle.Radius = Config.aimbot.fov
    circle.Color = Config.aimbot.fov_color
    circle.Thickness = 1
    circle.Transparency = active and 0.35 or 0.7
  end
  if not cam or not active then
    aim_state.target = nil
    aim_state.part = nil
    return
  end
  local target, part = find_aim_target()
  local now = os.clock()
  if target ~= aim_state.target then
    aim_state.target = target
    aim_state.part = part
    aim_state.since = now
  elseif part then
    aim_state.part = part
  end
  if not target or not part or not part.Parent then return end
  local delay = math.max(Config.aimbot.reaction_ms, Config.aimbot.switch_delay_ms) / 1000
  if now - aim_state.since < delay then return end
  local aim_pos = part.Position
  local vel = part.AssemblyLinearVelocity or part.Velocity
  if vel then
    aim_pos = aim_pos + vel * (Config.aimbot.prediction * 0.05)
  end
  if Config.aimbot.humanize then
    local dist = (aim_pos - cam.CFrame.Position).Magnitude
    local scale = Config.aimbot.jitter * dist / 1000
    if scale > 0 then
      aim_pos = aim_pos + Vector3.new(
        (math.random() * 2 - 1) * scale,
        (math.random() * 2 - 1) * scale,
        (math.random() * 2 - 1) * scale
      )
    end
  end
  if (aim_pos - cam.CFrame.Position).Magnitude < 0.2 then return end
  local desired = CFrame.lookAt(cam.CFrame.Position, aim_pos)
  local smooth = clamp(Config.aimbot.smoothness / 100, 0.01, 0.99)
  local alpha = 1 - smooth ^ (dt * 30)
  if Config.aimbot.humanize then
    alpha = alpha * (0.85 + math.random() * 0.3)
  end
  alpha = clamp(alpha, 0.01, 1)
  cam.CFrame = cam.CFrame:Lerp(desired, alpha)
end

local R15_PAIRS = {
  { "Head", "UpperTorso" },
  { "UpperTorso", "LowerTorso" },
  { "UpperTorso", "LeftUpperArm" },
  { "LeftUpperArm", "LeftLowerArm" },
  { "LeftLowerArm", "LeftHand" },
  { "UpperTorso", "RightUpperArm" },
  { "RightUpperArm", "RightLowerArm" },
  { "RightLowerArm", "RightHand" },
  { "LowerTorso", "LeftUpperLeg" },
  { "LeftUpperLeg", "LeftLowerLeg" },
  { "LeftLowerLeg", "LeftFoot" },
  { "LowerTorso", "RightUpperLeg" },
  { "RightUpperLeg", "RightLowerLeg" },
  { "RightLowerLeg", "RightFoot" },
}
local R6_PAIRS = {
  { "Head", "Torso" },
  { "Torso", "Left Arm" },
  { "Torso", "Right Arm" },
  { "Torso", "Left Leg" },
  { "Torso", "Right Leg" },
}

local ESP_DRAWINGS = { "box", "health_bg", "health_fill", "name_text", "equip_text", "hp_text", "dist_text", "tracer", "head_dot" }

local function create_esp()
  if not Drawing then return nil end
  local ok, obj = pcall(function()
    local o = {}
    o.box = Drawing.new("Square")
    o.box.Filled = false
    o.box.Visible = false
    o.box.Thickness = 1
    o.health_bg = Drawing.new("Square")
    o.health_bg.Filled = true
    o.health_bg.Thickness = 0
    o.health_bg.Color = Color3.new(0, 0, 0)
    o.health_bg.Transparency = 0.55
    o.health_bg.Visible = false
    o.health_fill = Drawing.new("Square")
    o.health_fill.Filled = true
    o.health_fill.Thickness = 0
    o.health_fill.Visible = false
    o.name_text = Drawing.new("Text")
    o.name_text.Center = true
    o.name_text.Outline = true
    o.name_text.OutlineColor = Color3.new(0, 0, 0)
    o.name_text.Font = Drawing.Fonts.UI
    o.name_text.Visible = false
    o.equip_text = Drawing.new("Text")
    o.equip_text.Center = true
    o.equip_text.Outline = true
    o.equip_text.OutlineColor = Color3.new(0, 0, 0)
    o.equip_text.Font = Drawing.Fonts.UI
    o.equip_text.Visible = false
    o.hp_text = Drawing.new("Text")
    o.hp_text.Center = true
    o.hp_text.Outline = true
    o.hp_text.OutlineColor = Color3.new(0, 0, 0)
    o.hp_text.Font = Drawing.Fonts.UI
    o.hp_text.Visible = false
    o.dist_text = Drawing.new("Text")
    o.dist_text.Center = true
    o.dist_text.Outline = true
    o.dist_text.OutlineColor = Color3.new(0, 0, 0)
    o.dist_text.Font = Drawing.Fonts.UI
    o.dist_text.Visible = false
    o.tracer = Drawing.new("Line")
    o.tracer.Visible = false
    o.tracer.Thickness = 1
    o.head_dot = Drawing.new("Circle")
    o.head_dot.Filled = true
    o.head_dot.Thickness = 0
    o.head_dot.Visible = false
    o.skeleton = {}
    return o
  end)
  if not ok then return nil end
  return obj
end

local function destroy_esp(o)
  if not o then return end
  for _, key in ipairs(ESP_DRAWINGS) do
    if o[key] then
      pcall(function()
        o[key]:Remove()
      end)
    end
  end
  for _, line in ipairs(o.skeleton or {}) do
    pcall(function()
      line:Remove()
    end)
  end
end

local function hide_esp(o)
  if not o then return end
  for _, key in ipairs(ESP_DRAWINGS) do
    if o[key] then o[key].Visible = false end
  end
  for _, line in ipairs(o.skeleton or {}) do
    line.Visible = false
  end
end

local function clear_esp()
  for _, o in pairs(esp_cache) do
    destroy_esp(o)
  end
  esp_cache = {}
end

local function ensure_skeleton_line(o, index)
  while #o.skeleton < index do
    local ok, line = pcall(function()
      return Drawing.new("Line")
    end)
    if not ok or not line then return nil end
    line.Visible = false
    line.Thickness = 1
    line.Transparency = 1
    o.skeleton[#o.skeleton + 1] = line
  end
  return o.skeleton[index]
end

local function update_esp(dt)
  if not Config.esp.enabled then
    if next(esp_cache) then clear_esp() end
    RATE.targets = 0
    return
  end
  RATE.esp = RATE.esp + dt
  local interval = 1 / clamp(Config.esp.update_rate, 5, 60)
  if RATE.esp < interval then return end
  RATE.esp = 0
  local cam = get_camera()
  if not cam then return end
  local seen = {}
  local count = 0
  for _, player in ipairs(Players:GetPlayers()) do
    if player ~= LocalPlayer and passes_team(player, Config.esp.team_check) then
      local char, hum, root = get_character(player)
      if char and hum and root then
        local dist = (root.Position - cam.CFrame.Position).Magnitude
        if dist <= Config.esp.max_distance then
          local o = esp_cache[player]
          if not o then
            o = create_esp()
            esp_cache[player] = o
          end
          if o then
            local head = char:FindFirstChild("Head")
            local head_size = 1
            if head and head.Size then head_size = head.Size.Y end
            local top_world = (head and head.Position or root.Position) + Vector3.new(0, head_size / 2 + 0.2, 0)
            local bottom_world = root.Position - Vector3.new(0, 2.6, 0)
            local top = project(cam, top_world)
            local bottom = project(cam, bottom_world)
            if top and bottom then
              local h = bottom.Y - top.Y
              if h >= 6 then
                local visible = true
                if Config.esp.visible_only then
                  visible = is_visible(head or root)
                end
                if visible then
                  seen[player] = true
                  count = count + 1
                  local w = h * 0.55
                  local x = (top.X + bottom.X) / 2 - w / 2
                  local y = top.Y
                  o.box.Visible = Config.esp.box and true or false
                  if Config.esp.box then
                    o.box.Position = Vector2.new(x, y)
                    o.box.Size = Vector2.new(w, h)
                    o.box.Color = Config.esp.box_color
                    o.box.Thickness = Config.esp.thickness
                    o.box.Transparency = 0
                  end
                  o.health_bg.Visible = Config.esp.health and true or false
                  o.health_fill.Visible = Config.esp.health and true or false
                  if Config.esp.health then
                    local pct = clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
                    o.health_bg.Position = Vector2.new(x - 6, y)
                    o.health_bg.Size = Vector2.new(3, h)
                    o.health_bg.Transparency = 0.55
                    o.health_fill.Position = Vector2.new(x - 6, y + h * (1 - pct))
                    o.health_fill.Size = Vector2.new(3, h * pct)
                    o.health_fill.Color = Config.esp.health_color
                    o.health_fill.Transparency = 0
                  end
                  o.name_text.Visible = Config.esp.name and true or false
                  if Config.esp.name then
                    o.name_text.Text = player.DisplayName or player.Name
                    o.name_text.Position = Vector2.new(x + w / 2, y - Config.esp.text_size - 4)
                    o.name_text.Size = Config.esp.text_size
                    o.name_text.Color = Config.esp.name_color
                    o.name_text.Transparency = 0
                  end
                  -- what they are holding, stacked one line above the name
                  o.equip_text.Visible = Config.esp.equip and true or false
                  if Config.esp.equip then
                    o.equip_text.Text = "[" .. equipped_name(char) .. "]"
                    o.equip_text.Position = Vector2.new(x + w / 2,
                      y - Config.esp.text_size * 2 - 8)
                    o.equip_text.Size = math.max(9, Config.esp.text_size - 2)
                    o.equip_text.Color = Config.esp.name_color
                    o.equip_text.Transparency = 0
                  end
                  -- numeric health tucked beside the bar
                  o.hp_text.Visible = Config.esp.hp and true or false
                  if Config.esp.hp then
                    o.hp_text.Text = string.format("%d", math.floor(hum.Health + 0.5))
                    o.hp_text.Position = Vector2.new(x - 20, y + h / 2)
                    o.hp_text.Size = math.max(9, Config.esp.text_size - 2)
                    o.hp_text.Color = hum.Health <= (hum.MaxHealth * 0.35)
                      and Config.esp.health_color or Config.esp.name_color
                    o.hp_text.Transparency = 0
                  end
                  o.dist_text.Visible = Config.esp.distance and true or false
                  if Config.esp.distance then
                    o.dist_text.Text = string.format("%dm", math.floor(dist + 0.5))
                    o.dist_text.Position = Vector2.new(x + w / 2, y + h + 2)
                    o.dist_text.Size = math.max(10, Config.esp.text_size - 2)
                    o.dist_text.Color = Config.esp.name_color
                    o.dist_text.Transparency = 0
                  end
                  o.tracer.Visible = Config.esp.tracer and true or false
                  if Config.esp.tracer then
                    local origin
                    if Config.esp.tracer_origin == "Mouse" then
                      local m = UserInputService:GetMouseLocation()
                      origin = Vector2.new(m.X, m.Y)
                    elseif Config.esp.tracer_origin == "Center" then
                      origin = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
                    else
                      origin = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y)
                    end
                    o.tracer.From = origin
                    o.tracer.To = Vector2.new(x + w / 2, y + h / 2)
                    o.tracer.Color = Config.esp.tracer_color
                    o.tracer.Thickness = Config.esp.thickness
                    o.tracer.Transparency = 0
                  end
                  o.head_dot.Visible = false
                  if Config.esp.head_dot and head then
                    local hp = project(cam, head.Position)
                    if hp then
                      o.head_dot.Visible = true
                      o.head_dot.Position = hp
                      o.head_dot.Radius = 3
                      o.head_dot.Color = Config.esp.box_color
                      o.head_dot.Transparency = 0
                    end
                  end
                  if Config.esp.skeleton then
                    local pairs_list = char:FindFirstChild("UpperTorso") and R15_PAIRS or R6_PAIRS
                    local used = 0
                    for _, pair in ipairs(pairs_list) do
                      local a = char:FindFirstChild(pair[1])
                      local b = char:FindFirstChild(pair[2])
                      if a and b then
                        local pa = project(cam, a.Position)
                        local pb = project(cam, b.Position)
                        if pa and pb then
                          used = used + 1
                          local line = ensure_skeleton_line(o, used)
                          if line then
                            line.Visible = true
                            line.From = pa
                            line.To = pb
                            line.Color = Config.esp.skeleton_color
                            line.Thickness = Config.esp.thickness
                            line.Transparency = 0
                          end
                        end
                      end
                    end
                    for i = used + 1, #o.skeleton do
                      o.skeleton[i].Visible = false
                    end
                  else
                    for _, line in ipairs(o.skeleton) do
                      line.Visible = false
                    end
                  end
                else
                  hide_esp(o)
                end
              else
                hide_esp(o)
              end
            else
              hide_esp(o)
            end
          end
        end
      end
    end
  end
  for player, o in pairs(esp_cache) do
    if not seen[player] then hide_esp(o) end
  end
  RATE.targets = count
end

local function restore_material(o)
  for part, original in pairs(o.originals or {}) do
    if part and part.Parent then
      pcall(function()
        part.Material = original.material
        part.Color = original.color
      end)
    end
  end
  o.originals = nil
end

local function destroy_cham(player)
  local o = cham_cache[player]
  if not o then return end
  if o.highlight then
    pcall(function()
      o.highlight:Destroy()
    end)
  end
  restore_material(o)
  cham_cache[player] = nil
end

clear_chams = function()
  for player in pairs(cham_cache) do
    destroy_cham(player)
  end
end

local function create_cham(player, char)
  local o = { character = char, originals = {} }
  if Config.chams.mode == "Highlight" then
    local ok, highlight = pcall(function()
      local h = Instance.new("Highlight")
      h.Name = random_string(12)
      h.Adornee = char
      h.FillColor = Config.chams.fill_color
      h.OutlineColor = Config.chams.outline_color
      h.FillTransparency = Config.chams.fill_transparency
      h.OutlineTransparency = Config.chams.outline_transparency
      if Enum.HighlightDepthMode then
        h.DepthMode = Config.chams.depth_mode == "Occluded"
          and Enum.HighlightDepthMode.Occluded
          or Enum.HighlightDepthMode.AlwaysOnTop
      end
      local parent_inst = Config.chams.parent == "Camera"
        and (get_camera() or workspace)
        or Lighting
      h.Parent = parent_inst
      return h
    end)
    if ok and highlight then
      o.highlight = highlight
    end
  end
  if Config.chams.mode == "Material" then
    for _, descendant in ipairs(char:GetDescendants()) do
      if descendant:IsA("BasePart") then
        o.originals[descendant] = { material = descendant.Material, color = descendant.Color }
        pcall(function()
          descendant.Material = Enum.Material.ForceField
          descendant.Color = Config.chams.fill_color
        end)
      end
    end
  end
  cham_cache[player] = o
end

local function update_chams(dt)
  if not Config.chams.enabled then
    if next(cham_cache) then clear_chams() end
    return
  end
  RATE.chams = RATE.chams + dt
  local interval = 1 / clamp(Config.chams.update_rate, 5, 30)
  if RATE.chams < interval then return end
  RATE.chams = 0
  local cam = get_camera()
  if not cam then return end
  local seen = {}
  for _, player in ipairs(Players:GetPlayers()) do
    if player ~= LocalPlayer and passes_team(player, Config.chams.team_check) then
      local char, hum, root = get_character(player)
      if char and hum and root then
        local dist = (root.Position - cam.CFrame.Position).Magnitude
        if dist <= Config.chams.max_distance then
          local o = cham_cache[player]
          if not o or o.character ~= char then
            destroy_cham(player)
            create_cham(player, char)
            o = cham_cache[player]
          end
          if o then
            seen[player] = true
            local visible = true
            if Config.chams.visible_check then
              visible = is_visible(char:FindFirstChild("Head") or root)
            end
            local fill = visible and Config.chams.fill_color or Config.chams.hidden_fill_color
            local outline = visible and Config.chams.outline_color or Config.chams.hidden_outline_color
            if o.highlight then
              if Config.chams.parent == "Camera" then
                local cam_now = get_camera()
                if cam_now and o.highlight.Parent ~= cam_now then
                  o.highlight.Parent = cam_now
                end
              end
              o.highlight.FillColor = fill
              o.highlight.OutlineColor = outline
              o.highlight.FillTransparency = Config.chams.fill_transparency
              o.highlight.OutlineTransparency = Config.chams.outline_transparency
              if Enum.HighlightDepthMode then
                o.highlight.DepthMode = Config.chams.depth_mode == "Occluded"
                  and Enum.HighlightDepthMode.Occluded
                  or Enum.HighlightDepthMode.AlwaysOnTop
              end
            end
            for part in pairs(o.originals) do
              if part.Parent then
                pcall(function()
                  part.Color = fill
                end)
              end
            end
          end
        else
          destroy_cham(player)
        end
      else
        destroy_cham(player)
      end
    else
      destroy_cham(player)
    end
  end
  for player in pairs(cham_cache) do
    if not seen[player] then
      destroy_cham(player)
    end
  end
end

local function arm_recoil()
  if Config.recoil.enabled then
    RECOIL["until"] = math.max(RECOIL["until"], os.clock() + Config.recoil.window / 1000)
  end
end

stop_freecam = function()
  if not FC.active then return end
  FC.active = false
  local cam = get_camera()
  if cam and FC.saved_type ~= nil then
    pcall(function()
      cam.CameraType = FC.saved_type
    end)
  end
  pcall(function()
    if FC.saved_mouse ~= nil then
      UserInputService.MouseBehavior = FC.saved_mouse
    end
    if FC.saved_icon ~= nil then
      UserInputService.MouseIconEnabled = FC.saved_icon
    end
  end)
  local char = LocalPlayer.Character
  local hum = char and char:FindFirstChildOfClass("Humanoid")
  if hum then
    pcall(function()
      if FC.saved_speed ~= nil then hum.WalkSpeed = FC.saved_speed end
      if FC.saved_jump_power ~= nil then hum.JumpPower = FC.saved_jump_power end
      if FC.saved_jump_height ~= nil then hum.JumpHeight = FC.saved_jump_height end
    end)
  end
  FC.saved_type = nil
  FC.saved_mouse = nil
  FC.saved_icon = nil
  FC.saved_speed = nil
  FC.saved_jump_power = nil
  FC.saved_jump_height = nil
  RECOIL.prev_pitch = nil
  RECOIL.prev_yaw = nil
end

start_freecam = function()
  if FC.active or unloaded or not Config.freecam.enabled then return end
  local cam = get_camera()
  if not cam then return end
  if gui_open and toggle_gui then
    toggle_gui()
  end
  FC.active = true
  FC.pos = cam.CFrame.Position
  local ok, rx, ry = pcall(function()
    return cam.CFrame:ToOrientation()
  end)
  FC.pitch = ok and rx or 0
  FC.yaw = ok and ry or 0
  FC.saved_type = cam.CameraType
  FC.saved_mouse = UserInputService.MouseBehavior
  FC.saved_icon = UserInputService.MouseIconEnabled
  pcall(function()
    cam.CameraType = Enum.CameraType.Scriptable
  end)
  pcall(function()
    UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
  end)
  pcall(function()
    UserInputService.MouseIconEnabled = false
  end)
  local char = LocalPlayer.Character
  local hum = char and char:FindFirstChildOfClass("Humanoid")
  if hum then
    FC.saved_speed = hum.WalkSpeed
    FC.saved_jump_power = hum.JumpPower
    FC.saved_jump_height = hum.JumpHeight
    pcall(function()
      hum.WalkSpeed = 0
      hum.JumpPower = 0
      hum.JumpHeight = 0
    end)
  end
end

toggle_freecam = function()
  if FC.active then
    stop_freecam()
  else
    start_freecam()
  end
end

local function update_freecam(dt)
  if not FC.active then return end
  if not Config.freecam.enabled or unloaded then
    stop_freecam()
    return
  end
  local cam = get_camera()
  if not cam then
    stop_freecam()
    return
  end
  local function down(key)
    local ok, value = pcall(function()
      return UserInputService:IsKeyDown(key)
    end)
    return ok and value and true or false
  end
  local look = CFrame.fromEulerAnglesYXZ(FC.pitch, FC.yaw, 0)
  local move = Vector3.new(0, 0, 0)
  if not text_focused() then
    if down(Enum.KeyCode.W) then move = move + look.LookVector end
    if down(Enum.KeyCode.S) then move = move - look.LookVector end
    if down(Enum.KeyCode.D) then move = move + look.RightVector end
    if down(Enum.KeyCode.A) then move = move - look.RightVector end
    if down(Enum.KeyCode.Space) then move = move + Vector3.new(0, 1, 0) end
    if down(Enum.KeyCode.LeftControl) then move = move - Vector3.new(0, 1, 0) end
  end
  if move.Magnitude > 0 then
    move = move.Unit
  end
  local speed = Config.freecam.speed
  if down(Enum.KeyCode.LeftShift) then
    speed = speed * 3
  end
  FC.pos = FC.pos + move * speed * dt
  cam.CFrame = CFrame.new(FC.pos) * look
end

update_zoom = function(dt)
  local cam = get_camera()
  if not Config.zoom.enabled or unloaded then
    if ZM.restoring and cam and ZM.base_fov then
      pcall(function()
        cam.FieldOfView = ZM.base_fov
      end)
    end
    ZM.active = false
    ZM.restoring = false
    ZM.base_fov = nil
    ZM.prev_key = false
    return
  end

  -- edge detect the bind: tracked from input signals, not executor polling
  local key_down = false
  if cam then
    local ok, down = pcall(function()
      if text_focused() then return false end
      return bind_live(Config.zoom.key)
    end)
    key_down = ok and down and true or false
  end
  local pressed = key_down and not ZM.prev_key
  local released = ZM.prev_key and not key_down
  ZM.prev_key = key_down

  if pressed then
    ZM.active = true
    ZM.restoring = false
    ZM.restore_start = 0
    ZM.base_fov = cam and cam.FieldOfView or 70
  elseif released then
    ZM.active = false
    if cam and ZM.base_fov then
      ZM.restoring = true
      ZM.restore_start = os.clock()
    else
      ZM.base_fov = nil
    end
  end

  if not cam then
    ZM.base_fov = nil
    return
  end

  local smooth = clamp(Config.zoom.smoothness / 100, 0.01, 0.99)
  local alpha = 1 - smooth ^ (dt * 30)
  -- the game rewrites FieldOfView when a weapon is equipped and while it is
  -- aimed (ADS). detect that external write and take the value back, otherwise
  -- zoom silently does nothing the moment you hold a gun.
  local function override(next_want)
    local cur = cam.FieldOfView
    -- we wrote last_set last frame, so anything else means someone else owns FOV
    if ZM.last_set ~= nil and math.abs(cur - ZM.last_set) > 0.05 then
      ZM.last_set = next_want
      cam.FieldOfView = next_want
      return
    end
    ZM.last_set = cur + (next_want - cur) * alpha
    cam.FieldOfView = ZM.last_set
  end
  if ZM.active then
    override(Config.zoom.fov)
  elseif ZM.restoring then
    local base = ZM.base_fov or cam.FieldOfView
    override(base)
    local settled = math.abs(cam.FieldOfView - base) < 0.05
    local timed_out = ZM.restore_start > 0 and (os.clock() - ZM.restore_start) > 0.75
    if settled or timed_out then
      cam.FieldOfView = base
      ZM.restoring = false
      ZM.base_fov = nil
      ZM.last_set = nil
    end
  else
    ZM.last_set = nil
  end
end

update_recoil = function(dt)
  local cam = get_camera()
  if not cam then return end
  local ok, rx, ry = pcall(function()
    return cam.CFrame:ToOrientation()
  end)
  if not ok then return end
  if not Config.recoil.enabled or FC.active or unloaded or aimbot_active() then
    RECOIL.debt = 0
    return
  end

  local now = os.clock()
  local firing = now < RECOIL["until"]
  if not firing then
    local ok2, down = pcall(function()
      return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
    end)
    firing = ok2 and down and true or false
  end
  if not firing then
    RECOIL.debt = math.max(RECOIL.debt - dt * 6, 0)
    return
  end

  -- only vertical kick counts as recoil. yaw is never touched, so left/right
  -- looking stays fully responsive.
  local dp = rx - RECOIL.prev_pitch
  local mouse_pitch = MOUSE_ACC.dy / 260
  local strength = clamp(Config.recoil.strength / 100, 0, 1)

  RECOIL.debt = RECOIL.debt + math.max(dp - mouse_pitch, 0)
  RECOIL.debt = math.max(RECOIL.debt, 0)
  if RECOIL.debt > 1.5 then RECOIL.debt = 1.5 end

  local pull = math.min(RECOIL.debt * strength, math.max(dp - mouse_pitch, 0))
  pull = math.max(pull, 0)
  if pull > 0.0002 then
    local pos = cam.CFrame.Position
    cam.CFrame = CFrame.new(pos) * CFrame.fromEulerAnglesYXZ(rx - pull, ry, 0)
  end
end

local function recoil_snapshot()
  local cam = get_camera()
  if not cam then
    RECOIL.prev_pitch = nil
    RECOIL.prev_yaw = nil
    return
  end
  local ok, rx, ry = pcall(function()
    return cam.CFrame:ToOrientation()
  end)
  if ok then
    RECOIL.prev_pitch = rx
    RECOIL.prev_yaw = ry
  else
    RECOIL.prev_pitch = nil
    RECOIL.prev_yaw = nil
  end
end

local function reset_recoil_state()
  RECOIL.debt = 0
  RECOIL["until"] = 0
  RECOIL.prev_pitch = nil
  RECOIL.prev_yaw = nil
end

local function hook_tool(tool)
  if not tool or hooked_tools[tool] then return end
  hooked_tools[tool] = true
  connect(tool.Activated, function()
    if unloaded then return end
    local now = os.clock()
    if now - RATE_NAMES.last_shot >= 0.03 then
      RATE_NAMES.last_shot = now
      arm_recoil()
    end
  end)
end

local function hook_character_tools(char)
  if not char then return end
  for _, child in ipairs(char:GetChildren()) do
    if child:IsA("Tool") then
      hook_tool(child)
    end
  end
  connect(char.ChildAdded, function(child)
    if child:IsA("Tool") then
      hook_tool(child)
    end
  end)
end

hook_character_tools(LocalPlayer.Character)
local function encode_value(value)
  local kind = type_of(value)
  if kind == "Color3" then
    return { __type = "Color3", r = value.R, g = value.G, b = value.B }
  elseif kind == "EnumItem" then
    return { __type = "EnumItem", enum = tostring(value.EnumType), name = value.Name }
  elseif type(value) == "table" then
    local out = {}
    for k, v in pairs(value) do
      out[k] = encode_value(v)
    end
    return out
  end
  return value
end

local function decode_value(value)
  if type(value) ~= "table" then return value end
  if value.__type == "Color3" then
    return Color3.new(value.r or 0, value.g or 0, value.b or 0)
  elseif value.__type == "EnumItem" then
    local enum_name = tostring(value.enum or ""):gsub("^Enum%.", "")
    local enum_type = Enum[enum_name]
    if enum_type and value.name then
      return enum_type[value.name]
    end
    return nil
  end
  local out = {}
  for k, v in pairs(value) do
    out[k] = decode_value(v)
  end
  return out
end

local function same_kind(a, b)
  return type_of(a) == type_of(b)
end

local function merge_config(dst, src)
  for k, v in pairs(src) do
    local current = dst[k]
    if current == nil then
      dst[k] = v
    elseif type_of(current) == "table" and type_of(v) == "table" and not v.__type then
      merge_config(current, v)
    elseif same_kind(current, v) then
      dst[k] = v
    end
  end
end

save_config = function(manual)
  local ok, encoded = pcall(function()
    return HttpService:JSONEncode(encode_value(Config))
  end)
  if not ok or not encoded then
    if manual then
      STATUS.text = "save failed"
      STATUS["until"] = os.clock() + 2
    end
    return false
  end
  local ok2 = pcall(function()
    if makefolder then
      pcall(makefolder, "spark")
    end
    writefile("spark/config.json", encoded)
  end)
  if ok2 then
    dirty = false
    if manual then
      STATUS.text = "config saved"
      STATUS["until"] = os.clock() + 2
    end
    return true
  end
  if manual then
    STATUS.text = "save failed"
    STATUS["until"] = os.clock() + 2
  end
  return false
end

load_config = function(manual)
  local ok, data = pcall(function()
    return readfile("spark/config.json")
  end)
  if not ok or not data then
    if manual then
      STATUS.text = "no config file"
      STATUS["until"] = os.clock() + 2
    end
    return false
  end
  local ok2, decoded = pcall(function()
    return HttpService:JSONDecode(data)
  end)
  if not ok2 or type(decoded) ~= "table" then
    if manual then
      STATUS.text = "config decode failed"
      STATUS["until"] = os.clock() + 2
    end
    return false
  end
  merge_config(Config, decode_value(decoded))
  if refresh_all then refresh_all() end
  clear_chams()
  aim_state.target = nil
  aim_state.part = nil
  aim_state.random_target = nil
  aim_state.random_part = nil
  RECOIL["until"] = 0
  if FC.active and not Config.freecam.enabled then stop_freecam() end
  if manual then
    STATUS.text = "config loaded"
    STATUS["until"] = os.clock() + 2
  end
  return true
end

reset_config = function()
  local defaults = default_config()
  for section_name, section_table in pairs(defaults) do
    if Config[section_name] then
      for key, value in pairs(section_table) do
        Config[section_name][key] = value
      end
    end
  end
  if refresh_all then refresh_all() end
  clear_chams()
  if FC.active then stop_freecam() end
  RECOIL["until"] = 0
  RECOIL.prev_pitch = nil
  RECOIL.prev_yaw = nil
  aim_state.target = nil
  aim_state.part = nil
  aim_state.random_target = nil
  aim_state.random_part = nil
  set_full_bright(Config.misc.full_bright)
  mark_dirty()
  STATUS.text = "defaults restored"
  STATUS["until"] = os.clock() + 2
end

local function update_status()
  if not STATUS_UI.left or not STATUS_UI.right then return end
  local fps = math.floor(fps_smooth + 0.5)
  local aim_text = "off"
  if Config.aimbot.enabled then
    aim_text = aimbot_active() and "aim" or "armed"
  end
  if STATUS.text and os.clock() < STATUS["until"] then
    STATUS_UI.left.Text = STATUS.text
  else
    STATUS_UI.left.Text = string.format("cbae / degrade  |  esp %s  |  chams %s",
      Config.esp.enabled and "on" or "off",
      Config.chams.enabled and "on" or "off")
  end
  STATUS_UI.right.Text = string.format("fps %d  |  targets %d  |  %s", fps, RATE.targets, aim_text)
end

connect(UserInputService.InputBegan, function(input, gameProcessed)
  if unloaded then return end
  -- track every bind press first: this must survive gameProcessed
  if not keybind_capture then
    track_bind(input, true)
  end
  if keybind_capture then
    local key = input.KeyCode
    if input.UserInputType == Enum.UserInputType.Keyboard and key == Enum.KeyCode.Escape then
      keybind_capture.refresh()
      keybind_capture = nil
      input_suppress_until = os.clock() + 0.2
      clear_bind_state()
      return
    end
    if keybind_capture.allow_mouse and input.UserInputType ~= Enum.UserInputType.Keyboard then
      local ut = input.UserInputType
      if ut == Enum.UserInputType.MouseButton1
        or ut == Enum.UserInputType.MouseButton2
        or ut == Enum.UserInputType.MouseButton3 then
        keybind_capture.set(ut)
        keybind_capture.refresh()
        if refresh_all then refresh_all() end
        keybind_capture = nil
        input_suppress_until = os.clock() + 0.2
        clear_bind_state()
      clear_bind_state()
        mark_dirty()
        return
      end
    end
    if input.UserInputType == Enum.UserInputType.Keyboard and key and key ~= Enum.KeyCode.Unknown then
      keybind_capture.set(key)
      keybind_capture.refresh()
      if refresh_all then refresh_all() end
      keybind_capture = nil
      input_suppress_until = os.clock() + 0.2
      clear_bind_state()
      mark_dirty()
      return
    end
  end
  if input.UserInputType == Enum.UserInputType.MouseButton1 and not gui_open and not text_focused() then
    local now = os.clock()
    if now - RATE_NAMES.last_shot >= 0.03 then
      RATE_NAMES.last_shot = now
      arm_recoil()
    end
  end
  if gameProcessed then return end
  if os.clock() < input_suppress_until then return end
  if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == Config.ui.key then
    if FC.active then stop_freecam() end
    if toggle_gui then toggle_gui() end
    return
  end
  if bind_matches(input, Config.freecam.key) then
    toggle_freecam()
    return
  end
  -- Mouse binds are never edge-detected here. A click both fires the gun and
  -- toggles, so toggle-mode would flip the aim on every shot, and gameProcessed
  -- eats the press anyway. aimbot_active() polls bind_down() for mouse instead.
  if not bind_is_mouse(Config.aimbot.key) and bind_matches(input, Config.aimbot.key) then
    if Config.aimbot.key_mode == "Toggle" then
      aim_toggle = not aim_toggle
    else
      aim_held = true
    end
  end
end)

connect(UserInputService.InputChanged, function(input)
  if input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
  local dx = input.Delta and input.Delta.X or 0
  local dy = input.Delta and input.Delta.Y or 0
  MOUSE_ACC.dx = MOUSE_ACC.dx + math.abs(dx)
  MOUSE_ACC.dy = MOUSE_ACC.dy + math.abs(dy)
  if FC.active then
    local sens = Config.freecam.sensitivity * 0.3
    FC.yaw = FC.yaw - dx * sens
    FC.pitch = clamp(FC.pitch - dy * sens, -1.5, 1.5)
  end
end)

connect(UserInputService.InputEnded, function(input)
  track_bind(input, false)
  if not bind_is_mouse(Config.aimbot.key)
    and bind_matches(input, Config.aimbot.key)
    and Config.aimbot.key_mode == "Hold" then
    aim_held = false
  end
end)

connect(UserInputService.WindowFocusReleased, function()
  clear_bind_state()
  aim_held = false
  if FC.active then stop_freecam() end
end)

connect(UserInputService.TextBoxFocused, function()
  aim_held = false
end)

connect(Players.PlayerRemoving, function(player)
  local o = esp_cache[player]
  if o then
    destroy_esp(o)
    esp_cache[player] = nil
  end
  destroy_cham(player)
end)

connect(LocalPlayer.CharacterAdded, function()
  aim_state.target = nil
  aim_state.part = nil
  aim_held = false
  aim_toggle = false
  RECOIL["until"] = 0
  RECOIL.prev_pitch = nil
  RECOIL.prev_yaw = nil
  if FC.active then stop_freecam() end
  hook_character_tools(LocalPlayer.Character)
end)

local function on_render(dt)
  if unloaded then return end
  dt = dt or (1 / 60)
  if dt > 0 then
    fps_smooth = fps_smooth * 0.9 + (1 / dt) * 0.1
  end
  update_freecam(dt)
  update_zoom(dt)
  update_recoil(dt)
  update_aimbot(dt)
  recoil_snapshot()
  update_esp(dt)
  update_chams(dt)
  for _, tab in ipairs(tab_list) do
    UI.sync_canvas(tab)
  end

  MOUSE_ACC.dx = 0
  MOUSE_ACC.dy = 0
end

local bind_ok = pcall(function()
  RunService:BindToRenderStep(RATE_NAMES.render_name, Enum.RenderPriority.Camera.Value + 1, on_render)
end)
if not bind_ok then
  connect(RunService.RenderStepped, on_render)
end

connect(RunService.Heartbeat, function(dt)
  if unloaded then return end
  if dirty and Config.ui.auto_save then
    RATE.dirty = RATE.dirty + dt
    if RATE.dirty >= 2 then
      RATE.dirty = 0
      save_config(false)
    end
  end
  RATE.status = RATE.status + dt
  if RATE.status >= 0.4 then
    RATE.status = 0
    update_status()
  end
end)

local function unload()
  if unloaded then return end
  unloaded = true
  if dirty and Config.ui.auto_save and save_config then
    pcall(save_config, false)
  end
  if FC.active then stop_freecam() end
  if ZM.active or ZM.restoring then
    local cam = get_camera()
    if cam and ZM.base_fov then
      pcall(function()
        cam.FieldOfView = ZM.base_fov
      end)
    end
    ZM.active = false
    ZM.restoring = false
    ZM.base_fov = nil
    ZM.prev_key = false
  end
  restore_full_bright()
  pcall(function()
    RunService:UnbindFromRenderStep(RATE_NAMES.render_name)
  end)
  disconnect_all()
  close_popup()
  clear_esp()
  clear_chams()
  
  if fov_circle then
    pcall(function()
      fov_circle:Remove()
    end)
    fov_circle = nil
  end
  if gui then
    pcall(function()
      gui:Destroy()
    end)
    gui = nil
    main = nil
  end
  if genv.spark then
    genv.spark = nil
  end
end

local api = {
  version = "1.1",
  config = Config,
  unload = unload,
  gui = function()
    if toggle_gui then toggle_gui() end
  end,
  save = function()
    return save_config(true)
  end,
  load = function()
    return load_config(true)
  end,
  toggle = function(name, state)
    local module = Config[name]
    if not module or module.enabled == nil then return false end
    if state == nil then
      module.enabled = not module.enabled
    else
      module.enabled = state and true or false
    end
    if name == "freecam" then
      if module.enabled then
        start_freecam()
      else
        stop_freecam()
      end
    end
    return module.enabled
  end,
  theme = Theme,
  notify = notify,
  set_accent = set_accent,
  set_full_bright = set_full_bright,
  aim_active = aimbot_active,
  version_info = function()
    return { build = "1.6", ui = "vector", features = {
      "mouse aim keybind", "freecam", "zoom", "no recoil",
      "full bright", "aimbot", "esp", "chams",
      "live accent theming", "search filter", "toasts",
      "row hover", "card reveal", "tweened open/minimize",
      "image icons", "weapon + hp esp", "auto-sizing layout", "named configs",
    } }
  end,
}
genv.spark = api

local ok_gui, gui_err = pcall(build_gui)
if not ok_gui then
  warn("[spark] gui error: " .. tostring(gui_err))
end
-- apply a remembered accent before anything reads Theme.accent
local saved_accent = accent_load()
if saved_accent then set_accent(saved_accent) end
if refresh_all then refresh_all() end
load_config(false)
set_full_bright(Config.misc.full_bright)
if refresh_all then refresh_all() end
update_status()