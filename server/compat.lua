-- qb-management's names, for resources and old menus that still use them. Every one goes through the same
-- checks as the Vanta menu (server/main.lua). The job name a client used to send is ignored: the menu is
-- always for the caller's own job or gang.

local M = Management

local function report(src, result)
    if result and result.message then Core.Functions.Notify(src, result.message, result.ok and 'success' or 'error') end
end

--- qb-management's employee list shape.
local function qbEmployees(src, kind)
    local overview = M.Overview(src, kind)
    local list = {}
    for _, e in ipairs(overview.employees or {}) do
        list[#list + 1] = { empSource = e.citizenid, grade = { level = e.grade, name = e.gradeName }, isboss = e.isboss, name = e.name }
    end
    return list
end

local function qbNearby(src, kind)
    local list = {}
    for _, p in ipairs(M.Nearby(src, kind).players or {}) do
        list[#list + 1] = { id = p.id, name = p.name, sourceplayer = p.id }
    end
    return list
end

for kind, prefix in pairs({ job = 'qb-bossmenu', gang = 'qb-gangmenu' }) do
    Core.Functions.CreateCallback(prefix .. ':server:GetEmployees', function(source, cb) cb(qbEmployees(source, kind)) end)
    Core.Functions.CreateCallback(prefix .. ':getplayers', function(source, cb) cb(qbNearby(source, kind)) end)

    RegisterNetEvent(prefix .. ':server:stash', function()
        local src = source
        local result = M.Stash(src, kind)
        if not result.ok then report(src, result) end
    end)

    RegisterNetEvent(prefix .. ':server:GradeUpdate', function(data)
        local src = source
        if type(data) ~= 'table' then return end
        report(src, M.SetGrade(src, kind, data.cid, data.grade)) -- data.gradename is no longer used
    end)
end

RegisterNetEvent('qb-bossmenu:server:FireEmployee', function(cid) local src = source report(src, M.Fire(src, 'job', cid)) end)
RegisterNetEvent('qb-gangmenu:server:FireMember', function(cid) local src = source report(src, M.Fire(src, 'gang', cid)) end)
RegisterNetEvent('qb-bossmenu:server:HireEmployee', function(id) local src = source report(src, M.Hire(src, 'job', id)) end)
RegisterNetEvent('qb-gangmenu:server:HireMember', function(id) local src = source report(src, M.Hire(src, 'gang', id)) end)

-- ── Money exports ──────────────────────────────────────────────────────────
-- Older qb-management kept society money itself. In Vanta Core it is the job's / gang's account in
-- vanta-banking, so these pass straight through (server side only; vanta-banking won't overdraw).

local function bank()
    return GetResourceState('vanta-banking') == 'started' and exports['vanta-banking'] or nil
end

local function balance(name)
    local b = bank()
    return b and (tonumber(b:GetAccountBalance(name)) or 0) or 0
end

local function add(name, amount, reason)
    local b = bank()
    return b ~= nil and b:AddMoney(name, amount, reason or 'vanta-management') == true
end

local function remove(name, amount, reason)
    local b = bank()
    return b ~= nil and b:RemoveMoney(name, amount, reason or 'vanta-management') == true
end

exports('GetAccount', balance)
exports('GetGangAccount', balance)
exports('GetAccountBalance', balance)
exports('AddMoney', add)
exports('AddGangMoney', add)
exports('RemoveMoney', remove)
exports('RemoveGangMoney', remove)
