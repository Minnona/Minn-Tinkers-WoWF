local _, addon = ...
local module = {}
addon.Questing = module
local events = CreateFrame("Frame")
local session, manual, rewardQuest, rewardTimer, selectingReward
local dialogueTimer
local initialized
local questInfo, blockedHandIns = {}, {}

-- Forever battleground quest IDs from QuestieDB's zone, questgiver and objective data.
local pvpQuests = {}
for _, id in ipairs({
    -- Alterac Valley
    5892, 5893, 6741, 6781, 6801, 6825, 6826, 6827, 6846, 6847, 6848, 6861,
    6862, 6881, 6901, 6941, 6942, 6943, 6982, 6985, 7001, 7002, 7026, 7027,
    7081, 7082, 7101, 7102, 7121, 7122, 7123, 7124, 7141, 7142, 7161, 7162,
    7163, 7164, 7165, 7166, 7167, 7168, 7169, 7170, 7171, 7172, 7181, 7202,
    7221, 7222, 7223, 7224, 7241, 7261, 7281, 7282, 7301, 7302, 7361, 7362,
    7363, 7364, 7365, 7366, 7367, 7368, 7381, 7382, 7385, 7386, 7401, 7402,
    7421, 7422, 7423, 7424, 7425, 7426, 7427, 7428, 8271, 8272, 8369, 8371,
    8375, 8383, 8385, 8387, 8388,
    -- Arathi Basin
    8080, 8081, 8105, 8114, 8115, 8120, 8121, 8122, 8123, 8124, 8154, 8155,
    8156, 8157, 8158, 8159, 8160, 8161, 8162, 8163, 8164, 8165, 8166, 8167,
    8168, 8169, 8170, 8171, 8260, 8261, 8262, 8263, 8264, 8265, 8297, 8298,
    8299, 8300, 8370, 8374, 8384, 8390, 8391, 8392, 8393, 8394, 8395, 8396,
    8397, 8398, 8436, 8437, 8438, 8439, 8440, 8441, 8442, 8443, 8565, 8566,
    -- Darkspear Islands
    98887, 98888, 98889, 98890, 98891, 98892, 98893, 98894, 98895, 98896, 98897,
    98898, 98899, 98900, 98901, 98902, 98903, 98904, 98905, 98906, 98907, 98908, 98910,
    98911, 98912, 98913, 98914, 98915, 98916, 98917, 98918, 98919,
    -- Warsong Gulch
    7788, 7789, 7863, 7864, 7865, 7866, 7867, 7868, 7871, 7872, 7873, 7874,
    7875, 7876, 7886, 7887, 7888, 7921, 7922, 7923, 7924, 7925, 8266, 8267,
    8268, 8269, 8289, 8290, 8291, 8292, 8293, 8294, 8295, 8296, 8367, 8368,
    8372, 8386, 8389, 8399, 8400, 8401, 8402, 8403, 8404, 8405, 8406, 8407,
    8408, 8426, 8427, 8428, 8429, 8430, 8431, 8432, 8433, 8434, 8435, 8567,
    8568, 8569, 8570,
}) do
    pvpQuests[id] = true
end

local battlegroundMarks = {
    [19322] = true,  -- Legacy Warsong Gulch
    [20558] = true,  -- Warsong Gulch
    [20559] = true,  -- Arathi Basin
    [20560] = true,  -- Alterac Valley
    [274895] = true, -- Darkspear Islands
}

local function CancelLookup()
    events:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
    if rewardTimer then rewardTimer:Cancel(); rewardTimer = nil end
end

local function CancelReward()
    rewardQuest = nil
    CancelLookup()
    if dialogueTimer then dialogueTimer:Cancel(); dialogueTimer = nil end
end

local function EndSessionIfClosed()
    C_Timer.NewTimer(0, function()
        local types = Enum.PlayerInteractionType
        if types and C_PlayerInteractionManager
            and C_PlayerInteractionManager.IsInteractingWithNpcOfType then
            if C_PlayerInteractionManager.IsInteractingWithNpcOfType(types.Gossip)
                or C_PlayerInteractionManager.IsInteractingWithNpcOfType(types.QuestGiver) then return end
        end
        if (QuestFrame and QuestFrame:IsShown()) or (GossipFrame and GossipFrame:IsShown()) then return end
        CancelReward()
        session, manual = nil, nil
        questInfo, blockedHandIns = {}, {}
    end)
end

local function Bypassed()
    if IsShiftKeyDown() then
        manual = true
        CancelReward()
    end
    return manual
end

local function BeginSession()
    if not session then
        session = true
        manual = IsShiftKeyDown()
    end
    return not Bypassed()
end

local function IsQuestID(id)
    return canaccessvalue(id) and type(id) == "number" and id > 0
end

local function IsCurrentQuest(id)
    local currentID = GetQuestID()
    return canaccessvalue(currentID) and currentID == id
