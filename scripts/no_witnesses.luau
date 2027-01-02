--!strict
-- No Witnesses 0.5.1, SilentProvider244, GPL-3.0-or-later.
-- The game already lets people report what they saw. What it lacks is the case where nobody did: a
-- silent kill of an officer brings stars at once. While you hold a silenced weapon or go for someone
-- with your hands or a blade, and nobody but your target sees you, this script takes you out of the game's own witness check. As soon as
-- someone does see you, it steps aside and the game decides as always.

local LOG = "[NoWitnesses] "
local PEDS = 1 -- entity types for _GET_ENTITIES_NEAR_POINT
local OBJECTS = 3
local CAMERA_SIGHT = 30.0
-- Models are known by a 64-bit hash, which VISE hands over as text.
local camera_models: { [string]: boolean } = {}
for _, name in { "_01a", "_01b", "_02a", "_03a", "_04a", "_04b", "_05a", "_06a", "_07a", "_07b", "_07c", "_08a", "_09a", "_10a", "_12a", "_residential_01a" } do
    camera_models[vise.mm3_64("prop_am_cctv_camera" .. name)] = true
end
camera_models[vise.mm3_64("prop_am_cctv_camprison_01a")] = true
camera_models[vise.mm3_64("le_led_cctv_camera_02a")] = true
local HULK = vise.mm3_64("cs_kyle_monster") -- the body Hulk Mode puts you in
local SCAN = 0.15 -- seconds between two looks at the people around you
local WINDOW = 3.0 -- a silenced shot counts as "just now" for this long
local LOUD = 60.0 -- after a loud shot nothing is taken back for this long
local WITNESS_TIME = 60.0 -- how long a witness can still be silenced before the report
local TARGET_TIME = 1.5 -- a target that survives longer than this is a witness too
local MELEE_TIME = 4.0 -- the same for an attack by hand or blade, which takes longer
local AFTER = 20.0 -- how long after an attack officers who turn on you are looked for
local REPORT = 6.0 -- an officer who fights you this long has called it in
local REPORT_STARS = 2
local FIND = 25.0 -- how close an officer has to be to notice a body
local SCENE = 40.0 -- how close to the body you look suspicious with a gun out
local SEARCH = 90.0 -- how long they search
local REACH = 3.5 -- how close a melee target has to be
local AHEAD = 0.17 -- cosine of 80 degrees: how far to the side people notice you
local MISSED = 900.0 -- how long the police may miss a dead officer who no longer answers
local CALL = 20.0 -- a response this close to where he died is about him
local CLEAR = 20.0 -- and you have to be at least this far from it
local ZERO = string.rep("\0", 16)

local settings = { enabled = true, sight = 50, bodies = true, cameras = true, talk = true, hide = true, log = false }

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
local by_hand: { [string]: boolean } = {} -- targets attacked by hand or blade
local victim: string? = nil -- who you are fighting right now
local victim_until = 0.0
local quiet_at = -1000.0
local quiet_open = false -- a clean shot whose traces are still to be removed
local loud_at = -1000.0
local wanted_before = -1 -- stars one tick ago, -1 unknown
local given_at = -1000.0 -- another mod is about to set stars
local witnesses: { string } = {}
local witness_until = -1000.0
local was_shooting = false
local attack_at = -1000.0 -- your last quiet attack
local alarm_told = -1000.0
local alarm: { [string]: number } = {} -- officers fighting you after it -> since when
local report_at = -1000.0
local report_tries = 0
type Search = { x: number, y: number, z: number, body: string, till: number, look: number, seen: number?, cops: { [string]: { walking: boolean, at: number } }, count: number }
type Finder = { ped: string, body: string, since: number, known: boolean, x: number, y: number, z: number }
local bodies: { { ped: string, at: number } } = {}
local known_body: { [string]: boolean } = {}
local body_turn = 0
local finder: Finder? = nil
type Missing = { ped: string, x: number, y: number, z: number, at: number, watched: number, tries: number }
local missing: { Missing } = {} -- officers who died without a witness
local counted: { [string]: boolean } = {}
local next_missing = 0.0
local missing_before = -1 -- stars one frame ago, -1 unknown
local missing_rose = -1000.0 -- when they came up from none
local search: Search? = nil
local next_scene = 0.0
local cameras: { string } = {}
local is_camera: { [string]: boolean } = {}
local models_at = 0.0
local next_cameras = 0.0
type Sweep = { i: number, count: number, x: number, y: number, z: number, half: boolean, found: { string } }
local sweep: Sweep? = nil -- a look for cameras that is still going on
local cameras_told = 0
local camera_met = false -- the first one goes to the log
local filmed = false -- a camera has you in sight right now
local filmed_at = -1000.0 -- the last attack a camera saw
local noise_at = -1000.0 -- the last loud shot
local stars_told = 0
local stars_off = false
local scene_cleared = 0
local scene_clear_at = -1000.0
local late_at = -1000.0 -- when somebody not on the list of witnesses last saw you after an attack
local seen_at = -1000.0 -- the last attack somebody saw and could still report
local level_before = -1 -- stars one frame ago, -1 unknown
local rose_at = -1000.0 -- when they last came up from none
local rose_fighting = false -- an officer was already fighting you then
local was_on = false
local scene_seen_at = -1000.0 -- an officer last saw you with a gun out or at the body
local free = false -- no mission or cutscene, you are up
local suit = false -- the Iron Man mod says its suit is on
local super = false -- Iron Man or the Hulk right now: nothing you do is quiet
local cleared = 0
local clear_at = -1000.0
local warned: { [string]: boolean } = {}
local target_buf = buffer.create(16)
local weapon_buf = buffer.create(16)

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

-- Talking witnesses round. People take about fifteen seconds and more before they call; until then a gun
-- pointed at them up close or some money keeps them quiet. Officers and cameras do not listen.
local talks = {
    GUN = 8.0, AIM = 1.0, -- how close, and how long the gun has to be on them
    COWER = 6.0, -- then they duck this long before they run
    STOP = 12.0, WAIT = 10.0, TIMES = 2, -- come this close without aiming and they stop for you, this long, this often
    PAY = 3.5, PRICE = 250,
    KEEP = 300.0, -- this long they say nothing of what they saw until then
    WALLET = 0x96F2DE61,
    done = {} :: { [string]: { at: number, flee: number? } },
    stopped = {} :: { [string]: number }, -- how often they have stopped for you
    waiting = nil :: { ped: string, till: number }?, -- who stands there for you right now
    why = "", why_at = -1000.0, whys = 0, -- what the log was last told about the offer
    aim = nil :: { ped: string, since: number }?,
    offer = nil :: { ped: string, id: number, price: number }?,
    again = 0.0, -- when a prompt may be made again
    watched = false, -- somebody who was talked round sees you right now
    told = -1000.0, hints = 0, hinted = -1000.0,
    last = -1000.0, -- when somebody was last talked round
    paid = false, -- and whether that took money
    prompts = nil :: any,
}
do
    local ok, lib = pcall(require, "prompt_helpers")
    if ok and type(lib) == "table" and type(lib.on) == "function" and type(lib.pressed) == "function" and type(lib.remove) == "function" then
        talks.prompts = lib
    else
        say("no prompts here, so no money can be offered: " .. tostring(lib))
    end
end
-- Why there is no offer right now goes to the log, each reason once in a row and not without end.
function talks.because(reason: string)
    if reason ~= talks.why and talks.whys < 20 and clock - talks.why_at > 0.3 then
        talks.why, talks.why_at = reason, clock
        talks.whys += 1
        say("offer: " .. reason)
    end
end
-- Whoever waits is deaf to what scares them. That has to end whatever happens.
function talks.let_go(player: string?)
    local w = talks.waiting
    talks.waiting = nil
    if w ~= nil and valid(w.ped) and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", w.ped) then
        call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", w.ped, false)
        if player ~= nil and not down(w.ped) then
            call("TASK::TASK_FLEE_PED", "h,h,i32,u64->", w.ped, player, 0, "0x0000000000000000")
        end
    end
end
local function quiet_now(ped: string): boolean
    local t = talks.done[ped]
    return t ~= nil and clock - t.at < talks.KEEP
end
-- The game names its language by the hash of "de" or "de-de"; some builds count them instead.
local GERMAN: { [number]: boolean } = { [2] = true, [0x64CB58DA] = true, [0x2FCD635A] = true }
local function words(english: string, german: string): string
    local ok, id = call("LOCALIZATION::GET_CURRENT_LANGUAGE", "->i32")
    return if ok and GERMAN[id] then german else english
end
local function tell(english: string, german: string, ms: number)
    local sub = (vise :: any).subtitle
    if type(sub) == "table" and type(sub.show) == "function" then
        pcall(sub.show, words(english, german), ms)
    end
end
local function drop_offer()
    local o = talks.offer
    talks.offer = nil
    if o ~= nil and talks.prompts ~= nil then
        pcall(talks.prompts.remove, o.id)
    end
end
local function stop_talking()
    drop_offer()
    talks.let_go(nil)
    talks.aim = nil
end

