-- A made-up world with the game's rules as read from its code: a dying officer brings stars at once
-- unless the switch is set, other people report after a few seconds.
local W = {}
local function H(n) return string.rep("\0", 15) .. string.char(n) end
local tick_fn, config_fn, unload_fn
local function fresh()
	W.t, W.px, W.tasks, W.wanted, W.peds, W.sets, W.log, W.hidden, W.order = 0, 0, {}, 0, {}, {}, {}, {}, {}
	W.mission, W.vehicle, W.silenced, W.firing, W.aim, W.insist, W.discards, W.clears, W.reports = false, false, true, false, nil, false, 0, 0, {}
	W.me = H(1)
	W.inc, W.inc_at, W.flags = nil, nil, nil
	W.nag, W.lock, W.full, W.ran_over = nil, nil, false, nil
	W.cams, W.cam_sees, W.cam_broken, W.off, W.cam_near = {}, true, false, false, nil
	W.cash, W.prompt, W.press, W.said, W.combat = 1000, nil, false, {}, nil
	W.grab, W.stab, W.foe, W.punch, W.blade, W.gun = nil, nil, nil, false, false, false
	W.thread, W.no_list = -77, false
	W.deaf = {}
	W.twice, W.list, W.mine, W.other = false, nil, false, nil
	W.on, W.seat, W.cars, W.wet, W.bush, W.rays = {}, {}, {}, {}, false, 0
end
fresh()
local function add(n, x, y, face, cop)
	local h = H(n)
	W.peds[h] = { h = h, x = x, y = y, fx = math.cos(face), fy = math.sin(face), cop = cop, dead = false, los = true, script = false }
	table.insert(W.order, h)
	return W.peds[h]
