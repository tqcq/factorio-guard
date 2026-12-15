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
  guest = "factorio-guard-guest",
  visitor = "factorio-guard-visitor",
}

-- deny lists are name sets; groups are cumulative (visitor is strictest).
local MEMBER_DENY = {
  add_permission_group = true, delete_permission_group = true,
  edit_permission_group = true, import_permissions_string = true,
  admin_action = true, change_multiplayer_config = true,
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
}

local VISITOR_EXTRA_DENY = {
  build = true, build_rail = true, build_terrain = true,
  begin_mining = true, begin_mining_terrain = true, start_repair = true,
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
  add_train_station = true, remove_train_station = true, change_train_station = true,
  change_train_name = true, add_train_interrupt = true, remove_train_interrupt = true,
  activate_interrupt = true, edit_interrupt = true, rename_interrupt = true,
  change_train_wait_condition = true, change_train_wait_condition_data = true,
  drag_train_schedule = true, drag_train_schedule_interrupt = true,
  drag_train_wait_condition = true, send_train_to_pin_target = true,
  change_train_stop_station = true,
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

local ROLE_RANK = { visitor = 0, guest = 1, member = 2 }
local MIN_ROLE_RANK = { public = 0, guest = 1, member = 2, admin = 3 }
local MIN_ROLES = { "public", "guest", "member", "admin" }

-- ===== 2. storage helpers ===============================================

local function init_storage()
  storage.zones = storage.zones or {}
  storage.zone_seq = storage.zone_seq or 0
  storage.zone_index = storage.zone_index or {}
  storage.role_map = storage.role_map or {}
  storage.default_role = storage.default_role
    or settings.global["factorio-guard-default-role"].value or "guest"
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
  if role ~= "member" then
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

function zg.set_player_role(player, role, silent, manual)
  if not GROUP_NAMES[role] then role = "guest" end
  storage.role_map[player.name] = role
  -- once a role was ever set by hand, auto-promotion leaves that player alone
  if manual then storage.manual[player.name] = true end
  if type(player) == "table" then
    -- red-test seam mock: record the group the switch would target
    storage.test_group_log[player.name] = GROUP_NAMES[role]
  elseif player.admin then
    -- admins are never moved into role groups: can() treats them as admin
    -- regardless; admin/group interplay is not documented upstream, so
    -- keeping admins in their current group is safe in both semantics.
  else
    local g = game.permissions.get_group(GROUP_NAMES[role])
    if g then g.add_player(player) end
  end
  if not silent and player.connected then
    player.print({ "factorio-guard.role-assigned", { "factorio-guard.role-" .. role } })
  end
end

local function assign_role_on_join(player)
  local role = storage.role_map[player.name]
  if role == nil or not GROUP_NAMES[role] then
    local wl = settings.global["factorio-guard-whitelist"].value or ""
    local whitelisted = false
    for name in string.gmatch(wl, "[^,%s]+") do
      if name == player.name then whitelisted = true end
    end
    role = whitelisted and "member" or storage.default_role or "guest"
  end
  zg.set_player_role(player, role, not player.connected)
end

-- ===== 4. the zone gate =================================================

local function zone_at(surface_index, position)
  local bucket = storage.zone_index[surface_index]
  if not bucket then return nil end
  local zones = storage.zones
  for i = 1, #bucket do
    local z = zones[bucket[i]]
    if z then
      local a = z.area
      if position.x >= a.left_top.x and position.x < a.right_bottom.x
        and position.y >= a.left_top.y and position.y < a.right_bottom.y then
        return z
      end
    end
  end
  return nil
end

local function player_rank(player)
  if player.admin then return 3 end
  return ROLE_RANK[storage.role_map[player.name] or "guest"] or 1
end

-- The single spatial gate. action is diagnostics only; the verdict is purely
-- "player rank >= zone threshold" (owner and admins are exempt).
function zg.can(player_index, position, surface_index, action)
  local player = game.get_player(player_index)
  if not player then return true end -- unattributable actions pass
  local z = zone_at(surface_index, position)
  if z == nil then return true end
  if player.admin or z.owner == player.name then return true end
  return player_rank(player) >= (MIN_ROLE_RANK[z.min_role] or 3)
end

-- Runtime map: notify_last throttles the printed notice (5s per player).
local notify_last = {}

-- ===== 4b. contribution stats ============================================

local TICKS_PER_HOUR = 216000

-- Runtime: mock registry for the RCON acceptance harness (_test seam).
-- Mocks are plain tables (LuaPlayer is userdata), which is how product code
-- detects them; they never occur in normal play.
local test_player_names = {}
local mock_registry = {}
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

local function notify_blocked(player_index)
  local t = game.tick
  local name = player_name_of(player_index)
  audit_interception(name, t)
  local last = notify_last[player_index] or -300
  if last + 300 > t then return end
  notify_last[player_index] = t
  local p = game.get_player(player_index)
  if p and p.connected then p.print({ "factorio-guard.blocked-generic" }) end
end

-- ===== 4c. zone entry notices (cached last-zone per player) ==============

local last_zone = {} -- runtime; [player_index] = zone id or nil
local entry_notice = {} -- runtime; [player_index] = { [zone_id] = last tick }

local function check_zone_entries()
  for _, player in pairs(game.connected_players) do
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

local function on_promotion_tick()
  local th = promote_settings()
  if not th.enabled then return end
  check_promotions(game.connected_players, th)
end

-- ===== 5. deferred queue (on_nth_tick(1)) ===============================

local recreate_queue = {} -- entity snapshots pending re-creation
local restore_pending = {} -- settings-paste clones waiting for the post event
local render_dirty = false
local suppress = false -- true while we ourselves paste settings during restore

local function queue_recreate(snap) recreate_queue[#recreate_queue + 1] = snap end

local function drain_recreate()
  if #recreate_queue == 0 then return end
  local snaps = recreate_queue
  recreate_queue = {}
  for i = 1, #snaps do
    local s = snaps[i]
    local surface = game.get_surface(s.surface_index)
    if surface then
      local params = {
        name = s.name, position = s.position, force = s.force,
        direction = s.direction, create_build_effect_smoke = false,
        raise_built = false,
      }
      if s.quality and s.quality ~= "normal" then params.quality = s.quality end
      local ok, entity = pcall(function() return surface.create_entity(params) end)
      if not (ok and entity and entity.valid) then
        -- re-creation failed (collision or unsupportable entity): spill the
        -- placeable items as compensation instead of losing them silently.
        local proto = game.entity_prototypes[s.name]
        if proto and proto.items_to_place_this and #proto.items_to_place_this > 0 then
          local player = game.get_player(s.player_index or 0)
          local p = (player and player.character and player.character.position)
            or s.position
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
      end
    end
  end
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

local function on_built_entity(event)
  if suppress then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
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
  if not pi then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  if zg.can(pi, entity.position, entity.surface.index, "deconstruct") then return end
  local player = game.get_player(pi)
  pcall(function() entity.cancel_deconstruction(entity.force, player) end)
  notify_blocked(pi)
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
  local surface = dest.surface
  local offsets = { { 32, 0 }, { 0, 32 }, { -32, 0 }, { 0, -32 } }
  for i = 1, #offsets do
    local pos = { x = dest.position.x + offsets[i][1], y = dest.position.y + offsets[i][2] }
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
        return
      end
    end
  end
  -- snapshot failed: the paste will land (documented edge)
  notify_blocked(pi)
end

local function on_entity_settings_pasted(event)
  local dest = event.destination
  if not (dest and dest.valid) then return end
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
  -- the engine flip toggles the mirroring state; toggling it back reverts.
  pcall(function() entity.mirroring = not entity.mirroring end)
  notify_blocked(pi)
end

local function on_entity_damaged(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local cause = event.cause
  if not (cause and cause.valid) then return end
  if cause.type ~= "character" then return end -- biters/turrets/environment pass
  local attacker
  for _, p in ipairs(game.connected_players) do
    if p.character == cause then attacker = p; break end
  end
  if not attacker then return end
  if zg.can(attacker.index, entity.position, entity.surface.index, "damage") then return end
  local ok, health = pcall(function() return entity.health end)
  if ok and health then
    -- re-add the damage; the health setter clamps to max automatically
    pcall(function() entity.health = entity.health + (event.final_damage_amount or 0) end)
  end
  notify_blocked(attacker.index)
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
  queue_recreate({
    name = entity.name,
    position = { x = entity.position.x, y = entity.position.y },
    direction = entity.direction,
    force = entity.force.name,
    quality = quality,
    surface_index = entity.surface.index,
    player_index = pi,
  })
  notify_blocked(pi)
end

local function revert_tiles(surface, tiles)
  local revert = {}
  for i = 1, #tiles do
    local t = tiles[i]
    local pos = t.position or t
    local cur = surface.get_tile(pos.x, pos.y)
    local hidden = cur.hidden_tile
    if hidden then
      revert[#revert + 1] = { name = hidden, position = { x = pos.x, y = pos.y } }
    end
  end
  if #revert > 0 then
    pcall(function() surface.set_tiles(revert, false, false, false) end)
  end
  return #revert
end

local function on_player_built_tile(event)
  if suppress then return end
  local pi = event.player_index
  if not pi then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local first = event.tiles and event.tiles[1]
  local pos = first and (first.position or first)
  if not pos or zg.can(pi, pos, event.surface_index, "tile") then return end
  local reverted = revert_tiles(surface, event.tiles)
  if reverted > 0 then
    local player = game.get_player(pi)
    if player then
      local stack = { name = event.tile.name, count = reverted }
      if event.quality and event.quality ~= "normal" then stack.quality = event.quality end
      local inserted = 0
      pcall(function() inserted = player.insert(stack) end)
      local remaining = reverted - (inserted or 0)
      if remaining > 0 then
        stack.count = remaining
        local p = player.character and player.character.position or pos
        pcall(function()
          surface.spill_item_stack({
            position = p, stack = stack, enable_looted = true,
            force = player.force, allow_belts = false,
          })
        end)
      end
    end
    notify_blocked(pi)
  end
end

local function on_robot_built_tile(event)
  if suppress then return end
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  local first = event.tiles and event.tiles[1]
  local pos = first and (first.position or first)
  local robot = event.robot
  local user = robot and robot.valid and robot.last_user
  if not (pos and user) then return end
  if zg.can(user.index, pos, event.surface_index, "robot-tile") then return end
  local reverted = revert_tiles(surface, event.tiles)
  if reverted > 0 then
    local stack = { name = event.tile.name, count = reverted }
    if event.quality and event.quality ~= "normal" then stack.quality = event.quality end
    local p = robot.valid and robot.position or pos
    pcall(function()
      surface.spill_item_stack({
        position = p, stack = stack, enable_looted = true,
        force = user.force, allow_belts = false,
      })
    end)
  end
end

-- notification-only defensive fallback: the deployment vectors (ghost
-- placement, GUI paste) are already blocked elsewhere.
local function on_player_configured_blueprint(event)
  local pi = event.player_index
  if pi then notify_blocked(pi) end
end

-- ===== 9. zone tool (deconstruction-planner drag) =======================

local function on_player_deconstructed_area(event)
  local pi = event.player_index
  if not (pi and storage.tool_armed and storage.tool_armed[pi]) then return end
  storage.tool_armed[pi] = nil
  local player = game.get_player(pi)
  if not player then return end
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

local function gui_frame(player)
  return player.gui.screen["zg-frame"]
end

local function close_gui(player)
  local f = gui_frame(player)
  if f then f.destroy() end
  gui_tab[player.index] = nil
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
  local zt = scroll.add({ type = "table", name = "zg-zones-table", column_count = 3 })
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
      type = "button", name = "zg-delete-" .. id,
      caption = { "factorio-guard.gui-delete" },
    })
  end
end

local function build_players_tab(player, content)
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
  local scroll = content.add({
    type = "scroll-pane", name = "zg-players-scroll", vertical_scroll_policy = "auto",
  })
  scroll.style.maximal_height = 260
  local pt = scroll.add({
    type = "table", name = "zg-players-table", column_count = 7,
  })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-player" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-role" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-online" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-built" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-mined" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-audit" } })
  pt.add({ type = "label", caption = { "factorio-guard.gui-col-status" } })
  for _, name in ipairs(names) do
    local role = storage.role_map[name] or storage.default_role or "guest"
    local p = game.players[name]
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
  end
  local actions = content.add({
    type = "table", name = "zg-role-actions", column_count = 2,
  })
  local dropdown = actions.add({
    type = "drop-down", name = "zg-setrole-player", items = names, selected_index = 1,
  })
  dropdown.style.minimal_width = 160
  local apply = actions.add({
    type = "flow", name = "zg-setrole-flow", direction = "horizontal",
  })
  for _, role in ipairs({ "visitor", "guest", "member" }) do
    apply.add({
      type = "button", name = "zg-setrole-" .. role,
      caption = { "factorio-guard.role-" .. role },
    })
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