-- Hiding bodies. Picking one up, putting it into a boot and throwing it into water is all in the game
-- already; this only recognises it. Carrying a body where people see it is a crime of the game's own.
local stow = {
    BOOT = 5, -- the number of the boot among a car's doors
    OPEN = 0.05, -- the lid counts as open from here (0 shut, 1 wide open)
    WET = 2.0, DRY = 3.0, -- this long in the water until it is gone, and out of it until it is back
    LEAVES = 4.0, -- closer than this an officer sees through a bush
    FOLIAGE = 256, -- what the game's ray is stopped by: leaves only
    body = nil :: string?, -- on your shoulder right now
    put_at = -1000.0, -- when you last let go of one
    last = nil :: string?, -- and which
    note = nil :: number?, -- when the log is told where it ended up
    hidden = {} :: { [string]: string }, -- body -> "boot" or "water"
    moved = {} :: { [string]: boolean }, -- bodies you have carried
    wet = {} :: { [string]: number },
    dry = {} :: { [string]: number },
    open = {} :: { [string]: number }, -- in a car whose boot is not shut -> since when, -1 once you were told
    next = 0.0, turn = 0, hints = 0, told = -1000.0, logged = -1000.0, filmed = false,
    hit = buffer.create(4), at = buffer.create(16), normal = buffer.create(16), what = buffer.create(16),
}
function stow.drop()
    stow.body, stow.last, stow.note = nil, nil, nil
    stow.hidden, stow.moved, stow.wet, stow.dry, stow.open = {}, {}, {}, {}, {}
    stow.filmed = false
end
function stow.carried(ped: string, player: string): boolean
    local ok, by = call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", ped)
    if ok and by == player then
        return true
    end
    local okc, who = call("PED::_GET_CHARACTER_CARRYING_PED", "h->h", ped)
    return okc and who == player
