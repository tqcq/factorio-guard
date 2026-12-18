-- factorio-guard v0.1.0 -- zone protection + permission-group auto-assignment
-- Architecture: two orthogonal layers.
--   Layer 1 (global, uniform): three LuaPermissionGroups with an explicit
--     input_action matrix (deny lists below); assigned automatically per player.
--   Layer 2 (spatial, per-zone): rectangular zones with a min_role threshold;
--     a single gate function can(player_index, position, surface_index, action).
-- All player-facing strings go through locale keys (factorio-guard.*).
-- Storage schema: zones / zone_seq / zone_index / role_map / default_role /
-- render_ids; heavy work is deferred to an on_nth_tick(1) queue.

local zg = {}

-- ===== 1. role definitions ==============================================

local GROUP_NAMES = {
  member = "factorio-guard-member",
  trusted = "factorio-guard-trusted",
  guest = "factorio-guard-guest",
  visitor = "factorio-guard-visitor",
}

-- deny lists are name sets; groups are cumulative (visitor is strictest).
local MEMBER_DENY = {
  add_permission_group = true, delete_permission_group = true,
  edit_permission_group = true, import_permissions_string = true,
  -- admin_action stays ALLOWED in every guard group (2026-12-18 live
  -- incident): the engine routes admin players' planner/undo/copy
  -- family through the admin_action permission, and admins ARE
  -- subject to permission-group deny lists (the old "rank 4 ignores
  -- permission groups" assumption was wrong). Non-admins are already
  -- blocked from the admin surface by the engine itself, so denying
  -- admin_action bound only real admins and locked their
  -- copy/cut/undo/upgrade/deconstruct. 0.0.5 removes the deny.
  change_multiplayer_config = true,
  cheat = true, set_cheat_mode_quality = true, map_editor_action = true,
  toggle_map_editor = true, spawn_item = true, market_offer = true,
  instantly_create_space_platform = true,
}

local GUEST_EXTRA_DENY = {
  deconstruct = true, upgrade = true,
  set_deconstruction_item_tile_selection_mode = true,
  set_deconstruction_item_trees_and_rocks_only = true,
  toggle_deconstruction_item_entity_filter_mode = true,
  toggle_deconstruction_item_tile_filter_mode = true,
  -- train schedule surface (2026-12-16 third train ruling): persistent
  -- damage face, member+ only. Temporary stations stay guest-accessible
  -- (self-healing rides); these edits never self-heal.
  add_train_station = true, remove_train_station = true,
  change_train_station = true,
  change_train_wait_condition = true, change_train_wait_condition_data = true,
  drag_train_schedule = true, drag_train_schedule_interrupt = true,
  drag_train_wait_condition = true,
  add_train_interrupt = true, remove_train_interrupt = true,
  activate_interrupt = true, edit_interrupt = true, rename_interrupt = true,
  set_schedule_record_allow_unloading = true,
}

local VISITOR_EXTRA_DENY = {
  build = true, build_rail = true, build_terrain = true,
  begin_mining = true, begin_mining_terrain = true,
  set_ghost_cursor = true, paste_entity_settings = true, activate_paste = true,
  use_item = true,
  setup_assembling_machine = true, reset_assembling_machine = true,
  set_filter = true, select_entity_filter_slot = true, select_item_filter = true,
  select_entity_slot = true, swap_entity_filter_slots = true, swap_entity_slots = true,
  swap_item_filters = true, set_circuit_condition = true,
  set_circuit_mode_of_operation = true, set_signal = true,
  add_decider_combinator_condition = true, modify_decider_combinator_condition = true,
  remove_decider_combinator_condition = true, drag_decider_combinator_condition = true,
  add_decider_combinator_else_output = true, modify_decider_combinator_else_output = true,
  remove_decider_combinator_else_output = true, drag_decider_combinator_else_output = true,
  add_decider_combinator_output = true, modify_decider_combinator_output = true,
  remove_decider_combinator_output = true, drag_decider_combinator_output = true,
  change_arithmetic_combinator_parameters = true, change_selector_combinator_parameters = true,
  set_inserter_max_stack_size = true, switch_inserter_filter_mode_state = true,
  toggle_inserter_filter_mode_state = true, set_use_inserter_filters = true,
  set_splitter_priority = true, set_spoil_priority = true,
  set_train_stop_priority = true, set_trains_limit = true, set_train_stopped = true,
  toggle_power_switch_state = true, switch_power_switch_state = true,
  switch_constant_combinator_state = true, switch_connect_to_logistic_network = true,
  toggle_entity_logistic_requests = true, set_request_from_buffers = true,
  request_missing_construction_materials = true,
  add_logistic_section = true, remove_logistic_section = true,
  reorder_logistic_section = true, set_logistic_filter_item = true,
  set_logistic_section_active = true, change_logistic_point_group = true,
  delete_logistic_group = true, set_logistic_network_name = true,
  -- train faces on the visitor tier (2026-12-16 train rulings):
  -- temporary stations (map click / pin) and station-entity or cosmetic
  -- actions stay visitor-denied and guest-allowed; the schedule-edit
  -- family moved to GUEST_EXTRA_DENY (member+ only, persistent damage).
  go_to_train_station = true, send_train_to_pin_target = true,
  change_train_name = true, change_train_stop_station = true,
  change_entity_label = true, set_entity_color = true,
  edit_display_panel = true, edit_display_panel_always_show = true,
  edit_display_panel_icon = true, edit_display_panel_parameters = true,
  edit_display_panel_show_in_chart = true, edit_display_panel_single_entry = true,
  set_copy_color_from_train_stop = true, edit_custom_tag = true, delete_custom_tag = true,
  flush_opened_entity_fluid = true, flush_opened_entity_fluid_system = true,
  flush_opened_entity_specific_fluid = true, set_pump_fluid_filter = true,
  set_loader_belt_stack_size_override = true, set_lamp_always_on = true,
  set_linked_container_link_i_d = true, set_behavior_mode = true,
  set_turret_ignore_unlisted = true, toggle_artillery_auto_targeting = true,
  set_car_weapons_control = true, set_vehicle_automatic_targeting_parameters = true,
  toggle_enable_vehicle_logistics_while_moving = true,
  set_rocket_silo_send_to_orbit_automated_mode = true,
  set_entity_energy_property = true, set_equipment_energy_property = true,
  switch_loader_filter_mode = true, switch_mining_drill_filter_mode_state = true,
  fast_entity_split = true, fast_entity_transfer = true,
  set_infinity_container_filter_item = true, set_infinity_container_logistic_mode = true,
  set_infinity_container_remove_unfiltered_items = true, set_infinity_pipe_filter = true,
  swap_infinity_container_filter_items = true, set_heat_interface_mode = true,
  set_heat_interface_temperature = true,
  set_programmable_speaker_parameters = true,
  set_programmable_speaker_alert_parameters = true,
  set_programmable_speaker_circuit_parameters = true,
  connect_rolling_stock = true, disconnect_rolling_stock = true, launch_rocket = true,
  create_space_platform = true, delete_space_platform = true,
  start_research = true, cancel_research = true,
  change_research_finished_stops_game = true, move_research = true,
  drag_research_condition = true,
  change_shooting_state = true, change_picking_state = true, drop_item = true,
  cancel_deconstruct = true, cancel_upgrade = true,
}

local ROLE_RANK = { visitor = 0, guest = 1, member = 2, trusted = 3 }
-- admin tier ranks 4 (see player_rank): the admin-only zone threshold is 4
-- so trusted (3) is blocked while member+ thresholds pass at member (2).
local MIN_ROLE_RANK = { public = 0, guest = 1, member = 2, admin = 4 }
local MIN_ROLES = { "public", "guest", "member", "admin" }

-- ===== 2. storage helpers ===============================================

local function init_storage()
  storage.zones = storage.zones or {}
  storage.zone_seq = storage.zone_seq or 0
  storage.zone_index = storage.zone_index or {}
  storage.role_map = storage.role_map or {}
  storage.default_role = storage.default_role
    or settings.global["factorio-guard-default-role"].value or "visitor"
  storage.render_ids = storage.render_ids or {}
  -- contribution stats + promotion bookkeeping (sections 4b-4d)
  storage.stats = storage.stats or {}
  storage.manual = storage.manual or {}
  storage.audit = storage.audit or {} -- per-player interception timestamp ring
  -- seam logs for the RCON acceptance harness (never read by product paths)
  storage.test_group_log = storage.test_group_log or {}
  storage.test_notice_log = storage.test_notice_log or {}
end

-- ===== 3. permission groups =============================================

local function deny_set_for(role)
  local s = {}
  for k, v in pairs(MEMBER_DENY) do s[k] = v end
  -- member and trusted share the same deny set: trusted is the friend
  -- tier whose action surface is a superset of member's (the admin-side
  -- actions in MEMBER_DENY stay denied for trusted too).
  if role ~= "member" and role ~= "trusted" then
    for k, v in pairs(GUEST_EXTRA_DENY) do s[k] = v end
  end
  if role == "visitor" then
    for k, v in pairs(VISITOR_EXTRA_DENY) do s[k] = v end
  end
  return s
end

local function ensure_groups()
  for role, gname in pairs(GROUP_NAMES) do
    local g = game.permissions.get_group(gname)
    if not g then g = game.permissions.create_group(gname) end
    local deny = deny_set_for(role)
    for name, value in pairs(defines.input_action) do
      g.set_allows_action(value, not deny[name])
    end
  end
end

local player_rank -- forward declaration: defined in section 4; the
-- role-change gate below ranks both operator and target.
local is_server_owner -- forward declaration: assigned in section 3; the
-- admin-clear below must not demote whitelist owners.

-- The group a role's capability surface lives in. The admin tier is
-- anchored in role_map only and rides the trusted group (the largest
-- non-admin action surface); owners and game admins land there too.
local function group_of(role)
  if role == "admin" then return GROUP_NAMES.trusted end
  return GROUP_NAMES[role]
end

function zg.set_player_role(player, role, silent, manual)
  if role ~= "admin" and not GROUP_NAMES[role] then role = "guest" end
  storage.role_map[player.name] = role
  -- Demotion from the admin tier also clears the native admin face for
  -- real players (mocks have none): a stale admin bit would keep every
  -- rank-4 exemption alive after the demotion until a rejoin re-anchored
  -- it. Whitelist owners stay: the whitelist is the anchor authority.
  -- real players AND seam mocks: the admin face must die with the role
  -- (mocks are plain tables, real players userdata; both accept the field)
  if role ~= "admin" and player.admin
      and not is_server_owner(player.name) then
    pcall(function() player.admin = false end)
  end
  -- once a role was ever set by hand, auto-promotion leaves that player alone
  if manual then storage.manual[player.name] = true end
  if type(player) == "table" then
    -- red-test seam mock: record the group the switch would target
    storage.test_group_log[player.name] = group_of(role)
  else
    -- every role change lands in group_of(role), real game admins too:
    -- admins ARE subject to permission-group deny lists (2026-12-18
    -- live incident), so an admin-tier group must never deny actions
    -- admins need; the group also anchors the native-GUI face -- a
    -- whitelist owner shows in trusted instead of a stale guest slot
    -- (2026-12-17 ruling).
    local g = game.permissions.get_group(group_of(role))
    if g then g.add_player(player) end
  end
  if not silent and player.connected then
    player.print({ "factorio-guard.role-assigned", { "factorio-guard.role-" .. role } })
  end
end