local function rebuild_content(player)
  local f = gui_frame(player)
  if not f then return end
  local content = f["zg-content"]
  if content then content.destroy() end
  content = f.add({ type = "flow", name = "zg-content", direction = "vertical" })
  local tab = gui_tab[player.index] or "zones"
  if tab == "players" then build_players_tab(player, content)
  else build_zones_tab(player, content) end
end

local function open_gui(player)
  if not player.admin then
    player.print({ "factorio-guard.gui-admin-only" })
    return
  end
  close_gui(player)
  local f = player.gui.screen.add({
    type = "frame", name = "zg-frame", caption = { "factorio-guard.gui-title" },
    direction = "vertical",
  })
  local tabs = f.add({ type = "flow", name = "zg-tabs", direction = "horizontal" })
  tabs.add({
    type = "button", name = "zg-tab-zones", caption = { "factorio-guard.gui-tab-zones" },
  })
  tabs.add({
    type = "button", name = "zg-tab-players", caption = { "factorio-guard.gui-tab-players" },
  })
  f.add({ type = "flow", name = "zg-content", direction = "vertical" })
  gui_tab[player.index] = "zones"
  rebuild_content(player)
  player.opened = f
end

local function on_gui_click(event)
  local pi = event.player_index
  local player = game.get_player(pi)
  if not player then return end
  local name = event.element.name
  if name == "zg-tab-zones" then
    gui_tab[pi] = "zones"
    rebuild_content(player)
  elseif name == "zg-tab-players" then
    gui_tab[pi] = "players"
    rebuild_content(player)
  else
    local id_s = name:match("^zg%-delete%-(%d+)$")
    if id_s then
      local id = tonumber(id_s)
      if id and delete_zone(id) then rebuild_content(player) end
      return
    end
    local role = name:match("^zg%-setrole%-(%w+)$")
    if role then
      local f = gui_frame(player)
      local dropdown = f and f["zg-content"] and f["zg-content"]["zg-role-actions"]
        and f["zg-content"]["zg-role-actions"]["zg-setrole-player"]
      if dropdown and dropdown.selected_index and dropdown.selected_index > 0 then
        local target_name = dropdown.get_item(dropdown.selected_index)
        local target = target_name and game.players[target_name]
        if target then
          zg.set_player_role(target, role, false, true)
          rebuild_content(player)
        end
      end
      return
    end
    local def_role = name:match("^zg%-default%-(%w+)$")
    if def_role then
      storage.default_role = def_role
      player.print({ "factorio-guard.default-role-set", { "factorio-guard.role-" .. def_role } })
    end
  end