end
-- The car a body lies in. Somebody who died in their seat is not put away.
function stow.car(ped: string): string?
    local seated = yes("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
    if seated and not stow.moved[ped] then
        return nil
    end
    local on: any = ped
    for _ = 1, 3 do
        local ok, parent = call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", on)
        if not ok or not valid(parent) then
            break
        end
        if yes("ENTITY::IS_ENTITY_A_VEHICLE", "h->b", parent) then
            return parent
        end
        on = parent
    end
    if seated then
        local ok, car = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
        if ok and valid(car) then
            return car
        end
    end
    return nil
end
function stow.has_boot(car: string): boolean
    return yes("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", car, stow.BOOT)
end
function stow.lid(car: string): number
    -- For a door that is not there the game says 0, which would be shut.
    if not stow.has_boot(car) or yes("VEHICLE::_IS_VEHICLE_DOOR_BROKEN", "h,i32->b", car, stow.BOOT) then
        return 1.0
    end
    local ok, ratio = call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", car, stow.BOOT)
    return if ok and type(ratio) == "number" then ratio else 0.0
end
-- Whether nobody can find this body now.
function stow.check(ped: string): boolean
    if ped == stow.body or not valid(ped) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
        stow.hidden[ped], stow.wet[ped], stow.dry[ped], stow.open[ped] = nil, nil, nil, nil
        return false
    end
    local before = stow.hidden[ped]
    local now: string? = nil
    local car = stow.car(ped)
    if car ~= nil then
        if stow.lid(car) <= stow.OPEN then
            now = "boot"
            stow.open[ped] = nil
        else
            local since = stow.open[ped]
            if since == nil then
                stow.open[ped] = clock
            elseif since >= 0 and clock - since > 3.0 and stow.has_boot(car) then
                stow.open[ped] = -1
                tell("Shut the boot, or an officer will see the body.", "Mach die Klappe zu, sonst sieht ein Polizist die Leiche.", 4000)
            end
        end
        stow.wet[ped], stow.dry[ped] = nil, nil
    elseif yes("ENTITY::IS_ENTITY_IN_WATER", "h->b", ped) then
        stow.open[ped], stow.dry[ped] = nil, nil
        local since = stow.wet[ped] or clock
        stow.wet[ped] = since
        if before == "water" or clock - since >= stow.WET then
            now = "water"
        end
    else
        stow.open[ped], stow.wet[ped] = nil, nil
        if before == "water" then
            -- Waves lift it out for a moment.
            local since = stow.dry[ped] or clock
            stow.dry[ped] = since
            if clock - since < stow.DRY then
                now = "water"
            end
        end
    end
    stow.hidden[ped] = now
    if now ~= before then
        if now ~= nil then
            say(string.format("a body is hidden (%s)", now))
            if stow.moved[ped] then
                tell("Nobody will find the body here.", "Hier findet niemand die Leiche.", 3000)
            end
        else
            say("a body can be found again")
        end
    end
    return now ~= nil
end
-- A bush between an officer and a body you have put there. He has a clear line but for the leaves.
function stow.leaves(ped: string, body: string, bx: number, by: number, bz: number): boolean
    if not settings.hide or not stow.moved[body] or body == stow.body then
        return false
    end
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not ok or type(x) ~= "number" or math.sqrt((x - bx) ^ 2 + (y - by) ^ 2 + (z - bz) ^ 2) < stow.LEAVES then
        return false
    end
    local oki, id = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32", x, y, z + 0.6, bx, by, bz + 0.2, stow.FOLIAGE, ped, 4)
    if not oki or type(id) ~= "number" or id == 0 then
        return false
    end
    buffer.fill(stow.hit, 0, 0)
    local okr, state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", id, stow.hit, stow.at, stow.normal, stow.what, false)
    return okr and state == 2 and buffer.readi32(stow.hit, 0) ~= 0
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
-- Getting into a car: nothing more to hide, but reports and searches go on.
local function pause()
    cover(nil)
    stop_talking()
    forget_shot()
    hit_first = {}
    by_hand = {}
    victim = nil
    seers = {}
    aimed = nil
    wanted_before = -1 -- whatever is there when the mod carries on was there before
end
local function reset()
    pause()
    witnesses = {}
    alarm = {}
    attack_at = -1000.0
    talks.done = {}
    talks.stopped = {}
end

-- Off in missions and cutscenes, in vehicles and when you are down. An unknown state counts as off.
local function may_run(ped: string): (boolean, boolean)
    local ok, mission = call("VISE::_IS_MISSION_ACTIVE", "->b")
    if not ok or mission == true or mission == 1 then
        return false, false
    end
    if yes("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") or down(ped) then
        return false, false
    end
    return true, not super and not yes("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
end
local function has_powers(ped: string): boolean
    if suit then
        return true
    end
    local ok, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", ped)
    return ok and model == HULK
end

local CROWD = 80 -- the most people read from one query
local LIST = 256 -- what the game's lists hold
-- All scripts here share one list: whoever asks for one while another is open gets that one, with what is in it. So
-- one that is not empty is closed first; the script it belongs to has to make a new one anyway. Ours never stays
-- open beyond the call that made it: while it did, people asked for came back empty, and nobody was a witness.
local function open_list(): (number?, number)
    local first = 0
    for _ = 1, 2 do
        local okc, set = call("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
        if not okc or type(set) ~= "number" then
            return nil, 0
        end
        local oks, size = call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
        first = if oks and type(size) == "number" then size else 0
        if first == 0 then
            return set, 0
        end
        call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    end
    return nil, first
end
local blind = false -- the last question for people got no answer: that is not the same as nobody
local function collect(x: number, y: number, z: number, radius: number, out: { string }, known: { [string]: boolean }): boolean
    local set = open_list()
    if set == nil then
        blind = true
        return false
    end
    local full = false
    if call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", x, y, z, radius, set, PEDS) then
        local oks, size = call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
        local count = if oks and type(size) == "number" then size else 0
        full = count >= CROWD
        for i = 0, math.min(count, CROWD) - 1 do
            local oki, item = call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, set)
            if oki then
                local okp, ped = call("MISC::_GET_PED_FROM_INDEXED_ITEM", "i32->h", item)
                if okp and valid(ped) and not known[ped] then
                    known[ped] = true
                    table.insert(out, ped)
                end
            end
        end
    end
    call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    return full
end
local function near(x: number, y: number, z: number, radius: number): { string }
    blind = false
    local out: { string } = {}
    local known: { [string]: boolean } = {}
    -- In a crowd one query leaves people out: look again closer in, so nobody beside you is missed.
    if collect(x, y, z, radius, out, known) and collect(x, y, z, radius * 0.5, out, known) then
        collect(x, y, z, radius * 0.25, out, known)
    end
    return out
end

local function sees(ped: string, player: string, x: number, y: number, z: number, really: boolean?): boolean
    if not really and quiet_now(ped) then
        return false -- looks the other way
    end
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

-- At the wheel or beside it: orders for people on foot would stop the car in the road.
local function riding(ped: string): boolean
    return yes("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false)
end
-- Held from behind or in the middle of a stealth kill: in no position to call anyone.
local function held(ped: string): boolean
    return yes("PED::GET_PED_IS_BEING_GRAPPLED", "h->b", ped) or yes("PED::IS_PED_BEING_STEALTH_KILLED", "h->b", ped)
end

local function add_witness(ped: string)
    seen_at = clock -- outlasts the list, which is emptied as soon as stars come up
    witness_until = clock + WITNESS_TIME
    if table.find(witnesses, ped) == nil then
        table.insert(witnesses, ped)
        if clock - attack_at > 0.05 and clock - attack_at < 600 then
            say(string.format("one more witness, %d in all", #witnesses))
        end
    end
end

-- Other scripts can listen for this (the adapted Bank Heist does).
local function tell_seen(target: string?)
    local cop = target ~= nil and valid(target) and yes("PED::_IS_PED_A_COP", "h->b", target)
    local ev = (vise :: any).events
    if type(ev) == "table" and type(ev.emit) == "function" then
        pcall(ev.emit, "no_witnesses:seen", { cop = cop })
    end
end

-- An officer who fights you knows about you, wherever he looks and even if he is your target.
local function check_alarm(ped: string, player: string)
    if alarm[ped] ~= nil or wanted_before > 0 or clock - attack_at > AFTER then
        return
    end
    if yes("PED::_IS_PED_A_COP", "h->b", ped) and yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player) and not down(ped) and not held(ped) then
        alarm[ped] = clock
        report_tries = 0
        add_witness(ped)
        tell_seen(ped)
        if clock - alarm_told > 2.0 then -- each of them counts, but one line will do
            alarm_told = clock
            say("an officer is on to you")
        end
    end
end
-- Whether such an officer is still up, other than the one you are dealing with right now.
local function alarmed(): boolean
    for ped in alarm do
        local first = hit_first[ped]
        if ped ~= aimed and not (first ~= nil and clock - first < (if by_hand[ped] then MELEE_TIME else TARGET_TIME)) then
            return true
        end
    end
    return false
end
local function witness_up(): boolean
    for _, ped in witnesses do
        if ped ~= aimed and valid(ped) and hit_first[ped] == nil and not quiet_now(ped) and not down(ped) then
            return true
        end
    end
    return false
end
-- He calls it in unless you stop him in time, also when you have run off by then.
local function check_report(player: string, wanted: number)
    for ped, since in alarm do
        if not valid(ped) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) or down(ped) then
            alarm[ped] = nil
        elseif held(ped) then
            alarm[ped] = clock
        elseif wanted == 0 and clock - since > REPORT and clock - report_at > 1.0 then
            if report_tries >= 5 then
                alarm[ped] = nil
                attack_at = -1000.0
                say("the report brought no stars")
                continue
            end
            report_at = clock
            report_tries += 1
            forget_shot()
            witnesses = {}
            cover(nil)
            if report_tries == 1 then
                say("an officer got away with the report")
            end
            call("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", player, REPORT_STARS)
        end
    end
end

-- Security cameras. One that works and has a clear line to you is a witness nobody can silence.
local function camera_works(cam: string): boolean
    return valid(cam) and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", cam)
        and not yes("OBJECT::HAS_OBJECT_BEEN_BROKEN", "h,b->b", cam, false)
        and not yes("OBJECT::_HAS_OBJECT_BEEN_DAMAGED", "h->b", cam)
end
-- There can be hundreds of objects around, so they are read a few per frame.
local OBJECTS_READ = LIST -- the most from one query
local OBJECTS_PER_FRAME = 40
local function drop_sweep()
    sweep = nil
end
local function start_sweep(x: number, y: number, z: number, half: boolean, found: { string })
    sweep = { i = 0, x = x, y = y, z = z, half = half, found = found }
end
local function read_objects(most: number)
    local s = sweep
    if s == nil then
        return
    end
    local set = open_list()
    if set == nil then
        sweep = nil -- the next look starts over
        return
    end
    local count = 0
    if call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", s.x, s.y, s.z, if s.half then CAMERA_SIGHT * 0.5 else CAMERA_SIGHT, set, OBJECTS) then
        local oks, size = call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
        count = if oks and type(size) == "number" then size else 0
    end
    local last = math.min(count, OBJECTS_READ, s.i + most)
    while s.i < last do
        local oki, item = call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", s.i, set)
        s.i += 1
        local oke, ent = false, nil :: any
        if oki and item ~= nil then
            oke, ent = call("MISC::_GET_ENTITY_FROM_ITEM", "i32->h", item)
        end
        if oke and valid(ent) then
            local known = is_camera[ent]
            if known == nil then
                local okm, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", ent)
                known = okm and type(model) == "string" and camera_models[model] == true
                is_camera[ent] = known
            end
            if known and #s.found < 8 and table.find(s.found, ent) == nil then
                table.insert(s.found, ent)
            end
        end
    end
    call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    if s.i < math.min(count, OBJECTS_READ) then
        return
    end
    sweep = nil
    if count >= OBJECTS_READ and not s.half then
        start_sweep(s.x, s.y, s.z, true, s.found) -- more than one query is read for: once more closer in
        return
    end
    -- The order may change from frame to frame: one that was there a moment ago and still is stays.
    for _, cam in cameras do
        if #s.found < 8 and table.find(s.found, cam) == nil and valid(cam) and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", cam) then
            local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", cam, true)
            if ok and type(x) == "number" and math.sqrt((x - s.x) ^ 2 + (y - s.y) ^ 2 + (z - s.z) ^ 2) < (if s.half then CAMERA_SIGHT * 0.5 else CAMERA_SIGHT) then
                table.insert(s.found, cam)
            end
        end
    end
    cameras = s.found
    if #cameras ~= cameras_told then
        cameras_told = #cameras
        local text = string.format("%d camera(s) near", #cameras)
        if #cameras > 0 and not camera_met then
            camera_met = true
            say(text)
        else
            detail(text)
        end
    end
end
local function find_cameras(player: string)
    next_cameras = clock + 1.0
    if clock - models_at > 60 then
        models_at = clock
        is_camera = {}
    end
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not ok or type(x) ~= "number" then
        cameras = {}
        return
    end
    drop_sweep()
    start_sweep(x, y, z, false, {})
end
-- During an attack the answer has to be complete at once.
local function on_camera(player: string, now: boolean?): boolean
    if not settings.cameras then
        return false
    end
    local stale = clock - next_cameras > 1.0 -- nobody has looked for a while
    if clock >= next_cameras then
        find_cameras(player)
    end
    if now or stale then
        while sweep ~= nil do
            read_objects(OBJECTS_READ)
        end
    end
    for _, cam in cameras do
        -- Its origin can lie in the wall it hangs on, so either direction will do.
        if camera_works(cam) and (yes("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", player, cam, true, false)
            or yes("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", cam, player, true, false)) then
            return true
        end
    end
    return false
end

-- Every change of the stars goes to the log with what came before it.
local function ago(at: number): string
    return if at < -500 or clock - at > 600 then "-" else string.format("%.0f s ago", clock - at)
end
local function watch_stars(player: string)
    local off = yes("PLAYER::_IS_WANTED_LEVEL_DISABLED", "h->b", player)
    if off ~= stars_off then
        stars_off = off
        say(if off then "stars are switched off by another mod or the game" else "stars are possible again")
    end
    local ok, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player)
    if not ok or type(level) ~= "number" or level == stars_told then
        return
    end
    local before = stars_told
    stars_told = level
    if level < before then
        say(string.format("stars %d -> %d", before, level))
        return
    end
    local fighting = 0
    local okp, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if okp and type(x) == "number" then
        for _, ped in near(x, y, z, 60) do
            if ped ~= player and yes("PED::_IS_PED_A_COP", "h->b", ped) and not down(ped) and yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player) then
                fighting += 1
            end
        end
    end
    say(string.format("stars %d -> %d: report by this mod %s, quiet attack %s, loud shot %s, on camera %s, witness talked round %s, officers fighting you %d%s",
        before, level, ago(report_at), ago(attack_at), ago(noise_at), ago(filmed_at), ago(talks.last), fighting, if search ~= nil then ", search under way" else ""))
end

-- Whoever sees you with a body on your shoulder is a witness, as with an attack.
function stow.watch(out: { string })
    local fresh = 0
    for _, ped in out do
        if table.find(witnesses, ped) == nil then
            fresh += 1
        end
        add_witness(ped)
    end
    if fresh > 0 and clock - stow.logged > 10 then
        stow.logged = clock
        say(string.format("seen with a body by %d, the game decides", fresh))
        tell("Somebody saw you with the body.", "Jemand hat dich mit der Leiche gesehen.", 3000)
    end
    if filmed then
        filmed_at = clock
        loud_at = clock -- it is on record: nothing is taken back for a while
        if not stow.filmed then
            stow.filmed = true
            say("a camera sees you with a body, the game decides")
        end
    end
end

local function look(player: string, now: boolean?)
    local out: { string } = {}
    talks.watched = false
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if ok and type(x) == "number" then
        local okp, partner = call("PLAYER::_GET_PARTNER_PED", "->h")
        local people = near(x, y, z, settings.sight)
        if blind then
            return -- whoever saw you a moment ago still does
        end
        for _, ped in people do
            if ped ~= player and not (okp and ped == partner) then
                check_alarm(ped, player)
                local first = hit_first[ped]
                local target = ped == aimed and stow.body == nil
                if first ~= nil then
                    target = clock - first < (if by_hand[ped] then MELEE_TIME else TARGET_TIME) or held(ped)
                end
                if not target and quiet_now(ped) then
                    talks.watched = talks.watched or sees(ped, player, x, y, z, true)
                elseif not target and sees(ped, player, x, y, z) then
                    table.insert(out, ped)
                    if first ~= nil and wanted_before == 0 then
                        if table.find(witnesses, ped) == nil then
                            tell_seen(ped)
                        end
                        add_witness(ped) -- your target lived to tell
                    end
                end
            end
        end
    end
    seers = out
    if #out > 0 and wanted_before == 0 and clock - attack_at < AFTER then
        seen_at = clock -- also somebody who only turned round after the attack: stars may come from them
        if clock - attack_at < WINDOW then
            for _, ped in out do
                add_witness(ped) -- caught you at it, even if they look away again
            end
        else
            late_at = clock
        end
    end
    filmed = on_camera(player, now)
    if stow.body ~= nil and wanted_before == 0 then
        stow.watch(out)
    end
    for ped, first in hit_first do
        if clock - first > WITNESS_TIME then
            hit_first[ped] = nil
            by_hand[ped] = nil
        end
    end
end

-- Who you are going for by hand or blade, if anyone, and whether the attack is under way.
local function melee(player: string): (string?, boolean)
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not ok or type(x) ~= "number" then
        return nil, false
    end
    local grabbing = yes("PED::GET_PED_IS_GRAPPLING", "h->b", player)
    local okt, foe = call("PED::GET_MELEE_TARGET_FOR_PED", "h->h", player)
    if grabbing and not (okt and valid(foe)) then
        for _, ped in near(x, y, z, REACH) do
            local okg, by = call("PED::_GET_PED_GRAPPLER", "h->h", ped)
            if okg and by == player then
                okt, foe = true, ped
                break
            end
        end
    end
    if not okt or not valid(foe) or foe == player then
        return nil, false
    end
    local okf, fx, fy, fz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", foe, true)
    if not okf or type(fx) ~= "number" or math.sqrt((fx - x) ^ 2 + (fy - y) ^ 2 + (fz - z) ^ 2) > REACH then
        return nil, false
    end
    return foe, grabbing
        or yes("PED::IS_PED_PERFORMING_MELEE_ACTION", "h,i32,i32->b", player, 1, 0)
        or yes("PED::IS_PED_BEING_STEALTH_KILLED", "h->b", foe)
end

-- A thrown knife "fires" too, but makes no more noise than a silenced weapon.
local function blade(player: string): boolean
    buffer.fill(weapon_buf, 0, 0)
    return yes("WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", player, weapon_buf, 0, false)
        and yes("WEAPON::IS_WEAPON_MELEE_WEAPON", "u32->b", buffer.readu32(weapon_buf, 0))
end

-- Not a car or a lamp.
local function person(entity: any): boolean
    return valid(entity) and yes("ENTITY::IS_ENTITY_A_PED", "h->b", entity)
end
local function sample_target(player: string, firing: boolean)
    buffer.fill(target_buf, 0, 0)
    local found: any = nil
    if yes("PLAYER::GET_ENTITY_PLAYER_IS_FREE_AIMING_AT", "i32,buf->b", 0, target_buf) then
        found = buffer.readstring(target_buf, 0, 16)
    elseif yes("PLAYER::GET_PLAYER_TARGET_ENTITY", "i32,buf->b", 0, target_buf) then
        found = buffer.readstring(target_buf, 0, 16) -- what the controller's aim assist locks on to
    end
    if not person(found) and firing and table.find(cameras, found) == nil then
        local ok, ped = call("PED::GET_CURRENT_TARGET_FOR_PED", "h->h", player)
        found = if ok then ped else nil
    end
    if not person(found) then
        if table.find(cameras, found) ~= nil then
            aimed = nil -- on to a camera: whoever you aimed at before is not the target now
        end
        found = nil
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

local function act(player: string, quiet: boolean)
    if not quiet then
        loud_at = clock
        noise_at = clock
        forget_shot()
        witnesses = {}
        alarm = {}
        attack_at = -1000.0
        cover(nil)
        detail("loud shot, the game decides")
        return
    end
    if aimed ~= nil and hit_first[aimed] == nil then
        hit_first[aimed] = clock
    end
    attack_at = clock
    talks.why, talks.whys = "", 0
    -- Whoever was talked round and sees this too has something new to tell.
    local okc, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if okc and type(x) == "number" then
        for ped, t in talks.done do
            if clock - t.at > 0.5 and ped ~= aimed and ped ~= victim and valid(ped) and sees(ped, player, x, y, z, true) then
                talks.done[ped] = nil
            end
        end
    end
    look(player, true)
    if wanted_before > 0 then
        return
    end
    if blind then
        forget_shot()
        cover(nil)
        loud_at = clock -- nobody knows who saw it: nothing is taken back for a while
        say("the game does not say who is around, it decides")
        return
    end
    if filmed and aimed == nil and victim == nil then
        -- At the camera itself, or at nobody: no attack for it to record. People who see it still count.
        forget_shot()
        cover(nil)
        for _, ped in seers do
            add_witness(ped)
        end
        detail("shot at nobody in front of a camera")
        return
    end
    if filmed then
        -- Nothing is taken back for a while: the recording is there, whoever else goes down.
        filmed_at = clock
        loud_at = clock
        forget_shot()
        cover(nil)
        for _, ped in seers do
            add_witness(ped)
        end
        tell_seen(victim or aimed)
        say("a camera saw the attack, the game decides")
        return
    end
    if #seers == 0 then
        quiet_at = clock
        quiet_open = true
        detail("quiet attack, nobody saw it")
    else
        forget_shot()
        for _, ped in seers do
            add_witness(ped)
        end
        tell_seen(victim or aimed)
        say(string.format("quiet attack, seen by %d, the game decides", #seers))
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
        if quiet_now(ped) then
            continue -- wherever they are by now
        end
        if not valid(ped) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
            witnesses = {} -- got away
            detail("a witness got away")
            return
        end
        if not down(ped) then
            return
        end
    end
    -- Whoever merely passes by while you pay has seen nothing. A threat is different: that they do see.
    local paid = talks.paid and clock - talks.last < WITNESS_TIME
    if (#seers == 0 or paid) and not alarmed() and clock - loud_at > LOUD then
        witnesses = {}
        if #seers == 0 then
            quiet_at = clock
            quiet_open = true
        end
        if late_at < attack_at then
            seen_at = -1000.0 -- nobody else came by and saw you
        end
        if clock - talks.last < WITNESS_TIME then
            discard(player, "no witness is left who would talk")
            tell("Nobody will talk.", "Niemand wird reden.", 3000)
        else
            discard(player, "every witness is down before a report")
        end
    end
end

-- Somebody who can be talked round: a witness, no officer, nobody a script has placed there, and not fighting you.
local function listens(ped: string, player: string): boolean
    return table.find(witnesses, ped) ~= nil and not quiet_now(ped) and valid(ped)
        and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) and not down(ped) and not held(ped)
        and yes("PED::IS_PED_HUMAN", "h->b", ped) and not yes("PED::_IS_PED_A_COP", "h->b", ped)
        and not yes("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped)
        and not yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player)
end
local function distance(ped: string, x: number, y: number, z: number): number
    local ok, px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    return if ok and type(px) == "number" then math.sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2) else math.huge
end
local function purse(): number
    local ok, v = call("VISE::_ADD_CASH", "u32,i64->i64", talks.WALLET, 0)
    return if ok and type(v) == "number" and v >= 0 then v else 0
end
-- paid, rest: what left the wallet and what is still in it. The game does not show either by itself.
local function talked_round(ped: string, player: string, how: string, paid: number?, rest: number?)
    if talks.waiting ~= nil and talks.waiting.ped == ped then
        talks.let_go(nil)
    end
    talks.done[ped] = { at = clock, flee = if how == "gun" then clock + talks.COWER else nil }
    talks.last, talks.paid = clock, how == "money"
    local left = 0
    for _, other in witnesses do
        if not quiet_now(other) and valid(other) and not down(other) then
            left += 1
        end
    end
    say(string.format("a witness keeps quiet (%s), %d left", how, left))
    if how == "gun" then
        call("TASK::TASK_COWER", "h,i32,h,i32->", ped, math.floor(talks.COWER * 1000), player, 0)
    elseif not riding(ped) then
        call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
        call("TASK::TASK_WANDER_STANDARD", "h,f32,i32->", ped, 10.0, 0)
    end
    if paid ~= nil and rest ~= nil then
        local more, mehr = "", ""
        if left == 1 then
            more, mehr = " One more saw you.", " Eine weitere Person hat dich gesehen."
        elseif left > 1 then
            more, mehr = string.format(" %d more saw you.", left), string.format(" %d weitere haben dich gesehen.", left)
        end
        tell(
            string.format("Paid $%d, $%d left. The witness keeps quiet.%s", paid, rest, more),
            string.format("%d $ bezahlt, noch %d $ übrig. Der Zeuge schweigt.%s", paid, rest, mehr),
            5000
        )
    elseif left == 1 then
        tell("They keep quiet. One more saw you.", "Diese Person schweigt. Eine weitere hat dich gesehen.", 3000)
    elseif left > 1 then
        tell(string.format("They keep quiet. %d more saw you.", left), string.format("Diese Person schweigt. %d weitere haben dich gesehen.", left), 3000)
    end
end
local function talk(player: string, armed: boolean)
    if not settings.talk or #witnesses == 0 or clock - loud_at <= LOUD or stow.body ~= nil then -- hands full
        stop_talking()
        return
    end
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if not ok or type(x) ~= "number" then
        stop_talking()
        return
    end
    -- A gun in the hand is no threat until it points at them: then it is one, otherwise you have come to talk.
    -- With the controller's aim assist the game may not call it free aiming, so its target counts as well.
    buffer.fill(target_buf, 0, 0)
    local aiming = armed
        and (
            yes("PLAYER::IS_PLAYER_FREE_AIMING", "i32->b", 0)
            or yes("PLAYER::GET_PLAYER_TARGET_ENTITY", "i32,buf->b", 0, target_buf) and person(buffer.readstring(target_buf, 0, 16))
        )
    if aiming then
        drop_offer()
        talks.because("you are aiming")
        if aimed ~= nil and listens(aimed, player) and distance(aimed, x, y, z) <= talks.GUN then
            local a = talks.aim
            if a == nil or a.ped ~= aimed then
                talks.aim = { ped = aimed, since = clock }
            elseif clock - a.since >= talks.AIM then
                talks.aim = nil
                talked_round(aimed, player, "gun")
            end
        else
            talks.aim = nil
        end
    else
        talks.aim = nil
        local o = talks.offer
        if o ~= nil then
            if not listens(o.ped, player) or distance(o.ped, x, y, z) > talks.PAY + 1.5 then
                drop_offer()
                talks.because("taken back, they no longer listen or are too far away")
            else
                local okp, hit = pcall(talks.prompts.pressed, o.id)
                if okp and hit == true then
                    drop_offer()
                    talks.again = clock + 1.0
                    local before = purse()
                    local okm, after = false, nil :: any
                    if before >= o.price then
                        okm, after = call("VISE::_ADD_CASH", "u32,i64->i64", talks.WALLET, -o.price)
                    end
                    -- Only money that really left the wallet buys anything.
                    if okm and type(after) == "number" and after >= 0 and after <= before - o.price then
                        say(string.format("the witness was paid $%d, the wallet had $%d and has $%d", before - after, before, after))
                        talked_round(o.ped, player, "money", before - after, after)
                    else
                        say(string.format("the wallet did not pay the witness, it had $%d and has $%d", before, purse()))
                        tell(string.format("You need $%d on you.", o.price), string.format("Du brauchst %d $ in bar.", o.price), 3000)
                    end
                elseif type(talks.prompts.exists) == "function" then
                    local oke, there = pcall(talks.prompts.exists, o.id)
                    if oke and not there then
                        talks.offer = nil -- the game took it away
                        talks.because("the game took the prompt away")
                        talks.again = clock + 1.0
                    end
                end
            end
        end
    end
    if clock < talks.told then
        return
    end
    talks.told = clock + 0.2
    local best: string?, dist = nil, math.huge
    for _, ped in witnesses do
        if listens(ped, player) then
            local d = distance(ped, x, y, z)
            if d < dist then
                best, dist = ped, d
            end
        end
    end
    local w = talks.waiting
    if w ~= nil and (clock > w.till or best == nil or not listens(w.ped, player) or distance(w.ped, x, y, z) > talks.STOP + 8.0) then
        talks.because(if clock > w.till then "they waited long enough" else "they no longer listen")
        talks.let_go(player)
    end
    if best == nil then
        talks.because("none of the witnesses listens: officer, fighting you, or placed by a script")
        return
    end
    if talks.hints < 3 and clock - talks.hinted > 60 and clock - attack_at > 0.5 then
        talks.hints += 1
        talks.hinted = clock
        tell("Somebody saw you. Aim at them up close, or walk up without aiming and offer money.", "Jemand hat dich gesehen. Ziel aus der Nähe auf die Person, oder geh ohne zu zielen hin und biete Geld.", 6000)
    end
    if aiming or talks.prompts == nil then
        return
    end
    if dist > talks.STOP then
        talks.because(string.format("the nearest witness is more than %.0f m away", talks.STOP))
        return
    end
    if talks.waiting == nil and (talks.stopped[best] or 0) < talks.TIMES and not riding(best) then
        talks.stopped[best] = (talks.stopped[best] or 0) + 1
        talks.waiting = { ped = best, till = clock + talks.WAIT }
        call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", best, true)
        call("TASK::CLEAR_PED_TASKS", "h,b->", best, true)
        call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", best, player, math.floor(talks.WAIT * 1000), 0.0, 0.0, 0.0)
        talks.because(string.format("a witness stops for you, %.1f m away", dist))
        tell("The witness stops for a moment. Walk up and offer money.", "Der Zeuge bleibt kurz stehen. Geh hin und biete Geld.", 4000)
    end
    if talks.offer == nil and dist > talks.PAY then
        talks.because(string.format("still too far away, it comes at %.1f m", talks.PAY))
    end
    if talks.offer == nil and dist <= talks.PAY and clock >= talks.again then
        local price = talks.PRICE
        local label = words(string.format("Bribe ($%d)", price), string.format("Bestechen (%d $)", price))
        local okp, prompt, refused = pcall(talks.prompts.on, best, label, 0, 0, 0.3)
        if okp and type(prompt) == "number" then
            talks.offer = { ped = best, id = prompt, price = price }
            talks.because(string.format("shown, %.1f m away", dist))
        else
            talks.again = clock + 2.0
            talks.because("the prompt could not be made: " .. tostring(if okp then refused else prompt))
        end
    end
end
-- Whoever had the gun on them runs once they dare to. Holding a gun on somebody may count as something by itself.
local function after_talk(player: string)
    for ped, t in talks.done do
        if not valid(ped) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
            if table.find(witnesses, ped) == nil then -- gone, but still one of those who keep quiet
                talks.done[ped] = nil
            end
        elseif clock - t.at > talks.KEEP then
            talks.done[ped] = nil
        elseif t.flee ~= nil and clock >= t.flee then
            t.flee = nil
            if not down(ped) and not held(ped) then
                call("TASK::TASK_FLEE_PED", "h,h,i32,u64->", ped, player, 0, "0x0000000000000000")
            end
            local ok, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player)
            if ok and level == 0 and #witnesses == 0 and #seers == 0 and not alarmed() and attack_at < t.at and clock - loud_at > LOUD and late_at < t.at then
                discard(player, "the threat is forgotten too")
            end
        end
    end
end

-- Bodies. An officer who comes across one calls it in after a few seconds; officers nearby then
-- search the place. They do not know you: only being caught there gives you away.
local function officer(ped: string, player: string): boolean
    return ped ~= player and yes("PED::_IS_PED_A_COP", "h->b", ped) and not down(ped) and not held(ped) and not yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player)
end
local function place(ped: string): (number?, number, number)
    if valid(ped) and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) then
        local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
        if ok and type(x) == "number" then
            return x, y, z
        end
    end
    return nil, 0, 0
