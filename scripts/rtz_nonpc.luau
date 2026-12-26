-- RTZ NPC MOD 0.1.5 | Offline single-player VISE Luau mod.
-- Stops street NPCs and traffic from appearing, clears the ones already there, thins or thickens crowds, or changes how NPCs react.
-- Written for VISE 1.0.1 and game build 1.0.2.1.
-- Settings: scripts/lib/rtz_nonpc_config.luau
local VERSION = "0.1.5"
local cfg = require("rtz_nonpc_config")
if type(cfg) ~= "table" then
    error("RTZ NPC MOD: invalid configuration; install the matching config file")
end

local function log(text)
    vise.log("RTZ NPC MOD: " .. text)
end

-- Settings ------------------------------------------------------------------------

local function num(value, default, low, high)
    if type(value) ~= "number" or value ~= value then
        return default
    end
    return math.clamp(value, low, high)
end

-- VISE does not report unknown key names, so only accept ones that are known to work.
local toggleKey = if type(cfg.toggleKey) == "string" then string.upper(cfg.toggleKey) else ""
local fkey = tonumber(string.match(toggleKey, "^F([1-9]%d?)$"))
if not (fkey and fkey <= 24) and not string.match(toggleKey, "^[A-Z0-9]$") then
    log("toggleKey must be F1 to F24, a letter or a digit; using F1")
    toggleKey = "F1"
end

local toastSeconds = num(cfg.toastSeconds, 2.5, 0, 10)
local SETTLE_SECONDS = 5 -- in control this long after loading before the mod starts
local AFTER_MISSION_SECONDS = 10 -- missions may still be tidying up their NPCs

local quietPeople = num(cfg.quietPeople, 0.3, 0, 1)
local quietTraffic = num(cfg.quietTraffic, 0.3, 0, 1)
local busyPeople = num(cfg.busyPeople, 2, 1, 3)
local busyTraffic = num(cfg.busyTraffic, 2, 1, 3)

-- people/traffic/parked: 1 = normal. clear: also remove NPCs that are already there.
local MODES = {
    { id = "empty", name = "Empty world", people = 0, traffic = 0,
        parked = if cfg.emptyParkedCars == false then 1 else 0, clear = true },
    { id = "no_peds", name = "No pedestrians", people = 0, traffic = 1, parked = 1, clear = true },
    { id = "quiet", name = "Quiet streets", people = quietPeople, traffic = quietTraffic, parked = 1, clear = false },
    { id = "busy", name = "Busy streets", people = busyPeople, traffic = busyTraffic, parked = 1, clear = false },
}
-- Switches that work in every mode.
local BEHAVIOURS = {
    { id = "noVehicles", name = "Remove all NPC vehicles",
        about = "Traffic and parked cars. Keeps mission cars, cars indoors and cars you have used." },
    { id = "leftovers", name = "Remove leftovers",
        about = "Removes the few NPCs and cars that still get through while you play." },
    { id = "ignorePlayer", name = "NPCs ignore you" },
    { id = "noPolice", name = "No police" },
    { id = "panic", name = "NPCs panic" },
}

local function modeIndex(id)
    for i, mode in ipairs(MODES) do
        if mode.id == id then
            return i
        end
    end
    return nil
end

local function stored(key)
    if cfg.rememberChoice == false then
        return nil
    end
    local ok, value = pcall(vise.storage.get, key)
    return if ok then value else nil
end

local function store(key, value)
    if cfg.rememberChoice ~= false then
        pcall(vise.storage.set, key, value)
    end
end

local function storedFlag(key, default)
    local value = stored(key)
    return if type(value) == "boolean" then value else default == true
end

local enabled = storedFlag("enabled", cfg.startEnabled)
local current = modeIndex(stored("mode")) or modeIndex(cfg.startMode) or 1
local behave = {}
for _, b in ipairs(BEHAVIOURS) do
    behave[b.id] = storedFlag(b.id, cfg[b.id])
end

-- Game calls ----------------------------------------------------------------------

local warned = {}
local function call(name, sig, ...)
    local result = table.pack(pcall(vise.native.call, name, sig, ...))
    if not result[1] then
        if not warned[name] then
            warned[name] = true
            log(name .. " failed: " .. tostring(result[2]))
        end
        return false, nil
    end
    return true, result[2]
end

-- nil means the call failed, so callers can tell "no" from "unknown".
local function get(name, sig, ...)
    local ok, value = call(name, sig, ...)
    return if ok then value else nil
end

local function valid(handle)
    return type(handle) == "string" and vise.native.handle_valid(handle)
end

-- On-screen message ---------------------------------------------------------------

local clock = 0
local toast, toastUntil = "", 0
local function say(text)
    toast, toastUntil = text, clock + toastSeconds
    log(text)
end

