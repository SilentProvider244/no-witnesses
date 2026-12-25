--!strict
-- No Witnesses 0.1.0, burhan522, GPL-3.0-or-later.
-- The game already lets people report what they saw. What it lacks is the case where nobody did: a
-- silenced shot at an officer brings stars at once. While you hold a silenced weapon and nobody but
-- your target sees you, this script takes you out of the game's own witness check. As soon as
-- someone does see you, it steps aside and the game decides as always.

local LOG = "[NoWitnesses] "
local PEDS = 1 -- entity type for _GET_ENTITIES_NEAR_POINT
local SCAN = 0.15 -- seconds between two looks at the people around you
local WINDOW = 3.0 -- a silenced shot counts as "just now" for this long
local LOUD = 60.0 -- after a loud shot nothing is taken back for this long
local WITNESS_TIME = 60.0 -- how long a witness can still be silenced before the report
local TARGET_TIME = 1.5 -- a target that survives longer than this is a witness too
local AHEAD = 0.17 -- cosine of 80 degrees: how far to the side people notice you
local ZERO = string.rep("\0", 16)

local settings = { enabled = true, sight = 50, log = false }

local clock = 0.0
local me: string? = nil
local covered: string? = nil -- the ped the game's switch is set for
local cover_at = 0.0
local next_scan = 0.0
local next_state = 0.0
local allowed = false
local seers: { string } = {} -- everyone but the target who sees you, from the last look
local aimed: string? = nil
local aimed_until = 0.0
local hit_first: { [string]: number } = {} -- target -> time of the first silenced shot at it
local quiet_at = -1000.0
local quiet_open = false -- a clean shot whose traces are still to be removed
local loud_at = -1000.0
local wanted_before = 0
local witnesses: { string } = {}
local witness_until = -1000.0
local was_shooting = false
local cleared = 0
local clear_at = -1000.0
local warned: { [string]: boolean } = {}
local target_buf = buffer.create(16)

local function say(text: string)
    vise.log(string.format("%s[%.1f] %s", LOG, clock, text))
end
local function detail(text: string)
    if settings.log then
        say(text)
    end
end

local function call(name: string, sig: string, ...: any): (boolean, any, any, any)
    local ok, a, b, c = pcall(vise.native.call, name, sig, ...)
    if not ok and not warned[name] then
        warned[name] = true
        say("command failed: " .. name .. ": " .. tostring(a))
    end
    return ok, a, b, c
end
local function yes(name: string, sig: string, ...: any): boolean
    local ok, r = call(name, sig, ...)
    return ok and (r == true or r == 1)
end
local function valid(ped: any): boolean
    return type(ped) == "string" and ped ~= ZERO and vise.native.handle_valid(ped)
end
local function down(ped: string): boolean
    return yes("ENTITY::IS_ENTITY_DEAD", "h->b", ped) or yes("PED::IS_PED_INCAPACITATED", "h->b", ped)
end

-- The game's switch "this person has no witnesses". It is read when someone nearby would become one.
local function cover(ped: string?)
    if covered ~= nil and covered ~= ped then
        if valid(covered) then
            call("LAW::_SUPPRESS_WITNESSES_FOR_PED", "h,b->", covered, false)
        end
        covered = nil
        detail("cover off")
    end
    if ped ~= nil and (covered == nil or clock - cover_at > 1.0) then
        if covered == nil then
            detail("cover on")
        end
        call("LAW::_SUPPRESS_WITNESSES_FOR_PED", "h,b->", ped, true)
        covered = ped
        cover_at = clock
    end
end

local function forget_shot()
    quiet_open = false
    quiet_at = -1000.0
end
local function reset()
    cover(nil)
    forget_shot()
    witnesses = {}
    hit_first = {}
    seers = {}
    aimed = nil
end