end
local function apart(ax: number, ay: number, az: number, bx: number, by: number, bz: number): number
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end
local function collect_bodies()
    for ped in hit_first do
        if #bodies < 12 and not known_body[ped] and valid(ped) and down(ped) and yes("PED::IS_PED_HUMAN", "h->b", ped) then
            known_body[ped] = true
            table.insert(bodies, { ped = ped, at = clock })
        end
    end
end
-- Keeps track of the body on your shoulder and of where the others lie.
function stow.step(player: string)
    if clock < stow.next then
        return
    end
    stow.next = clock + 0.25
    local now: string? = nil
    if stow.last ~= nil and valid(stow.last) and stow.carried(stow.last, player) then
        now = stow.last
    end
    for _, b in bodies do
        if now == nil and valid(b.ped) and stow.carried(b.ped, player) then
            now = b.ped
        end
    end
    if now == nil and yes("ENTITY::_GET_IS_CARRYING_SOMETHING", "h->b", player) then
        local ok, ped = call("PED::_GET_FIRST_ENTITY_PED_IS_CARRYING", "h->h", player)
        if ok and valid(ped) and yes("ENTITY::IS_ENTITY_A_PED", "h->b", ped) then
            now = ped
        end
    end
    if now ~= nil and not (down(now) and yes("PED::IS_PED_HUMAN", "h->b", now)) then
        now = nil -- somebody alive, or an animal
    end
    local before = stow.body
    stow.body = now
    if now ~= nil then
        if now ~= before then
            stow.filmed = false
            stow.logged = -1000.0
            say("you carry a body")
            if stow.hints < 2 then
                stow.hints += 1
                tell("Put it in a boot and shut it, or throw it in the water: nobody finds it there.", "In den Kofferraum und Klappe zu, oder ins Wasser: Dort findet sie niemand.", 6000)
            end
        end
        stow.last = now
        stow.moved[now] = true
        stow.put_at = clock
        stow.note = nil
        stow.check(now)
        -- Also one you did not kill, or one that lay there too long to matter: now it matters where it goes.
        local listed = false
        for _, b in bodies do
            if b.ped == now then
                b.at = clock
                listed = true
            end
        end
        if not listed and #bodies < 12 then
            local ok, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player)
            if ok and level == 0 then
                known_body[now] = true
                table.insert(bodies, { ped = now, at = clock })
            end
        end
        return
    end
    if before ~= nil then
        stow.note = clock + 1.5
    end
    local last = stow.last
    if last ~= nil then
        stow.check(last)
        if stow.note ~= nil and clock >= stow.note then
            stow.note = nil
            local car = if valid(last) then stow.car(last) else nil
            say(string.format("the body is put down: %s%s%s",
                if not valid(last) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", last) then "gone" elseif car ~= nil then string.format("in a car, boot open %.2f", stow.lid(car)) else "on the ground",
                if valid(last) and yes("ENTITY::IS_ENTITY_IN_WATER", "h->b", last) then ", in water" else "",
                if valid(last) and yes("ENTITY::IS_ENTITY_ATTACHED", "h->b", last) then ", attached" else ""))
        end
    end
    if #bodies > 0 then
        stow.turn = stow.turn % #bodies + 1
        local ped = bodies[stow.turn].ped
        if ped ~= last then
            stow.check(ped)
        end
    end