-- Values the game keeps until they are put back -------------------------------------

local held = {
    cap = nil, maxPeds = nil, -- density limits that are not at their normal 1.0
    trains = false, boats = false, farCars = false, roads = nil, parking = false, types = false, budget = false,
    scales = nil, -- what the density scales were before
    ignorePed = nil, policePed = nil, -- ped that carries the ignore flag
    cops = false, maxWanted = nil,
}

local function setCap(value)
    if (held.cap or 1) ~= value and call("VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", value) then
        held.cap = if value == 1 then nil else value
        if value > 1 then -- the cap covers parked cars too; keep those normal
            call("VEHICLE::_SET_PARKED_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", 1)
        end
    end
end

local function setMaxPeds(value)
    if (held.maxPeds or 1) ~= value
        and call("POPULATION::_SET_MAX_AMBIENT_PED_DENSITY_MULTIPLIER", "f32->", value) then
        held.maxPeds = if value == 1 then nil else value
    end
end

local function setSwitch(slot, native, off)
    if held[slot] ~= off and call(native, "b->", not off) then
        held[slot] = off
    end
end

local function setTrains(off)
    setSwitch("trains", "VEHICLE::SET_RANDOM_TRAINS", off)
    setSwitch("boats", "VEHICLE::SET_RANDOM_BOATS", off)
end

-- Far-away traffic that the game draws beyond the cars it has loaded.
local function setFarCars(off)
    if held.farCars == off then
        return
    end
    local ok = if off then call("STREAMING::SET_FAR_DRAW_VEHICLES", "b->", false)
        else call("STREAMING::_CLEAR_FAR_DRAW_VEHICLES", "->")
    if ok then
        held.farCars = off
    end
end

-- Stops cars, and people with them, from being created on any road on the map.
local function setRoads(wanted)
    if cfg.blockRoads == false then
        wanted = nil
    end
    if held.roads == wanted then
        return
    end
    if held.roads and call("POPULATION::ENABLE_AMBIENT_ROAD_POPULATION", "->") then
        held.roads = nil
    end
    if wanted and not held.roads
        and call("POPULATION::DISABLE_AMBIENT_ROAD_POPULATION", "b,b->", true, wanted == "all") then
        held.roads = wanted
    end
end

-- The places where parked cars are created, on the whole map.
local function setParking(off)
    if held.parking ~= off and call("VEHICLE::SET_ALL_VEHICLE_GENERATORS_ACTIVE_IN_AREA", "v3,v3,b->",
        -16000, -16000, -1000, 16000, 16000, 3000, not off) then
        held.parking = off
    end
end

-- The game's own switches for each kind of street population. They are documented as on or
-- off for types 0 to 3; what each type covers is not.
local function setTypes(off)
    if held.types == off then
        return
    end
    -- Bits 1, 2 and 4 are the smaller kinds within those types.
    call("POPULATION::_SET_AMBIENT_POPULATION_SUBTYPES_ENABLED", "b,i32->", not off, 7)
    local all = true
    for kind = 0, 3 do
        all = call("POPULATION::_ENABLE_AMBIENT_POPULATION_TYPE", "b,i32->", not off, kind) and all
    end
    if off or all then
        held.types = off
    end
end

-- Two more limits that the game keeps: how much traffic it may load, and six density scales
-- for street population. What each scale covers is not documented, so they are all used
-- together, and only when nobody at all is wanted.
local function setBudget(off)
    if held.budget ~= off and call("VEHICLE::SET_VEHICLE_POPULATION_BUDGET", "i32->", if off then 0 else 2) then
        held.budget = off
    end
end

-- Reading the game's own numbers. Each value is checked, and nil means it cannot be read.
local imageBase = nil
local function readGame(offset, size)
    imageBase = imageBase or tonumber(get("VISE::_GAME_IMAGE_BASE", "->u64") or "")
    if not imageBase or imageBase < 0x10000 then
        imageBase = nil
        return nil
    end
    local ok, bytes = pcall(vise.memory.read, imageBase + offset, size)
    return if ok then bytes else nil
end

local SCALES = 0x09274020
local SCALE = { -- each scale and its place in the game's list
    { "POPULATION::_SET_DENSITY_SCALE_1", 5 }, { "POPULATION::_SET_DENSITY_SCALE_2", 6 },
    { "POPULATION::_SET_DENSITY_SCALE_3", 4 }, { "POPULATION::_SET_DENSITY_SCALE_4", 3 },
    { "POPULATION::_SET_DENSITY_SCALE_5", 0 }, { "POPULATION::_SET_DENSITY_SCALE_6", 2 },
}
local function setScales(off)
    if (held.scales ~= nil) == off then
        return
    end
    local before = held.scales
    if off then
        before = {}
        local bytes = readGame(SCALES, 28)
        for i, scale in SCALE do
            local value = if bytes then buffer.readf32(bytes, scale[2] * 4) else 1
            before[i] = if value > 0 and value <= 1 then value else 1
        end
    end
    for i, value in before do
        call(SCALE[i][1], "f32->", if off then 0 else value)
    end
    held.scales = if off then before else nil