end
local N = {}
N["PLAYER::PLAYER_PED_ID"] = function() return W.me end
N["VISE::_IS_MISSION_ACTIVE"] = function() return W.mission end
N["ANIMSCENE::_IS_CUTSCENE_PLAYING"] = function() return false end
N["PED::IS_PED_IN_ANY_VEHICLE"] = function(h, a, b, c) assert(a ~= nil and b ~= nil and c ~= nil) return h == W.me and W.vehicle or W.seat[h] ~= nil end
N["ENTITY::IS_ENTITY_DEAD"] = function(h) return W.peds[h] ~= nil and W.peds[h].dead end
N["PED::IS_PED_INCAPACITATED"] = function() return false end
N["ENTITY::DOES_ENTITY_EXIST"] = function(h) return h == W.me or table.find(W.cams, h) ~= nil or W.peds[h] ~= nil end
N["ENTITY::GET_ENTITY_COORDS"] = function(h) if h == W.me then return W.px, 0, 0 end if table.find(W.cams, h) then return W.px + 20, 0, 0 end local p = W.peds[h] if W.on[h] == W.me then return W.px, 0, 0 end if W.on[h] then p = W.cars[W.on[h]] end return p.x, p.y, 0 end
-- Carried bodies hang on you, those in a boot on the car.
N["ENTITY::GET_ENTITY_ATTACHED_TO"] = function(h) return W.on[h] or string.rep("\0", 16) end
N["ENTITY::IS_ENTITY_ATTACHED"] = function(h) return W.on[h] ~= nil end
N["PED::_GET_CHARACTER_CARRYING_PED"] = function(h) return if W.on[h] == W.me and not W.shy then W.me else string.rep("\0", 16) end
local function load_of() for h, by in W.on do if by == W.me then return h end end return nil end
N["ENTITY::_GET_IS_CARRYING_SOMETHING"] = function(h) assert(h == W.me) return load_of() ~= nil end
N["PED::_GET_FIRST_ENTITY_PED_IS_CARRYING"] = function(h) assert(h == W.me) return load_of() or string.rep("\0", 16) end
N["ENTITY::IS_ENTITY_A_VEHICLE"] = function(h) return W.cars[h] ~= nil end
N["PED::GET_VEHICLE_PED_IS_USING"] = function(h, b) assert(b == false) return W.seat[h] or string.rep("\0", 16) end
N["VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO"] = function(h, d) assert(W.cars[h] and d == 5) return W.cars[h].lid end
-- As in the game's code: the angle of a door that is not there is 0.
N["VEHICLE::_DOES_VEHICLE_HAVE_DOOR"] = function(h, d) assert(W.cars[h] and d == 5) return not W.cars[h].bare end
N["VEHICLE::_IS_VEHICLE_DOOR_BROKEN"] = function(h, d) assert(W.cars[h] and d == 5) return W.cars[h].broken == true end
N["ENTITY::IS_ENTITY_IN_WATER"] = function(h) assert(W.peds[h]) return W.wet[h] == true end
N["SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE"] = function(x, y, z, a, b, c, mask, but, o) assert(x and y and z and a and b and c and mask == 256 and W.peds[but] and o == 4) W.rays += 1 return 9 end
N["SHAPETEST::GET_SHAPE_TEST_RESULT"] = function(id, hit, at, normal, what, b) assert(id == 9 and buffer.len(at) >= 12 and buffer.len(normal) >= 12 and buffer.len(what) == 16 and b == false) buffer.writei32(hit, 0, if W.bush then 1 else 0) return 2 end
N["ENTITY::GET_ENTITY_FORWARD_VECTOR"] = function(h) local p = W.peds[h] return p.fx, p.fy, 0 end
N["PED::IS_PED_HUMAN"] = function() return true end
N["PED::_IS_PED_A_COP"] = function(h) return W.peds[h].cop end
N["ENTITY::IS_ENTITY_A_MISSION_ENTITY"] = function(h) return W.peds[h].script end
N["ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY"] = function(h, t) if h == H(200) then return false end if t == H(200) then return W.cam_sees end if t ~= W.me and W.peds[h].blos ~= nil then return W.peds[h].blos end return W.peds[h].los end
N["TASK::TASK_GO_TO_ENTITY"] = function(h, b, ms, near, speed) assert(W.peds[h] and not W.peds[h].dead and W.peds[b] and ms > 0 and near and speed) W.tasks[h] = "go" W.peds[h].x, W.peds[h].y = W.peds[b].x + 3, W.peds[b].y end
N["TASK::TASK_WANDER_IN_AREA"] = function(h, x, y, z, r, a, b, c) assert(W.peds[h] and x and y and z and r and a and b and c == false) W.tasks[h] = "search" end
N["TASK::TASK_WANDER_STANDARD"] = function(h, a, b) assert(a and b) W.tasks[h] = "free" end
N["TASK::CLEAR_PED_TASKS"] = function(h, b) assert(b == true) W.tasks[h] = nil end
N["PLAYER::_GET_PARTNER_PED"] = function() return W.partner or string.rep("\0", 16) end
N["WEAPON::_IS_PED_CURRENT_WEAPON_SILENCED"] = function() return W.silenced end
N["PED::IS_PED_SHOOTING"] = function() return W.firing end
N["PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT"] = function(_, b) if W.aim then buffer.writestring(b, 0, W.aim) return true end return false end
N["PLAYER::IS_PLAYER_FREE_AIMING"] = function(p) assert(p == 0) return W.aim ~= nil end
N["PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS"] = function(h, on) W.deaf[h] = on or nil end
N["PLAYER::GET_PLAYER_TARGET_ENTITY"] = function(_, b) if W.lock then buffer.writestring(b, 0, W.lock) return true end return false end
N["ENTITY::IS_ENTITY_A_PED"] = function(h) return W.peds[h] ~= nil and not W.peds[h].car end
N["PED::GET_PED_IS_GRAPPLING"] = function() return W.grab ~= nil end
N["PED::_GET_PED_GRAPPLER"] = function(h) return if W.grab == h then W.me else string.rep("\0", 16) end
N["PED::GET_PED_IS_BEING_GRAPPLED"] = function(h) return W.grab == h end
N["PED::IS_PED_BEING_STEALTH_KILLED"] = function(h) return W.stab == h end
N["PED::GET_MELEE_TARGET_FOR_PED"] = function() return W.foe or string.rep("\0", 16) end
N["PED::IS_PED_PERFORMING_MELEE_ACTION"] = function(_, a, b) assert(a == 1 and b == 0) return W.punch == true end
N["WEAPON::GET_CURRENT_PED_WEAPON"] = function(_, b) buffer.writeu32(b, 0, if W.blade then 7 else 5) return true end
N["WEAPON::IS_PED_ARMED"] = function(_, f) assert(f == 4) return W.gun == true end
N["WEAPON::IS_WEAPON_MELEE_WEAPON"] = function(w) return w == 7 end
N["PED::GET_CURRENT_TARGET_FOR_PED"] = function() return W.aim or string.rep("\0", 16) end
-- The game keeps the place of its response; without one there is no incident.
N["LAW::_GET_WANTED_INCIDENT_FOR_PED"] = function(h, slot, b) assert(h == W.me and slot == 0 and b == false) return if W.inc and W.wanted > 0 and W.t >= (W.inc_at or 0) then 77 else -1 end
N["LAW::_GET_WANTED_LAW_INCIDENT_POSITION"] = function(id, b) assert(id == 77 and b == false) return W.inc, 0, 0 end
N["PLAYER::GET_PLAYER_WANTED_LEVEL"] = function() return W.wanted end
N["PLAYER::CLEAR_PLAYER_WANTED_LEVEL"] = function() W.wanted = 0 W.clears += 1 end
N["PED::IS_PED_IN_COMBAT"] = function(h, t) assert(t == W.me) return W.peds[h].fights == true end
N["PLAYER::SET_PLAYER_WANTED_LEVEL"] = function(_, n) W.wanted = math.min(n, W.cap or 5) W.set = (W.set or 0) + 1 end
N["LAW::_DISCARD_CRIMES_OF_PED"] = function() W.discards += 1 W.reports = {} end
N["LAW::_SUPPRESS_WITNESSES_FOR_PED"] = function(h, on) W.hidden[h] = on or nil end
-- As in the game's code: whoever asks for a list while one is open gets that one, with everything that is in it,
-- and a list holds 256. W.other fills it the way another script does that keeps its own open all the time.
N["SCRIPT::GET_ID_OF_THIS_THREAD"] = function() return W.thread end
N["ITEMSETS::CREATE_ITEMSET"] = function()
	assert(W.thread ~= 0, "crash: no script of the game runs")
	if W.no_list then return nil end
	if W.list then if W.mine then W.twice = true end else table.insert(W.sets, {}) W.list = #W.sets end
	W.mine = true return W.list