end
local function end_search(player: string?)
    local s = search
    search = nil
    if s == nil or player == nil then
        return -- with stars the game gives the orders
    end
    for ped in s.cops do
        if valid(ped) and yes("ENTITY::DOES_ENTITY_EXIST", "h->b", ped) and officer(ped, player) then
            call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
            call("TASK::TASK_WANDER_STANDARD", "h,f32,i32->", ped, 10.0, 0)
        end
    end
    say("the search is over")
end
local function drop_scene(player: string?)
    end_search(player)
    bodies = {}
    known_body = {}
    finder = nil
    if player ~= nil then -- with stars the rule for missing officers has its own look first
        missing = {}
        counted = {}
        missing_before = -1
    end
end
-- He knows it was you: the report goes out now.
local function give_away(ped: string)
    report_tries = 0
    alarm[ped] = clock - REPORT - 0.1
    tell_seen(ped)
end
-- Caught at the scene: in an officer's sight with a gun out, or right next to the body.
local function caught(ped: string, player: string, x: number, y: number, z: number, sx: number, sy: number, sz: number): boolean
    local dist = apart(x, y, z, sx, sy, sz)
    if not allowed or dist > SCENE or not (dist < 6 or yes("WEAPON::IS_PED_ARMED", "h,i32->b", player, 4)) then
        return false
    end
    local ox, oy, oz = place(ped)
    return ox ~= nil and apart(ox, oy, oz, x, y, z) < 30 and officer(ped, player) and sees(ped, player, x, y, z)
