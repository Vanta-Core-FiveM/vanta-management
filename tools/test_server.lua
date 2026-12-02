-- Tests for vanta-management's server, run with stock Lua 5.4 against fake natives, a fake Vanta Core and a
-- fake players table. Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function loadFile(path)
    local f = assert(io.open(path, 'rb'))
    local src = f:read('a'):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    f:close()
    assert(load(src, '@' .. path, 't', _G))()
end

local function copy(t)
    if type(t) ~= 'table' then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = copy(v) end
    return c
end

-- ── natives ──
local V = {}
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
local now = 0
function GetGameTimer() return now end
function CreateThread() end
function SetTimeout(_, fn) fn() end
function GetConvar(_, d) return d end
local resources = { ['vanta-banking'] = 'started', ['vanta-inventory'] = 'started' }
function GetResourceState(name) return resources[name] or 'missing' end

local pos = {}
function GetPlayerPed(id) id = tonumber(id) return pos[id] and (1000 + id) or 0 end
function GetEntityCoords(ped) return pos[ped - 1000] end

local sent, logs, handlers = {}, {}, {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
function TriggerEvent(name, ...) logs[#logs + 1] = { name = name, args = { ... } } end
local net = {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler(name, fn) handlers[name] = fn end

-- json: encode hands back an opaque token, like a string column would hold
local store, nextToken = {}, 0
json = {
    encode = function(t) nextToken = nextToken + 1 local k = 'J' .. nextToken store[k] = copy(t) return k end,
    decode = function(s) if store[s] == nil then error('bad json') end return copy(store[s]) end,
}

-- ── fake players table ──
local db = {}       -- [citizenid] = { job = token, gang = token, charinfo = token }
local sqlSeen = {}  -- every SQL string the server ran
local function grp(row, col) return store[row[col]] end
MySQL = {
    query = { await = function(sql, p)
        sqlSeen[#sqlSeen + 1] = sql
        local col = sql:find('JSON_EXTRACT%(job') and 'job' or 'gang'
        local out = {}
        for cid, row in pairs(db) do
            if grp(row, col).name == p[1] then out[#out + 1] = { citizenid = cid, charinfo = row.charinfo, grp = row[col] } end
        end
        return out
    end },
    single = { await = function(sql, p)
        sqlSeen[#sqlSeen + 1] = sql
        local col = sql:find('^SELECT job') and 'job' or 'gang'
        local row = db[p[1]]
        return row and { grp = row[col], charinfo = row.charinfo } or nil
    end },
    update = { await = function(sql, p)
        sqlSeen[#sqlSeen + 1] = sql
        local col = sql:find('SET job') and 'job' or 'gang'
        local row = db[p[2]]
        if row and row[col] == p[3] then row[col] = p[1] return 1 end
        return 0
    end },
}

-- ── fake core ──
VantaCore = { Shared = {} }
loadFile('../vanta-core/shared/jobs.lua')
loadFile('../vanta-core/shared/gangs.lua')
local Shared = VantaCore.Shared

local players, callbacks, notes = {}, {}, {}
local Core = { Functions = {}, Shared = Shared, Config = { Integrations = { Inventory = 'vanta-inventory', LogEvent = 'qb-log:server:CreateLog' } } }
function Core.Functions.GetPlayer(id) return players[tonumber(id) or -1] end
function Core.Functions.GetPlayers() local l = {} for id in pairs(players) do l[#l + 1] = id end table.sort(l) return l end
function Core.Functions.GetPlayerByCitizenId(cid) for _, p in pairs(players) do if p.PlayerData.citizenid == cid then return p end end end
function Core.Functions.Notify(id, text, kind) notes[#notes + 1] = { id = id, text = text, kind = kind } end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end

local opened = {}
local bankAccounts = { police = 5000, ballas = 900 }
local bankCalls = {}
local bank = {
    GetAccountBalance = function(_, name) return bankAccounts[name] or 0 end,
    AddMoney = function(_, name, amount, reason) bankCalls[#bankCalls + 1] = { 'add', name, amount, reason } bankAccounts[name] = (bankAccounts[name] or 0) + amount return true end,
    RemoveMoney = function(_, name, amount, reason)
        bankCalls[#bankCalls + 1] = { 'remove', name, amount, reason }
        if (bankAccounts[name] or 0) < amount then return false end
        bankAccounts[name] = bankAccounts[name] - amount
        return true
    end,
}
local inventory = { OpenInventory = function(_, src, id, data) opened[#opened + 1] = { src = src, id = id, data = data } end }
exports = setmetatable({}, {
    __call = function(_, name, fn) _G['export_' .. name] = fn end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end } end
        if name == 'vanta-inventory' then return inventory end
        if name == 'vanta-banking' then return bank end
    end,
})

local function groupOf(kind, name, level)
    local s = (kind == 'job' and Shared.Jobs or Shared.Gangs)[name]
    local info = s.grades[tostring(level)]
    return { name = name, label = s.label, onduty = kind == 'job' or nil, isboss = info.isboss or false,
        grade = { name = info.name, level = level, isboss = info.isboss or false } }
end

local function charinfo(first, last) return { firstname = first, lastname = last } end

--- An offline character in the players table.
local function offline(cid, first, last, job, jobLevel, gang, gangLevel)
    db[cid] = {
        charinfo = json.encode(charinfo(first, last)),
        job = json.encode(groupOf('job', job, jobLevel)),
        gang = json.encode(groupOf('gang', gang or 'none', gangLevel or 0)),
    }
end

--- An online player (also saved in the players table, as vanta-core would have).
local function join(id, cid, first, last, at, job, jobLevel, gang, gangLevel)
    offline(cid, first, last, job, jobLevel, gang, gangLevel)
    local p = { PlayerData = { source = id, citizenid = cid, charinfo = charinfo(first, last),
        job = groupOf('job', job, jobLevel), gang = groupOf('gang', gang or 'none', gangLevel or 0) }, Functions = {}, saves = 0 }
    function p.Functions.SetJob(name, grade)
        if not Shared.Jobs[name] then return false end
        p.PlayerData.job = groupOf('job', name, tonumber(grade)) -- vanta-core resets the grade's name / isboss like this
        return true
    end
    function p.Functions.SetGang(name, grade)
        if not Shared.Gangs[name] then return false end
        p.PlayerData.gang = groupOf('gang', name, tonumber(grade))
        p.PlayerData.gang.onduty = nil
        return true
    end
    function p.Functions.Save() p.saves = p.saves + 1 end
    players[id] = p
    pos[id] = at
    return p
end

local function leave(id) players[id] = nil pos[id] = nil end
local function from(src, name, ...) now = now + 2000 _G.source = src net[name](...) _G.source = nil end
local function cb(name, src, ...)
    local r
    callbacks[name](src, function(v) r = v end, ...)
    return r
end
local function act(src, kind, action, data) now = now + 2000 return cb('vanta-management:server:Action', src, kind, action, data) end
local function lastNote(id) for i = #notes, 1, -1 do if notes[i].id == id then return notes[i] end end end
local function dbGroup(cid, col) return store[db[cid][col]] end

loadFile('../vanta-core/shared/locale.lua')
loadFile('locales/en.lua')
loadFile('config.lua')
loadFile('server/main.lua')
loadFile('server/compat.lua')
local M = Management

local DESK = Config.BossMenus.police[1]
local function near(dx) return vector3(DESK.x + (dx or 0), DESK.y, DESK.z) end
local FAR = vector3(2000, 2000, 30)

local Chief = join(1, 'CHIEF', 'Jordan', 'Vale', near(), 'police', 4)
local Sarge = join(2, 'SARGE', 'Sam', 'Cruz', near(1), 'police', 2)
local Mech = join(3, 'MECH', 'Max', 'Hart', near(2), 'mechanic', 4)
local Civ = join(4, 'CIV', 'Riley', 'Park', near(2.5), 'unemployed', 0)
join(5, 'FARCIV', 'Casey', 'Moon', FAR, 'unemployed', 0)
offline('OFFCOP', 'Alex', 'Reyes', 'police', 1)
offline('OFFLT', 'Dana', 'Stone', 'police', 3)
offline('OFFMECH', 'Lee', 'Fox', 'mechanic', 1)
offline('OFFCHIEF2', 'Pat', 'Kim', 'police', 4)
-- the saved row still says police, but they're online as a mechanic now
db.MECH.job = json.encode(groupOf('job', 'police', 1))

-- ── who may open the menu ──
check('a non-boss is refused', act(2, 'job', 'Overview').error == 'not_boss')
check('a civilian is refused', act(4, 'job', 'Overview').error == 'not_boss')
Chief.PlayerData.job.onduty = false
check('an off-duty boss is refused', act(1, 'job', 'Overview').error == 'off_duty')
Chief.PlayerData.job.onduty = true
pos[1] = FAR
check('a boss away from the boss menu is refused (qb had no distance check except the stash)', act(1, 'job', 'Overview').error == 'too_far')
check('managing from afar is refused too', act(1, 'job', 'Fire', { citizenid = 'OFFCOP' }).error == 'too_far' and dbGroup('OFFCOP', 'job').name == 'police')
pos[1] = near()
Chief.PlayerData.job.isboss = true
Sarge.PlayerData.job.isboss = true -- a tampered copy: the grade list says sergeants aren't bosses
check('isboss is read from the grade list, not only the player\'s copy', act(2, 'job', 'Overview').error == 'not_boss')
Sarge.PlayerData.job.isboss = false
check('an unknown kind is refused', act(1, 'business', 'Overview').error == 'error')
check('an unknown action is refused', act(1, 'job', 'DropTables').error == 'error')

-- ── the employee list ──
local ov = act(1, 'job', 'Overview')
local byCid = {}
for _, e in ipairs(ov.employees or {}) do byCid[e.citizenid] = e end
check('online and offline employees are listed', byCid.CHIEF and byCid.SARGE and byCid.OFFCOP and byCid.OFFLT and byCid.OFFCHIEF2)
check('online status comes from the live players', byCid.SARGE.online and not byCid.OFFCOP.online)
check('other jobs aren\'t listed', not byCid.OFFMECH and not byCid.CIV)
check('someone online in another job isn\'t listed from an old saved row', not byCid.MECH)
check('offline names come from charinfo', byCid.OFFCOP.name == 'Alex Reyes')
check('sorted by grade, highest first', ov.employees[1].grade == 4 and ov.employees[#ov.employees].grade == 1)
check('only people below your grade can be managed', byCid.SARGE.canManage and byCid.OFFLT.canManage and not byCid.OFFCHIEF2.canManage and not byCid.CHIEF.canManage)
check('the grades offered stop at your own', #ov.grades == 5 and ov.grades[5].level == 4)
check('the business balance comes from vanta-banking', ov.balance == 5000)
for _, sql in ipairs(sqlSeen) do
    check('only fixed, parameterised SQL is run', sql == M.KINDS.job.list or sql == M.KINDS.gang.list or sql == M.KINDS.job.read
        or sql == M.KINDS.gang.read or sql == M.KINDS.job.write or sql == M.KINDS.gang.write, sql)
end

-- qb's callback took the job name from the client and pasted it into a LIKE
sqlSeen = {}
local injected = cb('qb-bossmenu:server:GetEmployees', 1, "x%' OR 1=1 -- ")
local leaked = false
for _, e in ipairs(injected) do if e.empSource == 'OFFMECH' then leaked = true end end
check('the job name a client sends is ignored (qb pasted it into SQL)', #injected > 0 and not leaked and sqlSeen[1] == M.KINDS.job.list)
check('qb\'s list shape is kept', injected[1].empSource and injected[1].grade.level and injected[1].name)
check('qb\'s employee callback still needs a boss', #cb('qb-bossmenu:server:GetEmployees', 2, 'police') == 0)

-- ── grades ──
check('you can\'t change someone in another job (qb promoted any citizen id into your job)', act(1, 'job', 'SetGrade', { citizenid = 'OFFMECH', grade = 2 }).error == 'not_member'
    and dbGroup('OFFMECH', 'job').name == 'mechanic')
check('nor an online player in another job', act(1, 'job', 'SetGrade', { citizenid = 'CIV', grade = 0 }).error == 'not_member' and Civ.PlayerData.job.name == 'unemployed')
check('a grade that doesn\'t exist is refused', act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 7 }).error == 'bad_grade')
Shared.Jobs.police.grades['3'].isboss = true
Chief.Functions.SetJob('police', 3)
check('a grade above your own is refused', act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 4 }).error == 'grade_too_high' and Sarge.PlayerData.job.grade.level == 2)
Shared.Jobs.police.grades['3'].isboss = nil
Chief.Functions.SetJob('police', 4)
check('a grade that isn\'t a whole number is refused', act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 1.5 }).error == 'bad_grade')
check('a grade that isn\'t a number is refused', act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 'x' }).error == 'bad_grade')
check('you can\'t change someone at your own grade', act(1, 'job', 'SetGrade', { citizenid = 'OFFCHIEF2', grade = 0 }).error == 'cant_manage' and dbGroup('OFFCHIEF2', 'job').grade.level == 4)
check('you can\'t change yourself', act(1, 'job', 'SetGrade', { citizenid = 'CHIEF', grade = 0 }).error == 'self')
check('the same grade again is refused', act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 2 }).error == 'same_grade')

local r = act(1, 'job', 'SetGrade', { citizenid = 'SARGE', grade = 3 })
check('promoting an online employee', r.ok and Sarge.PlayerData.job.grade.level == 3 and Sarge.saves == 1)
check('they\'re told the grade name from the server', lastNote(2).text == Lang:t('notify.your_grade', { grade = 'Lieutenant', label = 'Law Enforcement' }))
check('the page gets a fresh list', r.overview and r.overview.employees)
r = act(1, 'job', 'SetGrade', { citizenid = 'OFFCOP', grade = 2 })
check('promoting an offline employee writes their row', r.ok and dbGroup('OFFCOP', 'job').grade.level == 2 and dbGroup('OFFCOP', 'job').grade.name == 'Sergeant' and dbGroup('OFFCOP', 'job').name == 'police')
check('the offline row keeps the job\'s label and type', dbGroup('OFFCOP', 'job').label == 'Law Enforcement' and dbGroup('OFFCOP', 'job').type == 'leo')

-- someone else changed the row between the read and the write
local realSingle = MySQL.single.await
MySQL.single.await = function(sql, p)
    local row = realSingle(sql, p)
    db.OFFLT.job = json.encode(groupOf('job', 'police', 0))
    return row
end
r = act(1, 'job', 'SetGrade', { citizenid = 'OFFLT', grade = 2 })
MySQL.single.await = realSingle
check('a row that changed meanwhile isn\'t overwritten', r.error == 'changed' and dbGroup('OFFLT', 'job').grade.level == 0)

-- qb's event took the grade name to show from the client
from(1, 'qb-bossmenu:server:GradeUpdate', { cid = 'OFFLT', grade = 1, gradename = '<img src=x> Supreme Leader' })
check('qb\'s grade event goes through the same checks', dbGroup('OFFLT', 'job').grade.level == 1)
from(1, 'qb-bossmenu:server:GradeUpdate', { cid = 'OFFMECH', grade = 0 })
check('and still can\'t reach other jobs', dbGroup('OFFMECH', 'job').name == 'mechanic' and dbGroup('OFFMECH', 'job').grade.level == 1)

-- ── firing ──
check('you can\'t fire someone in another job (qb fired any citizen id below your grade level)', act(1, 'job', 'Fire', { citizenid = 'OFFMECH' }).error == 'not_member'
    and dbGroup('OFFMECH', 'job').name == 'mechanic')
from(1, 'qb-bossmenu:server:FireEmployee', 'MECH')
check('not through qb\'s event either', Mech.PlayerData.job.name == 'mechanic')
check('you can\'t fire yourself', act(1, 'job', 'Fire', { citizenid = 'CHIEF' }).error == 'self')
check('you can\'t fire someone at your grade', act(1, 'job', 'Fire', { citizenid = 'OFFCHIEF2' }).error == 'cant_manage' and dbGroup('OFFCHIEF2', 'job').name == 'police')
r = act(1, 'job', 'Fire', { citizenid = 'SARGE' })
check('firing an online employee', r.ok and Sarge.PlayerData.job.name == 'unemployed' and lastNote(2).kind == 'error')
r = act(1, 'job', 'Fire', { citizenid = 'OFFLT' })
check('firing an offline employee', r.ok and dbGroup('OFFLT', 'job').name == 'unemployed' and dbGroup('OFFLT', 'job').grade.level == 0)
check('firing is logged', logs[#logs].args[2] == 'Fire')

-- an offline employee who logs in between the read and the write is changed live instead
offline('LATE', 'Jo', 'Late', 'police', 0)
MySQL.single.await = function(sql, p)
    local row = realSingle(sql, p)
    local saved = db.LATE
    join(9, 'LATE', 'Jo', 'Late', FAR, 'police', 0) -- logs in; their row is unchanged
    db.LATE = saved
    return row
end
r = act(1, 'job', 'Fire', { citizenid = 'LATE' })
MySQL.single.await = realSingle
check('a player who just logged in isn\'t overwritten in the database', r.error == 'changed' and dbGroup('LATE', 'job').name == 'police')
leave(9)

-- ── hiring ──
check('the hire list needs a boss (qb\'s getplayers answered anyone)', act(4, 'job', 'Nearby').error == 'not_boss' and #cb('qb-bossmenu:getplayers', 4) == 0)
local nearby = act(1, 'job', 'Nearby').players
local ids = {}
for _, p in ipairs(nearby) do ids[p.id] = true end
check('the hire list only has people close by, not yourself or your own staff', ids[4] and ids[2] and ids[3] and not ids[1] and not ids[5])
check('you can\'t hire someone far away (qb hired any player id)', act(1, 'job', 'Hire', { id = 5 }).error == 'no_player' and players[5].PlayerData.job.name == 'unemployed')
check('you can\'t hire yourself', act(1, 'job', 'Hire', { id = 1 }).error == 'no_player')
Sarge.Functions.SetJob('police', 2)
check('hiring an employee again is refused (qb reset them to grade 0)', act(1, 'job', 'Hire', { id = 2 }).error == 'already_member' and Sarge.PlayerData.job.grade.level == 2)
check('an id that isn\'t a player is refused', act(1, 'job', 'Hire', { id = 999 }).error == 'no_player')

r = act(1, 'job', 'Hire', { id = 4 })
check('hiring sends an offer', r.ok and M.Offers[4] and Civ.PlayerData.job.name == 'unemployed')
check('the offer reaches the player', sent[#sent].name == 'vanta-management:client:Offer' and sent[#sent].target == 4 and sent[#sent].args[1].label == 'Law Enforcement')
check('a second offer while one is open is refused', act(1, 'job', 'Hire', { id = 4 }).error == 'busy')
from(4, 'vanta-management:server:AnswerOffer', true)
check('accepting joins at the lowest grade', Civ.PlayerData.job.name == 'police' and Civ.PlayerData.job.grade.level == 0)
check('the offer is used up', M.Offers[4] == nil)
from(4, 'vanta-management:server:AnswerOffer', true)
check('accepting with no offer does nothing', lastNote(4).text == Lang:t('notify.no_offer'))

Civ.Functions.SetJob('unemployed', 0)
act(1, 'job', 'Hire', { id = 4 })
now = now + (Config.OfferTimeout + 1) * 1000
from(4, 'vanta-management:server:AnswerOffer', true)
check('an expired offer can\'t be accepted', Civ.PlayerData.job.name == 'unemployed')

act(1, 'job', 'Hire', { id = 4 })
from(4, 'vanta-management:server:AnswerOffer', false)
check('declining tells the boss', Civ.PlayerData.job.name == 'unemployed' and lastNote(1).text == Lang:t('notify.declined', { name = 'Riley Park' }))

act(1, 'job', 'Hire', { id = 4 })
Chief.Functions.SetJob('police', 3)
from(4, 'vanta-management:server:AnswerOffer', true)
check('an offer from someone who is no longer the boss fails', Civ.PlayerData.job.name == 'unemployed' and lastNote(4).text == Lang:t('notify.offer_gone'))
Chief.Functions.SetJob('police', 4)

act(1, 'job', 'Hire', { id = 4 })
pos[4] = FAR
from(4, 'vanta-management:server:AnswerOffer', true)
check('accepting from far away fails', Civ.PlayerData.job.name == 'unemployed')
pos[4] = near(2.5)

act(1, 'job', 'Hire', { id = 4 })
_G.source = 1 handlers.playerDropped() _G.source = nil
check('a boss leaving drops their offers', M.Offers[4] == nil)

Config.RequireConsent = false
from(1, 'qb-bossmenu:server:HireEmployee', 4)
check('without consent, qb\'s hire event hires on the spot (after the same checks)', Civ.PlayerData.job.name == 'police' and Civ.PlayerData.job.grade.level == 0)
Config.RequireConsent = true

-- ── rate limit ──
now = now + 5000
M.SetGrade(1, 'job', 'CIV', 1)
check('actions are rate limited', M.SetGrade(1, 'job', 'CIV', 2).error == 'slow' and Civ.PlayerData.job.grade.level == 1)

-- ── stash ──
check('a non-boss can\'t open the boss stash', act(2, 'job', 'Stash').error == 'not_boss' and #opened == 0)
r = act(1, 'job', 'Stash')
check('the boss opens the job\'s stash', r.ok and r.close and opened[1].id == 'boss_police' and opened[1].src == 1 and opened[1].data.slots == Config.Stash.slots)
pos[1] = FAR
from(1, 'qb-bossmenu:server:stash')
check('not from afar, nor through qb\'s event', #opened == 1)
pos[1] = near()

-- ── gangs ──
local GDESK = vector3(100, 100, 20)
Config.GangMenus.ballas = { GDESK }
Config.GangMenus.lostmc = { GDESK }
local G = join(10, 'GBOSS', 'Big', 'B', GDESK, 'unemployed', 0, 'ballas', 3)
G.PlayerData.job.onduty = false
local G2 = join(11, 'GKID', 'Lil', 'B', vector3(101, 100, 20), 'unemployed', 0, 'ballas', 0)
offline('GOFF', 'Off', 'B', 'unemployed', 0, 'ballas', 1)
offline('LOST1', 'Lost', 'One', 'unemployed', 0, 'lostmc', 0)
ov = act(10, 'gang', 'Overview')
byCid = {}
for _, e in ipairs(ov.employees or {}) do byCid[e.citizenid] = e end
check('gang bosses don\'t need to be on duty', ov.employees ~= nil)
check('gang members online and offline', byCid.GBOSS and byCid.GKID and byCid.GOFF and not byCid.LOST1)
check('the gang balance', ov.balance == 900)
check('a gang boss can\'t use the job menu', act(10, 'job', 'Overview').error == 'not_boss')
r = act(10, 'gang', 'SetGrade', { citizenid = 'GKID', grade = 2 })
check('gang promotion', r.ok and G2.PlayerData.gang.grade.level == 2)
r = act(10, 'gang', 'Fire', { citizenid = 'GOFF' })
check('gang kick offline', r.ok and dbGroup('GOFF', 'gang').name == 'none')
check('kicking someone from another gang is refused', act(10, 'gang', 'Fire', { citizenid = 'LOST1' }).error == 'not_member' and dbGroup('LOST1', 'gang').name == 'lostmc')
from(10, 'qb-gangmenu:server:FireMember', 'LOST1')
check('also through qb\'s gang event', dbGroup('LOST1', 'gang').name == 'lostmc')
r = act(10, 'gang', 'Stash')
check('the gang stash', r.ok and opened[#opened].id == 'boss_ballas')
check('a job boss can\'t use the gang menu', act(1, 'gang', 'Overview').error == 'not_boss')

-- ── money exports (thin wrappers over vanta-banking) ──
check('GetAccount gives the bank balance', export_GetAccount('police') == 5000 and export_GetGangAccount('ballas') == 900)
check('AddMoney goes to vanta-banking', export_AddMoney('police', 250, 'test') and bankAccounts.police == 5250)
check('RemoveMoney goes to vanta-banking', export_RemoveMoney('police', 250) and bankAccounts.police == 5000)
check('RemoveMoney won\'t overdraw', export_RemoveGangMoney('ballas', 5000) == false and bankAccounts.ballas == 900)
resources['vanta-banking'] = 'stopped'
check('without vanta-banking the exports are safe', export_GetAccount('police') == 0 and export_AddMoney('police', 1) == false)
check('and the menu shows no balance', act(1, 'job', 'Overview').balance == nil)
resources['vanta-banking'] = 'started'

-- ── every text key exists ──
for _, file in ipairs({ 'server/main.lua', 'server/compat.lua', 'client/main.lua' }) do
    local f = assert(io.open(file, 'rb'))
    local src = f:read('a')
    f:close()
    for key in src:gmatch("Lang:t%('([%w_%.]+)'") do
        if key:sub(-1) ~= '.' then check('English has ' .. key, Lang:t(key) ~= key) end
    end
    for key in src:gmatch("fail%('([%w_]+)'") do check('English has notify.' .. key, Lang:t('notify.' .. key) ~= 'notify.' .. key) end
    for key in src:gmatch("done%('([%w_]+)'") do check('English has notify.' .. key, Lang:t('notify.' .. key) ~= 'notify.' .. key) end
end
for _, key in ipairs({ 'not_boss', 'off_duty', 'too_far', 'cant_manage', 'slow', 'error' }) do
    check('English has notify.' .. key, Lang:t('notify.' .. key) ~= 'notify.' .. key)
end

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