-- server owners: the runtime whitelist is both the promote-admin authority
-- and the only path into / out of the admin tier (2026-12-16 rulings).
-- Way in = add the name; way out = remove it; the GUI role face and the
-- request_role_change gate never grant the admin role.
local function server_owners()
  local wl = settings.global["factorio-guard-whitelist"].value or ""
  local list = {}
  for name in string.gmatch(wl, "[^,%s]+") do list[#list + 1] = name end
  return list
end

is_server_owner = function(name)
  for _, n in ipairs(server_owners()) do
    if n == name then return true end
  end
  return false
end

-- Roles settable through the GUI and the /guard command face. "admin" is
-- never in this set: the admin tier is whitelist-only and always rejected.
local GUI_ROLE_RANK = { visitor = 0, guest = 1, member = 2, trusted = 3 }

-- Backend double gate for every role change (final ladder, 2026-12-16):
-- peer tiers are immutable, self changes are always denied, trusted works
-- only inside member-and-below, admins work on everything below admin,
-- and the admin tier itself is whitelist-only. Console/RCON enters as the
-- owner face via a rank-4 operator object.
function zg.request_role_change(operator, target, role)
  if not GUI_ROLE_RANK[role] then return false, "role-denied-admin-tier" end
  if not (operator and target and operator.name and target.name) then
    return false, "role-denied-authority"
  end
  if operator.name == target.name then
    return false, "role-denied-self"
  end
  local op_rank = player_rank(operator)
  local tgt_rank = player_rank(target)
  if op_rank >= 4 then
    -- admin tier: everything below admin is open, peer admins are immutable
    if tgt_rank >= 4 then return false, "role-denied-admin-tier" end
  elseif op_rank == 3 then
    -- trusted: raise/lower inside member-and-below only
    if tgt_rank > 2 or GUI_ROLE_RANK[role] > 2 then
      return false, "role-denied-domain"
    end
  else
    return false, "role-denied-authority"
  end
  zg.set_player_role(target, role, false, true)
  return true
end

local function assign_role_on_join(player)
  local name = player.name
  -- bootstrap (2026-12-17 ruling): the very first player to join a fresh
  -- save is the server owner. Anchored by registering the name into the
  -- (empty) whitelist so the admin path below takes over and the tier
  -- survives restarts. Fires only while BOTH the whitelist and role_map
  -- are still empty: any recorded owner or role disables it.
  if not is_server_owner(name) and next(storage.role_map) == nil
      and #server_owners() == 0 then
    -- commit by REPLACING the whole ModSetting table: a bare .value write
    -- mutates the field locally and never commits (LuaSettings semantics;
    -- fix12 red test), so the first joiner would stay visitor and the
    -- anchor would be lost even before a restart.
    settings.global["factorio-guard-whitelist"] = { value = name }
  end
  if is_server_owner(name) then
    -- way in: whitelist anchors the admin tier and grants the native game
    -- admin face (LuaPlayer.admin is read/write; owners are full-power).
    pcall(function() player.admin = true end)
    zg.set_player_role(player, "admin", not player.connected, true)
    return
  end
  local stored = storage.role_map[name]
  if stored == "admin" then
    -- way out: the name left the whitelist, so the anchored admin loses
    -- both the tier and the native face, re-anchoring to the default role.
    -- (Save-hand-edited admins keep the dual-path rank fallback until
    -- this join re-anchors them.)
    pcall(function() player.admin = false end)
    zg.set_player_role(player, storage.default_role or "visitor", not player.connected, true)
    return
  end
  if stored == nil or not GROUP_NAMES[stored] then
    zg.set_player_role(player, storage.default_role or "visitor", not player.connected)
    return
  end
  zg.set_player_role(player, stored, not player.connected)
end

-- ===== 4. the zone gate =================================================

-- Seam registries (initialized in 4b, forward-declared here so the zone
-- gate can resolve acceptance-harness mock players by player index).
local test_player_names, mock_registry

-- By-name lookup over the mock registry: command and GUI paths resolve
-- targets by name, and the acceptance harness registers mock players
-- headless, so those paths must also be able to see them.
local function mock_by_name(name)
  for _, m in pairs(mock_registry) do
    if m.name == name then return m end
  end
  return nil
end

-- Shadow GUI: a faithful fake of the LuaGuiElement subset this mod
-- builds (add / destroy / clear / children / by-name indexing / style
-- fields), attached to harness mock players so the REAL open_gui /
-- rebuild / click / confirm code paths run headless (2.x headless has
-- no game.create_player, so no real LuaGui ever exists there).
local shadow_element_mt = {
  __index = function(t, key)
    local ch = rawget(t, "children")
    if ch then
      for i = 1, #ch do
        if ch[i].name == key then return ch[i] end
      end
    end
    return nil
  end,
}

local function shadow_element(spec, parent)
  local el = {
    type = spec.type, name = spec.name, caption = spec.caption,
    direction = spec.direction, column_count = spec.column_count,
    items = spec.items, selected_index = spec.selected_index,
    visible = spec.visible, style = {}, children = {}, parent = parent,
  }
  setmetatable(el, shadow_element_mt)
  function el.add(spec2)
    local child = shadow_element(spec2 or {}, el)
    local ch = rawget(el, "children")
    ch[#ch + 1] = child
    return child
  end
  function el.clear()
    rawset(el, "children", {})
  end
  function el.destroy()
    rawset(el, "destroyed", true)
    local up = rawget(el, "parent")
    if up then
      local ch = rawget(up, "children")
      for i = 1, #ch do
        if ch[i] == el then
          table.remove(ch, i)
          break
        end
      end
    end
    rawset(el, "children", {})
  end
  return el
end

-- Overlap semantics (2026-12-16): zones may nest (a public open area with
-- an admin-only core vault inside is a feature). A tile that hits several
-- zones resolves to the STRICTEST threshold among them (max, never min:
-- layering a public zone over an admin-only one must not loosen it).
local function zone_at(surface_index, position)
  local bucket = storage.zone_index[surface_index]
  if not bucket then return nil end
  local zones = storage.zones
  local best, best_rank = nil, -1
  for i = 1, #bucket do
    local z = zones[bucket[i]]
    if z then
      local a = z.area
      if position.x >= a.left_top.x and position.x < a.right_bottom.x
        and position.y >= a.left_top.y and position.y < a.right_bottom.y then
        local r = MIN_ROLE_RANK[z.min_role] or 4
        if r > best_rank then best, best_rank = z, r end
      end
    end
  end
  return best
end

player_rank = function(player)
  -- rank 4 = admin tier: real game admins, whitelist-anchored admins and
  -- save-hand-edited role_map admins (dual-path fallback until rejoin).
  if player.admin or storage.role_map[player.name] == "admin" then
    return 4
  end
  return ROLE_RANK[storage.role_map[player.name] or storage.default_role or "visitor"] or 1
end

-- The single spatial gate. action is diagnostics only; the verdict is purely
-- "player rank >= zone threshold" (owner and admins are exempt).
function zg.can(player_index, position, surface_index, action)
  local player = game.get_player(player_index)
  if not player and test_player_names[player_index] then
    player = mock_registry[player_index] -- acceptance-harness mock
  end
  if not player then return true end -- unattributable actions pass
  local z = zone_at(surface_index, position)
  if z == nil then return true end
  if player.admin or z.owner == player.name then return true end
  return player_rank(player) >= (MIN_ROLE_RANK[z.min_role] or 4)
end

-- Name-keyed permission lookups: robot/legacy paths resolve by name where
-- no player_index exists (mirrors zg.can's mock resolution and thresholds).
local function rank_of_name(name)
  if name == nil then return -1 end
  if storage.role_map[name] == "admin" then return 4 end
  return ROLE_RANK[storage.role_map[name] or storage.default_role or "visitor"] or 1
end

local function can_name(name, position, surface_index)
  local z = zone_at(surface_index, position)
  if z == nil then return true end
  if z.owner == name then return true end
  return rank_of_name(name) >= (MIN_ROLE_RANK[z.min_role] or 4)
end

-- Zones that gate anonymous action: only fully public space (threshold 0)
-- lets scripted marks stand; anything stricter fails closed.
local function zone_blocks_anonymous(surface_index, position)
  local z = zone_at(surface_index, position)
  if z == nil then return false end
  return (MIN_ROLE_RANK[z.min_role] or 4) > 0
end

-- Runtime map: notify_last throttles the printed notice (5s per player).
local notify_last = {}

-- zone-tool arming state, keyed by player NAME (index-keyed state dies on
-- rejoin: a second player inheriting the index would inherit the tool).
-- Armings expire after TOOL_ARM_TTL so a forgotten arm cannot act later.
local tool_armed = {} -- [player name] = tick when armed
local TOOL_ARM_TTL = 3600 -- 60s
local pi_name = {} -- [player_index] = name at leave time

-- deconstruction approvals: [unit_number] = { entity, name } for marks the
-- gate accepted; robot mining re-verifies the verdict when it arrives.
-- Runtime-only: entries die with the entity, never saved.
local decon_approved = {}

-- pre-paste snapshots for the last-resort paste restore (no clone spot)
local doomed_pastes = {} -- [unit_number] = snapshot

-- ===== 4b. contribution stats ============================================

local TICKS_PER_HOUR = 216000
local TICKS_PER_MINUTE = 3600

-- Runtime: mock registry for the RCON acceptance harness seam.
-- Mocks are plain tables (LuaPlayer is userdata), which is how product code
-- detects them; they never occur in normal play.
test_player_names = {}
mock_registry = {}
-- Auto-assigned mock player_index counter: each mock must get a unique index,
-- otherwise later mocks silently overwrite earlier ones in the registry and
-- the promotion red-test loses players.
local test_mock_seq = 100

local function stat_record(name)
  local st = storage.stats
  local rec = st[name]
  if rec == nil then
    rec = { built = 0, mined = 0 }
    st[name] = rec
  end
  return rec
end

local function bump_stat(name, key)
  if name == nil then return end
  local rec = stat_record(name)
  rec[key] = rec[key] + 1
end

local function player_name_of(player_index)
  local p = game.get_player(player_index)
  if p then return p.name end
  return test_player_names[player_index]
end

-- Pure audit, final ruling: every interception appends a timestamp to a
-- per-player ring queue (capacity 20, oldest dropped). The ring never feeds
-- any automatic decision (promotion/demotion included); it exists so an
-- admin can eyeball "this guy got intercepted 17 times in the last hour"
-- and act manually through the GUI.
local function audit_interception(name, tick)
  if name == nil then return end
  local ring = storage.audit[name]
  if ring == nil then
    ring = {}
    storage.audit[name] = ring
  end
  ring[#ring + 1] = tick
  if #ring > 20 then table.remove(ring, 1) end
end

local function notify_blocked(player_index, key)
  local t = game.tick
  local name = player_name_of(player_index)
  audit_interception(name, t)
  local last = notify_last[player_index] or -300
  if last + 300 > t then return end
  notify_last[player_index] = t
  local p = game.get_player(player_index)
  if p and p.connected then
    p.print({ "factorio-guard." .. (key or "blocked-generic") })
  end
end

-- ===== 4c. zone entry notices (cached last-zone per player) ==============

local last_zone = {} -- runtime; [player_index] = zone id or nil
local entry_notice = {} -- runtime; [player_index] = { [zone_id] = last tick }

-- Optional players argument: the acceptance seam drives mock players
-- through the same path (production callers pass nil = connected players).
local function check_zone_entries(players)
  for _, player in pairs(players or game.connected_players) do
    local z = zone_at(player.surface_index, player.position)
    local zid = z and z.id or nil
    if zid ~= last_zone[player.index] then
      last_zone[player.index] = zid
      if z then
        local seen = entry_notice[player.index]
        if seen == nil then
          seen = {}
          entry_notice[player.index] = seen
        end
        local t = game.tick
        if not seen[zid] or seen[zid] + 3600 <= t then
          seen[zid] = t
          player.print({
            "factorio-guard.zone-entered", z.id,
            { "factorio-guard.gate-" .. z.min_role },
          })
        end
      end
    end
  end
end

-- ===== 4d. contribution evaluation + automatic promotion =================

local function promote_settings()
  return {
    enabled = settings.global["factorio-guard-auto-promote"].value,
    hours = settings.global["factorio-guard-promote-hours"].value,
    builds = settings.global["factorio-guard-promote-builds"].value,
  }
end

-- Pure verdict core, shared by the periodic scan (real players) and the
-- red-test seam (fabricated records) so both run the exact same rule.
local function promotion_verdict(rec, th)
  if rec.admin or rec.role ~= "guest" or rec.manual then return false end
  return rec.online_hours >= th.hours and rec.built >= th.builds
end

-- Accepts LuaPlayer or a seam mock; reads state the same way for both.
local function player_record(player)
  local name = player.name
  local rec = storage.stats[name] or { built = 0, mined = 0 }
  return {
    name = name,
    admin = player.admin or false,
    online_hours = player.online_time / TICKS_PER_HOUR,
    online_ticks = player.online_time,
    role = storage.role_map[name],
    manual = storage.manual[name] or false,
    built = rec.built or 0,
  }
end

local function check_promotions(players, th)
  local promoted = {}
  for _, player in pairs(players) do
    if promotion_verdict(player_record(player), th) then
      zg.set_player_role(player, "member", true, false)
      if player.connected then
        player.print({ "factorio-guard.promoted", th.hours, th.builds })
      end
      promoted[#promoted + 1] = player.name
    end
  end
  return promoted
end

-- Visitor rung (2026-12-18 ruling): fresh players start as visitors and,
-- after enough cumulative online time (engine-tracked, survives relogs),
-- are lifted to guest so they can build and mine. Manually set roles and
-- admins are left alone, exactly like the member rung.
local function visitor_promote_minutes()
  return settings.global["factorio-guard-visitor-promote-minutes"].value
end

local function visitor_promotion_verdict(rec, minutes)
  if minutes <= 0 then return false end
  if rec.admin or rec.role ~= "visitor" or rec.manual then return false end
  return rec.online_ticks >= minutes * TICKS_PER_MINUTE
end

local function check_visitor_promotions(players, minutes)
  local promoted = {}
  for _, player in pairs(players) do
    if visitor_promotion_verdict(player_record(player), minutes) then
      zg.set_player_role(player, "guest", true, false)
      if player.connected then
        player.print({ "factorio-guard.visitor-promoted", minutes })
      end
      promoted[#promoted + 1] = player.name
    end
  end
  return promoted
end

local function on_promotion_tick()
  local th = promote_settings()
  local minutes = visitor_promote_minutes()
  if minutes > 0 then
    check_visitor_promotions(game.connected_players, minutes)
  end
  if not th.enabled then return end
  check_promotions(game.connected_players, th)
end

-- ===== 5. deferred queue (on_nth_tick(1)) ===============================

local recreate_queue = {} -- entity snapshots pending re-creation
local pending_pre = {} -- [unit_number] = { state, tick }: pre-mine fluid/grid captures
local restore_pending = {} -- settings-paste clones waiting for the post event
local render_dirty = false
local suppress = false -- true while we ourselves paste settings during restore

local function queue_recreate(snap) recreate_queue[#recreate_queue + 1] = snap end

-- Re-creation budget: bounded work per tick so a wide-area rebuild cannot
-- spike a server tick (32 entities is far above any single-player action).
local RECREATE_BUDGET = 32

-- Captures every inventory the entity exposes (chest contents, machine
-- modules, fuel) so a destroyed-and-rebuilt block keeps its cargo.
-- Returns an array of { index, items = { { name, count, quality } } }.
local function capture_entity_contents(entity)
  local out = {}
  -- defines.inventory carries many name aliases for the same numeric
  -- index (fuel/chest/character_main/... all resolve to 1): capture each
  -- real inventory once or the restore path multiplies the cargo.
  local seen = {}
  for _, idx in pairs(defines.inventory) do
    if type(idx) == "number" and not seen[idx] then
      seen[idx] = true
      local ok, inv = pcall(function() return entity.get_inventory(idx) end)
      if ok and inv and inv.valid then
        local ok2, contents = pcall(function() return inv.get_contents() end)
        if ok2 and type(contents) == "table" then
          local items = {}
          for j = 1, #contents do
            local c = contents[j]
            if c and c.name and c.count and c.count > 0 then
              local q = c.quality
              if type(q) == "table" then q = q.name end
              items[#items + 1] = { name = c.name, count = c.count, quality = q }
            end
          end
          if #items > 0 then out[#out + 1] = { index = idx, items = items } end
        end
      end
    end
  end
  return out
end
-- Full-fidelity capture for state inventories cannot hold: fluids and
-- equipment grids. Must run while the entity is still ALIVE (pre-mine
-- events); after engine removal every read below fails and the state is
-- lost forever. Returns { fluid = {{name,amount}}, grid = {{name,quality,x,y}} } or nil.
local function capture_pre_state(entity)
  local st = {}
  local okf, fc = pcall(function() return entity.get_fluid_contents() end)
  if okf and type(fc) == "table" then
    local fl = {}
    for fname, amount in pairs(fc) do
      if type(amount) == "number" and amount > 0 then
        fl[#fl + 1] = { name = fname, amount = amount }
      end
    end
    if #fl > 0 then st.fluid = fl end
  end
  local okg, g = pcall(function() return entity.grid end)
  if okg and g then
    local oke, eqs = pcall(function() return g.equipment end)
    if oke and type(eqs) == "table" then
      local grid = {}
      for i = 1, #eqs do
        local eq = eqs[i]
        if eq and eq.valid then
          local q = eq.quality
          grid[#grid + 1] = {
            name = eq.name,
            quality = type(q) == "table" and q.name or nil,
            x = eq.position and eq.position.x or nil,
            y = eq.position and eq.position.y or nil,
          }
        end
      end
      if #grid > 0 then st.grid = grid end
    end
  end
  if next(st) then return st end
  return nil
end

-- Records the capture under the entity's unit_number (leak-guarded: mining
-- is low-frequency, so sweep entries older than 600 ticks opportunistically).
local function note_pre_state(entity)
  local unit = entity.unit_number
  if not unit then return end
  pending_pre[unit] = { state = capture_pre_state(entity), tick = game.tick }
  local t = game.tick
  for u, p in pairs(pending_pre) do
    if t - p.tick > 600 then pending_pre[u] = nil end
  end
  return unit
end

-- Consumes the pre-capture for this entity. When the pre hook never ran
-- (fabricated/seam events deliver a still-alive entity) capture directly;
-- on a real post-mine event the entity is already dead and reads fail nil.
local function take_pre_state(entity)
  local unit = entity.unit_number
  if not unit then return nil end
  local p = pending_pre[unit]
  pending_pre[unit] = nil
  if p and p.state then return p.state end
  return capture_pre_state(entity)
end

-- Restores captured contents into a re-created entity (best effort).
local function restore_entity_contents(entity, snap)
  if not (snap.contents or snap.pre_state) then return end
  if snap.contents then
    for i = 1, #snap.contents do
      local c = snap.contents[i]
      local ok, inv = pcall(function() return entity.get_inventory(c.index) end)
      if ok and inv and inv.valid then
        for j = 1, #c.items do
          local it = c.items[j]
          local stack = { name = it.name, count = it.count }
          if it.quality and it.quality ~= "normal" then stack.quality = it.quality end
          pcall(function() inv.insert(stack) end)
        end
      end
    end
  end
  local ps = snap.pre_state
  if ps then
    -- fluids (tanks, pipes, machines): re-insert exactly what was read
    -- while the entity was still alive
    if ps.fluid then
      for i = 1, #ps.fluid do
        local fl = ps.fluid[i]
        pcall(function() entity.insert_fluid({ name = fl.name, amount = fl.amount }) end)
      end
    end
    -- equipment grids (spidertron, vehicles, armor): put each piece back
    -- at its captured position; a taken slot falls back to auto-placement
    if ps.grid then
      local okg, g = pcall(function() return entity.grid end)
      if okg and g then
        for i = 1, #ps.grid do
          local eq = ps.grid[i]
          pcall(function()
            local p = { name = eq.name }
            if eq.x and eq.y then p.position = { x = eq.x, y = eq.y } end
            if eq.quality and eq.quality ~= "normal" then p.quality = eq.quality end
            local placed = g.put(p)
            if not placed and eq.x and eq.y then
              local q2 = { name = eq.name }
              if eq.quality and eq.quality ~= "normal" then q2.quality = eq.quality end
              g.put(q2)
            end
          end)
        end
      end
    end
  end
end

-- Spills a snapshot's placeable item AND its captured cargo; used when
-- re-creation failed so nothing is silently lost.
local function spill_snapshot(surface, s)
  local player = game.get_player(s.player_index or 0)
  local p = (player and player.character and player.character.position)
    or s.position
  local proto = game.entity_prototypes[s.name]
  if proto and proto.items_to_place_this and #proto.items_to_place_this > 0 then
    local entry = proto.items_to_place_this[1]
    local stack
    if entry.items then
      stack = { name = entry.items[1].name, count = entry.items[1].count or 1 }
    else
      stack = { name = entry.name, count = entry.count or 1 }
    end
    pcall(function()
      surface.spill_item_stack({
        position = p, stack = stack, enable_looted = true,
        force = game.forces.player, allow_belts = false,
      })
    end)
  end
  if s.contents then
    for i = 1, #s.contents do
      local c = s.contents[i]
      for j = 1, #c.items do
        local it = c.items[j]
        local stack = { name = it.name, count = it.count }
        if it.quality and it.quality ~= "normal" then stack.quality = it.quality end
        pcall(function()
          surface.spill_item_stack({
            position = p, stack = stack, enable_looted = true,
            force = game.forces.player, allow_belts = false,
          })
        end)
      end
    end
  end
end

local function drain_recreate()
  if #recreate_queue == 0 then return end
  local total = #recreate_queue
  local n = math.min(total, RECREATE_BUDGET)
  for i = 1, n do
    local s = recreate_queue[i]
    local surface = game.get_surface(s.surface_index)
    if surface then
      local params = {
        name = s.name, position = s.position, force = s.force,
        direction = s.direction, create_build_effect_smoke = false,
        raise_built = false,
      }
      if s.quality and s.quality ~= "normal" then params.quality = s.quality end
      local ok, entity = pcall(function() return surface.create_entity(params) end)
      if ok and entity and entity.valid then
        restore_entity_contents(entity, s)
        if s.recipe then
          pcall(function() entity.set_recipe(s.recipe) end)
        end
      elseif not s.no_spill then
        -- re-creation failed (collision or unsupportable entity): spill the
        -- placeable items and cargo as compensation instead of losing them.
        spill_snapshot(surface, s)
      end
    end
  end
  local rest = {}
  for i = n + 1, total do rest[#rest + 1] = recreate_queue[i] end
  recreate_queue = rest
end

local function expire_stale_restores()
  if #restore_pending == 0 then return end
  local t = game.tick
  for i = #restore_pending, 1, -1 do
    local r = restore_pending[i]
    if t - r.tick > 60 then
      if r.clone and r.clone.valid then pcall(function() r.clone.destroy() end) end
      table.remove(restore_pending, i)
    end
  end
end

-- ===== 6. rendering =====================================================

local MIN_ROLE_COLOR = {
  public = { r = 0.2, g = 0.9, b = 0.3, a = 0.75 },
  guest = { r = 0.3, g = 0.7, b = 0.95, a = 0.75 },
  member = { r = 0.95, g = 0.75, b = 0.25, a = 0.8 },
  admin = { r = 0.95, g = 0.25, b = 0.25, a = 0.85 },
}

local function destroy_render_id(id)
  if id == nil then return end
  local ok, obj = pcall(rendering.get_object_by_id, id)
  if ok and obj and obj.valid then pcall(function() obj.destroy() end) end
end

local function render_all()
  for _, ids in pairs(storage.render_ids or {}) do
    destroy_render_id(ids.rect)
    destroy_render_id(ids.label)
  end
  storage.render_ids = {}
  for id, z in pairs(storage.zones) do
    local surface = game.get_surface(z.surface_index)
    if surface then
      local color = MIN_ROLE_COLOR[z.min_role] or MIN_ROLE_COLOR.admin
      local a = z.area
      local ok, rect = pcall(rendering.draw_rectangle, {
        color = color, width = 2, filled = false,
        left_top = a.left_top, right_bottom = a.right_bottom,
        surface = surface, draw_on_ground = false, only_in_alt_mode = false,
      })
      local ok2, label = pcall(rendering.draw_text, {
        text = { "factorio-guard.zone-label", id, { "factorio-guard.minrole-" .. z.min_role } },
        surface = surface, target = { x = a.left_top.x, y = a.left_top.y - 0.75 },
        color = color, scale = 1.25,
      })
      if ok and rect then
        if ok2 and label then
          storage.render_ids[id] = { rect = rect.id, label = label.id }
        else
          storage.render_ids[id] = { rect = rect.id }
        end
      end
    end
  end
end

local function queue_render() render_dirty = true end

-- ===== 7. zone CRUD =====================================================

local function sweep_zone(zone)
  local surface = game.get_surface(zone.surface_index)
  if not surface then return end
  local ghosts = surface.find_entities_filtered({
    name = { "entity-ghost", "tile-ghost" }, area = zone.area,
  })
  for i = 1, #ghosts do
    if ghosts[i].valid then ghosts[i].destroy() end
  end
  for _, force in pairs(game.forces) do
    pcall(function()
      surface.cancel_deconstruct_area({ area = zone.area, force = force })
    end)
    pcall(function()
      surface.cancel_upgrade_area({ area = zone.area, force = force })
    end)
  end
end

function zg.create_zone(player, left_top, right_bottom, surface_index)
  local id = storage.zone_seq + 1
  storage.zone_seq = id
  local area = {
    left_top = { x = math.min(left_top.x, right_bottom.x), y = math.min(left_top.y, right_bottom.y) },
    right_bottom = { x = math.max(left_top.x, right_bottom.x), y = math.max(left_top.y, right_bottom.y) },
  }
  local zone = {
    id = id, area = area, surface_index = surface_index,
    min_role = "admin", owner = player.name, created = game.tick,
  }
  storage.zones[id] = zone
  local bucket = storage.zone_index[surface_index]
  if not bucket then bucket = {}; storage.zone_index[surface_index] = bucket end
  bucket[#bucket + 1] = id
  sweep_zone(zone)
  queue_render()
  player.print({ "factorio-guard.zone-created", id })
  return id
end

local function delete_zone(id)
  local zone = storage.zones[id]
  if not zone then return false end
  storage.zones[id] = nil
  local bucket = storage.zone_index[zone.surface_index]
  if bucket then
    for i = 1, #bucket do
      if bucket[i] == id then table.remove(bucket, i); break end
    end
  end
  local ids = storage.render_ids[id]
  if ids then
    destroy_render_id(ids.rect)
    destroy_render_id(ids.label)
    storage.render_ids[id] = nil
  end
  return true
end

-- ===== 8. interception handlers =========================================

local function refund_inventory_to_player(player, inventory)
  if not (inventory and inventory.valid) then return end
  local contents = inventory.get_contents()
  local surface = player.surface
  local pos = player.character and player.character.position or { x = 0, y = 0 }
  for i = 1, #contents do
    local c = contents[i]
    local stack = { name = c.name, count = c.count }
    if c.quality and c.quality ~= "normal" then stack.quality = c.quality end
    local inserted = 0
    pcall(function() inserted = player.insert(stack) end)
    local remaining = c.count - (inserted or 0)
    if remaining > 0 then
      stack.count = remaining
      pcall(function()
        surface.spill_item_stack({
          position = pos, stack = stack, enable_looted = true,
          force = player.force, allow_belts = false,
        })
      end)
    end
  end
end

-- set by section 8c: rolling stock spawns in engine-default manual mode;
-- a driverless manual train is reverted to automatic at build time
local on_rolling_stock_built = nil

local function on_built_entity(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if on_rolling_stock_built then on_rolling_stock_built(entity) end
  local pi = event.player_index
  if not pi then return end
  local t = entity.type
  if t == "entity-ghost" or t == "tile-ghost" then
    if not zg.can(pi, entity.position, entity.surface.index, "ghost") then
      entity.destroy() -- ghosts consume nothing: zero-refund removal
      notify_blocked(pi)
    end
    return
  end
  if zg.can(pi, entity.position, entity.surface.index, "build") then
    local p = game.get_player(pi)
    if p then bump_stat(p.name, "built") end
    return
  end
  local player = game.get_player(pi)
  if player then refund_inventory_to_player(player, event.consumed_items) end
  entity.destroy()
  notify_blocked(pi)
end

local function on_robot_built_entity(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  -- robots carry no player; attribute to the player who ordered the ghost.
  local user = entity.last_user
  if not user then return end
  if zg.can(user.index, entity.position, entity.surface.index, "robot-build") then
    bump_stat(user.name, "built")
    -- rolling stock built by robots gets the same manual-mode revert the
    -- player path applies (the engine default is manual for all builds)
    if on_rolling_stock_built then on_rolling_stock_built(entity) end
    return
  end
  local surface = entity.surface
  local pos = { x = entity.position.x, y = entity.position.y }
  local stack
  if event.stack and event.stack.valid and event.stack.valid_for_read then
    stack = { name = event.stack.name, count = event.stack.count }
    if event.stack.quality and event.stack.quality.name ~= "normal" then
      stack.quality = event.stack.quality.name
    end
  end
  entity.destroy()
  if stack then
    pcall(function()
      surface.spill_item_stack({
        position = pos, stack = stack, enable_looted = true,
        force = user.force, allow_belts = false,
      })
    end)
  end
end

local function on_marked_for_deconstruction(event)
  if suppress then return end
  local pi = event.player_index
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if pi == nil then
    -- scripted marks carry no player: fail-open outside zones, fail-closed
    -- inside any gated zone (a script order must never become a robot
    -- mining loophole inside protected space)
    if zone_blocks_anonymous(entity.surface.index, entity.position) then
      pcall(function() entity.cancel_deconstruction(entity.force) end)
      pcall(function()
        log("[guard] cancelled script deconstruction order in zone at ["
          .. math.floor(entity.position.x) .. ","
          .. math.floor(entity.position.y) .. "]")
      end)
    end
    return
  end
  if zg.can(pi, entity.position, entity.surface.index, "deconstruct") then
    -- approved: remember the approver so the robot-mining gate can
    -- re-verify the verdict when the robot arrives
    local p = game.get_player(pi) or mock_registry[pi]
    if p and p.name and entity.unit_number then
      decon_approved[entity.unit_number] = { entity = entity, name = p.name }
    end
    return
  end
  local player = game.get_player(pi)
  pcall(function() entity.cancel_deconstruction(entity.force, player) end)
  notify_blocked(pi)
end

-- a mark cancelled by any path releases its approval entry
local function on_cancelled_deconstruction(event)
  local e = event.entity
  if e and e.valid and e.unit_number then
    decon_approved[e.unit_number] = nil
  end
end

local function on_marked_for_upgrade(event)
  if suppress then return end
  local pi = event.player_index
  if not pi then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if zg.can(pi, entity.position, entity.surface.index, "upgrade") then return end
  local player = game.get_player(pi)
  pcall(function() entity.cancel_upgrade(entity.force, player) end)
  notify_blocked(pi)
end

local function on_pre_ghost_deconstructed(event)
  if suppress then return end
  local pi = event.player_index
  if not pi then return end
  local ghost = event.ghost
  if not (ghost and ghost.valid) then return end
  if zg.can(pi, ghost.position, ghost.surface.index, "ghost-deconstruct") then return end
  local player = game.get_player(pi)
  pcall(function() ghost.cancel_deconstruction(ghost.force, player) end)
end

local function on_pre_entity_settings_pasted(event)
  if suppress then return end -- our own restore paste
  local pi = event.player_index
  if not pi then return end
  local dest = event.destination
  if not (dest and dest.valid) then return end
  if zg.can(pi, dest.position, dest.surface.index, "paste") then return end
  -- snapshot the destination by cloning it outside any zone; the engine paste
  -- cannot be cancelled, so the post event restores from the clone.
  -- The search widens through radii up to 512 so a wide zone cannot corner
  -- the restore (all near offsets in-zone).
  local surface = dest.surface
  local radii = { 32, 64, 128, 256, 512 }
  local dirs = {
    { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 },
    { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 },
  }
  local found = false
  for ri = 1, #radii do
    if not found then
      for di = 1, #dirs do
        if not found then
          local pos = {
            x = dest.position.x + radii[ri] * dirs[di][1],
            y = dest.position.y + radii[ri] * dirs[di][2],
          }
          if zone_at(surface.index, pos) == nil then
            local ok, clone = pcall(function()
              return dest.clone({
                position = pos, surface = surface, force = dest.force,
                create_build_effect_smoke = false,
              })
            end)
            if ok and clone and clone.valid then
              restore_pending[#restore_pending + 1] = {
                dest_unit = dest.unit_number, clone = clone,
                player_index = pi, tick = game.tick,
              }
              suppress = true
              found = true
            end
          end
        end
      end
    end
  end
  if found then return end
  -- no clone spot anywhere (fully zoned map or clone-hostile entity):
  -- fail closed - rebuild the destination wholesale from the pre-paste
  -- snapshot once the paste settles (generic settings beyond contents and
  -- recipe are not restorable without a clone spot: documented last resort)
  local quality
  pcall(function() quality = dest.quality and dest.quality.name end)
  local snap = {
    name = dest.name,
    position = { x = dest.position.x, y = dest.position.y },
    direction = dest.direction,
    force = dest.force.name,
    quality = quality,
    surface_index = surface.index,
    player_index = pi,
    contents = capture_entity_contents(dest),
    no_spill = true,
  }
  local okr, rec = pcall(function() return dest.get_recipe() end)
  if okr and rec then snap.recipe = rec.name end
  doomed_pastes[dest.unit_number] = snap
  notify_blocked(pi)
end

local function on_entity_settings_pasted(event)
  local dest = event.destination
  if not (dest and dest.valid) then return end
  -- last-resort path: no clone spot existed, so rebuild the destination
  -- from the pre-paste snapshot (the paste is thereby undone wholesale)
  local snap = doomed_pastes[dest.unit_number]
  if snap then
    doomed_pastes[dest.unit_number] = nil
    pcall(function() dest.destroy() end)
    queue_recreate(snap)
    notify_blocked(snap.player_index)
    return
  end
  for i = #restore_pending, 1, -1 do
    local r = restore_pending[i]
    if r.dest_unit == dest.unit_number then
      table.remove(restore_pending, i)
      if r.clone and r.clone.valid then
        local player = game.get_player(r.player_index)
        pcall(function() dest.copy_settings(r.clone, player) end)
        pcall(function() r.clone.destroy() end)
      end
      notify_blocked(r.player_index)
    end
  end
  suppress = false
end

local function on_gui_opened(event)
  local pi = event.player_index
  if not pi then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local ok, has_pos = pcall(function() return entity.position end)
  if not (ok and has_pos) then return end -- equipment grids and non-map GUIs
  if zg.can(pi, entity.position, entity.surface.index, "gui") then return end
  local player = game.get_player(pi)
  if player then player.opened = nil end
  notify_blocked(pi)
end

local function on_player_rotated_entity(event)
  if suppress then return end
  local pi = event.player_index
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if zg.can(pi, entity.position, entity.surface.index, "rotate") then return end
  local guard = 0
  while entity.valid and entity.direction ~= event.previous_direction and guard < 8 do
    local ok = entity.rotate({ reverse = true, by_player = pi })
    if not ok then break end
    guard = guard + 1
  end
  notify_blocked(pi)
end

local function on_player_flipped_entity(event)
  if suppress then return end
  local pi = event.player_index
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if zg.can(pi, entity.position, entity.surface.index, "flip") then return end
  -- The flip event reports no previous state, so the enacted world flip is
  -- reconstructed from the post-state: a world-horizontal flip is a pure
  -- mirroring toggle for north/south-facing entities and mirroring plus a
  -- half-turn for east/west-facing ones (vertical is the complement); both
  -- are involutions, so re-applying the same flip reverts it.
  local d = entity.direction or 0
  local eastwest = (d % 4) == 2
  local add_turn = (event.horizontal == true) == eastwest
  pcall(function()
    if type(entity.mirroring) == "boolean" then
      entity.mirroring = not entity.mirroring
    end
  end)
  if add_turn then
    pcall(function() entity.direction = (d + 4) % 8 end)
  end
  notify_blocked(pi)
end

-- Resolves the player behind a character cause. Real players come from
-- connected_players; the acceptance seam also matches fabricated
-- character tables against the mock registry.
local function attacker_player_of(cause)
  if not (cause and cause.valid and cause.type == "character") then return nil end
  for _, p in ipairs(game.connected_players) do
    if p.character == cause then return p end
  end
  for _, mock in pairs(mock_registry) do
    if mock.character == cause then return mock end
  end
  return nil
end

-- Pre-mine hooks: on_pre_player_mined_item / on_robot_pre_mined fire
-- BEFORE the engine removes the entity (manual mining settles client-side
-- and cannot be cancelled; robots are server-decided, but the pre window is
-- still the only faithful snapshot point). Capture fluids + grids here.
local function on_pre_player_mined_item(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  note_pre_state(entity)
end

local function on_robot_pre_mined(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  note_pre_state(entity)
end

local function on_entity_damaged(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  -- zone-first fast path: outside every zone nothing applies, and damage is
  -- the hottest event in the game (the player resolution below costs a
  -- connected_players scan plus a mock-registry walk)
  local pos = entity.position
  local sidx = entity.surface.index
  if zone_at(sidx, pos) == nil then return end
  local attacker = attacker_player_of(event.cause)
  if attacker
    and zg.can(attacker.index, pos, sidx, "damage") then
    return -- permitted attacker: the damage is real
  end
  -- Any other cause inside a zone (biters, explosions, stray fire, blocked
  -- players, unattributable) is rolled back: the zero-landing rule. The
  -- one-shot-kill edge (damage >= max_health settles death before the
  -- restore path runs) is covered by the on_entity_died backstop below.
  local z = zone_at(entity.surface.index, entity.position)
  if z == nil then return end
  local ok, health = pcall(function() return entity.health end)
  if ok and health then
    -- re-add the damage; the health setter clamps to max automatically
    pcall(function() entity.health = entity.health + (event.final_damage_amount or 0) end)
  end
  if attacker then notify_blocked(attacker.index) end
end

local function on_player_mined_entity(event)
  local pi = event.player_index
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if zg.can(pi, entity.position, entity.surface.index, "mine") then
    local p = game.get_player(pi)
    if p then bump_stat(p.name, "mined") end
    return
  end
  if event.buffer and event.buffer.valid then event.buffer.clear() end -- zero yield
  local quality
  pcall(function() quality = entity.quality and entity.quality.name end)
  -- snapshot cargo + recipe so the rebuilt block is identical
  local snap = {
    name = entity.name,
    position = { x = entity.position.x, y = entity.position.y },
    direction = entity.direction,
    force = entity.force.name,
    quality = quality,
    surface_index = entity.surface.index,
    player_index = pi,
    contents = capture_entity_contents(entity),
    pre_state = take_pre_state(entity),
  }
  local okr, rec = pcall(function() return entity.get_recipe() end)
  if okr and rec then snap.recipe = rec.name end
  queue_recreate(snap)
  notify_blocked(pi)
end

-- Robot mining carries no player_index: the mark-approval gate is the only
-- verdict. A robot mining a block nobody approved gets zero landing (its
-- buffer is cleared) and the block returns via the recreate queue.
local function on_robot_mined_entity(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local unit = entity.unit_number
  local appr = decon_approved[unit]
  local pos = { x = entity.position.x, y = entity.position.y }
  local sidx = entity.surface.index
  if zone_at(sidx, pos) ~= nil then
    if not (appr and can_name(appr.name, pos, sidx)) then
      -- zero-landing: the robot gets nothing, the block returns intact
      if event.buffer and event.buffer.valid then event.buffer.clear() end
      local quality
      pcall(function() quality = entity.quality and entity.quality.name end)
      local snap = {
        name = entity.name,
        position = { x = pos.x, y = pos.y },
        direction = entity.direction,
        force = entity.force.name,
        quality = quality,
        surface_index = sidx,
        contents = capture_entity_contents(entity),
        pre_state = take_pre_state(entity),
        no_spill = true, -- the recreate path owns the cargo: never spill
      }
      local okr, rec = pcall(function() return entity.get_recipe() end)
      if okr and rec then snap.recipe = rec.name end
      queue_recreate(snap)
      pcall(function()
        log("[guard] robot mining rejected at [" .. math.floor(pos.x)
          .. "," .. math.floor(pos.y) .. "] surface " .. sidx
          .. " entity " .. entity.name)
      end)
    end
  end
  -- the mark is consumed by this mining attempt either way
  if unit then decon_approved[unit] = nil end
end

-- Reverts tiles to the event's reported pre-state (old_tile): the true
-- previous top layer, not the foundation below it (a concrete-over-grass
-- drag returns to concrete, not grass).
local function old_name_of(t)
  local old = t.old_tile
  if old == nil then return nil end
  if type(old) ~= "string" then return old.name end
  return old
end

local function revert_tiles(surface, tiles)
  local revert = {}
  local skipped = 0
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    local old_name = old_name_of(t)
    if pos and old_name then
      revert[#revert + 1] = { name = old_name, position = { x = pos.x, y = pos.y } }
    else
      -- no pre-state available for this tile: cannot revert it
      skipped = skipped + 1
    end
  end
  if #revert > 0 then
    pcall(function() surface.set_tiles(revert, false, false, false) end)
  end
  return #revert, skipped
end

local function on_player_built_tile(event)
  if suppress then return end
  local pi = event.player_index
  if not pi then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local tiles = event.tiles or {}
  -- per-tile verdict: only tiles that landed inside a denying zone revert;
  -- a mixed drag keeps its outside-zone share
  local denied = {}
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    if pos and not zg.can(pi, pos, event.surface_index, "tile") then
      denied[#denied + 1] = t
    end
  end
  if #denied == 0 then return end
  local reverted, skipped = revert_tiles(surface, denied)
  if reverted > 0 then
    -- refund what the drag consumed: only tiles whose top layer actually
    -- changed (re-placing the same tile type consumes no item)
    local new_name = event.tile and event.tile.name
    local refund = 0
    for i = 1, #denied do
      if old_name_of(denied[i]) ~= new_name then refund = refund + 1 end
    end
    if refund > 0 then
      local player = game.get_player(pi) or mock_registry[pi]
      if player then
        local stack = { name = new_name, count = refund }
        local q = event.quality
        local qn = type(q) == "table" and q.name or q
        if qn and qn ~= "normal" then stack.quality = qn end
        local inserted = 0
        pcall(function() inserted = player.insert(stack) end)
        local remaining = refund - (inserted or 0)
        if remaining > 0 then
          stack.count = remaining
          local first = denied[1]
          local pos = first.position or first
          local p = player.character and player.character.position or pos
          pcall(function()
            surface.spill_item_stack({
              position = p, stack = stack, enable_looted = true,
              force = player.force, allow_belts = false,
            })
          end)
        end
      end
    end
    notify_blocked(pi)
  end
  if skipped > 0 then
    pcall(function()
      log("[guard] tile revert skipped " .. skipped
        .. " tile(s) without pre-state on surface " .. event.surface_index)
    end)
  end
end

local function on_robot_built_tile(event)
  if suppress then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local robot = event.robot
  local user = robot and robot.valid and robot.last_user
  if not user then return end
  local tiles = event.tiles or {}
  -- per-tile verdict, same as the player drag
  local denied = {}
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    if pos and not zg.can(user.index, pos, event.surface_index, "robot-tile") then
      denied[#denied + 1] = t
    end
  end
  if #denied == 0 then return end
  local reverted, _skipped = revert_tiles(surface, denied)
  if reverted > 0 then
    -- refund the robot's payload on the ground at its position
    local stack = { name = event.tile and event.tile.name, count = reverted }
    local q = event.quality
    local qn = type(q) == "table" and q.name or q
    if qn and qn ~= "normal" then stack.quality = qn end
    local first = denied[1]
    local pos = first.position or first
    local p = robot.valid and robot.position or pos
    pcall(function()
      surface.spill_item_stack({
        position = p, stack = stack, enable_looted = true,
        force = user.force, allow_belts = false,
      })
    end)
  end
end

-- Mining tiles (uprooting landfill/concrete) was v0.1-unhandled: the same
-- per-tile verdict applies, the removed layer is restored and the yield is
-- taken back out of the miner's inventory (granted by the engine before
-- this event fires; best effort).
local function on_player_mined_tile(event)
  if suppress then return end
  local pi = event.player_index
  if not pi then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local tiles = event.tiles or {}
  local restore = {}
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    local old_name = old_name_of(t)
    if pos and old_name and not zg.can(pi, pos, event.surface_index, "mine") then
      restore[#restore + 1] = { name = old_name, position = { x = pos.x, y = pos.y } }
    end
  end
  if #restore == 0 then return end
  pcall(function() surface.set_tiles(restore, false, false, false) end)
  local player = game.get_player(pi) or mock_registry[pi]
  if player and player.remove_item then
    local by_name = {}
    for i = 1, #restore do
      local nm = restore[i].name
      by_name[nm] = (by_name[nm] or 0) + 1
    end
    for nm, cnt in pairs(by_name) do
      pcall(function() player.remove_item({ name = nm, count = cnt }) end)
    end
  end
  notify_blocked(pi)
end

-- Robot tile mining: same restore; the yield rides the robot's cargo with
-- no buffer handle to reclaim (v0.1.1 known edge, tiles only).
local function on_robot_mined_tile(event)
  if suppress then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local robot = event.robot
  local user = robot and robot.valid and robot.last_user
  local tiles = event.tiles or {}
  local restore = {}
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    local old_name = old_name_of(t)
    local allowed = pos and user
      and zg.can(user.index, pos, event.surface_index, "robot-mine")
    if pos and old_name and not allowed then
      restore[#restore + 1] = { name = old_name, position = { x = pos.x, y = pos.y } }
    end
  end
  if #restore == 0 then return end
  pcall(function() surface.set_tiles(restore, false, false, false) end)
  pcall(function()
    log("[guard] robot tile mining reverted " .. #restore
      .. " tile(s) on surface " .. event.surface_index)
  end)
end

-- ===== 8b. one-shot-kill backstop (2026-12-16 damage ruling) =============
-- Damage >= max_health settles death before the restore path above runs,
-- so a zone entity dying from anything other than a permitted player
-- removal is revived in place (same name, tile and direction) on the
-- next tick. Engine-dropped loot is a v0.1 known gap (duplication face):
-- the revive path never spills compensation items (no_spill).
local NO_REVIVE_TYPES = {
  character = true, corpse = true, ["item-entity"] = true,
  ["item-request-proxy"] = true, ghost = true,
}

local function on_entity_died(event)
  local entity = event.entity
  if entity == nil then return end
  -- surface + position first: zone membership gates the heavy snapshot
  local ok, pos, sidx = pcall(function()
    return { x = entity.position.x, y = entity.position.y }, entity.surface.index
  end)
  if not ok then return end -- dying entity no longer readable
  if zone_at(sidx, pos) == nil then return end
  local snap = {}
  local ok2 = pcall(function()
    snap.name = entity.name
    snap.type = entity.type
    snap.force = entity.force.name
  end)
  if not ok2 then return end
  if NO_REVIVE_TYPES[snap.type] then return end
  if snap.force ~= "player" then return end -- biters/loot/trees pass
  local attacker = attacker_player_of(event.cause)
  if attacker
    and zg.can(attacker.index, pos, sidx, "damage") then
    return -- permitted attacker: the kill is real
  end
  snap.surface_index = sidx
  snap.position = pos
  pcall(function() snap.direction = entity.direction end)
  pcall(function() snap.quality = entity.quality and entity.quality.name end)
  snap.no_spill = true
  queue_recreate(snap)
end

-- ===== 8c. train manual-mode gate (2026-12-16 train rulings) =============
-- 2.1 has no dedicated input_action for switching a train to manual (the
-- full action list was captured live), so the fallback is
-- on_train_changed_state. Attribution is the DRIVER only: a guest riding
-- along must not keep a hijacked train running just because a member
-- sits somewhere in the same train. Driverless manual (script/remote/AI)
-- reverts too; riding itself is never intercepted.
local MANUAL_TRAIN_STATES = {
  [defines.train_state.manual_control] = true,
  [defines.train_state.manual_control_stop] = true,
}

-- get_driver lives on the car entities (LuaEntity), not on LuaTrain, so
-- probe every locomotive of the train for a driver.
local function train_driver(train)
  local ok, locos = pcall(function() return train.locomotives end)
  if not ok or type(locos) ~= "table" then return nil end
  for _, arr in pairs(locos) do
    if type(arr) == "table" then
      for j = 1, #arr do
        local ok2, drv = pcall(function() return arr[j].get_driver() end)
        if ok2 and drv then return drv end
      end
    end
  end
  return nil
end

-- The driver may be a LuaPlayer, a player-less character, a remote-
-- controlled entity, or nil: anything without a member+ player at the
-- wheel reverts to automatic (the schedule self-heals).
local function train_driver_allowed(driver)
  if driver == nil then return false end
  if driver.object_name == "LuaPlayer" then
    return player_rank(driver) >= 2
  end
  local ok, p = pcall(function() return driver.player end)
  if ok and p then return player_rank(p) >= 2 end
  return false
end

-- 2.x engine default: newly created rolling stock idles in manual mode
local ROLLING_STOCK = {
  ["locomotive"] = true, ["cargo-wagon"] = true,
  ["fluid-wagon"] = true, ["artillery-wagon"] = true,
}
on_rolling_stock_built = function(entity)
  if not ROLLING_STOCK[entity.type] then return end
  local ok, train = pcall(function() return entity.train end)
  if not ok or not train then return end
  local ok2, manual = pcall(function() return train.manual_mode end)
  if not ok2 or not manual then return end
  if train_driver_allowed(train_driver(train)) then return end
  pcall(function() train.manual_mode = false end)
end

local function on_train_changed_state(event)
  local train = event.train
  if not (train and train.valid) then return end
  if not MANUAL_TRAIN_STATES[train.state] then return end
  local driver = train_driver(train)
  if train_driver_allowed(driver) then return end
  pcall(function() train.manual_mode = false end)
  if driver and driver.object_name == "LuaPlayer" then
    notify_blocked(driver.index, "train-manual-reverted")
  end
end

-- ===== 9. zone tool (deconstruction-planner drag) =======================

local function on_player_deconstructed_area(event)
  local pi = event.player_index
  if not pi then return end
  local player = game.get_player(pi) or mock_registry[pi]
  if not player then return end
  -- arming is keyed by NAME and expiring; authority is re-checked here so
  -- a demotion between arming and dragging ends the tool's power
  local armed_tick = tool_armed[player.name]
  if not armed_tick then return end
  tool_armed[player.name] = nil
  if game.tick - armed_tick > TOOL_ARM_TTL then return end -- stale arm
  local admin_only = settings.global["factorio-guard-zone-tool-admin-only"].value
  if admin_only and player_rank(player) < 4 then
    player.print({ "factorio-guard.tool-admin-only" })
    return
  end
  local area = event.area
  local lt = area.left_top or area[1]
  local rb = area.right_bottom or area[2]
  local x1 = math.floor(math.min(lt.x, rb.x) + 0.5)
  local y1 = math.floor(math.min(lt.y, rb.y) + 0.5)
  local x2 = math.floor(math.max(lt.x, rb.x) + 0.5)
  local y2 = math.floor(math.max(lt.y, rb.y) + 0.5)
  if x2 - x1 < 1 or y2 - y1 < 1 then return end -- ignore degenerate drags
  zg.create_zone(player, { x = x1, y = y1 }, { x = x2, y = y2 }, event.surface.index)
  -- undo the deconstruction marks this very drag produced
  pcall(function()
    event.surface.cancel_deconstruct_area({
      area = { left_top = { x = x1, y = y1 }, right_bottom = { x = x2, y = y2 } },
      force = player.force, player = player,
    })
  end)
  if player.cursor_stack and player.cursor_stack.valid then
    player.cursor_stack.clear()
  end
end

-- ===== 10. GUI ===========================================================

local gui_tab = {} -- runtime; [player_index] = "zones" | "players"
local gui_row_map = {} -- runtime; [operator index] = { dropdown name -> target }

local function gui_frame(player)
  return player.gui.screen["zg-frame"]
end

local function close_gui(player)
  local f = gui_frame(player)
  if f then f.destroy() end
  gui_tab[player.index] = nil
  gui_row_map[player.index] = nil
end

local function zone_line_caption(zone)
  local a = zone.area
  return string.format("#%d  [%d, %d] - [%d, %d]", zone.id,
    math.floor(a.left_top.x), math.floor(a.left_top.y),
    math.floor(a.right_bottom.x), math.floor(a.right_bottom.y))
end

local function build_zones_tab(player, content)
  local count = 0
  for _ in pairs(storage.zones) do count = count + 1 end
  if count == 0 then
    content.add({ type = "label", caption = { "factorio-guard.gui-no-zones" } })
    return
  end
  local scroll = content.add({
    type = "scroll-pane", name = "zg-zones-scroll", vertical_scroll_policy = "auto",
  })
  scroll.style.maximal_height = 300
  local zt = scroll.add({ type = "table", name = "zg-zones-table", column_count = 4 })
  local ids = {}
  for id in pairs(storage.zones) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return a < b end)
  for _, id in ipairs(ids) do
    local z = storage.zones[id]
    zt.add({ type = "label", caption = zone_line_caption(z) })
    local selected = 4
    for i, r in ipairs(MIN_ROLES) do
      if r == z.min_role then selected = i end
    end
    zt.add({
      type = "drop-down", name = "zg-minrole-" .. id,
      items = {
        { "factorio-guard.minrole-public" }, { "factorio-guard.minrole-guest" },
        { "factorio-guard.minrole-member" }, { "factorio-guard.minrole-admin" },
      },
      selected_index = selected,
    })
    zt.add({
      type = "button", name = "zg-locate-" .. id,
      caption = { "factorio-guard.gui-locate" },
    })
    zt.add({
      type = "button", name = "zg-delete-" .. id,
      caption = { "factorio-guard.gui-delete" },
    })
  end
end

local ROW_ROLES_FULL = { "visitor", "guest", "member", "trusted" }
local ROW_ROLES_LIMITED = { "visitor", "guest", "member" }

local function sanitize_gui_name(name)
  return (name:gsub("[^%w]", "-"))
end

local function role_items(roles)
  local items = {}
  for i = 1, #roles do
    items[i] = { "factorio-guard.role-" .. roles[i] }
  end
  return items
end

-- One build path for both views. The full view (admin tier) renders role
-- dropdowns for every row below admin (never itself) plus the whitelist
-- info line and the default-role flow; the restricted view (trusted)
-- renders only member-and-below target controls, never itself, never
-- peer/admin rows, and no default-role controls.
local function build_players_tab(player, content, restricted)
  local names = {}
  for _, p in pairs(game.players) do names[#names + 1] = p.name end
  for name in pairs(storage.role_map) do
    local known = false
    for _, n in ipairs(names) do if n == name then known = true end end
    if not known then names[#names + 1] = name end
  end
  table.sort(names)
  if #names == 0 then
    content.add({ type = "label", caption = { "factorio-guard.gui-no-players" } })
    return
  end
  local op_rank = player_rank(player)
  local row_map = {}
  gui_row_map[player.index] = row_map
  local scroll = content.add({
    type = "scroll-pane", name = "zg-players-scroll", vertical_scroll_policy = "auto",
  })
  scroll.style.maximal_height = 260
  local pt = scroll.add({
    type = "table", name = "zg-players-table", column_count = 8,
  })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-player" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-role" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-online" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-built" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-mined" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-audit" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-status" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-actions" } })
  for _, name in ipairs(names) do
    local role = storage.role_map[name] or storage.default_role or "visitor"
    local p = game.players[name] or mock_by_name(name)
    local rec = storage.stats[name] or { built = 0, mined = 0 }
    local online_h = (p and p.online_time or 0) / TICKS_PER_HOUR
    local ring = storage.audit[name] or {}
    pt.add({ type = "label", caption = name })
    pt.add({ type = "label", caption = { "factorio-guard.role-" .. role } })
    pt.add({ type = "label", caption = string.format("%.1fh", online_h) })
    pt.add({ type = "label", caption = tostring(rec.built or 0) })
    pt.add({ type = "label", caption = tostring(rec.mined or 0) })
    pt.add({ type = "label", caption = tostring(#ring) })
    local status
    if role ~= "guest" then
      status = { "factorio-guard.status-none" }
    elseif storage.manual[name] then
      status = { "factorio-guard.status-manual" }
    elseif not settings.global["factorio-guard-auto-promote"].value then
      status = { "factorio-guard.status-off" }
    else
      local th = promote_settings()
      local recd = {
        admin = (p and p.admin) or false,
        online_hours = online_h,
        role = role,
        manual = false,
        built = rec.built or 0,
      }
      if promotion_verdict(recd, th) then
        status = { "factorio-guard.status-ready" }
      else
        status = { "factorio-guard.status-pending" }
      end
    end
    pt.add({ type = "label", caption = status })
    -- role controls: the admin tier sees every row below admin (never
    -- itself); trusted sees member-and-below rows only (never itself).
    -- Every change routes through the request_role_change backend gate.
    local tgt_rank = ROLE_RANK[role] or 1
    if role == "admin" or (p and p.admin) then tgt_rank = 4 end
    local render_control = false
    if op_rank >= 4 then
      render_control = name ~= player.name and tgt_rank < 4
    elseif op_rank == 3 then
      render_control = name ~= player.name and tgt_rank <= 2
    end
    if render_control then
      local roles = op_rank >= 4 and ROW_ROLES_FULL or ROW_ROLES_LIMITED
      local selected = 0
      for i = 1, #roles do if roles[i] == role then selected = i end end
      local dd = pt.add({
        type = "drop-down", name = "zg-rowrole-" .. sanitize_gui_name(name),
        items = role_items(roles), selected_index = selected,
      })
      dd.style.minimal_width = 110
      row_map[dd.name] = name
    else
      pt.add({ type = "label", caption = "-" })
    end
  end
  if not restricted then
    local owners = server_owners()
    local info = content.add({ type = "label" })
    if #owners == 0 then
      info.caption = { "factorio-guard.gui-whitelist-empty" }
    else
      info.caption = { "factorio-guard.gui-server-owners", table.concat(owners, ", ") }
    end
    local def = content.add({
      type = "flow", name = "zg-default-flow", direction = "horizontal",
    })
    def.add({ type = "label", caption = { "factorio-guard.gui-default-role" } })
    for _, role in ipairs({ "visitor", "guest", "member" }) do
      def.add({
        type = "button", name = "zg-default-" .. role,
        caption = { "factorio-guard.role-" .. role },
      })
    end
  end
end

local function rebuild_content(player)
  local f = gui_frame(player)
  if not f then return end
  local content = f["zg-content"]
  if content then content.destroy() end
  content = f.add({ type = "flow", name = "zg-content", direction = "vertical" })
  gui_row_map[player.index] = {}
  local restricted = player_rank(player) == 3
  local tab = gui_tab[player.index] or "zones"
  if restricted then
    build_players_tab(player, content, true)
  elseif tab == "players" then
    build_players_tab(player, content, false)
  else
    build_zones_tab(player, content)
  end
end

local function open_gui(player)
  local rank = player_rank(player)
  if rank < 3 then
    player.print({ "factorio-guard.gui-admin-only" })
    return
  end
  close_gui(player)
  local f = player.gui.screen.add({
    type = "frame", name = "zg-frame", caption = { "factorio-guard.gui-title" },
    direction = "vertical",
  })
  if rank >= 4 then
    local tabs = f.add({ type = "flow", name = "zg-tabs", direction = "horizontal" })
    tabs.add({
      type = "button", name = "zg-tab-zones", caption = { "factorio-guard.gui-tab-zones" },
    })
    tabs.add({
      type = "button", name = "zg-tab-players", caption = { "factorio-guard.gui-tab-players" },
    })
    gui_tab[player.index] = "zones"
  else
    -- trusted restricted view: Players tab only, no tab buttons rendered
    gui_tab[player.index] = "players"
  end
  f.add({ type = "flow", name = "zg-content", direction = "vertical" })
  rebuild_content(player)
  pcall(function() player.opened = f end)
end


-- runtime; [player_index] = zone id awaiting delete confirmation
local gui_confirm_zone = {}

local function close_zone_confirm(player)
  local f = player.gui.screen["zg-confirm-frame"]
  if f then pcall(function() f.destroy() end) end
end

local function open_zone_confirm(player, id)
  local zone = storage.zones[id]
  if not zone then return end
  close_zone_confirm(player)
  local f = player.gui.screen.add({
    type = "frame", name = "zg-confirm-frame",
    caption = { "factorio-guard.zone-confirm-title", id },
    direction = "vertical",
  })
  f.add({
    type = "label", name = "zg-confirm-info",
    caption = { "factorio-guard.zone-confirm-info", id,
                { "factorio-guard.minrole-" .. zone.min_role } },
  })
  f.add({
    type = "label", name = "zg-confirm-warning",
    caption = { "factorio-guard.zone-confirm-warning" },
  })
  local flow = f.add({ type = "flow", name = "zg-confirm-flow", direction = "horizontal" })
  flow.add({ type = "button", name = "zg-confirm-yes",
             caption = { "factorio-guard.zone-confirm-yes" } })
  flow.add({ type = "button", name = "zg-confirm-cancel",
             caption = { "factorio-guard.zone-confirm-cancel" } })
  pcall(function() player.opened = f end)
end

local function on_gui_click(event)
  local pi = event.player_index
  local player = game.get_player(pi) or mock_registry[pi]
  if not player then return end
  local name = event.element.name
  if name == "zg-tab-zones" or name == "zg-tab-players" then
    -- tab buttons only exist in the full (admin-tier) view
    if player_rank(player) >= 4 then
      gui_tab[pi] = name == "zg-tab-players" and "players" or "zones"
      rebuild_content(player)
    end
    return
  end
  if name == "zg-confirm-cancel" then
    gui_confirm_zone[pi] = nil
    close_zone_confirm(player)
    return
  end
  if name == "zg-confirm-yes" then
    local id = gui_confirm_zone[pi]
    gui_confirm_zone[pi] = nil
    close_zone_confirm(player)
    if id and delete_zone(id) then rebuild_content(player) end
    return
  end
  if player_rank(player) < 4 then return end
  local id_s = name:match("^zg%-delete%-(%d+)$")
  if id_s then
    -- AMEND 11.2: deletion is two-step. The row button only opens a
    -- confirmation dialog (zone id + threshold + the exposure warning);
    -- zg-confirm-yes above performs the actual delete_zone, which drops
    -- data + render objects and leaves every entity inside untouched.
    local id = tonumber(id_s)
    if id and storage.zones[id] then
      gui_confirm_zone[pi] = id
      open_zone_confirm(player, id)
    end
    return
  end
  local loc_id = name:match("^zg%-locate%-(%d+)$")
  if loc_id then
    -- locate (2026-12-17 ruling): jump the map view to the zone center so
    -- the operator can see where a listed zone actually sits. Factorio 2.1
    -- removed LuaPlayer.zoom_to_world/open_map, so the M-key face is the
    -- remote controller: set_controller accepts position+surface for the
    -- remote type, then zoom 0.5 (1 = world scale, <1 zooms out) leaves a
    -- comfortable margin. Camera-only action: nothing is persisted, the
    -- player can wheel-zoom freely and ESC returns to their character.
    -- pcall keeps mock harness players harmless either way.
    local zone = storage.zones[tonumber(loc_id)]
    if zone then
      local a = zone.area
      local center = {
        x = (a.left_top.x + a.right_bottom.x) / 2,
        y = (a.left_top.y + a.right_bottom.y) / 2,
      }
      pcall(function()
        player.set_controller({
          type = defines.controllers.remote,
          position = center,
          surface = zone.surface_index,
        })
      end)
      pcall(function() player.zoom = 0.5 end)
    end
    return
  end
  local def_role = name:match("^zg%-default%-(%w+)$")
  if def_role then
    -- default role stays inside the auto-assignable band (member max)
    if GUI_ROLE_RANK[def_role] and GUI_ROLE_RANK[def_role] <= 2 then
      storage.default_role = def_role
      player.print({ "factorio-guard.default-role-set", { "factorio-guard.role-" .. def_role } })
    end
  end
end

local function on_gui_selection_state_changed(event)
  local pi = event.player_index
  local player = game.get_player(pi) or mock_registry[pi]
  if not player then return end
  local name = event.element.name
  local row = name and gui_row_map[pi] and gui_row_map[pi][name]
  if row then
    -- per-row role dropdown: the full view offers visitor..trusted, the
    -- restricted view only visitor..member; both go through the backend
    -- double gate, so every ladder rule is enforced at one place.
    local roles = player_rank(player) >= 4 and ROW_ROLES_FULL or ROW_ROLES_LIMITED
    local role = roles[event.element.selected_index]
    if role then
      local target = game.players[row] or mock_by_name(row)
      if target then
        local ok, reason = zg.request_role_change(player, target, role)
        if not ok then
          player.print({ "factorio-guard." .. (reason or "role-denied-authority") })
        end
        rebuild_content(player)
      end
    end
    return
  end
  if player_rank(player) < 4 then return end -- zone dropdowns: admin only
  local id_s = name and name:match("^zg%-minrole%-(%d+)$")
  if id_s then
    local id = tonumber(id_s)
    local idx = event.element.selected_index
    local role = MIN_ROLES[idx] or "admin"
    local zone = storage.zones[id]
    if zone then
      zone.min_role = role
      sweep_zone(zone)
      queue_render()
      player.print({ "factorio-guard.zone-role-set", id, { "factorio-guard.minrole-" .. role } })
    end
  end
end

local function on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  if event.element and event.element.name == "zg-frame" then
    close_gui(player)
  elseif event.element and event.element.name == "zg-confirm-frame" then
    gui_confirm_zone[event.player_index] = nil
    close_zone_confirm(player)
  end
end

-- Seat teardown: everything keyed by the player index dies with the seat
-- (indexes are recycled by the engine), and name-keyed arming dies with
-- the identity. Left = disconnect (data may return); removed = deleted.
local function on_player_left_game(event)
  local pi = event.player_index
  local p = game.get_player(pi)
  local name = (p and p.name) or player_name_of(pi) or pi_name[pi]
  gui_tab[pi] = nil
  gui_row_map[pi] = nil
  notify_last[pi] = nil
  last_zone[pi] = nil
  entry_notice[pi] = nil
  if name then
    tool_armed[name] = nil
    pi_name[pi] = name
  end
end

local function on_player_removed(event)
  local pi = event.player_index
  local name = player_name_of(pi) or pi_name[pi]
  gui_tab[pi] = nil
  gui_row_map[pi] = nil
  notify_last[pi] = nil
  last_zone[pi] = nil
  entry_notice[pi] = nil
  pi_name[pi] = nil
  if name then tool_armed[name] = nil end
end

-- ===== 11. commands ======================================================

-- the zone-tool body, shared by the command and the acceptance seam
local function zone_tool_impl(player)
  local admin_only = settings.global["factorio-guard-zone-tool-admin-only"].value
  if admin_only and player_rank(player) < 4 then
    player.print({ "factorio-guard.tool-admin-only" })
    return false
  end
  -- armed by NAME with a TTL; the drag re-checks authority anyway
  tool_armed[player.name] = game.tick
  local cursor = player.cursor_stack
  if cursor and cursor.valid then
    cursor.set_stack({ name = "deconstruction-planner" })
  end
  player.print({ "factorio-guard.tool-armed" })
  return true
end

commands.add_command("zone-tool", { "factorio-guard.command-zone-tool" }, function(event)
  local pi = event.player_index
  if not pi then return end -- server console has no cursor
  local player = game.get_player(pi)
  if not player then return end
  zone_tool_impl(player)
end)

commands.add_command("zone-gui", { "factorio-guard.command-zone-gui" }, function(event)
  local pi = event.player_index
  if not pi then return end
  local player = game.get_player(pi)
  if player then open_gui(player) end
end)

-- /guard <sub>: the auxiliary single-entry command channel (2026-12-16).
-- help/whoami are player-safe; admin-class subcommands are console/RCON
-- only (players are pointed at /zone-gui, the official management face);
-- the test subdomain is gated by a runtime setting (default off).
--
-- Output privacy contract (2026-12-16): every reply goes to the caller's
-- own face only - player.print for players (command text never enters
-- public chat and the replies must not either), the server log for
-- console/rcon. The global broadcast print is banned in this handler: it
-- would reveal who is probing permissions to every connected player.
-- Role-change notifications still go privately to the affected player
-- only (set_player_role semantics unchanged).
--
-- help form (2026-12-16): /guard help [sub] is the only deep-help form -
-- the list mentions it; /guard <sub> help is a plain argument error that
-- points back to /guard help <sub> (no per-handler help branches).
local GUARD_ADMIN_SUBS = {
  promote = true, demote = true, zones = true, ["zone-delete"] = true,
}

local GUARD_HELP_TOPICS = {
  help = true, whoami = true, promote = true, demote = true,
  zones = true, ["zone-delete"] = true, test = true,
}

local function guard_console_operator()
  -- console/rcon is the owner face: rank 4 through the same player_rank
  -- path (admin flag, never a role_map "admin" anchor).
  return { name = "<console>", admin = true }
end

local function guard_command_impl(event)
  local param = (event.parameter or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if param == "" then
    return { ok = false, msg = { "factorio-guard.guard-usage" } }
  end
  local sub, rest = param:match("^(%S+)%s*(.*)$")
  rest = (rest or ""):gsub("^%s+", "")
  local player = event.player_index
    and (game.get_player(event.player_index) or mock_registry[event.player_index])
    or nil
  if sub == "help" then
    if rest == "" then
      return { ok = true, msg = { "factorio-guard.guard-help" } }
    elseif GUARD_HELP_TOPICS[rest] then
      return { ok = true, msg = { "factorio-guard.guard-help-" .. rest } }
    end
    return { ok = false, msg = { "factorio-guard.guard-unknown", rest } }
  elseif sub == "whoami" then
    if not player then
      return { ok = false, msg = { "factorio-guard.guard-whoami-console" } }
    end
    local role = storage.role_map[player.name] or storage.default_role or "visitor"
    return {
      ok = true,
      msg = { "factorio-guard.guard-whoami", { "factorio-guard.role-" .. role }, player_rank(player) },
    }
  elseif GUARD_ADMIN_SUBS[sub] then
    if event.player_index ~= nil then
      return { ok = false, msg = { "factorio-guard.guard-player-use-gui" } }
    end
    if sub == "promote" or sub == "demote" then
      -- trailing "help" (guard promote help) lands here as a single-token
      -- rest: an argument error pointing at the detail page, never a
      -- per-handler help branch.
      local target_name, role = rest:match("^(%S+)%s+(%S+)$")
      if not (target_name and role) then
        return { ok = false, msg = { "factorio-guard.guard-need-args", sub } }
      end
      local target = game.players[target_name] or mock_by_name(target_name)
      if not target then
        return { ok = false, msg = { "factorio-guard.guard-not-found", target_name } }
      end
      local ok, reason = zg.request_role_change(guard_console_operator(), target, role)
      if not ok then
        return { ok = false, msg = { "factorio-guard." .. reason } }
      end
      return {
        ok = true,
        msg = { "factorio-guard.guard-role-set", target_name, { "factorio-guard.role-" .. role } },
      }
    elseif sub == "zones" then
      local count = 0
      for _ in pairs(storage.zones) do count = count + 1 end
      if count == 0 then
        return { ok = true, msg = { "factorio-guard.guard-zones-empty" } }
      end
      local parts = {}
      for id, z in pairs(storage.zones) do
        parts[#parts + 1] = string.format(
          "#%d owner=%s min=%s surface=%d [%d,%d]-[%d,%d]",
          id, z.owner, z.min_role, z.surface_index,
          math.floor(z.area.left_top.x), math.floor(z.area.left_top.y),
          math.floor(z.area.right_bottom.x), math.floor(z.area.right_bottom.y))
      end
      table.sort(parts)
      return { ok = true, raw = table.concat(parts, " | ") }
    elseif sub == "zone-delete" then
      local id = tonumber(rest:match("^(%d+)$"))
      if not id then
        return { ok = false, msg = { "factorio-guard.guard-need-args", "zone-delete" } }
      end
      if delete_zone(id) then
        return { ok = true, msg = { "factorio-guard.guard-zone-deleted", id } }
      end
      return { ok = false, msg = { "factorio-guard.guard-zone-not-found", id } }
    end
  elseif sub == "test" then
    if not settings.global["factorio-guard-test-commands"].value then
      return { ok = false, msg = { "factorio-guard.guard-test-disabled" } }
    end
    if rest == "status" then
      local roles = {}
      for name, role in pairs(storage.role_map) do
        roles[#roles + 1] = name .. "=" .. role
      end
      table.sort(roles)
      local zc = 0
      for _ in pairs(storage.zones) do zc = zc + 1 end
      local mc = 0
      for _ in pairs(mock_registry) do mc = mc + 1 end
      return {
        ok = true,
        raw = string.format("zones=%d roles=[%s] mocks=%d", zc, table.concat(roles, ","), mc),
      }
    end
    return { ok = false, msg = { "factorio-guard.guard-test-unknown" } }
  end
  return { ok = false, msg = { "factorio-guard.guard-unknown", sub } }
end

local function guard_reply(event, result)
  local p = event.player_index
    and (game.get_player(event.player_index) or mock_registry[event.player_index])
    or nil
  if p and p.print then
    p.print(result.msg or result.raw) -- private: the caller only
  else
    -- console/rcon: the server log is the operator channel (never the
    -- global broadcast print - that would leak this interaction to all).
    local line = result.msg and result.msg[1] or result.raw or "?"
    pcall(function() log("[guard] " .. tostring(line)) end)
  end
end

commands.add_command("guard", { "factorio-guard.command-guard" }, function(event)
  local result = guard_command_impl(event)
  guard_reply(event, result)
end)

-- ===== 12. remote interface =============================================

remote.add_interface("factorio-guard", {
  list_zones = function()
    local out = {}
    for id, z in pairs(storage.zones) do
      out[#out + 1] = {
        id = z.id, owner = z.owner, min_role = z.min_role,
        surface_index = z.surface_index, created = z.created,
        area = {
          left_top = { x = z.area.left_top.x, y = z.area.left_top.y },
          right_bottom = { x = z.area.right_bottom.x, y = z.area.right_bottom.y },
        },
      }
    end
    return out
  end,
  get_zone = function(id)
    local z = storage.zones[id]
    if not z then return nil end
    return {
      id = z.id, owner = z.owner, min_role = z.min_role,
      surface_index = z.surface_index, created = z.created,
      area = {
        left_top = { x = z.area.left_top.x, y = z.area.left_top.y },
        right_bottom = { x = z.area.right_bottom.x, y = z.area.right_bottom.y },
      },
    }
  end,
  -- ZG-SEAM-STRIP-BEGIN: acceptance-harness surface; removed from
  -- release zips by the packaging gate (grep-clean _test after strip).
  _test = function(req)
    -- Test seam for the RCON acceptance harness (fabricated stats, simulated
    -- interception repeats, promotion scan over mock players). Product code
    -- paths never call this; mock players are plain Lua tables.
    if req.clear then
      mock_registry = {}
      test_player_names = {}
      storage.test_group_log = {}
      storage.test_notice_log = {}
      return { clear = true }
    end
    if req.clear_notices then
      -- reset only the notice log (privacy assertions need a clean
      -- baseline without wiping mock/role state)
      storage.test_notice_log = {}
      return { cleared = true }
    end
    local out = {}
    if req.mock then
      local m = req.mock
      local pi = m.index
      if pi == nil then
        pi = test_mock_seq
        test_mock_seq = test_mock_seq + 1
      end
      local mock = {
        name = m.name,
        index = pi,
        admin = m.admin or false,
        connected = m.connected ~= false,
        online_time = m.online_time or 0,
        force = game.forces.player, -- LuaForce stand-in for spill paths
        object_name = m.object_name, -- "LuaPlayer" for seam driver seats
        character = m.character, -- fabricated character for damage tests
        gui = { screen = shadow_element({ type = "screen" }) }, -- shadow LuaGui for headless GUI tests
        print = function(msg)
          local key = type(msg) == "table" and msg[1] or tostring(msg)
          local log = storage.test_notice_log[m.name]
          if log == nil then
            log = {}
            storage.test_notice_log[m.name] = log
          end
          log[#log + 1] = key
        end,
      }
      test_player_names[pi] = m.name
      mock_registry[pi] = mock
      if m.role then storage.role_map[m.name] = m.role end
      if m.manual ~= nil then storage.manual[m.name] = m.manual end
      out.mock = m.name
    end
    if req.stats then
      local s = req.stats
      storage.stats[s.name] = {
        built = s.built or 0,
        mined = s.mined or 0,
      }
      out.stats = true
    end
    if req.audit then
      -- req.audit = { name, count }: fabricate a full interception ring
      local a = req.audit
      local ring = {}
      for i = 1, (a.count or 20) do ring[i] = i end
      storage.audit[a.name] = ring
      out.audit = #ring
    end
    if req.simulate then
      -- req.simulate = { index = player_index, times = n } at the same tick
      for _ = 1, (req.simulate.times or 1) do
        notify_blocked(req.simulate.index)
      end
      out.simulate = true
    end
    if req.run then
      local th = req.thresholds or promote_settings()
      local players = {}
      for _, mock in pairs(mock_registry) do players[#players + 1] = mock end
      local vmins = visitor_promote_minutes()
      if type(req.run) == "table" and req.run.visitor_minutes then
        vmins = req.run.visitor_minutes
      end
      out.visitor_promoted = check_visitor_promotions(players, vmins)
      out.promoted = check_promotions(players, th)
      out.count = #players
    end
    if req.get then
      local g = req.get
      local rec = storage.stats[g] or {}
      out.role = storage.role_map[g]
      out.manual = storage.manual[g] or false
      out.built = rec.built or 0
      out.mined = rec.mined or 0
      out.audit = #(storage.audit[g] or {})
      out.notices = storage.test_notice_log[g] or {}
      out.group = storage.test_group_log[g]
    end
    if req.probe then
      -- req.probe = { index, x, y, surface_index }: raw can() verdict plus
      -- the mock's resolved rank, for threshold-matrix red tests
      local pr = req.probe
      out.can = zg.can(pr.index, { x = pr.x, y = pr.y }, pr.surface_index or 1, "probe")
      local mp = mock_registry[pr.index]
      if mp then out.rank = player_rank(mp) end
    end
    if req.role_req then
      -- req.role_req = { operator, target, role } (mock indexes): drives
      -- the request_role_change backend double gate directly
      local rr = req.role_req
      local op = mock_registry[rr.operator]
      local tgt = mock_registry[rr.target]
      if op and tgt then
        local ok, reason = zg.request_role_change(op, tgt, rr.role)
        out.role_req = { ok = ok, reason = reason }
        out.target_role = storage.role_map[tgt.name]
        out.target_admin = tgt.admin
        out.target_group = storage.test_group_log[tgt.name]
      else
        out.role_req = { ok = false, reason = "mock-missing" }
      end
    end
    if req.gui_click or req.gui_select then
      -- req.gui_click = { player, find }: locate an element anywhere in the
      -- player's screen tree and drive the REAL on_gui_click handler with it;
      -- req.gui_select = { player, find, index }: same for selection events
      -- (sets selected_index first). This exercises the production GUI
      -- event path headless, including the delete confirmation flow.
      local gc = req.gui_click or req.gui_select
      local p = game.get_player(gc.player) or mock_by_name(gc.player)
      local elem = nil
      local find_el
      find_el = function(node, ename)
        if node and node.children then
          for _, c in pairs(node.children) do
            if c.name == ename then return c end
            local f = find_el(c, ename)
            if f then return f end
          end
        end
        return nil
      end
      if p and p.gui and p.gui.screen then
        elem = find_el(p.gui.screen, gc.find)
      end
      local found = (p ~= nil and elem ~= nil)
      if found then
        if req.gui_select then
          local ev = { player_index = p.index, element = elem }
          if req.gui_select.index then
            -- the production handler reads element.selected_index, so
            -- the seam must write the element, not just the event
            elem.selected_index = req.gui_select.index
            ev.selected_index = req.gui_select.index
          end
          on_gui_selection_state_changed(ev)
          out.gui_select = { found = true, selected_index = elem.selected_index }
        else
          on_gui_click({ player_index = p.index, element = elem })
          out.gui_click = { found = true }
        end
      else
        if req.gui_select then
          out.gui_select = { found = false }
        else
          out.gui_click = { found = false }
        end
      end
    end
    if req.owners then
      out.owners = server_owners()
    end
    if req.join then
      -- req.join = { player = "name" } real player or { index } mock:
      -- drives assign_role_on_join (whitelist anchor / re-anchor / persist)
      local p = req.join.player and game.get_player(req.join.player) or nil
      if p == nil and req.join.player then p = mock_by_name(req.join.player) end
      if p == nil and req.join.index then p = mock_registry[req.join.index] end
      if p then
        assign_role_on_join(p)
        out.join = storage.role_map[p.name]
        out.group = storage.test_group_log[p.name]
        out.admin = (p.admin == true)
      else
        out.join = "missing"
      end
    end
    if req.train_gate ~= nil then
      -- req.train_gate = { driver = mock index or nil }: pure driver verdict
      local drv = nil
      if req.train_gate.driver then drv = mock_registry[req.train_gate.driver] end
      out.train_gate = train_driver_allowed(drv)
    end
    if req.set_setting ~= nil then
      -- req.set_setting = { name, value }: per the LuaSettings.global doc a
      -- setting commits only when the whole ModSetting table is REPLACED
      -- (a bare st.value=v writes the field locally and never persists);
      -- mods may change their own settings, and this seam only targets the
      -- factorio-guard-* namespace the product getter reads. The readback
      -- re-looks the setting up so the reported value is the committed one.
      local ss = req.set_setting
      local ok = pcall(function()
        settings.global[ss.name] = { value = ss.value }
      end)
      local rv = nil
      if ok then
        local st2 = settings.global[ss.name]
        if st2 then rv = st2.value end
      end
      out.set_setting = { ok = ok, value = rv }
    end
    if req.group_allows then
      -- req.group_allows = { role, action }: permission-group verdict
      local ga = req.group_allows
      local g = game.permissions.get_group(GROUP_NAMES[ga.role])
      local ia = ga.action and defines.input_action[ga.action]
      if g and ia then
        out.allowed = g.allows_action(ia)
      else
        out.error = "bad-group-or-action"
      end
    end
    if req.zone then
      -- req.zone = { index = mock index, x1, y1, x2, y2, min_role }:
      -- drives zg.create_zone with a mock owner, then optionally overrides
      -- the threshold (sweep + re-render), for zone-gate red tests
      local zp = req.zone
      local owner = mock_registry[zp.index]
      if owner then
        local zid = zg.create_zone(
          owner, { x = zp.x1, y = zp.y1 }, { x = zp.x2, y = zp.y2 },
          zp.surface_index or 1)
        if zid and zp.min_role and storage.zones[zid] then
          storage.zones[zid].min_role = zp.min_role
          sweep_zone(storage.zones[zid])
          queue_render()
        end
        out.zone_id = zid
      else
        out.zone_id = -1
      end
    end
    if req.gui then
      -- req.gui = player name or { player, tab }: opens the management GUI
      -- for a REAL player (created players work headless), optionally
      -- after selecting a tab, and reports the view structure
      local gname = type(req.gui) == "table" and req.gui.player or req.gui
      local gtab = type(req.gui) == "table" and req.gui.tab or nil
      local p = game.get_player(gname) or mock_by_name(gname)
      if p and p.gui and p.gui.screen then
        open_gui(p)
        if gtab and player_rank(p) >= 4 then
          gui_tab[p.index] = gtab
          rebuild_content(p)
        end
        local f = p.gui.screen["zg-frame"]
        if f then
          local tabs = {}
          local tflow = f["zg-tabs"]
          if tflow then
            for _, c in pairs(tflow.children) do tabs[#tabs + 1] = c.name end
          end
          local rows = {}
          local scroll = f["zg-content"] and f["zg-content"]["zg-players-scroll"]
          local pt = scroll and scroll["zg-players-table"]
          local content = f["zg-content"]
          local cf = p.gui.screen["zg-confirm-frame"]
          local cflow = cf and cf["zg-confirm-flow"] or nil
          local gextra = {
            default_flow = content ~= nil and content["zg-default-flow"] ~= nil or false,
            zones_scroll = content ~= nil and content["zg-zones-scroll"] ~= nil or false,
            confirm = {
              present = cf ~= nil,
              info = cf ~= nil and cf["zg-confirm-info"] ~= nil or false,
              warning = cf ~= nil and cf["zg-confirm-warning"] ~= nil or false,
              yes = cflow ~= nil and cflow["zg-confirm-yes"] ~= nil or false,
              cancel = cflow ~= nil and cflow["zg-confirm-cancel"] ~= nil or false,
            },
          }
          if pt then
            local cc = pt.column_count
            local nrows = math.floor(#pt.children / cc)
            for r = 0, nrows - 1 do
              local base = r * cc
              local nm = pt.children[base + 1].caption
              local ctl = pt.children[base + cc]
              if type(nm) == "string" then
                rows[nm] = (ctl.type == "drop-down") and ctl.name or tostring(ctl.caption)
              end
            end
            out.gui = { tabs = tabs, rows = rows, cols = cc, default_flow = gextra.default_flow, zones_scroll = gextra.zones_scroll, confirm = gextra.confirm }
          else
            out.gui = { tabs = tabs, rows = {}, cols = 0, default_flow = gextra.default_flow, zones_scroll = gextra.zones_scroll, confirm = gextra.confirm }
          end
        else
          out.gui = { opened = false }
        end
      else
        out.gui = { error = "no-player" }
      end
    end
    if req.cmd then
      -- req.cmd = { index = mock index or nil (console), parameter }:
      -- drives the /guard command face; mock prints land in the notice log
      -- so the two-player privacy assertion can check who saw what
      local ev = { player_index = req.cmd.index, parameter = req.cmd.parameter }
      local r = guard_command_impl(ev)
      guard_reply(ev, r)
      -- bare key: the seam reports the locale key without the mod
      -- namespace so bench assertions stay short (guard-need-args)
      out.cmd = { ok = r.ok,
        key = r.msg and string.gsub(r.msg[1] or "",
               "^factorio%-guard%.", "") or nil }
    end
    if req.mkzone then
      -- deterministic zone setup: writes the same storage shape
      -- create_zone produces (the red variant's drag handler cannot
      -- resolve mock players)
      local mk = req.mkzone
      local id = storage.zone_seq + 1
      storage.zone_seq = id
      local zone = {
        id = id,
        area = {
          left_top = { x = mk.x1, y = mk.y1 },
          right_bottom = { x = mk.x2, y = mk.y2 },
        },
        surface_index = mk.surface_index or 1,
        min_role = mk.min_role or "member",
        owner = mk.owner or "AdminOp",
        created = game.tick,
      }
      storage.zones[id] = zone
      local bucket = storage.zone_index[zone.surface_index]
      if not bucket then
        bucket = {}
        storage.zone_index[zone.surface_index] = bucket
      end
      bucket[#bucket + 1] = id
      out.mkzone = id
    end
    if req.arm then
      local p = game.get_player(req.arm.player) or mock_by_name(req.arm.player)
      if p then
        if zone_tool_impl then
          zone_tool_impl(p)
        else
          -- v0.1.0 arming path, exercised only by the red differential run
          storage.tool_armed = storage.tool_armed or {}
          storage.tool_armed[p.index] = true
        end
        out.arm = { ok = true }
      else
        out.arm = { absent = true }
      end
    end
    if req.left_game and on_player_left_game then
      on_player_left_game({ player_index = req.left_game.index })
      out.left_game = { ok = true }
    elseif req.left_game then
      out.left_game = { absent = true }
    end
    if req.player_removed and on_player_removed then
      on_player_removed({ player_index = req.player_removed.index })
      out.player_removed = { ok = true }
    elseif req.player_removed then
      out.player_removed = { absent = true }
    end
    if req.set_tiles then
      local surface = game.get_surface(req.set_tiles.surface_index or 1)
      if surface then
        local tiles = {}
        for _, t in ipairs(req.set_tiles.tiles) do
          tiles[#tiles + 1] = { name = t.name, position = { x = t.x, y = t.y } }
        end
        pcall(function() surface.set_tiles(tiles, false, false, false) end)
        out.set_tiles = #tiles
      end
    end
    if req.mock_set then
      local ms = req.mock_set
      local p = game.get_player(ms.player) or mock_by_name(ms.player)
      if p then
        if ms.admin ~= nil then p.admin = ms.admin end
        if ms.role ~= nil then storage.role_map[p.name] = ms.role end
        out.mock_set = { admin = p.admin, role = storage.role_map[p.name] }
      else
        out.mock_set = { absent = true }
      end
    end
    if req.drain then
      drain_recreate()
      out.drain = #recreate_queue
    end
    if req.inspect then
      local insp = req.inspect
      local surface = game.get_surface(insp.surface_index or 1)
      if surface then
        local ents = surface.find_entities_filtered({
          position = { x = insp.x, y = insp.y },
          radius = insp.radius or 1, name = insp.name,
        })
        local e = ents and ents[1]
        if e and e.valid then
          local contents = {}
          pcall(function()
            local inv = e.get_inventory(defines.inventory.chest)
            if inv and inv.valid then
              local c = inv.get_contents()
              for _, it in ipairs(c) do
                local q = it.quality
                if type(q) == "table" then q = q.name end
                contents[#contents + 1] = it.name
                  .. (q and q ~= "normal" and (":" .. q) or "")
                  .. "=" .. tostring(it.count)
              end
            end
          end)
          table.sort(contents)
          local recipe
          pcall(function()
            local r = e.get_recipe()
            if r then recipe = r.name end
          end)
          local manual
          pcall(function()
            if e.train then manual = e.train.manual_mode end
          end)
          local marked
          pcall(function() marked = e.to_be_deconstructed end)
          out.inspect = {
            name = e.name, direction = e.direction,
            mirroring = e.mirroring, unit_number = e.unit_number,
            contents = contents, recipe = recipe, manual = manual,
            to_be_deconstructed = marked,
          }
        else
          out.inspect = { found = false }
        end
        out.tile = surface.get_tile(insp.x, insp.y).name
        local items = surface.find_entities_filtered({
          position = { x = insp.x, y = insp.y },
          radius = insp.radius or 1, type = "item-entity",
        })
        local stacks = {}
        for _, ie in ipairs(items or {}) do
          local ok, s = pcall(function() return ie.stack end)
          if ok and s and s.valid_for_read then
            local q = s.quality
            if type(q) == "table" then q = q.name end
            stacks[#stacks + 1] = s.name
              .. (q and q ~= "normal" and (":" .. q) or "")
              .. "x" .. tostring(s.count)
          end
        end
        table.sort(stacks)
        out.items = stacks
      end
    end
    if req.state then
      local st = {
        recreate_queue = #recreate_queue,
        restore_pending = #restore_pending,
      }
      st.gui_tab = 0
      for _ in pairs(gui_tab) do st.gui_tab = st.gui_tab + 1 end
      st.notify_last = 0
      for _ in pairs(notify_last) do st.notify_last = st.notify_last + 1 end
      st.zones = 0
      for _ in pairs(storage.zones) do st.zones = st.zones + 1 end
      st.storage_tool_armed = 0
      if storage.tool_armed then
        for _ in pairs(storage.tool_armed) do
          st.storage_tool_armed = st.storage_tool_armed + 1
        end
      end
      st.tool_armed = {}
      if tool_armed then
        for k, v in pairs(tool_armed) do
          st.tool_armed[#st.tool_armed + 1] = k .. "@" .. tostring(v)
        end
        table.sort(st.tool_armed)
      end
      st.decon_approved = 0
      if decon_approved then
        for _ in pairs(decon_approved) do
          st.decon_approved = st.decon_approved + 1
        end
      end
      st.doomed_pastes = 0
      if doomed_pastes then
        for _ in pairs(doomed_pastes) do
          st.doomed_pastes = st.doomed_pastes + 1
        end
      end
      out.state = st
    end
    if req.fabricate then
      local fa = req.fabricate
      local surface = game.get_surface(fa.surface_index or 1)
      if surface then
        local entity
        if fa.create then
          local c = fa.create
          local params = {
            name = c.name,
            position = { x = c.x, y = c.y },
            force = c.force or "player",
            create_build_effect_smoke = false,
            raise_built = false,
          }
          if c.direction then params.direction = c.direction end
          local ok, e = pcall(function() return surface.create_entity(params) end)
          if ok then entity = e end
          if entity and entity.valid and c.mirroring ~= nil then
            pcall(function() entity.mirroring = c.mirroring end)
          end
        elseif fa.find then
          local ents = surface.find_entities_filtered({
            position = { x = fa.find.x, y = fa.find.y },
            radius = fa.find.radius or 2, name = fa.find.name,
          })
          entity = ents and ents[1] or nil
        end
        if entity and entity.valid then
          if fa.insert then
            for _, it in ipairs(fa.insert) do
              pcall(function()
                entity.insert({ name = it.name, count = it.count })
              end)
            end
          end
          if fa.mirroring ~= nil then
            pcall(function() entity.mirroring = fa.mirroring end)
          end
          if fa.direction ~= nil then
            pcall(function() entity.direction = fa.direction end)
          end
          if fa.recipe then
            pcall(function() entity.set_recipe(fa.recipe) end)
          end
          if fa.train_manual ~= nil then
            pcall(function()
              if entity.train then
                entity.train.manual_mode = fa.train_manual
              end
            end)
          end
          if fa.set_mark then
            pcall(function() entity.order_deconstruction(entity.force) end)
          end
          local function fev(extra)
            local ev = {
              player_index = fa.player_index, entity = entity,
              tick = game.tick,
            }
            for k, v in pairs(extra or {}) do ev[k] = v end
            return ev
          end
          local kind = fa.kind
          if kind == "mined_entity" then
            -- engine order: on_pre_player_mined_item fires before removal,
            -- then on_player_mined_entity; mirror it so the harness
            -- exercises the real pre-capture path, not only the fallback
            if on_pre_player_mined_item then
              on_pre_player_mined_item(fev({}))
            end
            on_player_mined_entity(fev({ buffer = fa.buffer }))
          elseif kind == "robot_mined_entity" then
            if on_robot_pre_mined then
              on_robot_pre_mined(fev({}))
            end
            if on_robot_mined_entity then
              local robot = {
                valid = true,
                position = { x = entity.position.x, y = entity.position.y },
                force = "player",
              }
              on_robot_mined_entity(fev({ robot = robot, buffer = fa.buffer }))
            else
              out.fabricate = { absent = "robot_mined_entity" }
            end
          elseif kind == "flip" then
            on_player_flipped_entity(fev({ horizontal = fa.horizontal }))
          elseif kind == "rotate" then
            on_player_rotated_entity(
              fev({ previous_direction = fa.previous_direction }))
          elseif kind == "marked_decon" then
            if fa.player_index == nil then
              on_marked_for_deconstruction({ entity = entity, tick = game.tick })
            else
              on_marked_for_deconstruction(fev({}))
            end
          elseif kind == "paste_pre" then
            on_pre_entity_settings_pasted(fev({ destination = entity }))
          elseif kind == "paste_post" then
            on_entity_settings_pasted(fev({ destination = entity }))
          elseif kind == "decon_area" then
            on_player_deconstructed_area({
              player_index = fa.player_index,
              area = {
                left_top = { x = fa.x1, y = fa.y1 },
                right_bottom = { x = fa.x2, y = fa.y2 },
              },
              surface = surface, tick = game.tick,
            })
          elseif kind == "built_tile" then
            on_player_built_tile({
              player_index = fa.player_index,
              surface_index = fa.surface_index or 1,
              tiles = fa.tiles, tile = { name = fa.new_tile },
              quality = fa.quality and { name = fa.quality } or nil,
              tick = game.tick,
            })
          elseif kind == "player_mined_tile" then
            if on_player_mined_tile then
              on_player_mined_tile({
                player_index = fa.player_index,
                surface_index = fa.surface_index or 1,
                tiles = fa.tiles, tick = game.tick,
              })
            else
              out.fabricate = { absent = "player_mined_tile" }
            end
          elseif kind == "robot_mined_tile" then
            if on_robot_mined_tile then
              on_robot_mined_tile({
                robot = nil,
                surface_index = fa.surface_index or 1,
                tiles = fa.tiles, tick = game.tick,
              })
            else
              out.fabricate = { absent = "robot_mined_tile" }
            end
          elseif kind == "built_entity_robot" then
            on_robot_built_entity(fev({ stack = nil }))
          elseif kind == "damage" then
            on_entity_damaged(fev({
              cause = fa.cause,
              final_damage_amount = fa.amount or 10,
            }))
          end
          if out.fabricate == nil then
            out.fabricate = { dispatched = kind }
          end
          if fa.destroy_after then
            pcall(function() entity.destroy() end)
          end
        else
          out.fabricate = { found = false }
        end
      end
    end
    return out
  end,
  -- ZG-SEAM-STRIP-END
})

-- ===== 13. wiring ========================================================

local function on_nth_tick_handler(event)
  drain_recreate()
  expire_stale_restores()
  if render_dirty then
    render_dirty = false
    render_all()
  end
  if event.tick % 300 == 0 then
    local t = game.tick
    for pi in pairs(notify_last) do
      if notify_last[pi] < t - 300 then notify_last[pi] = nil end
    end
    -- stale deconstruction approvals: the entity died or the mark was
    -- consumed without a robot ever arriving
    for unit, rec in pairs(decon_approved) do
      if not (rec and rec.entity and rec.entity.valid) then
        decon_approved[unit] = nil
      end
    end
  end
end

local function register_events()
  script.on_event(defines.events.on_built_entity, on_built_entity)
  script.on_event(defines.events.on_robot_built_entity, on_robot_built_entity)
  script.on_event(defines.events.on_marked_for_deconstruction, on_marked_for_deconstruction)
  script.on_event(defines.events.on_marked_for_upgrade, on_marked_for_upgrade)
  script.on_event(defines.events.on_pre_ghost_deconstructed, on_pre_ghost_deconstructed)
  script.on_event(defines.events.on_pre_entity_settings_pasted, on_pre_entity_settings_pasted)
  script.on_event(defines.events.on_entity_settings_pasted, on_entity_settings_pasted)
  script.on_event(defines.events.on_gui_opened, on_gui_opened)
  script.on_event(defines.events.on_player_rotated_entity, on_player_rotated_entity)
  script.on_event(defines.events.on_player_flipped_entity, on_player_flipped_entity)
  script.on_event(defines.events.on_entity_damaged, on_entity_damaged)
  script.on_event(defines.events.on_pre_player_mined_item, on_pre_player_mined_item)
  script.on_event(defines.events.on_robot_pre_mined, on_robot_pre_mined)
  script.on_event(defines.events.on_player_mined_entity, on_player_mined_entity)
  script.on_event(defines.events.on_robot_mined_entity, on_robot_mined_entity)
  script.on_event(defines.events.on_player_mined_tile, on_player_mined_tile)
  script.on_event(defines.events.on_robot_mined_tile, on_robot_mined_tile)
  script.on_event(defines.events.on_cancelled_deconstruction, on_cancelled_deconstruction)
  script.on_event(defines.events.on_player_built_tile, on_player_built_tile)
  script.on_event(defines.events.on_robot_built_tile, on_robot_built_tile)
  script.on_event(defines.events.on_entity_died, on_entity_died)
  script.on_event(defines.events.on_train_changed_state, on_train_changed_state)
  script.on_event(defines.events.on_player_deconstructed_area, on_player_deconstructed_area)
  script.on_event(defines.events.on_gui_click, on_gui_click)
  script.on_event(defines.events.on_gui_selection_state_changed, on_gui_selection_state_changed)
  script.on_event(defines.events.on_gui_closed, on_gui_closed)
  script.on_event(defines.events.on_player_left_game, on_player_left_game)
  script.on_event(defines.events.on_player_removed, on_player_removed)
  script.on_event(defines.events.on_player_created, function(event)
    local player = game.get_player(event.player_index)
    if player then assign_role_on_join(player) end
  end)
  script.on_event(defines.events.on_player_joined_game, function(event)
    local player = game.get_player(event.player_index)
    if player then assign_role_on_join(player) end
  end)
  script.on_nth_tick(1, on_nth_tick_handler)
  -- zone entry notices, 1s cadence (wrapped so the seam can pass mocks)
  script.on_nth_tick(60, function() check_zone_entries() end)
  script.on_nth_tick(3600, on_promotion_tick) -- promotion scan, 1min cadence
end

script.on_init(function()
  init_storage()
  ensure_groups()
  register_events()
  for _, player in pairs(game.players) do assign_role_on_join(player) end
  render_all()
end)

script.on_load(function()
  register_events() -- event/nth-tick registration is the only allowed work here
end)

script.on_configuration_changed(function()
  init_storage()
  ensure_groups()
  -- fix12b (2026-12-17 live evidence): a mod upgrade kept stale
  -- permission groups until each player rejoined, because on_load may
  -- not touch storage and the reload path never re-anchored. Sweep
  -- every real player through the same join path here so offline
  -- players recover their tier immediately; the bootstrap guard
  -- inside assign_role_on_join makes re-registration impossible.
  for _, player in pairs(game.players) do
    assign_role_on_join(player)
  end
  render_all()
end)
