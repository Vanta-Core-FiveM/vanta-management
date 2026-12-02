-- vanta-management client: the boss-menu spots (vanta-target, or [E] prompts), the Vanta UI page, job
-- offers, and passing the page's requests to the server. The server checks every one of them (boss, duty,
-- where you stand, who the target is, which grade), so nothing here is trusted.

local Core = exports['vanta-core']:GetCoreObject()
RegisterNetEvent('Vanta:Client:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

local job, gang, onDuty = {}, {}, false
local isOpen, openKind = false, nil

local function refresh()
    local data = Core.Functions.GetPlayerData() or {}
    job, gang = data.job or {}, data.gang or {}
    onDuty = job.onduty == true
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function() SetTimeout(1000, refresh) end)
RegisterNetEvent('Vanta:Client:OnPlayerUnload', function() job, gang, onDuty = {}, {}, false end)
RegisterNetEvent('Vanta:Client:OnJobUpdate', function(value) job = value or {} onDuty = job.onduty == true end)
RegisterNetEvent('Vanta:Client:OnGangUpdate', function(value) gang = value or {} end)
RegisterNetEvent('Vanta:Client:SetDuty', function(duty) onDuty = duty == true end)
AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then refresh() end
end)

--- Only decides whether to show the option; the server checks again.
local function isBossOf(kind, name)
    local g = kind == 'job' and job or gang
    return g.name == name and g.isboss == true and (kind ~= 'job' or not Config.RequireDuty or onDuty)
end

-- ── Extra menu entries from other resources (qb-management's exports) ─────

local extra = { job = {}, gang = {} }
local nextId = 0

local function addItem(kind, data, id)
    if type(data) ~= 'table' then return nil end
    if not id then nextId = nextId + 1 id = nextId end
    extra[kind][id] = data
    return id
end

exports('AddBossMenuItem', function(data, id) return addItem('job', data, id) end)
exports('RemoveBossMenuItem', function(id) extra.job[id] = nil end)
exports('AddGangMenuItem', function(data, id) return addItem('gang', data, id) end)
exports('RemoveGangMenuItem', function(id) extra.gang[id] = nil end)

local function itemsFor(kind)
    local list = {}
    for id, item in pairs(extra[kind]) do
        list[#list + 1] = { id = id, header = tostring(item.header or ''), txt = tostring(item.txt or '') }
    end
    return list
end

-- ── The page ───────────────────────────────────────────────────────────────

local function texts(kind)
    local b = kind == 'job' and 'body.' or 'bodygang.'
    local t = {
        title = Lang:t((kind == 'job' and 'headers' or 'headersgang') .. '.bsm'),
        manage = Lang:t(b .. 'manage'), manageSub = Lang:t(b .. 'managed'),
        hire = Lang:t(b .. 'hire'), hireSub = Lang:t(b .. 'hired'),
        storage = Lang:t(b .. 'storage'), storageSub = Lang:t(b .. 'storaged'),
        outfits = Lang:t(b .. 'outfits'), outfitsSub = Lang:t(b .. 'outfitsd'),
        money = Lang:t(b .. 'money'), moneySub = Lang:t(b .. 'moneyd'),
        fire = Lang:t(b .. 'fireemp'), grade = Lang:t(b .. 'grade'), exit = Lang:t(b .. 'exit'),
    }
    for _, key in ipairs({ 'online', 'offline', 'set', 'confirm_fire', 'nobody', 'nobody_near', 'refresh', 'hire_one', 'bank_note', 'no_bank', 'more' }) do
        t[key] = Lang:t('ui.' .. key)
    end
    return t
end

local function call(kind, action, data)
    return Core.Functions.TriggerCallback('vanta-management:server:Action', kind, action, data or {})
end

local function close()
    if not isOpen then return end
    isOpen, openKind = false, nil
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
end

local function open(kind)
    if isOpen or (kind ~= 'job' and kind ~= 'gang') then return end
    local overview = call(kind, 'Overview')
    if type(overview) ~= 'table' or overview.error then
        return Core.Functions.Notify((type(overview) == 'table' and overview.message) or Lang:t('notify.error'), 'error')
    end
    isOpen, openKind = true, kind
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'open', data = overview, text = texts(kind), items = itemsFor(kind) })
end

RegisterNetEvent('vanta-management:client:OpenMenu', function(kind) open(kind == 'gang' and 'gang' or 'job') end)
-- qb-management's events, which other resources trigger to open the menu
RegisterNetEvent('qb-bossmenu:client:OpenMenu', function() open('job') end)
RegisterNetEvent('qb-gangmenu:client:OpenMenu', function() open('gang') end)

RegisterNUICallback('close', function(_, cb)
    close()
    cb('ok')
end)