end
local function step_search(s: Search, player: string, x: number, y: number, z: number)
    if clock > s.till or apart(x, y, z, s.x, s.y, s.z) > 300 then
        end_search(player)
        return
    end
    local spotted: string? = nil
    for ped, c in s.cops do
        local ox, oy, oz = place(ped)
        if ox == nil or not officer(ped, player) then
            s.cops[ped] = nil
            s.count -= 1
            continue
        end
        if c.walking and (apart(ox, oy, oz, s.x, s.y, s.z) < 8 or clock - c.at > 25) then
            c.walking = false
            call("TASK::TASK_WANDER_IN_AREA", "h,v3,f32,f32,f32,b->", ped, s.x, s.y, s.z, 25.0, 2.0, 6.0, false)
        end
        if spotted == nil and caught(ped, player, x, y, z, s.x, s.y, s.z) then
            spotted = ped
            scene_seen_at = clock
        end
    end
    if spotted == nil then
        s.seen = nil
    elseif s.seen == nil then
        s.seen = clock
    elseif clock - s.seen > 1.4 and next(alarm) == nil then
        say("caught at the scene")
        give_away(spotted)
        return
    end
    if clock >= s.look and s.count < 6 then
        s.look = clock + 5.0
        for _, ped in near(s.x, s.y, s.z, 120) do
            if s.count >= 6 then
                break
            end
            if s.cops[ped] == nil and officer(ped, player) and not yes("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped) and not yes("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) then
                s.cops[ped] = { walking = true, at = clock }
                s.count += 1
                local ox, oy, oz = place(s.body)
                if ox ~= nil and stow.hidden[s.body] == nil and s.body ~= stow.body and apart(ox, oy, oz, s.x, s.y, s.z) < 10 then
                    call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", ped, s.body, 25000, 4.0, 2.0)
                else -- taken away by now: they search where it was and do not know where it went
                    s.cops[ped].walking = false
                    call("TASK::TASK_WANDER_IN_AREA", "h,v3,f32,f32,f32,b->", ped, s.x, s.y, s.z, 25.0, 2.0, 6.0, false)
                end
            end
        end
    end
end
local function step_finder(f: Finder, player: string, x: number, y: number, z: number)
    local bx, by, bz = place(f.body)
    if bx == nil or place(f.ped) == nil then
        finder = nil
        return
    end
    if down(f.ped) then
        finder = nil
        say("the officer who found the body is down before the report")
        return
    end
    if alarm[f.ped] ~= nil then
        finder = nil -- he fights you and reports that
        return
    end
    if held(f.ped) then
        f.since = clock
        return
    end
    if not f.known and caught(f.ped, player, x, y, z, bx, by, bz) then
        f.known = true
        add_witness(f.ped)
        say("he saw you with the body")
    end
    if clock - f.since <= REPORT then
        return
    end
    finder = nil
    for i = #bodies, 1, -1 do
        local ox, oy, oz = place(bodies[i].ped)
        if ox == nil or stow.hidden[bodies[i].ped] == nil and bodies[i].ped ~= stow.body and apart(ox, oy, oz, f.x, f.y, f.z) < 60 then
            table.remove(bodies, i)
        end
    end
    if f.known then
        say("the body is reported, and so are you")
        give_away(f.ped)
        return
    end
    say("the body is reported, officers search the area")
    search = { x = f.x, y = f.y, z = f.z, body = f.body, till = clock + SEARCH, look = 0.0, seen = nil, cops = {}, count = 0 }
end
-- Whether you ran somebody over lately or just rammed a car.
local function hit(name: string, seconds: number): boolean
    local ok, ms = call(name, "i32->i32", 0)
    return ok and type(ms) == "number" and ms >= 0 and ms < seconds * 1000
end
-- Whether anything but the body itself points to you.
local function suspected(player: string, x: number, y: number, z: number): boolean
    if next(alarm) ~= nil or #witnesses > 0 or clock - loud_at < LOUD or clock - filmed_at < 240 or clock - seen_at < 240 or clock - attack_at < WINDOW or clock - report_at < 10 or clock - given_at < 10 or clock - scene_seen_at < 10 then
        return true
    end
    if finder ~= nil and finder.known or rose_fighting or stow.body ~= nil or clock - stow.put_at < 10 then
        return true -- with a body on your shoulder the stars are for that
    end
    if hit("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", LOUD) or hit("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", 10) then
        return true
    end
    local armed = yes("WEAPON::IS_PED_ARMED", "h,i32->b", player, 4)
    for _, ped in near(x, y, z, settings.sight) do
        if ped ~= player and yes("PED::_IS_PED_A_COP", "h->b", ped) and sees(ped, player, x, y, z) then
            if armed then
                return true
            end
            if search ~= nil and apart(search.x, search.y, search.z, x, y, z) < 6 then
                return true
            end
            for _, body in bodies do
                local bx, by, bz = place(body.ped)
                if bx ~= nil and stow.hidden[body.ped] == nil and apart(bx, by, bz, x, y, z) < 6 then
                    return true
                end
            end
        end
    end
    return blind
end
-- Somebody who sees you at the place may report something else you do there.
local function watched_at(player: string, x: number, y: number, z: number): boolean
    local okp, partner = call("PLAYER::_GET_PARTNER_PED", "->h")
    for _, ped in near(x, y, z, settings.sight) do
        if ped ~= player and not (okp and ped == partner) and sees(ped, player, x, y, z) then
            return true
        end
    end
    return blind or on_camera(player)
end
-- Where the game sends its units, if it says so.
local function response(player: string): (number?, number, number)
    local ok, id = call("LAW::_GET_WANTED_INCIDENT_FOR_PED", "h,i32,b->i32", player, 0, false)
    if not ok or type(id) ~= "number" or id < 0 then
        return nil, 0, 0
    end
    local okp, x, y, z = call("LAW::_GET_WANTED_LAW_INCIDENT_POSITION", "i32,b->v3", id, false)
    if not okp or type(x) ~= "number" or x == 0 and y == 0 and z == 0 then
        return nil, 0, 0
    end
    return x, y, z