end
N["ITEMSETS::DESTROY_ITEMSET"] = function(s) if W.list == s then W.list, W.mine = nil, false end W.sets[s] = {} end
local function into(set, h) if #W.sets[set] < 256 then table.insert(W.sets[set], h) end end
N["ENTITY::_GET_ENTITIES_NEAR_POINT"] = function(x, y, _, r, set, kind)
	assert(set == W.list, "not an open list")
	local before, found = #W.sets[set], {}
	if kind == 3 then W.asked = (W.asked or 0) + 1 for _, h in (if r < 30 and W.cam_near then W.cam_near else W.cams) do into(set, h) end return #W.sets[set] - before end
	for _, h in W.order do local p = W.peds[h] if p and (p.x - x) ^ 2 + (p.y - y) ^ 2 <= r * r then table.insert(found, h) end end
	if W.full then table.sort(found, function(a, b) return W.peds[a].x > W.peds[b].x end) end
	for _, h in found do into(set, h) end
	return #W.sets[set] - before
end
N["MISC::_GET_ENTITY_FROM_ITEM"] = function(i) return W.item[i] end
N["ENTITY::GET_ENTITY_MODEL"] = function(h) return if h == H(200) then "0x000000000000A04A" elseif W.hulk and h == W.me then "0xFFFFcs_kyle_monster" else "0x0000000000000001" end
N["OBJECT::HAS_OBJECT_BEEN_BROKEN"] = function(h, b) assert(b == false) return W.cam_broken end
N["OBJECT::_HAS_OBJECT_BEEN_DAMAGED"] = function() return W.cam_broken end
N["PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED"] = function(p) assert(p == 0) return if W.ran_over then (W.t - W.ran_over) * 1000 else -1 end
N["PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE"] = function(p) assert(p == 0) return -1 end
N["PED::IS_PED_DOING_DRIVEBY"] = function() return false end
N["PLAYER::_IS_WANTED_LEVEL_DISABLED"] = function() return W.off == true end
N["ITEMSETS::GET_ITEMSET_SIZE"] = function(s) return #W.sets[s] end
N["ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET"] = function(i, s) W.item = W.sets[s] return i + 1 end
N["MISC::_GET_PED_FROM_INDEXED_ITEM"] = function(i) return W.item[i] end