end

-- Road blocking belongs to the game script it was set from, and the game can change the
-- others, so everything that is held is set again now and then.
local HOLD_SECONDS = 5
local function holdAgain()
    if held.cap then
        call("VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", held.cap)
        if held.cap > 1 then
            call("VEHICLE::_SET_PARKED_VEHICLE_DENSITY_MULTIPLIER_CAP", "f32->", 1)
        end
    end
    if held.maxPeds then
        call("POPULATION::_SET_MAX_AMBIENT_PED_DENSITY_MULTIPLIER", "f32->", held.maxPeds)
    end
    if held.budget then
        call("VEHICLE::SET_VEHICLE_POPULATION_BUDGET", "i32->", 0)
    end
    if held.scales then
        for _, scale in SCALE do
            call(scale[1], "f32->", 0)
        end
    end
    if held.types then
        for kind = 0, 3 do
            call("POPULATION::_ENABLE_AMBIENT_POPULATION_TYPE", "b,i32->", false, kind)
        end
    end
    if held.roads then
        call("POPULATION::DISABLE_AMBIENT_ROAD_POPULATION", "b,b->", true, held.roads == "all")
    end
end

-- Clears an ignore flag on the current player, and on the character it was set on if that
-- one is still the partner. Handles of peds that are gone must not be used.
local function clearIgnore(slot, native, player)
    local ped = held[slot]
    if not ped or not valid(player) then
        return -- nothing to clear, or no player yet: try again on a later tick
    end
    local done = call(native, "h,b->", player, false)
    if ped ~= player and ped == get("PLAYER::_GET_PARTNER_PED", "->h") then
        done = call(native, "h,b->", ped, false) and done
    end
    if done then
        held[slot] = nil
    end
end

local function setIgnore(slot, native, on, player)
    if held[slot] and (not on or held[slot] ~= player) then
        clearIgnore(slot, native, player)
    end
    if on and call(native, "h,b->", player, true) then
        held[slot] = player
    end
end

local function policeOff(player)
    if held.maxWanted == nil then
        held.maxWanted = get("PLAYER::GET_MAX_WANTED_LEVEL", "->i32")
    end
    if held.maxWanted ~= nil then -- only change it when it can be put back
        call("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", 0)
    end
    call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", player)
    setSwitch("cops", "PED::SET_CREATE_RANDOM_COPS", true)
end

local function policeOn()
    if held.maxWanted ~= nil then
        local now = get("PLAYER::GET_MAX_WANTED_LEVEL", "->i32")
        -- Anything but 0 means the game has set its own limit since; leave that alone.
        if now ~= nil and (now ~= 0 or call("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", held.maxWanted)) then
            held.maxWanted = nil
        end
    end
    setSwitch("cops", "PED::SET_CREATE_RANDOM_COPS", false)
end

local EVERYONE = "PLAYER::SET_EVERYONE_IGNORE_PLAYER"
local POLICE = "PLAYER::SET_POLICE_IGNORE_PLAYER"

local function holding()
    return held.cap or held.maxPeds or held.trains or held.boats or held.farCars or held.roads or held.parking or held.types or held.budget or held.scales or held.cops or held.maxWanted
        or held.ignorePed or held.policePed
end

local function restore(player)
    setCap(1)
    setMaxPeds(1)
    setTrains(false)
    setFarCars(false)
    setRoads(nil)
    setParking(false)
    setTypes(false)
    setBudget(false)
    setScales(false)
    policeOn()
    clearIgnore("ignorePed", EVERYONE, player)
    clearIgnore("policePed", POLICE, player)
end

-- Crowd and traffic amounts (the game forgets these every frame) ----------------------

-- ready: the player exists. Before that only plain numbers are set, nothing that acts on the world.
local function applyDensity(mode, ready)
    local people, traffic, parked = mode.people, mode.traffic, mode.parked
    if behave.noVehicles then
        traffic, parked = 0, 0
    end
    setCap(if traffic == 0 and parked > 0 then 1 else (if traffic == 0 then 0 else math.max(1, traffic)))
    setMaxPeds(if people == 0 then 0 else 1)
    setBudget(traffic == 0 and parked == 0)
    setTypes(people == 0 and traffic == 0 and cfg.blockTypes ~= false)
    setScales(people == 0 and traffic == 0 and parked == 0 and cfg.blockTypes ~= false)
    if ready then
        setTrains(mode.id == "empty" or behave.noVehicles)
        setFarCars(traffic == 0)
        setParking(parked == 0)
        setRoads(if traffic > 0 then nil elseif people == 0 then "all" else "cars")
    end
    if people ~= 1 then
        call("PED::SET_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", people)
        if people < 1 then -- these two can only reduce
            call("PED::SET_SCENARIO_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", people)
            call("PED::_SET_WANDERING_PED_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", people)
        end
    end
    if traffic ~= 1 then
        if parked == traffic then -- one call sets both
            call("VEHICLE::SET_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", traffic)
        else
            call("VEHICLE::SET_RANDOM_VEHICLE_DENSITY_MULTIPLIER_THIS_FRAME", "f32->", traffic)
        end
        call("VEHICLE::_SET_VEHICLE_DENSITY_MULTIPLIER_ON_ROADS_THIS_FRAME", "f32->", traffic)
    end
