Config = {}

-- vanta-target is used when it's installed. `setr UseTarget false` in server.cfg switches to [E] prompts.
Config.UseTarget = GetConvar('UseTarget', 'true') ~= 'false' and GetResourceState('vanta-target') ~= 'missing'

-- ── Rules the server checks on every action ────────────────────────────────
Config.MenuDistance = 3.0      -- how close to one of your job's / gang's boss-menu spots you must stand (metres)
Config.HireDistance = 5.0      -- how close someone must be to you to be hired
Config.RequireDuty = true      -- job bosses must be on duty to use the menu (gangs have no duty)
Config.RequireConsent = true   -- a hire is an offer the other player accepts (Y); false hires on the spot like qb did
Config.OfferTimeout = 30       -- seconds an offer stays open
Config.ActionCooldown = 1.0    -- seconds between management actions per player

-- The boss stash (one per job / gang, named boss_<name> like qb-management's, so old contents stay)
Config.Stash = { maxweight = 4000000, slots = 25 }

-- Show the outfit wardrobe button (opens vanta-clothing's saved outfits)
Config.Wardrobe = true

-- ── Boss-menu spots ────────────────────────────────────────────────────────
-- Only the boss of that job or gang sees the option, and the server only accepts actions from
-- someone standing at one of these. Resources that open the menu from elsewhere need their spot here.
Config.BossMenus = {
    police = {
        vector3(447.16, -974.31, 30.47),
    },
    ambulance = {
        vector3(311.21, -599.36, 43.29),
    },
    cardealer = {
        vector3(-32.94, -1114.64, 26.42),
    },
    mechanic = {
        vector3(-347.59, -133.35, 39.01),
    },
}

-- Set these to each gang's hideout (they are placeholders at the map's centre, as in qb-management).
Config.GangMenus = {
    lostmc = {
        vector3(0, 0, 0),
    },
    ballas = {
        vector3(0, 0, 0),
    },
    vagos = {
        vector3(0, 0, 0),
    },
    cartel = {
        vector3(0, 0, 0),
    },
    families = {
        vector3(0, 0, 0),
    },
}
