local _, addon = ...
local module = {}
addon.LootRollCounts = module

local events = CreateFrame("Frame")
local frames = {}
local buttons = {"NeedButton", "GreedButton", "PassButton"}
local historyEvents = {"LOOT_HISTORY_UPDATE_DROP", "LOOT_HISTORY_UPDATE_ENCOUNTER", "LOOT_HISTORY_CLEAR_HISTORY"}
local startTolerance = 5 -- seconds; the roll timer and history arrive separately
local listening, available = false, false
local pendingRefresh

local function Read(value, kind)
    if canaccessvalue(value) and type(value) == kind then return value end
end

local function ItemKey(link)
    link = Read(link, "string")
    if link then
        return link:match("|H([^|]+)|h") or link:match("^([%a]+:.+)$")
    end
end

local function IsOpenDrop(drop)
    if not (canaccessvalue(drop.winner) and canaccessvalue(drop.allPassed)) then return nil end
    return drop.winner == nil and not drop.allPassed
end

local function SetCount(label, count)
    local text = count > 0 and tostring(count) or ""
    if label:GetText() ~= text then label:SetText(text) end
end

local function ShowCounts(frame, state, need, greed, pass)
    if not state.labels then
        if need + greed + pass == 0 then return end
        state.labels = {}
        for index, key in ipairs(buttons) do
            local button = frame.LootButtonContainer[key]
            local label = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
            label:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
            label:SetTextColor(1, 1, 1)
            state.labels[index] = label
        end
    end
    SetCount(state.labels[1], need)
    SetCount(state.labels[2], greed)
    SetCount(state.labels[3], pass)
end

local function ShowDrop(frame, state, drop)
    local choices = drop and IsOpenDrop(drop) and Read(drop.rollInfos, "table")
    local need, greed, pass = 0, 0, 0
    local rollState = Enum.EncounterLootDropRollState
    if choices then
        for _, info in ipairs(choices) do
            local entry = Read(info, "table")
            local choice = entry and Read(entry.state, "number")
            if choice == nil then
                ShowCounts(frame, state, 0, 0, 0)
                return
            elseif choice == rollState.NeedMainSpec or choice == rollState.NeedOffSpec then
                need = need + 1
            elseif choice == rollState.Greed then
                greed = greed + 1
            elseif choice == rollState.Pass then
                pass = pass + 1
            end
        end
    end
    ShowCounts(frame, state, need, greed, pass)
end

