-- RTZ NPC MOD 0.1.5 configuration.
-- Edit the values, save, and reload scripts or restart the game.
-- Install in scripts/lib/rtz_nonpc_config.luau, not the root scripts folder.
return {
    -- Keys. toggleKey turns the mod on/off; CTRL + toggleKey picks the next mode.
    toggleKey = "F1", -- F1 to F24, a letter or a digit

    -- What to do the first time the mod runs. After that your last choice is remembered.
    startEnabled = true,
    startMode = "empty", -- "empty", "no_peds", "quiet" or "busy"
    rememberChoice = true, -- false = always start with the settings in this file

    -- Mode strength. 1.0 is the game's normal amount.
    quietPeople = 0.3, quietTraffic = 0.3, -- 0 to 1
    busyPeople = 2.0, busyTraffic = 2.0, -- 1 to 3, higher is heavier on your PC
    emptyParkedCars = true, -- "empty" also stops new parked cars from appearing

    blockRoads = true, -- with no traffic, also switch off the roads across the whole map.
    blockTypes = true, -- "empty" also turns off the game's own street population switches
    -- Set either to false if NPCs or traffic do not come back after turning the mod off.

    -- Remove street NPCs that are already there ("empty" and "no_peds"). This runs once
    -- after a change, a mission or loading. false = only stop new ones from appearing.
    clearExisting = true,
    clearTraffic = true, -- "empty" also removes cars that are being driven, with their drivers
    -- NPCs busy with a "scenario" (leaning, smoking, sitting). Shop staff seem to be scenario
    -- NPCs too. "outdoors" removes them outside and keeps the ones inside buildings,
    -- true removes them all (breaks shops), false keeps them all.
    clearScenarioPeds = "outdoors",

    -- Switches. These work in every mode while the mod is on. Once you change one in the
    -- VISE menu, that choice is remembered and used instead of the value here.
    noVehicles = false, -- remove all NPC vehicles, driven and parked
    leftovers = true, -- while you play, remove the few NPCs and cars that still get through
    ignorePlayer = false, -- NPCs do not react to you
    noPolice = false, -- no wanted level, no random police
    panic = false, -- street NPCs run away; has no effect while ignorePlayer is on

    pauseInMissions = true, -- hand everything back to the game during missions
    toastSeconds = 2.5, -- on-screen message time, 0 hides messages
}
