-- vanta-management server: the boss menu for jobs and gangs. Every action is decided here. The caller must
-- be the boss of their own job or gang (from vanta-core's grade list), on duty for jobs, and standing at one
-- of its boss-menu spots. Targets must be in the caller's job or gang and below the caller's grade, new
-- grades must exist and can't be above the caller's own. Offline employees are changed with one
-- parameterised UPDATE that only applies if their row hasn't changed since it was read.
-- Business money lives in vanta-banking's job and gang accounts; the menu only shows the balance.

Core = exports['vanta-core']:GetCoreObject()
AddEventHandler('Vanta:Server:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

local M = {}
Management = M -- for server/compat.lua and the tests

-- What each kind of group needs. The SQL is fixed here; nothing a client sends ends up in it except as a
-- bound parameter.
local KINDS = {
    job = {
        shared = 'Jobs', menus = 'BossMenus', none = 'unemployed',
        list = "SELECT citizenid, charinfo, job AS grp FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(job, '$.name')) = ?",
        read = 'SELECT job AS grp, charinfo FROM players WHERE citizenid = ?',
        write = 'UPDATE players SET job = ? WHERE citizenid = ? AND job = ?',
    },
    gang = {
        shared = 'Gangs', menus = 'GangMenus', none = 'none',
        list = "SELECT citizenid, charinfo, gang AS grp FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(gang, '$.name')) = ?",
        read = 'SELECT gang AS grp, charinfo FROM players WHERE citizenid = ?',
        write = 'UPDATE players SET gang = ? WHERE citizenid = ? AND gang = ?',
    },
}
M.KINDS = KINDS

-- ── Helpers ────────────────────────────────────────────────────────────────

local function now() return GetGameTimer() end

local function sharedOf(kind, name)
    local list = Core.Shared[KINDS[kind].shared]
    return list and list[name]
end

local function gradeInfo(kind, name, level)
    local group = sharedOf(kind, name)
    return group and group.grades and group.grades[tostring(level)]
end

local function levelOf(group) return tonumber(group and group.grade and group.grade.level) or 0 end

local function labelOf(kind, name)
    local group = sharedOf(kind, name)
    return group and group.label or name
end

local function charName(charinfo)
    charinfo = type(charinfo) == 'table' and charinfo or {}
    local name = ((charinfo.firstname or '') .. ' ' .. (charinfo.lastname or '')):gsub('^%s+', ''):gsub('%s+$', '')
    return name ~= '' and name or '?'
end

local function nameOf(Player) return charName(Player.PlayerData.charinfo) end

local function coordsOf(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

local function distance(a, b)
    if not a or not b then return math.huge end
    return #(vector3(a.x, a.y, a.z) - vector3(b.x, b.y, b.z))
end

local function decode(value)
    if type(value) == 'table' then return value end
    if type(value) ~= 'string' then return nil end
    local ok, result = pcall(json.decode, value)
    return ok and type(result) == 'table' and result or nil
end

local function fail(key, subs) return { error = key, message = Lang:t('notify.' .. key, subs) } end
local function done(key, subs) return { ok = true, message = Lang:t('notify.' .. key, subs) } end

local function notify(src, text, kind)
    if src and src > 0 then Core.Functions.Notify(src, text, kind or 'primary') end
end

local function log(kind, title, color, text)
    local event = Core.Config and Core.Config.Integrations and Core.Config.Integrations.LogEvent or 'qb-log:server:CreateLog'
    TriggerEvent(event, kind == 'gang' and 'gangmenu' or 'bossmenu', title, color, text, false)
end

local lastAction = {}
local function tooFast(src)
    local t = lastAction[src]
    if t and now() - t < Config.ActionCooldown * 1000 then return true end
    lastAction[src] = now()
    return false
end

-- ── Who may use the menu ───────────────────────────────────────────────────

--- Whether the player stands at one of their job's / gang's boss-menu spots.
function M.AtMenu(src, kind, name)
    local here = coordsOf(src)
    for _, spot in ipairs(Config[KINDS[kind].menus][name] or {}) do
        if distance(here, spot) <= Config.MenuDistance then return true end
    end
    return false
end

--- The caller as the boss of their own job or gang: Player, nil, group. Or nil and the reason.
function M.Boss(src, kind)
    if not KINDS[kind] then return nil, 'error' end
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return nil, 'error' end
    local group = Player.PlayerData[kind]
    if type(group) ~= 'table' or type(group.name) ~= 'string' or group.name == KINDS[kind].none then return nil, 'not_boss' end
    -- isboss comes from vanta-core's grade list as well as the player's copy
    local info = gradeInfo(kind, group.name, levelOf(group))
    if not group.isboss or not info or not info.isboss then return nil, 'not_boss' end
    if kind == 'job' and Config.RequireDuty and not group.onduty then return nil, 'off_duty' end
    if not M.AtMenu(src, kind, group.name) then return nil, 'too_far' end
    return Player, nil, group
end

-- ── Reading ────────────────────────────────────────────────────────────────

--- Everyone in the group: online players from their live data, everyone else from the players table.
function M.Employees(kind, group, bossCid)
    local bossLevel = levelOf(group)
    local list, seen = {}, {}
    local function add(cid, name, g, online)
        if type(g) ~= 'table' or g.name ~= group.name then return end
        local level = levelOf(g)
        local info = gradeInfo(kind, group.name, level)
        list[#list + 1] = {
            citizenid = cid, name = name, grade = level, gradeName = info and info.name or tostring(level),
            isboss = info and info.isboss or false, online = online,
            canManage = cid ~= bossCid and level < bossLevel,
        }
    end
    for _, id in ipairs(Core.Functions.GetPlayers()) do
        local P = Core.Functions.GetPlayer(id)
        if P then
            seen[P.PlayerData.citizenid] = true -- their saved row may be out of date
            add(P.PlayerData.citizenid, nameOf(P), P.PlayerData[kind], true)
        end
    end
    for _, row in ipairs(MySQL.query.await(KINDS[kind].list, { group.name }) or {}) do
        if not seen[row.citizenid] then
            seen[row.citizenid] = true
            add(row.citizenid, charName(decode(row.charinfo)), decode(row.grp), false)
        end
    end
    table.sort(list, function(a, b)
        if a.grade ~= b.grade then return a.grade > b.grade end
        return a.name < b.name
    end)
    return list
end

--- The grades the boss can hand out (their own and below).
local function gradesUpTo(kind, name, maxLevel)
    local list = {}
    for key, info in pairs((sharedOf(kind, name) or {}).grades or {}) do
        local level = tonumber(key)
        if level and level <= maxLevel then list[#list + 1] = { level = level, name = info.name, isboss = info.isboss or false } end
    end
    table.sort(list, function(a, b) return a.level < b.level end)
    return list
end

local function balanceOf(name)
    if GetResourceState('vanta-banking') ~= 'started' then return nil end
    local ok, balance = pcall(function() return exports['vanta-banking']:GetAccountBalance(name) end)
    return ok and tonumber(balance) or nil
end

function M.Overview(src, kind)
    local Player, err, group = M.Boss(src, kind)
    if not Player then return fail(err) end
    local level = levelOf(group)
    local info = gradeInfo(kind, group.name, level)
    return {
        kind = kind,
        name = group.name,
        label = labelOf(kind, group.name),
        boss = nameOf(Player),
        grade = level,
        gradeName = info and info.name or '',
        employees = M.Employees(kind, group, Player.PlayerData.citizenid),
        grades = gradesUpTo(kind, group.name, level),
        balance = balanceOf(group.name),
        wardrobe = Config.Wardrobe,
    }
end

--- Players close to the boss who aren't in the group yet.
function M.Nearby(src, kind)
    local Player, err, group = M.Boss(src, kind)
    if not Player then return fail(err) end
    local here = coordsOf(src)
    local list = {}
    for _, id in ipairs(Core.Functions.GetPlayers()) do
        if id ~= src then
            local P = Core.Functions.GetPlayer(id)
            if P and distance(here, coordsOf(id)) <= Config.HireDistance and (P.PlayerData[kind] or {}).name ~= group.name then
                list[#list + 1] = { id = id, name = nameOf(P) }
            end
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return { players = list }
end

-- ── Hiring ─────────────────────────────────────────────────────────────────

local offers = {} -- [target src] = { boss = src, kind, name, expires }
M.Offers = offers

local function join(Boss, Target, kind, groupName)
    local ok
    if kind == 'job' then ok = Target.Functions.SetJob(groupName, 0) else ok = Target.Functions.SetGang(groupName, 0) end
    if not ok then return fail('error') end
    local label = labelOf(kind, groupName)
    notify(Target.PlayerData.source, Lang:t('notify.you_hired', { label = label }), 'success')
    log(kind, 'Recruit', 'lightgreen', ('%s hired %s (%s)'):format(nameOf(Boss), nameOf(Target), groupName))
    return done('hired', { name = nameOf(Target), label = label })
end

function M.Hire(src, kind, targetId)
    local Player, err, group = M.Boss(src, kind)
    if not Player then return fail(err) end
    if tooFast(src) then return fail('slow') end
    targetId = tonumber(targetId)
    if not targetId or targetId == src then return fail('no_player') end
    local Target = Core.Functions.GetPlayer(targetId)
    if not Target or distance(coordsOf(src), coordsOf(targetId)) > Config.HireDistance then return fail('no_player') end
    if (Target.PlayerData[kind] or {}).name == group.name then return fail('already_member') end

    if not Config.RequireConsent then return join(Player, Target, kind, group.name) end

    local open = offers[targetId]
    if open and open.expires > now() then return fail('busy') end
    offers[targetId] = { boss = src, kind = kind, name = group.name, expires = now() + Config.OfferTimeout * 1000 }
    TriggerClientEvent('vanta-management:client:Offer', targetId, {
        label = labelOf(kind, group.name), from = nameOf(Player), kind = kind, seconds = Config.OfferTimeout,
    })
    return done('offer_sent', { name = nameOf(Target) })
end

--- The hired player answers an offer. The boss must still be that group's boss, at the menu, and close by.
function M.AnswerOffer(src, accept)
    local offer = offers[src]
    offers[src] = nil
    if not offer or offer.expires < now() then return notify(src, Lang:t('notify.no_offer'), 'error') end
    local Target = Core.Functions.GetPlayer(src)
    if not Target then return end
    if not accept then
        notify(offer.boss, Lang:t('notify.declined', { name = nameOf(Target) }), 'error')
        return
    end
    local Boss, _, group = M.Boss(offer.boss, offer.kind)
    if not Boss or group.name ~= offer.name or distance(coordsOf(src), coordsOf(offer.boss)) > Config.HireDistance then
        return notify(src, Lang:t('notify.offer_gone'), 'error')
    end
    if (Target.PlayerData[offer.kind] or {}).name == offer.name then return end
    local result = join(Boss, Target, offer.kind, offer.name)
    notify(offer.boss, result.message, result.ok and 'success' or 'error')
end

RegisterNetEvent('vanta-management:server:AnswerOffer', function(accept)
    M.AnswerOffer(source, accept == true)
end)

-- ── Grades and firing ──────────────────────────────────────────────────────

--- An employee by citizen id: online (the live player) or offline (their row as read). nil if they
--- aren't in this job / gang.
local function findMember(kind, groupName, cid)
    local Online = Core.Functions.GetPlayerByCitizenId(cid)
    if Online then
        local g = Online.PlayerData[kind]
        if type(g) ~= 'table' or g.name ~= groupName then return nil end
        return { player = Online, level = levelOf(g), name = nameOf(Online) }
    end
    local row = MySQL.single.await(KINDS[kind].read, { cid })
    local g = row and decode(row.grp)
    if not g or g.name ~= groupName then return nil end
    return { raw = row.grp, level = levelOf(g), name = charName(decode(row.charinfo)) }
end

--- The job / gang value vanta-core would store for this grade.
local function groupValue(kind, name, level)
    local shared = sharedOf(kind, name)
    local info = shared.grades[tostring(level)]
    local value = { name = name, label = shared.label, isboss = info.isboss or false,
        grade = { name = info.name, level = level, isboss = info.isboss or false } }
    if kind == 'job' then
        value.type = shared.type or 'none'
        value.onduty = shared.defaultDuty or false
        value.grade.payment = info.payment
    end
    return value
end

--- Changes an offline character's job / gang. Only applies if the row still holds what was read and they
--- haven't logged in meanwhile, so it can't overwrite a newer change.
local function writeOffline(kind, cid, raw, value)
    if Core.Functions.GetPlayerByCitizenId(cid) then return false end
    local affected = MySQL.update.await(KINDS[kind].write, { json.encode(value), cid, raw })
    return (tonumber(affected) or 0) > 0
end

--- Shared checks for changing someone: returns Player, group, member or a failure table.
local function manageable(src, kind, cid)
    local Player, err, group = M.Boss(src, kind)
    if not Player then return nil, fail(err) end
    if tooFast(src) then return nil, fail('slow') end
    if type(cid) ~= 'string' or cid == '' then return nil, fail('not_member') end
    if cid == Player.PlayerData.citizenid then return nil, fail('self') end
    local member = findMember(kind, group.name, cid)
    if not member then return nil, fail('not_member') end
    if member.level >= levelOf(group) then return nil, fail('cant_manage') end
    return Player, group, member
end

function M.SetGrade(src, kind, cid, grade)
    grade = tonumber(grade)
    if not grade or grade ~= math.floor(grade) then return fail('bad_grade') end
    local Player, group, member = manageable(src, kind, cid)
    if not Player then return group end
    local info = gradeInfo(kind, group.name, grade)
    if not info then return fail('bad_grade') end
    if grade > levelOf(group) then return fail('grade_too_high') end
    if grade == member.level then return fail('same_grade') end

    if member.player then
        local ok
        if kind == 'job' then ok = member.player.Functions.SetJob(group.name, grade) else ok = member.player.Functions.SetGang(group.name, grade) end
        if not ok then return fail('error') end
        member.player.Functions.Save()
        notify(member.player.PlayerData.source, Lang:t('notify.your_grade', { grade = info.name, label = labelOf(kind, group.name) }), 'success')
    elseif not writeOffline(kind, cid, member.raw, groupValue(kind, group.name, grade)) then
        return fail('changed')
    end
    log(kind, 'Grade Change', 'blue', ('%s set %s to %s (%s)'):format(nameOf(Player), member.name, info.name, group.name))
    return done('grade_set', { name = member.name, grade = info.name })
end

function M.Fire(src, kind, cid)
    local Player, group, member = manageable(src, kind, cid)
    if not Player then return group end
    local none = KINDS[kind].none

    if member.player then
        local ok
        if kind == 'job' then ok = member.player.Functions.SetJob(none, 0) else ok = member.player.Functions.SetGang(none, 0) end
        if not ok then return fail('error') end
        member.player.Functions.Save()
        notify(member.player.PlayerData.source, Lang:t('notify.you_fired', { label = labelOf(kind, group.name) }), 'error')
    elseif not writeOffline(kind, cid, member.raw, groupValue(kind, none, 0)) then
        return fail('changed')
    end
    log(kind, 'Fire', 'red', ('%s fired %s (%s)'):format(nameOf(Player), member.name, group.name))
    return done('fired', { name = member.name })
end

-- ── Stash ──────────────────────────────────────────────────────────────────

function M.Stash(src, kind)
    local Player, err, group = M.Boss(src, kind)
    if not Player then return fail(err) end
    local inventory = Core.Config and Core.Config.Integrations and Core.Config.Integrations.Inventory or 'vanta-inventory'
    if GetResourceState(inventory) ~= 'started' then return fail('error') end
    exports[inventory]:OpenInventory(src, 'boss_' .. group.name, {
        label = labelOf(kind, group.name), maxweight = Config.Stash.maxweight, slots = Config.Stash.slots,
    })
    return { ok = true, close = true }
end

-- ── The page's requests ────────────────────────────────────────────────────

local ACTIONS = {
    Overview = function(src, kind) return M.Overview(src, kind) end,
    Nearby = function(src, kind) return M.Nearby(src, kind) end,
    Hire = function(src, kind, data) return M.Hire(src, kind, data.id) end,
    SetGrade = function(src, kind, data) return M.SetGrade(src, kind, data.citizenid, data.grade) end,
    Fire = function(src, kind, data) return M.Fire(src, kind, data.citizenid) end,
    Stash = function(src, kind) return M.Stash(src, kind) end,
}
local REFRESH = { SetGrade = true, Fire = true, Hire = true }

Core.Functions.CreateCallback('vanta-management:server:Action', function(source, cb, kind, action, data)
    local fn = ACTIONS[action]
    if not fn or not KINDS[kind] then return cb(fail('error')) end
    local ok, result = pcall(fn, source, kind, type(data) == 'table' and data or {})
    if not ok then
        print(('^1vanta-management: %s failed: %s^0'):format(tostring(action), tostring(result)))
        return cb(fail('error'))
    end
    if result.ok and REFRESH[action] then result.overview = M.Overview(source, kind) end
    cb(result)
end)

AddEventHandler('playerDropped', function()
    local src = source
    lastAction[src] = nil
    offers[src] = nil
    for target, offer in pairs(offers) do
        if offer.boss == src then offers[target] = nil end
    end
end)