RegisterNUICallback('action', function(data, cb)
    local kind = openKind
    if not kind or type(data) ~= 'table' or type(data.action) ~= 'string' then return cb({ error = 'error', message = Lang:t('notify.error') }) end
    local result = call(kind, data.action, type(data.data) == 'table' and data.data or {})
    if type(result) == 'table' and result.close then close() end
    cb(result or { error = 'error', message = Lang:t('notify.error') })
end)

RegisterNUICallback('wardrobe', function(_, cb)
    close()
    cb('ok')
    if GetResourceState('vanta-clothing') == 'started' then
        TriggerEvent('vanta-clothing:client:openOutfitMenu')
    else
        TriggerEvent('qb-clothing:client:openOutfitMenu')
    end
end)

-- An entry another resource added: run its event, as qb-menu would have
RegisterNUICallback('item', function(data, cb)
    local item = openKind and type(data) == 'table' and extra[openKind][tonumber(data.id) or data.id]
    close()
    cb('ok')
    local params = item and item.params
    if type(params) ~= 'table' or type(params.event) ~= 'string' then return end
    if params.isServer then TriggerServerEvent(params.event, params.args) else TriggerEvent(params.event, params.args) end
end)

RegisterNUICallback('vantaAccent', function(_, cb)
    cb({ accent = exports['vanta-core']:GetUIAccent() })
end)

-- ── Job / gang offers ──────────────────────────────────────────────────────
-- Someone's boss offered you a place. Y accepts; letting it run out declines.

local offer = nil

RegisterNetEvent('vanta-management:client:Offer', function(data)
    if type(data) ~= 'table' then return end
    local seconds = math.max(1, math.min(120, tonumber(data.seconds) or 30))
    local mine = { expires = GetGameTimer() + seconds * 1000 }
    offer = mine
    SendNUIMessage({ action = 'offer', show = true, seconds = seconds,
        text = Lang:t('ui.offer', { from = tostring(data.from or ''), label = tostring(data.label or '') }), keys = Lang:t('ui.offer_keys') })
    CreateThread(function()
        while offer == mine and GetGameTimer() < mine.expires do
            if IsControlJustPressed(0, 246) then -- Y
                TriggerServerEvent('vanta-management:server:AnswerOffer', true)
                break
            end
            Wait(0)
        end
        if offer == mine then
            offer = nil
            SendNUIMessage({ action = 'offer', show = false })
        end
    end)
end)

-- ── Boss-menu spots ────────────────────────────────────────────────────────

local function spots()
    local list = {}
    for kind, menus in pairs({ job = Config.BossMenus, gang = Config.GangMenus }) do
        for name, coords in pairs(menus) do
            for i, c in ipairs(coords) do
                if c.x ~= 0 or c.y ~= 0 then -- skip unset placeholders
                    list[#list + 1] = { kind = kind, name = name, coords = c, id = ('vanta_%smenu_%s_%d'):format(kind, name, i) }
                end
            end
        end
    end
    return list
end

CreateThread(function()
    if Config.UseTarget then
        while GetResourceState('vanta-target') ~= 'started' do Wait(100) end -- target points need it running
        for _, spot in ipairs(spots()) do
            exports['vanta-target']:AddCircleZone(spot.id, spot.coords, 0.5, { name = spot.id, debugPoly = false, useZ = true }, {
                options = { {
                    icon = spot.kind == 'job' and 'fas fa-briefcase' or 'fas fa-users',
                    label = Lang:t(spot.kind == 'job' and 'target.label' or 'targetgang.label'),
                    action = function() CreateThread(function() open(spot.kind) end) end,
                    canInteract = function() return isBossOf(spot.kind, spot.name) end,
                } },
                distance = 2.5,
            })
        end
        return
    end

    -- [E] prompts
    local here = nil
    for _, spot in ipairs(spots()) do
        local c = spot.coords
        Zones.AddBox(c, 2.5, 2.5, { minZ = c.z - 2.0, maxZ = c.z + 2.0 },
            function() here = spot end,
            function() if here == spot then here = nil end end)
    end
    local shown = false
    while true do
        local show = here ~= nil and not isOpen and isBossOf(here.kind, here.name)
        if show ~= shown then
            shown = show
            if show then
                exports['vanta-core']:DrawText(Lang:t(here.kind == 'job' and 'drawtext.label' or 'drawtextgang.label'), 'left')
            else
                exports['vanta-core']:HideText()
            end
        end
        if show then
            if IsControlJustReleased(0, 38) then
                exports['vanta-core']:HideText()
                shown = false
                open(here.kind)
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and isOpen then SetNuiFocus(false, false) end
end)
