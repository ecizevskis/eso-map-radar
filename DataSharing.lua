-- ==================================================================================================
-- Sharing measured map data with the author (opt-in "Share map data" setting)

-- Records maps whose results were sent: sentValues is mapId -> coefficient exactly as sent, so a map
-- measured again with a different value can be told apart from one already sent
local function MarkMapsSent(sentValues)
    local sent = MapRadar.accountData.worldScaleDataSent
    for mapId, coefficient in pairs(sentValues) do
        sent[mapId] = coefficient
    end
end

-- Maps listed in Autoscaled.lua ship a zone data value measured by players, so the results sent for
-- them have been merged and need no more tracking.
-- In a later release ZoneData.lua will hold this itself and Autoscaled.lua will be gone; this check
-- will then read zone data instead.
local function RemoveSentMapsMerged()
    local sent = MapRadar.accountData.worldScaleDataSent
    local removed = 0

    for mapId in pairs(sent) do
        if MapRadarAutoscaled[mapId] ~= nil then
            sent[mapId] = nil
            removed = removed + 1
        end
    end

    if removed > 0 then
        MapRadar.debug("[Sharing] Removed <<1>> sent maps now merged into zone data", removed)
    end
end

-- ==================================================================================================
-- Asking the player once whether to share (popup 2 seconds after a loading screen)

local SHARE_ASK_DIALOG = "MAPRADAR_SHARE_ASK"
local SHARE_ASK_EVENT_NAMESPACE = "MapRadar_ShareAsk"
local SHARE_ASK_DELAY_MS = 2000

local isAskScheduled = false
local isAskShown = false

-- Any answer, including closing the dialog without one, means the player was asked and is never asked again
local function RecordShareAnswer(share)
    MapRadar.accountData.shareCalibrationData = share
    MapRadar.accountData.shareAsked = true
    EVENT_MANAGER:UnregisterForEvent(SHARE_ASK_EVENT_NAMESPACE, EVENT_PLAYER_ACTIVATED)
end

-- No popups mid-fight or in group content: not in combat, a dungeon or trial, Cyrodiil, Imperial City
-- or a battleground
local function IsSafeToAsk()
    local busy =
        IsUnitInCombat("player") or IsUnitInDungeon("player") or IsPlayerInRaid() or IsPlayerInAvAWorld() or
        IsActiveWorldBattleground()
    return not busy
end

local function AskToShare()
    isAskScheduled = false

    local accountData = MapRadar.accountData
    if accountData.shareAsked or isAskShown then
        return
    end

    -- Turned on by the player already (settings or /mr share), which answers the question
    if accountData.shareCalibrationData then
        RecordShareAnswer(true)
        return
    end

    -- Not a good moment: try again after the next loading screen
    if not IsSafeToAsk() then
        return
    end

    isAskShown = true
    ZO_Dialogs_ShowPlatformDialog(SHARE_ASK_DIALOG)
end

local function OnPlayerActivated()
    if not isAskScheduled and not MapRadar.accountData.shareAsked then
        isAskScheduled = true
        zo_callLater(AskToShare, SHARE_ASK_DELAY_MS)
    end
end

ZO_Dialogs_RegisterCustomDialog(
    SHARE_ASK_DIALOG,
    {
        -- Without it the dialog doesn't show in gamepad mode
        gamepadInfo = {dialogType = GAMEPAD_DIALOGS.BASIC},
        canQueue = true,
        title = {text = "Help improve MapRadar?"},
        mainText = {
            text = "Hello, and thank you for using MapRadar!\n\nThis version adds automatic scaling for maps that are missing data. At first it measures all maps, to double-check the results.\n\nWould you like to help by sharing them?\n\nIf you agree, your results, once collected, will be sent periodically to the author by in-game mail when you open your mailbox. You can turn this off any time with /mr share or in the options.\n\nThanks in advance!"
        },
        buttons = {
            {
                text = "Agree to share",
                keybind = "DIALOG_PRIMARY",
                callback = function()
                    RecordShareAnswer(true)
                end
            },
            {
                text = "No thanks",
                keybind = "DIALOG_NEGATIVE",
                callback = function()
                    RecordShareAnswer(false)
                end
            }
        },
        -- Closed without a button: counts as asked, with sharing off. Skipped once a button answered,
        -- in case the game calls this on every close
        noChoiceCallback = function()
            if not MapRadar.accountData.shareAsked then
                RecordShareAnswer(false)
            end
        end
    }
)

CALLBACK_MANAGER:RegisterCallback(
    "OnMapRadarInitialized",
    function()
        -- Results already sent: mapId -> coefficient as sent
        if MapRadar.accountData.worldScaleDataSent == nil then
            MapRadar.accountData.worldScaleDataSent = {}
        end

        RemoveSentMapsMerged()

        if not MapRadar.accountData.shareAsked then
            EVENT_MANAGER:RegisterForEvent(SHARE_ASK_EVENT_NAMESPACE, EVENT_PLAYER_ACTIVATED, OnPlayerActivated)
        end
    end
)

CALLBACK_MANAGER:RegisterCallback(
    "OnMapRadarSlashCommand",
    function(args)
        -- For testing the popup: back to "never asked" with sharing off (sharing on would skip the question),
        -- then reload so it shows again a few seconds after the loading screen
        if args == "resetask" then
            MapRadar.accountData.shareAsked = false
            MapRadar.accountData.shareCalibrationData = false
            ReloadUI("ingame")
        end
    end
)

MapRadarDataSharing = {
    MarkMapsSent = MarkMapsSent
}