end

local function Eligible(id, info)
    if not IsQuestID(id) or pvpQuests[id] then return false end
    local fieldOfHonor = id >= 96912 and id <= 96921  -- PvP Season Journey, weeks 1–10
    if not fieldOfHonor then
        local tag = C_QuestLog.GetQuestTagInfo(id)
        if not canaccessvalue(tag) or (tag and (not canaccessvalue(tag.tagID) or tag.tagID == Enum.QuestTag.PvP)) then
            return false
        end
    end
    info = info or questInfo[id]
    local repeatable = info and info.repeatable
    if repeatable == nil then repeatable = C_QuestLog.IsRepeatableQuest(id) end
    if not repeatable then return true end
    local frequency = info and info.frequency
    if not frequency then
        local index = C_QuestLog.GetLogIndexForQuestID(id)
        local logInfo = index and C_QuestLog.GetInfo(index)
        frequency = logInfo and logInfo.frequency
    end
    return frequency == Enum.QuestFrequency.Daily or frequency == Enum.QuestFrequency.Weekly
        or (IsCurrentQuest(id) and ((QuestIsDaily and QuestIsDaily()) or (QuestIsWeekly and QuestIsWeekly()))) or false
end

local function CanReadNonMarkRequirements()
    local count = GetNumQuestItems()
    if not canaccessvalue(count) or type(count) ~= "number" or count < 0 then return false end
    for index = 1, count do
        local link = GetQuestItemLink("required", index)
        if not canaccessvalue(link) or type(link) ~= "string" then return false end
        local itemID = tonumber(link:match("item:(%d+)"))
        if not itemID or battlegroundMarks[itemID] then return false end
    end
    return true
end

local function CanTurnIn(id)
    if not IsQuestID(id) or pvpQuests[id] or blockedHandIns[id] then return false end
    if not CanReadNonMarkRequirements() then
        -- The reward page may no longer list the items required on the progress page.
        blockedHandIns[id] = true
        return false
    end
    return Eligible(id)
end

local function UsingDialogueUI()
    return DUIQuestFrame and QuestFrame and not QuestFrame:IsEventRegistered("QUEST_COMPLETE")
end

local function QueueDialogueTurnIn(id)
    -- Dialogue UI may build its reward page after our QUEST_COMPLETE handler.
    dialogueTimer = C_Timer.NewTimer(0, function()
        dialogueTimer = nil
        if Bypassed() or not IsCurrentQuest(id) or not UsingDialogueUI() or not CanTurnIn(id) then return end

        local dialogue = DUIQuestFrame
        if not dialogue:IsShown() or dialogue.questID ~= id or dialogue.handler ~= "HandleQuestComplete" then return end
        if GetNumQuestChoices() > 1 or not GetQuestMoneyToGet or GetQuestMoneyToGet() ~= 0 then return end

        local button = dialogue.AcceptButton
        if button and button.type == "complete" and button:IsVisible() and button:IsEnabled() then
            button:Click("LeftButton")
        end
    end)
end

local function SelectReward(index)
    local rewards = QuestInfoFrame and QuestInfoFrame.rewardsFrame
    for _, button in ipairs(rewards and rewards.RewardButtons or {}) do
        if button.type == "choice" and button:GetID() == index and button:IsShown() then
            selectingReward = true
            QuestInfoItem_OnClick(button)
            selectingReward = false
            return true
        end
    end
    return false
end

local function FinishReward()
    if not rewardQuest or Bypassed() or not IsCurrentQuest(rewardQuest)
        or not (QuestFrame and QuestFrame:IsShown()) or not CanTurnIn(rewardQuest) then
        CancelReward()
        return
    end
    local settings = MinnTinkersWoWFDB.questing
    local count, best, bestValue = GetNumQuestChoices(), nil, -1
    if settings.autoTurnIn and count <= 1 then
        CancelReward()
        -- Blizzard selects a sole choice and preserves money-cost confirmations.
        QuestRewardCompleteButton_OnClick()
        return
    end
    if not settings.vendorReward then CancelReward(); return end
    if count > 0 then
        if count == 1 then
            best = 1
        else
            for index = 1, count do
                local _, _, quantity = GetQuestItemInfo("choice", index)
                local link = GetQuestItemLink("choice", index)
                local price = link and select(11, C_Item.GetItemInfo(link))
                if not price or not quantity then
                    events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
                    if not rewardTimer then
                        rewardTimer = C_Timer.NewTimer(3, CancelReward)
                    end
                    return
                end
                local value = price * quantity
                if value > bestValue then best, bestValue = index, value end
            end
        end
        if QuestInfoFrame.itemChoice ~= best and not SelectReward(best) then CancelReward(); return end
        -- Keep the suggestion alive when Blizzard rebuilds the reward buttons.
        CancelLookup()
        return
    end
    CancelReward()
end