end

-- Removing NPCs that are already there ------------------------------------------------

local STORY = 7 -- population type of story characters; VISE's own tools spare only these

local function indoors(ped)
    local id = get("INTERIOR::GET_INTERIOR_FROM_ENTITY", "h->i32", ped)
    return if id == nil then nil else get("INTERIOR::IS_VALID_INTERIOR", "i32->b", id)
end

-- Returns why an NPC must stay, or nil when it is safe to remove. A failed call keeps it.
local function keepReason(ped, who, inCar)
    if not valid(ped) then
        return "invalid"
    elseif ped == who.player or ped == who.partner then
        return "you or partner"
    end
    local kind = get("ENTITY::GET_ENTITY_POPULATION_TYPE", "h->u32", ped)
    if kind == nil or kind == STORY then
        return "story"
    elseif get("PED::IS_PED_A_PLAYER", "h->b", ped) ~= false then
        return "player"
    elseif get("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped) ~= false then
        return "script-owned type " .. kind
    elseif not inCar and (get("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, false, false, false) ~= false
        or get("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", ped, true, false, false) ~= false) then
        return "in vehicle"
    elseif valid(who.group) and get("PED::IS_PED_GROUP_MEMBER", "h,h,b->b", ped, who.group, false) ~= false then
        return "your group"
    end
    if cfg.clearScenarioPeds ~= true and not inCar then
        -- What the last argument means is not documented, so both answers must be "no".
        local busy = get("PED::IS_PED_USING_ANY_SCENARIO", "h,b->b", ped, false) ~= false
            or get("PED::IS_PED_USING_ANY_SCENARIO", "h,b->b", ped, true) ~= false
        if busy and (cfg.clearScenarioPeds == false or indoors(ped) ~= false) then
            return "scenario"
        end
    end
    return nil
end

-- The game only lets a script delete things that the script has claimed. It clears the
-- handle it was given when the delete worked.
local function delete(handle, native)
    if not call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", handle, true, true) then
        return false
    end
    local ref = buffer.create(16)
    buffer.writestring(ref, 0, handle, 16)
    return call(native, "buf->", ref) and not valid(buffer.readstring(ref, 0, 16))
end

-- Cars the player has been in. These handles are only compared, never given to the game.
local used, usedCount = {}, 0
local function rememberCar(car)
    if valid(car) and not used[car] then
        if usedCount >= 200 then
            used, usedCount = {}, 0
        end
        used[car] = true
        usedCount += 1
    end
end

-- Returns the people in a car that can go, or nil when the car must stay.
-- The second result says why it must stay.
local function removableCar(car, who, withParked)
    if not valid(car) or used[car] then
        return nil, "your car"
    end
    local kind = get("ENTITY::GET_ENTITY_POPULATION_TYPE", "h->u32", car)
    local seats = get("VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS", "h->i32", car)
    if kind == nil or kind == STORY or seats == nil or seats > 100 then -- buses have many seats
        return nil, "story car"
    elseif get("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", car) ~= false then
        return nil, "script-owned car type " .. kind
    end
    -- Something without seats is a trailer, which would be left behind by its truck.
    if not withParked and seats > 0
        and not valid(get("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", car, -1)) then
        return nil, "parked car"
    end
    local people = {}
    for seat = -1, seats - 1 do
        local ped = get("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", car, seat)
        if ped == nil then
            return nil, "unreadable car"
        elseif valid(ped) and not table.find(people, ped) then
            local reason = keepReason(ped, who, true)
            if reason then
                return nil, "car with " .. reason
            end
            people[#people + 1] = ped
        end
    end
    if #people == 0 and indoors(car) ~= false then
        return nil, "car indoors" -- probably in a garage
    end
    return people
end

-- Removing works in three ways, because VISE's list of everything that is loaded takes
-- 30 to 90 ms to make:
--  1. That full list is only used for the clean-up after loading or a mission, a few times.
--  2. While you play, the game is asked to clear its own street traffic, on the whole map.
--  3. Whatever is close to you is taken from the game's short list of nearby NPCs and cars.
local PEDS, CARS = 0, 1
local FIRST_LOOK = 2 -- seconds between the game's own clear and the full list
local MOST_ROUNDS = 5
local MOST_REMOVED = 60 -- in one frame
local SWEEP_SECONDS = 3
local NEAR_SECONDS = 0.5
local NEAR_SHARE = 0.01 -- most of the time that looking around you may use
local REPORT_SECONDS = 60

local timer = nil
pcall(function()
    if type(vise.time.clock()) == "number" then
        timer = vise.time.clock
    end
end)

local stats = nil
local function newStats()
    stats = { time = 0, peds = 0, cars = 0, failed = 0, kept = {}, cost = {}, frames = 0, slowest = 0 }
end
newStats()

-- Runs one part of the work and remembers what it cost.
local function timed(part, fn, ...)
    local began = if timer then timer() else 0
    local result = fn(...)
    local cost = if timer then timer() - began else 0
    local c = stats.cost[part] or { count = 0, total = 0, longest = 0 }
    stats.cost[part] = c
    c.count += 1
    c.total += cost
    c.longest = math.max(c.longest, cost)
    return result, cost
end

local function tally(counts)
    local parts = {}
    for name, amount in pairs(counts) do
        parts[#parts + 1] = name .. " x" .. amount
    end
    table.sort(parts)
    return table.concat(parts, ", ")
end

-- How many NPCs or cars the game has loaded, from its own counter.
local POOL_AT = { [PEDS] = 0x0ABB6918, [CARS] = 0x0ABBE8C8 }
local function loaded(pool)
    local pointer = readGame(POOL_AT[pool], 8)
    local at = if pointer then buffer.readu32(pointer, 0) + buffer.readu32(pointer, 4) * 4294967296 else 0
    if at < 0x10000 or at > 0x7FFFFFFEFFFF then
        return nil
    end
    local ok, header = pcall(vise.memory.read, at, 0x38)
    if not ok or not header then
        return nil
    end
    local capacity, count = buffer.readu32(header, 0x0C), buffer.readu32(header, 0x10)
    return if capacity > 0 and capacity <= 16384 and count <= capacity then count else nil
end

local function report(title)
    local costs = {}
    for part, c in pairs(stats.cost) do
        costs[#costs + 1] = string.format("%s %.2f/%.2f x%d", part, c.total * 1000 / c.count, c.longest * 1000, c.count)
    end
    table.sort(costs)
    log(string.format("%s: %s NPCs, %s vehicles loaded; removed %d NPCs, %d cars, %d failed; %.0f frames a second, slowest frame %.0f ms",
        title, tostring(loaded(PEDS) or "?"), tostring(loaded(CARS) or "?"), stats.peds, stats.cars, stats.failed,
        stats.frames / math.max(stats.time, 0.001), stats.slowest * 1000))
    log(title .. ": kept " .. tally(stats.kept) .. " | ms average/longest: " .. table.concat(costs, "; "))
    newStats()
end

-- Everything the checks need to know about the player.
local function readPlayer()
    local player = get("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return nil
    end
    local who = {
        player = player,
        partner = get("PLAYER::_GET_PARTNER_PED", "->h"),
        group = get("PED::GET_PED_GROUP_INDEX", "h->h", player),
        car = get("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", player, false),
        lastCar = get("PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h"),
    }
    if who.partner == nil or who.group == nil or who.car == nil or who.lastCar == nil then
        return nil -- cannot tell who or what belongs to the player, so remove nothing
    end
    rememberCar(who.car)
    rememberCar(who.lastCar)
    return who
end

-- Removes what can go from a list of handles. The list must be from this same tick: the game
-- can crash when a handle is used after its NPC or car is gone. Everything is chosen first
-- and deleted afterwards. Returns how many could be removed.
local function removeFrom(pool, handles, withParked)
    local who = readPlayer()
    if not who then
        return 0
    end
    local people, cars, seen = {}, {}, {}
    for _, handle in handles do
        if valid(handle) and not seen[handle] and #people + #cars < MOST_REMOVED then
            seen[handle] = true
            local reason = nil
            if pool == PEDS then
                reason = keepReason(handle, who, false)
                if not reason then
                    people[#people + 1] = handle
                end
            else
                local inside
                inside, reason = removableCar(handle, who, withParked)
                if inside then
                    cars[#cars + 1] = { car = handle, people = inside }
                end
            end
            if reason then
                stats.kept[reason] = (stats.kept[reason] or 0) + 1
            end
        end
    end

    local gone = {}
    local function deletePed(ped)
        if gone[ped] == nil then
            gone[ped] = delete(ped, "PED::DELETE_PED")
            if gone[ped] then
                stats.peds += 1
            else
                stats.failed += 1
            end
        end
        return gone[ped]
    end
    for _, ped in ipairs(people) do
        deletePed(ped)
    end
    for _, entry in ipairs(cars) do
        local empty = true
        for _, ped in ipairs(entry.people) do
            empty = deletePed(ped) and empty
        end
        -- Deleting a car with someone still in it can crash the game.
        if empty and delete(entry.car, "VEHICLE::DELETE_VEHICLE") then
            stats.cars += 1
        end
    end
    return #people + #cars
end

local function removeAll(pool, withParked)
    local handles = {}
    for i = 0, (get("VISE::_POOL_SNAPSHOT", "i32->i32", pool) or 0) - 1 do
        handles[#handles + 1] = get("VISE::_POOL_SNAPSHOT_AT", "i32,i32->h", pool, i)
    end
    return removeFrom(pool, handles, withParked)
end

-- The game fills in the address of a short list: how many at +0x10, 16-byte handles from +0x28.
-- It holds up to 32 NPCs or cars within about 60 m, and only lasts for this tick.
local function removeNear(pool, withParked)
    local player = get("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return 0
    end
    local out = buffer.create(64)
    local ok = if pool == PEDS then call("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", player, out, -1)
        else call("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", player, out)
    local at = buffer.readu32(out, 0) + buffer.readu32(out, 4) * 4294967296
    if not ok or at < 0x10000 or at > 0x7FFFFFFEFFFF then
        return 0
    end
    local gotHead, head = pcall(vise.memory.read, at, 0x28)
    local count = if gotHead and head then buffer.readu32(head, 0x10) else 0
    if count < 1 or count > 64 then
        return 0
    end
    local gotList, list = pcall(vise.memory.read, at + 0x28, count * 16)
    if not gotList or not list then
        return 0
    end
    local handles = {}
    for i = 0, count - 1 do
        handles[#handles + 1] = buffer.readstring(list, i * 16, 16)
    end
    return removeFrom(pool, handles, withParked)
end

-- Asks the game to clear its own street traffic, wherever it is. It is not documented whether
-- that spares a car you left somewhere, so it only happens while you are in your car or have none.
local function sweep()
    local player = get("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return false
    end
    local car = get("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", player, false)
    local last = get("PLAYER::GET_PLAYERS_LAST_VEHICLE", "->h")
    if car == nil or last == nil or (valid(last) and not valid(car)) then
        return false
    end
    call("VEHICLE::_CLEAR_AMBIENT_VEHICLE_POPULATION", "->")
    call("POPULATION::_CLEAR_AMBIENT_ROAD_POPULATION", "->")
    return true
end

local cleaning, round, untilNext, removed = true, 0, 0, 0
local stage = "sweep"
local untilSweep, untilNear, calm = 0, 0, nil
local nearPool = PEDS
local function resetClearing()
    cleaning, round, untilNext, removed, stage = true, 1, 0, 0, "sweep"
    untilSweep, untilNear, calm = 0, 0, nil
end
resetClearing()

-- The clean-up after loading, a mission or a changed setting: one step at a time.
local function cleanUp(step, withPeds, withCars, everything, withParked)
    untilNext -= step
    if untilNext > 0 then
        return
    end
    if stage == "sweep" then
        if everything then
            timed("game's own clear", sweep)
        end
        stage, untilNext = "cars", FIRST_LOOK
    elseif stage == "cars" then
        if withCars then
            removed += timed("full list of cars", removeAll, CARS, withParked)
        end
        stage, untilNext = "peds", 0.5
    else
        if withPeds then
            removed += timed("full list of NPCs", removeAll, PEDS, false)
        end
        if removed == 0 or round >= MOST_ROUNDS then
            cleaning = false
            report("clean-up done")
        else
            round += 1
            removed, stage, untilNext = 0, "cars", FIRST_LOOK
        end
    end
end

-- While you play: no full lists.
local function removeLeftovers(step, withPeds, withCars, everything, withParked)
    untilSweep -= step
    if everything and untilSweep <= 0 then
        untilSweep = SWEEP_SECONDS
        -- Some cars always stay loaded, so only clear when there are more than last time.
        local count = timed("count", loaded, CARS)
        if calm == "swept" then
            calm = count
        end
        if (count == nil or type(calm) ~= "number" or count > calm) and timed("game's own clear", sweep) then
            calm = "swept"
        elseif count and type(calm) == "number" then
            calm = math.min(calm, count)
        end
    end
    untilNear -= step
    if untilNear <= 0 then
        nearPool = if withPeds and withCars then 1 - nearPool elseif withPeds then PEDS else CARS
        local _, cost = timed(if nearPool == PEDS then "NPCs near you" else "cars near you", removeNear, nearPool, withParked)
        untilNear = math.clamp(cost / NEAR_SHARE, NEAR_SECONDS / 2, 5)
    end
end

-- Menu (VISE menu > Extensions & Custom Menus) -----------------------------------------

local bridge, page = nil, nil
local menuDirty = false
local applyNow = true -- a setting changed: do not wait for the next check

local function status()
    return if enabled then MODES[current].name else "Off (normal NPCs)"
end

local function changed(text)
    menuDirty = true
    say(text)
end

local function setEnabled(on)
    enabled = on
    resetClearing()
    applyNow = true
    store("enabled", on)
    changed(status())
end

local function setMode(index)
    current, enabled = index, true
    resetClearing()
    applyNow = true
    store("mode", MODES[index].id)
    store("enabled", true)
    changed(status())
end

local function setBehaviour(b, on)
    behave[b.id] = on
    resetClearing()
    applyNow = true
    store(b.id, on)
    changed(b.name .. ": " .. (if on then "on" else "off") .. (if enabled then "" else " (mod is off)"))
end

local menuOk, menuError = pcall(function()
    local MenuBridge = require("menu_bridge")
    bridge = MenuBridge.new()
    page = bridge:add_menu("rtz_nonpc", "RTZ NPC MOD", "Remove NPCs or change how they behave.")
    page:add_toggle("enabled", "Mod on", "Off gives everything back to the game.", enabled, setEnabled)
    for i, mode in ipairs(MODES) do
        page:add_toggle("mode_" .. mode.id, mode.name, "Use this mode.", enabled and current == i, function(on)
            if on then
                setMode(i)
            elseif current == i then
                setEnabled(false)
            end
        end)
    end
    for _, b in ipairs(BEHAVIOURS) do
        page:add_toggle(b.id, b.name, b.about or "Works in every mode while the mod is on.", behave[b.id], function(on)
            setBehaviour(b, on)
        end)
    end
    bridge:sync(true)
end)
if not menuOk then
    bridge, page = nil, nil
    log("menu page unavailable, keys still work: " .. tostring(menuError))
end

local sinceSync, sincePoll = 0, 0
local function updateMenu(step)
    if not bridge then
        return
    end
    sincePoll += step
    if sincePoll >= 0.1 then
        sincePoll = 0
        bridge:poll()
    end
    if menuDirty then
        menuDirty = false
        page:set_toggle("enabled", enabled)
        for i, mode in ipairs(MODES) do
            page:set_toggle("mode_" .. mode.id, enabled and current == i)
        end
        for _, b in ipairs(BEHAVIOURS) do
            page:set_toggle(b.id, behave[b.id])
        end
    end
    sinceSync += step
    if sinceSync >= 0.25 and bridge:is_dirty() then
        sinceSync = 0
        bridge:sync(false)
    end
end

-- Main loop ---------------------------------------------------------------------------

local CHECK_SECONDS = 0.2 -- how often to look for missions, loading and character switches
local untilCheck, untilBehave = 0, 0
local lastWaiting, lastCanClear = "loading", false
local settled, sinceMission, untilHold = 0, AFTER_MISSION_SECONDS, 0
local START_SECONDS = 30 -- a "cutscene" this soon after the start is still the game loading
local played = false
local lastMission, lastCutscene = false, false
local sinceCarCheck = 0
local wasPaused, announced = false, false

-- Returns the player and why the mod must wait, if it must.
local function gate()
    local player = get("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return nil, "loading", false
    end
    if get("STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b") == true
        or get("CAMERA::IS_SCREEN_FADED_OUT", "->b") == true then
        return player, "loading", false
    end
    local mission = get("VISE::_IS_MISSION_ACTIVE", "->b")
    local cutscene = get("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
    local certain = mission ~= nil and cutscene ~= nil
    -- A failed check is not a "no": keep going by the last answer.
    if mission == nil then
        mission = lastMission
    end
    if cutscene == nil then
        cutscene = lastCutscene
    end
    lastMission, lastCutscene = mission, cutscene
    if mission or cutscene then
        sinceMission = 0
    end
    if cutscene == true or (mission == true and cfg.pauseInMissions ~= false) then
        return player, "mission", false
    end
    -- Only remove NPCs when it is certain that no mission or cutscene needs them.
    return player, nil, certain and not mission and not cutscene and sinceMission >= AFTER_MISSION_SECONDS
end

vise.on_tick(function(dt)
    local step = math.clamp(dt, 0, 0.25)
    clock += step
    if vise.input.just_pressed(toggleKey) then
        if vise.input.is_down("CTRL") then
            setMode(if enabled then current % #MODES + 1 else current)
        else
            setEnabled(not enabled)
        end
    end
    updateMenu(step)
    if not vise.native.available() then
        settled = 0
        return
    end
    -- Also while the mod is off or paused, so that cars used then are kept later.
    sinceCarCheck += step
    if sinceCarCheck >= 1 then
        sinceCarCheck = 0
        local ped = get("PLAYER::PLAYER_PED_ID", "->h")
        if valid(ped) then
            rememberCar(get("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false))
        end
    end
    if not enabled then
        if holding() then
            restore(get("PLAYER::PLAYER_PED_ID", "->h"))
        end
        wasPaused = false
        return
    end

    untilCheck -= step
    sinceMission += step
    local waiting = lastWaiting
    if applyNow or untilCheck <= 0 then
        untilCheck = CHECK_SECONDS
        local player
        player, waiting, lastCanClear = gate()
        if waiting == "mission" and not played and clock < START_SECONDS then
            waiting = "loading"
        end
        if waiting == "mission" then
            restore(player)
        elseif not waiting and lastWaiting then
            untilBehave = 0
            resetClearing() -- the game loaded new NPCs in the meantime
        end
        lastWaiting = waiting
    end
    untilHold -= step
    if waiting ~= "mission" then
        -- Also while the game is loading, so that the streets do not fill up first.
        applyDensity(MODES[current], not waiting)
        if untilHold <= 0 then
            untilHold = HOLD_SECONDS
            holdAgain()
        end
    end
    if waiting then
        settled = if waiting == "loading" then 0 else settled
        if waiting == "mission" and not wasPaused then
            wasPaused = true
            log("paused for a mission or cutscene")
        end
        return
    end
    if not played then
        played = true
        log(string.format("in control %.0f s after the mod started: %s NPCs, %s vehicles loaded", clock,
            tostring(loaded(PEDS) or "?"), tostring(loaded(CARS) or "?")))
    end
    stats.time += step
    stats.frames += 1
    stats.slowest = math.max(stats.slowest, dt)
    settled += step
    if settled < SETTLE_SECONDS then
        return
    end
    if wasPaused then
        wasPaused = false
        log("mission over, back to " .. status())
    end

    if not announced then
        announced = true
        say(status())
    end

    local mode = MODES[current]
    untilBehave -= step
    if applyNow or untilBehave <= 0 then
        untilBehave = 0.5
        applyNow = false
        local player = get("PLAYER::PLAYER_PED_ID", "->h")
        if valid(player) then
            setIgnore("ignorePed", EVERYONE, behave.ignorePlayer, player)
            setIgnore("policePed", POLICE, behave.noPolice, player)
            if behave.noPolice then
                policeOff(player)
            else
                policeOn()
            end
        end
    end
    if behave.panic and not behave.ignorePlayer then
        local player = get("PLAYER::PLAYER_PED_ID", "->h")
        if valid(player) then
            call("PLAYER::SET_ALL_RANDOM_PEDS_FLEE_THIS_FRAME", "h->", player)
        end
    end

    if stats.time >= REPORT_SECONDS then
        report("last minute")
    end

    local cars = behave.noVehicles or (mode.traffic == 0 and cfg.clearTraffic ~= false)
    if cfg.clearExisting == false or not (mode.clear or cars) or not (cleaning or behave.leftovers) then
        return
    end
    if not lastCanClear then
        return
    end
    -- A mission may have started since the last check.
    local _, nowWaiting, canClear = gate()
    if nowWaiting or not canClear then
        return
    end
    -- The game's own clear cannot leave parked cars or people alone, so it needs both to be unwanted.
    local everything = cars and mode.people == 0 and (mode.parked == 0 or behave.noVehicles)
    if cleaning then
        cleanUp(step, mode.clear, cars, everything, behave.noVehicles)
    else
        removeLeftovers(step, mode.clear, cars, everything, behave.noVehicles)
    end
end)

vise.on_unload(function(reason)
    -- Game calls do not work while the game is shutting down.
    if reason ~= "shutdown" and vise.native.available() then
        restore(get("PLAYER::PLAYER_PED_ID", "->h"))
    end
end)

if vise.ui and vise.ui.on_hud then
    vise.ui.on_hud(function()
        if clock >= toastUntil then
            return
        end
        local w, h = vise.ui.viewport_size()
        if w < 400 or h < 300 then
            return
        end
        local width = math.min(w - 32, 350)
        local x, y = (w - width) / 2, h - 80
        vise.ui.draw_rect(x, y, width, 34, 0.035, 0.055, 0.07, 0.94, 5)
        vise.ui.draw_rect(x, y, 3, 34, 0.10, 0.86, 0.96, 1)
        vise.ui.draw_text(x + 12, y + 9, "RTZ NPC MOD: " .. toast, 0.94, 0.97, 0.99, 1)
    end)
end

log("v" .. VERSION .. " loaded | " .. status() .. " | " .. toggleKey .. " on/off, CTRL+" .. toggleKey .. " next mode")
