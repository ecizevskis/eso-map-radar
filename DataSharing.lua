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

CALLBACK_MANAGER:RegisterCallback(
    "OnMapRadarInitialized",
    function()
        -- Results already sent: mapId -> coefficient as sent
        if MapRadar.accountData.worldScaleDataSent == nil then
            MapRadar.accountData.worldScaleDataSent = {}
        end

        RemoveSentMapsMerged()
    end
)

MapRadarDataSharing = {
    MarkMapsSent = MarkMapsSent
}