end
-- A body on its own is no proof: stars that come from it alone are taken back.
local function body_only(player: string): boolean
    if scene_cleared >= 10 then
        return false
    end
    local x, y, z = place(player)
    if x == nil then
        return false
    end
    -- Only once an officer has found it: a body nobody knows of brings no stars.
    if search == nil and finder == nil or suspected(player, x, y, z) then
        return false
    end
    -- Units sent somewhere else are about something else. Without a crime to go by the game names the place where
    -- you are, so there it takes somebody who sees you.
    local at: any = search or finder
    local rx, ry, rz = response(player)
    if rx ~= nil and apart(rx, ry, rz, at.x, at.y, at.z) > SCENE and (apart(rx, ry, rz, x, y, z) > 5 or watched_at(player, x, y, z)) then
        say(string.format("units sent %.0f m from the body: these stars are for something else", apart(rx, ry, rz, at.x, at.y, at.z)))
        return false
    end
    call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", player)
    call("LAW::_DISCARD_CRIMES_OF_PED", "h->", player)
    if clock - scene_clear_at > 30 then
        scene_cleared = 0
    end
    scene_cleared += 1
    scene_clear_at = clock
    if scene_cleared == 1 then
        say("stars for a body alone taken back")
    elseif scene_cleared == 10 then
        say("the stars for the body keep coming back, left alone")
    end
    return true
end