-- Off in missions and cutscenes, in vehicles and when you are down. An unknown state counts as off.
local function may_run(ped: string): boolean
    local ok, mission = call("VISE::_IS_MISSION_ACTIVE", "->b")
    if not ok or mission == true or mission == 1 then
        return false
    end
    if yes("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") or down(ped) then
        return false
    end
    return not yes("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
end

local function near(x: number, y: number, z: number, radius: number): { string }
    local out: { string } = {}
    local okc, set = call("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
    if not okc or type(set) ~= "number" then
        return out
    end
    if call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", x, y, z, radius, set, PEDS) then
        local oks, size = call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
        for i = 0, math.min(if oks and type(size) == "number" then size else 0, 80) - 1 do
            local oki, item = call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, set)
            if oki then
                local okp, ped = call("MISC::_GET_PED_FROM_INDEXED_ITEM", "i32->h", item)
                if okp and valid(ped) then
                    table.insert(out, ped)
                end
            end
        end
    end
    call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    return out
end

local function sees(ped: string, player: string, x: number, y: number, z: number): boolean
    local ok, px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not ok or type(px) ~= "number" then
        return false
    end
    local dx, dy, dz = x - px, y - py, z - pz
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist > settings.sight then
        return false
    end
    local okf, fx, fy = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    local flat = math.sqrt(dx * dx + dy * dy)
    if okf and type(fx) == "number" and flat > 0.5 and (fx * dx + fy * dy) / flat < AHEAD then
        return false
    end
    if not yes("PED::IS_PED_HUMAN", "h->b", ped) or down(ped) then
        return false
    end
    if not yes("PED::_IS_PED_A_COP", "h->b", ped) then
        -- People see less far than officers. Those placed by a script (your crew, a crowd) stay out of it.
        if dist > settings.sight * 0.7 or yes("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped) then
            return false
        end
    end
    return yes("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", ped, player, true, false)
end

local function look(player: string)
    local out: { string } = {}
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if ok and type(x) == "number" then
        local okp, partner = call("PLAYER::_GET_PARTNER_PED", "->h")
        for _, ped in near(x, y, z, settings.sight) do
            if ped ~= player and not (okp and ped == partner) then
                local first = hit_first[ped]
                local target = if first ~= nil then clock - first < TARGET_TIME else ped == aimed
                if not target and sees(ped, player, x, y, z) then
                    table.insert(out, ped)
                end
            end
        end
    end
    seers = out
    for ped, first in hit_first do
        if clock - first > WITNESS_TIME then
            hit_first[ped] = nil
        end
    end
end

local function sample_target(player: string, firing: boolean)
    buffer.fill(target_buf, 0, 0)
    local found: any = nil
    if yes("PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "i32,buf->b", 0, target_buf) then
        found = buffer.readstring(target_buf, 0, 16)
    end
    if not valid(found) and firing then
        local ok, ped = call("PED::GET_CURRENT_TARGET_FOR_PED", "h->h", player)
        found = if ok then ped else nil
    end
    if valid(found) then
        if found ~= aimed then
            next_scan = 0.0
        end
        aimed, aimed_until = found, clock + 0.3
    elseif clock > aimed_until then
        aimed = nil
    end
end

local function discard(player: string, why: string)
    call("LAW::_DISCARD_CRIMES_OF_PED", "h->", player)
    say(why)
end

local function shot(player: string, silenced: boolean)
    if not silenced then
        loud_at = clock
        forget_shot()
        witnesses = {}
        cover(nil)
        detail("loud shot, the game decides")
        return
    end
    if aimed ~= nil and hit_first[aimed] == nil then
        hit_first[aimed] = clock
    end
    look(player)
    if wanted_before > 0 then
        return
    end
    if #seers == 0 then
        quiet_at = clock
        quiet_open = true
        detail("silenced shot, nobody saw it")
    else
        forget_shot()
        witness_until = clock + WITNESS_TIME
        for _, ped in seers do
            if table.find(witnesses, ped) == nil then
                table.insert(witnesses, ped)
            end
        end
        say(string.format("silenced shot, seen by %d, the game decides", #seers))
    end
end

-- Seen, but not reported yet: once every witness is down, there is nobody left to report it.
local function check_witnesses(player: string, wanted: number)
    if #witnesses == 0 then
        return
    end
    if wanted > 0 or clock > witness_until then
        witnesses = {}
        return
    end
    for _, ped in witnesses do
        if not valid(ped) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
            witnesses = {} -- got away
            detail("a witness got away")
            return
        end
        if not down(ped) then
            return
        end
    end
    if #seers == 0 and clock - loud_at > LOUD then
        witnesses = {}
        quiet_at = clock
        quiet_open = true
        discard(player, "every witness is down before a report")
    end
end

local function tick(dt: number)
    clock += if dt == dt and dt > 0 then math.min(dt, 0.25) else 0.016
    if not settings.enabled or not vise.native.available() then
        if covered ~= nil or quiet_open then
            reset()
        end
        return
    end
    local ok, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or not valid(ped) then
        return
    end
    if ped ~= me then
        reset()
        me = ped
        next_state = 0.0
    end
    if clock >= next_state then
        next_state = clock + 0.5
        local now = may_run(ped)
        if now ~= allowed then
            allowed = now
            detail(if now then "active" else "paused: mission, cutscene, vehicle or down")
        end
        if not allowed then
            reset()
        end
    end
    if not allowed then
        was_shooting = false
        return
    end

    local silenced = yes("WEAPON::_IS_PED_CURRENT_WEAPON_SILENCED", "h->b", ped)
    local firing = yes("PED::IS_PED_SHOOTING", "h->b", ped)
    local recent = clock - quiet_at < WINDOW
    if not silenced and not firing and not recent and not quiet_open and #witnesses == 0 then
        cover(nil)
        was_shooting = false
        wanted_before = -1 -- read again when it matters
        return
    end

    local okw, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
    local wanted = if okw and type(level) == "number" then level else 0
    if wanted_before < 0 then
        wanted_before = wanted
    end

    sample_target(ped, firing)
    if firing and not was_shooting then
        shot(ped, silenced)
        recent = clock - quiet_at < WINDOW
        next_scan = clock + SCAN
    elseif clock >= next_scan then
        next_scan = clock + SCAN
        look(ped)
    end
    was_shooting = firing

    -- Stars out of nowhere: none before the shot, a clean shot just now, still nobody in sight.
    if wanted > 0 and wanted_before == 0 and recent and #seers == 0 and clock - loud_at > LOUD then
        if clock - clear_at >= 0.2 then
            clear_at = clock
            cleared += 1
            call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
            call("LAW::_DISCARD_CRIMES_OF_PED", "h->", ped)
            if cleared == 1 then
                say(string.format("%d star(s) without a witness taken back", wanted))
            elseif cleared == 10 then
                say("the stars keep coming back, left alone")
                forget_shot()
            end
        end
        wanted = 0
    elseif wanted == 0 and not recent then
        cleared = 0
    end
    wanted_before = wanted
    if wanted > 0 then
        forget_shot()
        witnesses = {}
        cover(nil)
        return
    end

    check_witnesses(ped, wanted)
    if quiet_open and not recent then
        quiet_open = false
        if #seers == 0 and clock - loud_at > LOUD then
            discard(ped, "silenced shot without a witness, forgotten")
        end
    end
    local hide = (silenced or clock - quiet_at < WINDOW) and #seers == 0 and clock - loud_at > WINDOW
    cover(if hide then ped else nil)
end

vise.on_tick(tick)
vise.on_unload(reset)

local events = (vise :: any).events
if type(events) == "table" and type(events.on) == "function" then
    pcall(events.on, "no_witnesses:config", function(data: any)
        if type(data) ~= "table" then
            return
        end
        if type(data.enabled) == "boolean" then
            settings.enabled = data.enabled
        end
        if type(data.log) == "boolean" then
            settings.log = data.log
        end
        if type(data.sight) == "number" and data.sight == data.sight then
            settings.sight = math.clamp(data.sight, 20, 100)
        end
    end)
end
say("0.1.0 ready")