function module.SetOption(key, value)
    MinnTinkersWoWFDB.questing[key] = value and true or false
    CancelReward()
end

function module.IsAvailable()
    return initialized == true
end

function module.Initialize()
    if not (C_GossipInfo and C_QuestLog and C_QuestLog.IsRepeatableQuest and C_Item
        and C_GossipInfo.GetAvailableQuests and C_GossipInfo.GetActiveQuests
        and C_GossipInfo.SelectAvailableQuest and C_GossipInfo.SelectActiveQuest
        and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetInfo and C_QuestLog.GetQuestTagInfo
        and Enum.QuestTag and Enum.QuestTag.PvP and GetNumQuestItems and GetQuestItemLink and canaccessvalue
        and C_Item.GetItemInfo and Enum.QuestFrequency and QuestInfoFrame and QuestInfoItem_OnClick
        and QuestInfo_ShowRewards and QuestRewardCompleteButton_OnClick
        and C_Timer and C_Timer.NewTimer) then return end
    initialized = true
    for _, event in ipairs({ "GOSSIP_SHOW", "GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_DETAIL",
        "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_FINISHED", "QUEST_ITEM_UPDATE", "MODIFIER_STATE_CHANGED",
        "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }) do
        events:RegisterEvent(event)
    end
    hooksecurefunc("QuestInfoItem_OnClick", function()
        if not selectingReward then CancelReward() end
    end)
    hooksecurefunc("QuestInfo_ShowRewards", function()
        if rewardQuest and not QuestInfoFrame.questLog then FinishReward() end
    end)
    events:SetScript("OnEvent", function(_, event)
        if event == "MODIFIER_STATE_CHANGED" then
            if session then Bypassed() end
            return
        elseif event == "QUEST_FINISHED" then
            CancelReward()
            EndSessionIfClosed()
            return
        elseif event == "GOSSIP_CLOSED" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
            if session then EndSessionIfClosed() end
            return
        elseif event == "QUEST_ITEM_UPDATE" or event == "GET_ITEM_INFO_RECEIVED" then
            -- Background item updates must not start a conversation or latch Shift.
            if rewardQuest then FinishReward() end
            return
        end
        local settings = MinnTinkersWoWFDB.questing
        if not (settings.autoAccept or settings.autoTurnIn or settings.vendorReward) or not BeginSession() then return end
        if event == "GOSSIP_SHOW" then
            local available, active = C_GossipInfo.GetAvailableQuests(), C_GossipInfo.GetActiveQuests()
            for _, info in ipairs(available) do
                if IsQuestID(info.questID) then questInfo[info.questID] = info end
            end
            for _, info in ipairs(active) do
                if IsQuestID(info.questID) then questInfo[info.questID] = info end
            end
            if settings.autoTurnIn then
                for _, info in ipairs(active) do
                    if info.isComplete and Eligible(info.questID, info) and not blockedHandIns[info.questID] then
                        C_GossipInfo.SelectActiveQuest(info.questID)
                        return
                    end
                end
            end
            if settings.autoAccept then
                for _, info in ipairs(available) do
                    if Eligible(info.questID, info) then
                        C_GossipInfo.SelectAvailableQuest(info.questID)
                        return
                    end
                end
            end
        elseif event == "QUEST_GREETING" then
            if settings.autoTurnIn then
                for index = 1, GetNumActiveQuests() do
                    local _, complete = GetActiveTitle(index)
                    local id = GetActiveQuestID(index)
                    if complete and Eligible(id) and not blockedHandIns[id] then
                        SelectActiveQuest(index)
                        return
                    end
                end
            end
            if settings.autoAccept then
                for index = 1, GetNumAvailableQuests() do
                    local _, frequency, repeatable, _, id = GetAvailableQuestInfo(index)
                    local info = { frequency = frequency, repeatable = repeatable }
                    if IsQuestID(id) then questInfo[id] = info end
                    if Eligible(id, info) then SelectAvailableQuest(index); return end
                end
            end
        elseif event == "QUEST_DETAIL" then
            CancelReward()
            if settings.autoAccept and Eligible(GetQuestID()) and not (QuestGetAutoAccept and QuestGetAutoAccept()) then AcceptQuest() end
        elseif event == "QUEST_PROGRESS" then
            CancelReward()
            if CanTurnIn(GetQuestID()) and settings.autoTurnIn and IsQuestCompletable()
                and (not UsingDialogueUI() or (GetQuestMoneyToGet and GetQuestMoneyToGet() == 0)) then CompleteQuest() end
        elseif event == "QUEST_COMPLETE" then
            CancelReward()
            local id = GetQuestID()
            if UsingDialogueUI() then
                if settings.autoTurnIn and CanTurnIn(id) then QueueDialogueTurnIn(id) end
            elseif (settings.autoTurnIn or settings.vendorReward) and IsQuestID(id) then
                rewardQuest = id
                FinishReward()
            end
        end
    end)
end