local function scene(player: string)
    collect_bodies()
    if #bodies == 0 and finder == nil and search == nil then
        scene_cleared = 0
        level_before = -1
        return
    end
    local okw, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player)
    local now = if okw and type(level) == "number" then level else 0
    if now > 0 and (level_before == 0 or level_before == -1 and wanted_before == 0) then
        rose_at = clock
        rose_fighting = false
        local x, y, z = place(player)
        if x ~= nil then
            for _, ped in near(x, y, z, 60) do
                if ped ~= player and yes("PED::_IS_PED_A_COP", "h->b", ped) and not down(ped) and yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player) then
                    rose_fighting = true
                    break
                end
            end
        end
    end
    level_before = now
    if now > 0 then
        -- Right after an attack the rules for attacks decide.
        if clock - rose_at < 0.3 or clock - attack_at < WINDOW then
            return
        end
        if clock - rose_at < 0.6 and body_only(player) then
            level_before = 0
            return
        end
        drop_scene(nil)
        for ped in hit_first do
            known_body[ped] = true -- the police know about these
        end
        return
    end
    if clock < next_scene then
        return
    end
    next_scene = clock + 0.5
    local x, y, z = place(player)
    if x == nil then
        return
    end
    if search ~= nil then
        step_search(search, player, x, y, z)
        return
    end
    if finder ~= nil then
        step_finder(finder, player, x, y, z)
        return
    end
    -- One body per turn, past those that are hidden.
    local body, bx, by, bz = nil :: any, nil :: number?, 0, 0
    for _ = 1, #bodies do
        body_turn = body_turn % #bodies + 1
        body = bodies[body_turn]
        bx, by, bz = place(body.ped)
        if bx ~= nil and stow.hidden[body.ped] ~= nil then
            body.at = clock -- once it is out again it can be found like a fresh one
            body = nil
        else
            break
        end
    end
    if body == nil then
        return
    end
    if bx == nil or clock - body.at > 300 then
        stow.hidden[body.ped] = nil
        table.remove(bodies, body_turn)
        return
    end
    for _, ped in near(bx, by, bz, FIND) do
        if ped ~= body.ped and alarm[ped] == nil and officer(ped, player) and sees(ped, body.ped, bx, by, bz) and not stow.leaves(ped, body.ped, bx, by, bz) then
            if settings.hide and stow.check(body.ped) then
                return -- just put away
            end
            finder = { ped = ped, body = body.ped, since = clock, known = table.find(witnesses, ped) ~= nil, x = bx, y = by, z = bz }
            say("an officer found a body")
            if not yes("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped) and not riding(ped) then
                call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", ped, body.ped, 8000, 2.0, 2.0)
            end
            return
        end
    end
end

-- An officer who no longer answers his radio is missed after a while, and units are sent to where he
-- was. That says nothing about who did it. The game keeps the place of its response: stars are taken
-- back only when it lies where he died, you are somewhere else and nobody saw you there.
local function collect_missing()
    for ped in hit_first do
        if #missing < 12 and not counted[ped] and valid(ped) and down(ped) then
            counted[ped] = true
            if yes("PED::_IS_PED_A_COP", "h->b", ped) then
                local x, y, z = place(ped)
                if x ~= nil then
                    table.insert(missing, { ped = ped, x = x, y = y, z = z, at = clock, watched = -1000.0, tries = 0 })
                end
            end
        end
    end
end
local function fought(player: string, x: number, y: number, z: number): boolean
    for _, ped in near(x, y, z, 60) do
        if ped ~= player and yes("PED::_IS_PED_A_COP", "h->b", ped) and not down(ped) and yes("PED::IS_PED_IN_COMBAT", "h,h->b", ped, player) then
            return true
        end
    end
    return blind
end
-- nil: the game has not named a place yet.
local function missed(player: string, level: number): boolean?
    local x, y, z = place(player)
    local rx, ry, rz = response(player)
    if x == nil then
        return false
    end
    if rx == nil then
        return nil
    end
    local best: Missing? = nil
    local dist = math.huge
    for _, m in missing do
        local d = apart(rx, ry, rz, m.x, m.y, m.z)
        if d < dist then
            best, dist = m, d
        end
    end
    if best == nil then
        return false
    end
    local away = apart(rx, ry, rz, x, y, z)
    say(string.format("%d star(s), units sent %.0f m from an officer who died %.0f s ago, you are %.0f m from there", level, dist, clock - best.at, away))
    if dist > CALL or away < CLEAR or away <= dist or best.tries >= 10 then
        return false
    end
    if seen_at >= best.at - AFTER or filmed_at >= best.at - AFTER or clock - best.watched < 60 or suspected(player, x, y, z) or fought(player, x, y, z) then
        say("something else may point to you, the game decides")
        return false
    end
    best.tries += 1
    call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", player)
    call("LAW::_DISCARD_CRIMES_OF_PED", "h->", player)
    say("they only miss the officer and do not know you: stars taken back")
    if settings.bodies then
        for i = #bodies, 1, -1 do
            local ox, oy, oz = place(bodies[i].ped)
            if ox == nil or stow.hidden[bodies[i].ped] == nil and bodies[i].ped ~= stow.body and apart(ox, oy, oz, best.x, best.y, best.z) < 60 then
                table.remove(bodies, i)
            end
        end
        search = { x = best.x, y = best.y, z = best.z, body = best.ped, till = clock + SEARCH, look = 0.0, seen = nil, cops = {}, count = 0 }
    end
    return true
end
local function miss(player: string)
    collect_missing()
    if #missing == 0 then
        missing_before = -1
        return
    end
    local ok, level = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", player)
    if not ok or type(level) ~= "number" then
        return
    end
    local before = missing_before
    missing_before = level
    if level > 0 then
        if before == 0 then
            missing_rose = clock
        end
        if finder ~= nil or search ~= nil or clock - attack_at < WINDOW then
            return -- the rules for attacks and for found bodies decide
        end
        local back: boolean? = false
        if clock - missing_rose < 0.5 then
            back = missed(player, level)
            if back == nil then
                return
            end
        elseif clock - missing_rose < 1.0 then
            say("an officer died unseen before these stars, the game names no place for them")
        end
        if back then
            missing_before = 0
        else
            missing = {} -- they know more than that
        end
        return
    end
    if clock < next_missing then
        return
    end
    next_missing = clock + 0.5
    local x, y, z = place(player)
    if x == nil then
        return
    end
    local here = false
    for i = #missing, 1, -1 do
        if clock - missing[i].at > MISSED then
            table.remove(missing, i)
        elseif apart(x, y, z, missing[i].x, missing[i].y, missing[i].z) < 25 then
            here = true
        end
    end
    if here and watched_at(player, x, y, z) then
        for _, m in missing do
            if apart(x, y, z, m.x, m.y, m.z) < 25 then
                m.watched = clock
            end
        end
    end
end

-- A bout in a Cage Nights ring is a sport: no blow in it is an attack, and nobody there is a witness. Cage
-- Nights says so again every two seconds; when that stops, the bout counts as over.
local bout = {
    time = 0.0, heard = nil :: number?, paused = false, SILENCE = 6.0,
    CALM = 6.0, -- blows this soon after a bout still belong to it
    REST = 60.0, -- and blows at whoever was in the ring with you for this long
    look = 0.0, ended = -1000.0,
    rivals = {} :: { [string]: boolean },
    swing = false, -- a blow that was under way before the mod carried on
}
-- The mod's own clock stands still meanwhile, so whatever was going on before is the same after it.
function bout.holds(step: number): boolean
    bout.time += step
    if bout.heard ~= nil and bout.time - bout.heard > bout.SILENCE then
        bout.heard = nil
    end
    local now = bout.heard ~= nil
    if now and bout.time >= bout.look and me ~= nil and valid(me) then
        bout.look = bout.time + 0.5
        local ok, foe = call("PED::GET_MELEE_TARGET_FOR_PED", "h->h", me)
        if ok and valid(foe) then
            bout.rivals[foe] = true
        end
    end
    if now ~= bout.paused then
        bout.paused = now
        say(if now then "paused: a bout in the ring" else "the bout is over")
        if now then
            collect_bodies()
            collect_missing()
            pause()
            bout.rivals = {}
        else
            bout.ended = clock
            if me ~= nil then
                local x, y, z = place(me)
                if x ~= nil then
                    for _, ped in near(x, y, z, 15) do
                        if down(ped) then
                            bout.rivals[ped] = true -- went down in the ring, whoever did it
                        end
                    end
                end
            end
            was_shooting = false
            level_before, missing_before = -1, -1 -- stars from the bout are not ours to judge
            rose_at, missing_rose = -1000.0, -1000.0
        end
    end
    return now
end

-- Whether a blow is none of an attack's: it belongs to the bout, or began before the mod carried on.
function bout.spent(foe: string, striking: boolean): boolean
    local since = clock - bout.ended
    if since < bout.CALM then
        bout.swing = striking
        return true
    end
    if not striking then
        bout.swing = false
    end
    return bout.swing or since < bout.REST and bout.rivals[foe] == true
end

local function tick(dt: number)
    local step = if dt == dt and dt > 0 then math.min(dt, 0.25) else 0.016
    local on = settings.enabled and vise.native.available()
    -- While a save loads no script of the game runs, and asking for a list then reaches into nothing.
    if on then
        local okt, thread = call("SCRIPT::GET_ID_OF_THIS_THREAD", "->i32")
        if not okt or type(thread) ~= "number" or thread == 0 then
            drop_sweep()
            return
        end
        if bout.holds(step) then
            return
        end
    end
    clock += step
    if not on then
        if was_on then
            was_on = false
            reset()
            drop_sweep()
            drop_scene(me)
            stow.drop()
            level_before = -1 -- stars you have when it comes back on were there before
            rose_at = -1000.0
        end
        return
    end
    was_on = true
    local ok, ped = call("PLAYER::PLAYER_PED_ID", "->h")
    if not ok or not valid(ped) then
        return
    end
    read_objects(OBJECTS_PER_FRAME)
    if ped ~= me then
        drop_scene(if me ~= nil then ped else nil)
        stow.drop()
        reset()
        me = ped
        next_state = 0.0
    end
    if clock >= next_state then
        next_state = clock + 0.5
        super = has_powers(ped)
        if super then
            loud_at = clock
            noise_at = clock
        end
        watch_stars(ped)
        local can, now = may_run(ped)
        if can and not free then
            bout.swing = true -- a blow from a mission or a scene
        end
        free = can
        if now ~= allowed then
            allowed = now
            detail(if now then "active" else "paused: mission, cutscene, vehicle, superpowers or down")
        end
        if not free then
            drop_scene(ped)
            stow.drop()
            reset()
        elseif not allowed then
            collect_bodies()
            collect_missing()
            if quiet_open and not super and clock - quiet_at < WINDOW and #seers == 0 and #witnesses == 0 and next(alarm) == nil and clock - loud_at > LOUD then
                discard(ped, "quiet attack without a witness, forgotten on getting in")
            end
            pause()
        end
    end
    if free and settings.bodies and settings.hide then
        stow.step(ped)
    end
    if free then
        miss(ped)
    end
    if free and settings.bodies then
        scene(ped)
    end
    after_talk(ped)
    if not allowed then
        was_shooting = false
        if free and (yes("PED::IS_PED_SHOOTING", "h->b", ped) or yes("PED::IS_PED_DOING_DRIVEBY", "h->b", ped)) then
            loud_at = clock -- out of a car nothing is quiet
            noise_at = clock
        end
        if next(alarm) ~= nil then
            local okv, stars = call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
            if okv and type(stars) == "number" and stars > 0 then
                alarm = {}
                witnesses = {}
                attack_at = -1000.0
            else
                check_report(ped, 0)
            end
        end
        return
    end

    local silenced = yes("WEAPON::_IS_PED_CURRENT_WEAPON_SILENCED", "h->b", ped)
    local firing = yes("PED::IS_PED_SHOOTING", "h->b", ped)
    local recent = clock - quiet_at < WINDOW
    local foe, striking = melee(ped)
    if foe ~= nil and not striking and foe ~= victim and not silenced and yes("WEAPON::IS_PED_ARMED", "h,i32->b", ped, 4) then
        foe = nil -- standing close with a loud gun is not a quiet attack
    end
    if foe == nil then
        bout.swing = false
    elseif bout.spent(foe, striking) then
        foe, striking = nil, false
    end
    if not silenced and not firing and not recent and not quiet_open and #witnesses == 0 and foe == nil and victim == nil and next(alarm) == nil and clock - attack_at > AFTER and stow.body == nil then
        cover(nil)
        stop_talking()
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
    if next(alarm) ~= nil then
        check_report(ped, wanted)
    end
    local acted = false
    if firing and not was_shooting then
        act(ped, silenced or blade(ped))
        acted = true
    end
    if foe ~= nil and foe ~= victim and not down(foe) then
        if aimed == nil or striking then
            aimed, aimed_until = foe, clock + 0.3
        end
        if striking then
            victim = foe
            by_hand[foe] = true
            if hit_first[foe] == nil then
                hit_first[foe] = clock -- letting go and starting over buys no more time
            end
            act(ped, true)
            acted = true
        end
    end
    if victim ~= nil then
        if striking and foe == victim then
            victim_until = clock + 5.0
        end
        if not valid(victim) or not yes("ENTITY::DOES_ENTITY_EXIST", "h->b", victim) or clock > victim_until then
            victim = nil
        elseif down(victim) then
            victim = nil
            act(ped, true)
            acted = true
        end
    end
    if acted then
        recent = clock - quiet_at < WINDOW
        next_scan = clock + SCAN
    elseif clock >= next_scan then
        next_scan = clock + SCAN
        look(ped)
    end
    was_shooting = firing

    -- Stars out of nowhere: none before the shot, a clean shot just now, still nobody in sight.
    if wanted > 0 and wanted_before == 0 and recent and #seers == 0 and #witnesses == 0 and next(alarm) == nil and clock - loud_at > LOUD and clock - given_at > 2.0 then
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
        alarm = {}
        attack_at = -1000.0
        cover(nil)
        stop_talking()
        return
    end

    talk(ped, silenced or yes("WEAPON::IS_PED_ARMED", "h,i32->b", ped, 4))
    check_witnesses(ped, wanted)
    if quiet_open and not recent then
        quiet_open = false
        if #seers == 0 and #witnesses == 0 and next(alarm) == nil and clock - loud_at > LOUD then
            discard(ped, "quiet attack without a witness, forgotten")
        end
    end
    local hide = (silenced or foe ~= nil or victim ~= nil or clock - quiet_at < WINDOW) and #seers == 0 and not talks.watched and not filmed and not alarmed() and not witness_up() and clock - loud_at > WINDOW
    cover(if hide then ped else nil)
end

vise.on_tick(tick)
vise.on_unload(function()
    drop_scene(me)
    stow.drop()
    stow.hints, stow.next, stow.put_at = 0, 0.0, -1000.0
    reset()
    drop_sweep()
    next_cameras = 0.0
    seen_at = -1000.0
    filmed_at = -1000.0
    talks.hints, talks.hinted, talks.last = 0, -1000.0, -1000.0
    bout.heard, bout.paused, bout.ended, bout.rivals, bout.swing = nil, false, -1000.0, {}, false
end)

local events = (vise :: any).events
if type(events) == "table" and type(events.on) == "function" then
    -- The Contractor says so right before it sets stars of its own: they stay.
    pcall(events.on, "contractor_heat", function()
        given_at = clock
        forget_shot()
    end)
    -- Repulsors and missiles are no silenced weapon: the witnesses are left alone while the suit is on.
    pcall(events.on, "ironman:state", function(p: any)
        if type(p) == "table" and type(p.on) == "boolean" then
            suit = p.on
            next_state = 0.0
        end
    end)
    pcall(events.on, "cage_nights:state", function(p: any)
        if type(p) == "table" and type(p.on) == "boolean" then
            bout.heard = if p.on then bout.time else nil
        end
    end)
    pcall(events.on, "no_witnesses:config", function(data: any)
        if type(data) ~= "table" then
            return
        end
        if type(data.enabled) == "boolean" then
            settings.enabled = data.enabled
        end
        if type(data.bodies) == "boolean" then
            if data.bodies ~= settings.bodies then
                if search ~= nil or finder ~= nil or #bodies > 0 then
                    drop_scene(me)
                end
                stow.drop()
                -- What was there before the switch stays as it is.
                level_before = -1
                rose_at = -1000.0
                for ped in hit_first do
                    known_body[ped] = true
                end
            end
            settings.bodies = data.bodies
        end
        if type(data.cameras) == "boolean" then
            settings.cameras = data.cameras
        end
        if type(data.talk) == "boolean" then
            settings.talk = data.talk
        end
        if type(data.hide) == "boolean" then
            if settings.hide and not data.hide then
                stow.drop()
            end
            settings.hide = data.hide
        end
        if type(data.log) == "boolean" then
            settings.log = data.log
        end
        if type(data.sight) == "number" and data.sight == data.sight then
            settings.sight = math.clamp(data.sight, 20, 100)
        end
    end)
    pcall(events.emit, "ironman:ask", {})
end
say("0.5.1 ready")