end

local function on_gui_selection_state_changed(event)
  local pi = event.player_index
  local player = game.get_player(pi)
  if not player then return end
  local name = event.element.name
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
  end
end

-- ===== 11. commands ======================================================

commands.add_command("zone-tool", { "factorio-guard.command-zone-tool" }, function(event)
  local pi = event.player_index
  if not pi then return end -- server console has no cursor
  local player = game.get_player(pi)
  if not player then return end
  local admin_only = settings.global["factorio-guard-zone-tool-admin-only"].value
  if admin_only and not player.admin then
    player.print({ "factorio-guard.tool-admin-only" })
    return
  end
  storage.tool_armed = storage.tool_armed or {}
  storage.tool_armed[pi] = true
  local cursor = player.cursor_stack
  if cursor and cursor.valid then
    cursor.set_stack({ name = "deconstruction-planner" })
  end
  player.print({ "factorio-guard.tool-armed" })
end)

commands.add_command("zone-gui", { "factorio-guard.command-zone-gui" }, function(event)
  local pi = event.player_index
  if not pi then return end
  local player = game.get_player(pi)
  if player then open_gui(player) end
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
    return out
  end,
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
  script.on_event(defines.events.on_player_mined_entity, on_player_mined_entity)
  script.on_event(defines.events.on_player_built_tile, on_player_built_tile)
  script.on_event(defines.events.on_robot_built_tile, on_robot_built_tile)
  script.on_event(defines.events.on_player_configured_blueprint, on_player_configured_blueprint)
  script.on_event(defines.events.on_player_deconstructed_area, on_player_deconstructed_area)
  script.on_event(defines.events.on_gui_click, on_gui_click)
  script.on_event(defines.events.on_gui_selection_state_changed, on_gui_selection_state_changed)
  script.on_event(defines.events.on_gui_closed, on_gui_closed)
  script.on_event(defines.events.on_player_created, function(event)
    local player = game.get_player(event.player_index)
    if player then assign_role_on_join(player) end
  end)
  script.on_event(defines.events.on_player_joined_game, function(event)
    local player = game.get_player(event.player_index)
    if player then assign_role_on_join(player) end
  end)
  script.on_nth_tick(1, on_nth_tick_handler)
  script.on_nth_tick(60, check_zone_entries) -- zone entry notices, 1s cadence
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
  render_all()
end)