local function FindMatches()
    local now = Read(C_LootHistory.GetLootHistoryTime(), "number")
    local active = Read(GetActiveLootRollIDs(), "table")
    if not now or not active or #active == 0 then return end

    -- Include queued rolls as well as visible ones when checking for duplicates.
    local byID, byItem = {}, {}
    for _, id in ipairs(active) do
        id = Read(id, "number")
        if not id then return end
        local item = ItemKey(GetLootRollItemLink(id))
        if not item then return end
        local roll = {item = item, matches = 0}
        local duration = Read(C_Loot.GetLootRollDuration(id), "number")
        local left = Read(GetLootRollTimeLeft(id), "number")
        if duration and duration > 0 and left and left >= 0 and left <= duration + 1000 then
            roll.started = now - (duration - left) / 1000
        end
        byID[id] = roll
        if not byItem[item] then byItem[item] = {} end
        local group = byItem[item]
        group[#group + 1] = roll
    end

    local encounters = Read(C_LootHistory.GetAllEncounterInfos(), "table")
    if not encounters then return end
    for _, encounter in ipairs(encounters) do
        encounter = Read(encounter, "table")
        local encounterID = encounter and Read(encounter.encounterID, "number")
        if not encounterID then return end
        local drops = C_LootHistory.GetSortedDropsForEncounter(encounterID)
        if not canaccessvalue(drops) then return end
        if type(drops) == "table" then
            for _, drop in ipairs(drops) do
                drop = Read(drop, "table")
                if not drop then return end
                local item = ItemKey(drop.itemHyperlink)
                local group = byItem[item]
                if group then
                    local open = IsOpenDrop(drop)
                    if open ~= false then
                        local started = Read(drop.startTime, "number")
                        local key = Read(drop.lootListKey, "number")
                        local matchingRoll, matches = nil, 0
                        for _, roll in ipairs(group) do
                            if not roll.started or not started or math.abs(roll.started - started) <= startTolerance then
                                roll.matches = roll.matches + 1
                                matchingRoll, matches = roll, matches + 1
                            end
                        end
                        if matches == 1 and matchingRoll.started and started and key and open then
                            matchingRoll.encounterID, matchingRoll.key, matchingRoll.drop = encounterID, key, drop
                        end
                    end
                elseif not item and IsOpenDrop(drop) ~= false then
                    return -- An unreadable active drop could be another copy.
                end
            end
        end
    end
    return byID
end

local function WatchHistory(enabled)
    if listening == enabled then return end
    listening = enabled
    if enabled then
        for _, event in ipairs(historyEvents) do events:RegisterEvent(event) end
    else
        events:UnregisterAllEvents()
    end
end

local function Refresh()
    if pendingRefresh then
        pendingRefresh:Cancel()
        pendingRefresh = nil
    end
    local shown = false
    if MinnTinkersWoWFDB.showLootRollCounts then
        for frame in pairs(frames) do
            if frame:IsVisible() then shown = true; break end
        end
    end
    WatchHistory(shown)
    local matches = shown and FindMatches()
    for frame, state in pairs(frames) do
        local id = matches and frame:IsVisible() and Read(frame.rollID, "number")
        local roll = id and matches[id]
        local resolved = roll and roll.matches == 1 and roll.drop
        state.item = roll and roll.item
        state.encounterID = resolved and roll.encounterID or nil
        state.key = resolved and roll.key or nil
        ShowDrop(frame, state, resolved)
    end
end

local function OnDropChanged(encounterID, key)
    local drop = Read(C_LootHistory.GetSortedInfoForDrop(encounterID, key), "table")
    local item = drop and ItemKey(drop.itemHyperlink)
    for frame, state in pairs(frames) do
        if frame:IsVisible() and state.encounterID == encounterID and state.key == key
            and item and item == state.item and IsOpenDrop(drop) == true then
            ShowDrop(frame, state, drop)
            return
        end
    end
    for frame, state in pairs(frames) do
        if frame:IsVisible() and (not item or not state.item or item == state.item) then
            Refresh()
            return
        end
    end
end

events:SetScript("OnEvent", function(_, event, encounterID, key)
    if event == "LOOT_HISTORY_UPDATE_DROP" and Read(encounterID, "number") and Read(key, "number") then
        OnDropChanged(encounterID, key)
    elseif event == "LOOT_HISTORY_UPDATE_ENCOUNTER" then
        if not pendingRefresh then
            pendingRefresh = C_Timer.NewTimer(0, function()
                pendingRefresh = nil
                Refresh()
            end)
        end
    else
        Refresh()
    end
end)

function module.IsAvailable()
    return available == true
end

function module.SetEnabled(enabled)
    MinnTinkersWoWFDB.showLootRollCounts = enabled == true
    if available then Refresh() end
end

function module.Initialize()
    if available or not (C_LootHistory and C_LootHistory.GetLootHistoryTime and C_LootHistory.GetAllEncounterInfos
        and C_LootHistory.GetSortedDropsForEncounter and C_LootHistory.GetSortedInfoForDrop
        and C_Loot and C_Loot.GetLootRollDuration and GetActiveLootRollIDs and GetLootRollTimeLeft
        and GetLootRollItemLink and canaccessvalue and Enum.EncounterLootDropRollState
        and C_Timer and C_Timer.NewTimer) then return end

    for index = 1, 4 do
        local frame = _G["GroupLootFrame" .. index]
        local container = frame and frame.LootButtonContainer
        if container and container.NeedButton and container.GreedButton and container.PassButton then
            frames[frame] = {}
            frame:HookScript("OnShow", Refresh)
            frame:HookScript("OnHide", Refresh)
        end
    end
    available = next(frames) ~= nil
    if available then Refresh() end
end