N["TASK::TASK_COWER"] = function(h, ms, from, f) assert(W.peds[h] and ms > 0 and from == W.me and f == 0) W.tasks[h] = "cower" end
N["TASK::TASK_FLEE_PED"] = function(h, from, style, flags) assert(W.peds[h] and from == W.me and style == 0 and flags == "0x0000000000000000") W.tasks[h] = "flee" end
N["TASK::TASK_TURN_PED_TO_FACE_ENTITY"] = function(h, to, ms, a, b, c) assert(W.peds[h] and to == W.me and ms > 0 and a == 0 and b == 0 and c == 0) W.stops = (W.stops or 0) + 1 W.tasks[h] = "listen" end
N["LOCALIZATION::GET_CURRENT_LANGUAGE"] = function() return W.lang or 1 end
N["VISE::_ADD_CASH"] = function(w, n) assert(w == 0x96F2DE61) if not W.locked then W.cash += n end return W.cash end
local Prompts = {
	on = function(h, text) assert(W.peds[h] and W.prompt == nil and #text < 255) W.prompt = { h = h, text = text } return 7 end,
	pressed = function(id) assert(id == 7 and W.prompt) local p = W.press W.press = false return p end,
	exists = function(id) return id == 7 and W.prompt ~= nil end,
	remove = function(id) assert(id == 7) W.prompt = nil return true end,
}
local require = function(n) assert(n == "prompt_helpers") return Prompts end
vise = {
	subtitle = { show = function(text, ms) assert(ms > 0) table.insert(W.said, text) end },
	joaat = function() return 4711 end,
	mm3_64 = function(s) return if s == "prop_am_cctv_camera_04a" then "0x000000000000A04A" else "0xFFFF" .. s end,
	log = function(s) table.insert(W.log, s) end,
	on_tick = function(f) tick_fn = f end,
	on_unload = function(f) unload_fn = f end,
	events = { on = function(n, f) if n == "contractor_heat" then W_heat = f elseif n == "ironman:state" then W_suit = f elseif n == "cage_nights:state" then W_cage = f else config_fn = f end end, emit = function() end },
	native = {
		available = function() return true end,
		handle_valid = function(h) return type(h) == "string" and #h == 16 and h ~= string.rep("\0", 16) end,
		call = function(name, sig, ...) if name == "ENTITY::GET_ENTITY_MODEL" then assert(sig == "h->u64") end local f = N[name] if not f then error("unknown command " .. name) end return f(...) end,
	},
}
local function run(sec)
	for _ = 1, math.ceil(sec / 0.02) do
		W.t += 0.02
		for i = #W.reports, 1, -1 do
			local r = W.reports[i]
			if r.by.dead then table.remove(W.reports, i) elseif W.t >= r.at then W.wanted = math.max(W.wanted, 1) table.remove(W.reports, i) end
		end
		if W.nag and W.t >= W.nag then W.wanted = 2 if not W.stubborn then W.nag = nil end end
		if W.other and W.list == nil then table.insert(W.sets, table.create(W.other, string.rep("\0", 15) .. "D")) W.list, W.mine = #W.sets, false end
		tick_fn(0.02)
		assert(W.list == nil or not W.mine, "a list is left open")
		if W.insist and W.insist_until and W.t < W.insist_until then W.wanted = 2 end
	end
end
-- One shot at a ped; the hit lands while the weapon is still firing.
local function shoot(p, deadly)
	W.aim = p.h
	run(0.4)
	W.firing = true
	if deadly ~= false then p.dead = true end
	local hidden = W.hidden[W.me]
	if p.cop and not hidden then W.wanted = 2 end
	if W.insist then W.insist_until = W.t + 0.5 end
	for _, h in W.order do
		local o = W.peds[h]
		if o and o ~= p and not o.dead and o.los and not hidden and (o.fx * -o.x + o.fy * -o.y) > 0 then
			if o.cop then W.wanted = 2 else table.insert(W.reports, { by = o, at = W.t + 6 }) end
		end
	end
	run(0.1)
	W.firing = false
	W.aim = nil
end
-- An attack by hand: near the target, the attack for some seconds, then it is down.
local function crime(p)
	local hidden = W.hidden[W.me]
	if p.cop and p.dead and not hidden then W.wanted = 2 end
	for _, h in W.order do
		local o = W.peds[h]
		if o and o ~= p and not o.dead and o.los and not hidden and (o.fx * -o.x + o.fy * -o.y) > 0 then
			if o.cop then W.wanted = 2 else table.insert(W.reports, { by = o, at = W.t + 6 }) end
		end
	end
end
local function melee_kill(p, how, sec)
	W.silenced = false
	if how ~= "grab" then W.foe = p.h end
	run(0.4)
	if how == "grab" then W.grab = p.h elseif how == "stab" then W.stab = p.h else W.punch = true end
	run(sec) p.dead = true crime(p) run(0.1)
	W.grab, W.stab, W.foe, W.punch = nil, nil, nil, false
end
local TO_ME, AWAY = math.pi, 0 -- people stand at +x
