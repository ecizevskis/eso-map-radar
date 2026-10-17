local getCurrentMapId = GetCurrentMapId
local getMapType = GetMapType
local getMapMeterCoefficient = MapRadarWorldScale.GetMeterCoefficient -- WorldScaleCalibrator.lua loads first

-- Localize global objects for better performance (UpdatePin runs per pin on every draw tick)
local MR = MapRadar -- MapRadar.lua loads first, so this is the final table
local callbackManager = CALLBACK_MANAGER
local zoStrformat = zo_strformat
local sqrt, min, max, abs, floor = math.sqrt, math.min, math.max, math.abs, math.floor
local atan2, asin, sin, cos, pi = math.atan2, math.asin, math.sin, math.cos, math.pi
local tableSort = table.sort
local CENTER = CENTER

MapRadarPinBase = {}

-- Meter coefficient of the current map, refreshed once per batch of pin updates instead of per pin
local meterCoefficient, isMeterCalibrated = 0.005, false

-- Pins to redraw while the player stands still (edge stacking easing, duplicate changes).
-- Weak keys, so disposed pins drop out on their own.
local dirtyPins = setmetatable({}, {__mode = "k"})

-- ========================================================================================
-- helper methods

local function getMeterCoefficient()

    -- Zone data, then calibrated value, then temporary approximation (see WorldScaleCalibrator)
    local coefficient, isCalibrated = getMapMeterCoefficient(getCurrentMapId())
    if coefficient ~= nil then
        return coefficient, isCalibrated
    end

    if getMapType() == MAPTYPE_SUBZONE then
        -- Default sub-zone coefficient
        return 0.00145, false
    end

    if getMapType() == MAPTYPE_ZONE then
        -- Default main zone coefficient
        return 0.0003, false
    end

    -- Default for any other smaller map (very imprecise as they usually are between 0.001 and 0.009)
    return 0.005, false
end

-- Call once before each batch of UpdatePin calls (draw tick, newly created pins)
function MapRadarPinBase.RefreshMeterCoefficient()
    meterCoefficient, isMeterCalibrated = getMeterCoefficient()
end

-- ========================================================================================
-- Edge stacking: pins clamped to the radar edge push each other outward instead of overlapping

local EDGE_STACK_MAX_ROWS = 3 -- how many of its own diameters a pin can be pushed off the edge
local EDGE_STACK_MAX_PASSES = 6 -- collision passes per pin (a push can land on the next placed pin)
local EDGE_STACK_EASE = 0.3 -- part of the remaining offset applied per draw tick
local TWO_PI = 2 * pi

-- Reused between passes to avoid table allocations
local edgePins = {}
local edgeBuckets = {} -- bearing bucket -> pins already placed in it
local edgeBucketSizes = {}

local hasEdgeOffsets = false

local function compareEdgePins(a, b)
    return a.edgeOrder < b.edgeOrder
end

local function collectEdgePins(pins, count)
    for _, radarPin in pairs(pins) do
        if radarPin.isOnEdge then
            count = count + 1
            edgePins[count] = radarPin

            -- Quest and group pins claim the edge first, the rest follow from the closest
            local distance = radarPin.distance
            radarPin.edgeOrder = radarPin.showAlways and distance - 1e9 or distance
        elseif radarPin.edgeTarget ~= 0 then
            radarPin.edgeTarget = 0
        end
    end
    return count
end

local function resetEdgeTargets(pins)
    for _, radarPin in pairs(pins) do
        if radarPin.edgeTarget ~= 0 then
            radarPin.edgeTarget = 0
            dirtyPins[radarPin] = true
        end
    end
end

-- Recomputes edge stacking offsets (edgeTarget) from the pin state of the last draw tick.
-- Overlaps depend only on bearing differences and distance order, not on camera heading,
-- so this runs on a slow loop and the draw loop just eases each pin towards its target.
function MapRadarPinBase.StackEdgePins()
    if not MR.modeSettings.stackEdgePins then
        if hasEdgeOffsets then
            resetEdgeTargets(MR.activePins)
            resetEdgeTargets(MR.customPinLayer)
            hasEdgeOffsets = false
        end
        return
    end

    local count = collectEdgePins(MR.activePins, 0)
    count = collectEdgePins(MR.customPinLayer, count)

    hasEdgeOffsets = false
    if count == 0 then
        return
    end

    local radius = MR.maxRadarDistance
    tableSort(edgePins, compareEdgePins)

    -- Bucket by bearing so each pin is only checked against placed pins with a similar bearing.
    -- Bucket width covers the widest overlap angle (largest pin on the edge; further out it only narrows).
    local maxSize = 0
    for i = 1, count do
        maxSize = max(maxSize, edgePins[i].scaledSize)
    end

    local bucketCount = 1
    if radius > maxSize then
        bucketCount = floor(TWO_PI / (2 * asin(maxSize / (2 * radius))))
        if bucketCount < 3 then
            bucketCount = 1 -- neighbour buckets would wrap onto each other
        end
    end
    local neighbourSpan = bucketCount > 1 and 1 or 0

    for b = 1, bucketCount do
        edgeBuckets[b] = edgeBuckets[b] or {}
        edgeBucketSizes[b] = 0
    end

    for i = 1, count do
        local radarPin = edgePins[i]
        local bearing = radarPin.bearing
        local ux, uy = sin(bearing), cos(bearing)
        local size = radarPin.scaledSize
        local maxOffset = EDGE_STACK_MAX_ROWS * size
        local bucket = floor((bearing + pi) / TWO_PI * bucketCount) % bucketCount + 1

        -- Slide along the bearing past every placed pin it overlaps, to the point where both just touch
        local r = radius
        local passes = 0
        local isMoved = true
        while isMoved and passes < EDGE_STACK_MAX_PASSES and r - radius < maxOffset do
            isMoved = false
            passes = passes + 1

            for offset = -neighbourSpan, neighbourSpan do
                local b = (bucket - 1 + offset) % bucketCount + 1
                local placed = edgeBuckets[b]

                for j = 1, edgeBucketSizes[b] do
                    local other = placed[j]
                    local ox, oy = other.edgeX, other.edgeY
                    local touchDistance = (size + other.scaledSize) * 0.5
                    local touchSquared = touchDistance * touchDistance
                    local ddx, ddy = r * ux - ox, r * uy - oy

                    if ddx * ddx + ddy * ddy + 0.01 < touchSquared then
                        local along = ux * ox + uy * oy
                        local acrossSquared = ox * ox + oy * oy - along * along
                        r = along + sqrt(max(0, touchSquared - acrossSquared))
                        isMoved = true
                    end
                end
            end
        end

        -- Pins that do not fit stay overlapping on the outermost row
        local target = r - radius
        if target > maxOffset then
            target = maxOffset
        end

        r = radius + target
        radarPin.edgeX = r * ux
        radarPin.edgeY = r * uy

        local bucketSize = edgeBucketSizes[bucket] + 1
        edgeBucketSizes[bucket] = bucketSize
        edgeBuckets[bucket][bucketSize] = radarPin

        if abs(target - radarPin.edgeTarget) > 0.5 then
            dirtyPins[radarPin] = true
        end
        if target ~= 0 then
            hasEdgeOffsets = true
        end
        radarPin.edgeTarget = target
    end

    -- Drop references so disposed pins are not kept alive until the next pass
    for i = 1, count do
        edgePins[i] = nil
    end
    for b = 1, bucketCount do
        local placed = edgeBuckets[b]
        for j = 1, edgeBucketSizes[b] do
            placed[j] = nil
        end
        edgeBucketSizes[b] = 0
    end
end

-- Draw tick while the player stands still: redraw only pins easing to a new edge offset or whose
-- duplicate state changed, until they settle
function MapRadarPinBase.UpdateDirtyPins(playerX, playerY, heading)
    for radarPin in pairs(dirtyPins) do
        if radarPin.texture == nil then
            dirtyPins[radarPin] = nil -- disposed
        else
            radarPin:UpdatePin(playerX, playerY, heading, true)
            if not radarPin.isOnEdge or abs(radarPin.edgeTarget - radarPin.edgeOffset) < 0.05 then
                dirtyPins[radarPin] = nil
            end
        end
    end
end

-- ========================================================================================
-- Duplicates: pins with the same looking icon closer than DUPLICATE_DISTANCE (e.g. one POI added by
-- several addons, or several quest conditions on one spot) are drawn once

local DUPLICATE_DISTANCE = 10 -- meters

-- Icons that look the same but come from different files: lowercase path part -> replacement
local ICON_ALIASES = {
    {"repeatablequest_", "quest_"} -- repeatableQuest_icon_door looks like quest_icon_door
}

-- Reused between passes to avoid table allocations
local iconKeys = {} -- texture path -> key shared by icons that look the same
local iconPins = {} -- icon key -> pins in range with it
local iconPinCounts = {}

local function getIconKey(texturePath)
    local key = iconKeys[texturePath]
    if key == nil then
        key = texturePath:lower()
        for _, alias in ipairs(ICON_ALIASES) do
            key = key:gsub(alias[1], alias[2])
        end
        iconKeys[texturePath] = key
    end
    return key
end

-- Which of two duplicates stays drawn: quest pointer, then always shown pins, then lower key (stable)
local function isPreferredDuplicate(a, b)
    local aPriority = (a.pointer and 2 or 0) + (a.showAlways and 1 or 0)
    local bPriority = (b.pointer and 2 or 0) + (b.showAlways and 1 or 0)
    if aPriority ~= bPriority then
        return aPriority > bPriority
    end

    local aKey, bKey = a.key, b.key
    if type(aKey) == type(bKey) then
        return aKey < bKey
    end
    return tostring(aKey) < tostring(bKey)
end

-- Marks isDuplicate on pins in range. Call after RefreshMeterCoefficient (pin positions are map coords).
function MapRadarPinBase.MarkDuplicates(pins)
    local maxDistance = MR.modeSettings.maxDistance

    -- Group pins in range by icon; out of range ones are hidden anyway
    for _, radarPin in pairs(pins) do
        if radarPin.showAlways or radarPin.distance <= maxDistance then
            local icon = getIconKey(radarPin.texturePath)
            local group = iconPins[icon]
            if group == nil then
                group = {}
                iconPins[icon] = group
            end
            local count = (iconPinCounts[icon] or 0) + 1
            iconPinCounts[icon] = count
            group[count] = radarPin

            radarPin.wasDuplicate = radarPin.isDuplicate
            radarPin.isDuplicate = false
        else
            radarPin.isDuplicate = false
        end
    end

    local thresholdSquared = DUPLICATE_DISTANCE * meterCoefficient
    thresholdSquared = thresholdSquared * thresholdSquared

    for icon, group in pairs(iconPins) do
        local count = iconPinCounts[icon]

        for i = 1, count - 1 do
            local a = group[i]
            if not a.isDuplicate then
                for j = i + 1, count do
                    local b = group[j]
                    if not b.isDuplicate then
                        local dx, dy = a.x - b.x, a.y - b.y
                        if dx * dx + dy * dy < thresholdSquared then
                            if isPreferredDuplicate(a, b) then
                                b.isDuplicate = true
                            else
                                a.isDuplicate = true
                                break
                            end
                        end
                    end
                end
            end
        end

        -- Show or hide changed pins even while the player stands still, and drop references
        -- so disposed pins are not kept alive until the next pass
        for i = 1, count do
            local radarPin = group[i]
            if radarPin.isDuplicate ~= radarPin.wasDuplicate then
                dirtyPins[radarPin] = true
            end
            group[i] = nil
        end
        iconPinCounts[icon] = 0
    end
end

-- ========================================================================================
-- MapRadarPinBase handling methods
function MapRadarPinBase:SetHidden(flag)
    -- Called on every draw tick, so only touch the controls when the state changes
    if self.isHidden == flag then
        return
    end
    self.isHidden = flag

    self.texture:SetHidden(flag)
    if self.label ~= nil then
        self.label:SetHidden(flag)
    end
    if self.pointer ~= nil then
        self.pointer:SetHidden(flag)
    end
end

function MapRadarPinBase:SetVisibility(isCalibrated)
    -- modeSettings is replaced on mode switch, so read it per call
    local modeSettings = MR.modeSettings
    local distance = self.distance

    -- Most pin types they should be visible only in certain range
    if not self.showAlways and distance > modeSettings.maxDistance then
        -- d(zo_strformat("Pin is not visible: <<1>>  <<2>> > <<3>>", self.key, self.distance, MapRadar.modeSettings.maxDistance))
        self:SetHidden(true)
        return false
    end

    -- Another pin with the same icon is drawn on this spot (see MarkDuplicates)
    if self.isDuplicate then
        self:SetHidden(true)
        return false
    end

    self:SetHidden(false)

    local minAlpha = modeSettings.minAlpha / 100
    local maxAlpha = modeSettings.maxAlpha / 100
    local zoomRange = modeSettings.zoomRange

    local alpha = maxAlpha
    if distance > zoomRange then
        alpha = max(minAlpha, maxAlpha - (distance - zoomRange) / zoomRange)
    end

    self.texture:SetAlpha(alpha)

    if self.pointer ~= nil then
        self.pointer:SetAlpha(alpha)
    end

    if self.label ~= nil then
        self.label:SetColor(1, 1, isCalibrated and 1 or 0, alpha)
    end
    return true
end

function MapRadarPinBase:SetPinDimensions(pinSize)
    -- MapRadar.pinSize changes on switching between modes, so need to reassign it while other different approach is found.
    -- Maybe this is not needed at all if every mode apply own scaling?
    self.size = pinSize or MR.pinSize
    local modeSettings = MR.modeSettings
    local minScale = modeSettings.minScale / 100
    local maxScale = modeSettings.maxScale / 100

    local distanceScale = max(minScale, maxScale - self.distance / modeSettings.zoomRange / 2)

    self.scaledSize = self.size * distanceScale
    self.texture:SetDimensions(self.scaledSize, self.scaledSize)
end

function MapRadarPinBase:ApplyTexture()
    local texture = "EsoUI/Art/MapPins/UI_Worldmap_pin_customDestination.dds" -- unknown pin

    -- Just in case check
    if self.animationTimeline then
        self.animationTimeline:Stop()
    end

    self.texture:SetTexture(texture)
    self.texturePath = texture
end

function MapRadarPinBase:ApplyTint()
    self.texture:SetColor(1, 1, 1, 1)
end

function MapRadarPinBase:UpdatePin(playerX, playerY, heading, hasPlayerMoved)

    if not hasPlayerMoved then
        return -- If nothing changed then skip update. 
    end

    local dx = self.x - playerX
    local dy = self.y - playerY

    self.distance = sqrt(dx * dx + dy * dy) / meterCoefficient

    -- Set visibility (hidden or transparency) and if not visible then stop processing further
    if not self:SetVisibility(isMeterCalibrated) then
        self.isOnEdge = false
        return
    end

    -- Zoom range (meters from the center to the radar edge) converts meters to UI units
    local maxRadarDistance = MR.maxRadarDistance
    local radarDistance = self.distance * maxRadarDistance / MR.modeSettings.zoomRange

    -- Beyond the radar edge pins are clamped to it and eased towards their edge stacking offset
    local isOnEdge = radarDistance > maxRadarDistance
    self.isOnEdge = isOnEdge
    if isOnEdge then
        local edgeOffset = self.edgeOffset + (self.edgeTarget - self.edgeOffset) * EDGE_STACK_EASE
        self.edgeOffset = edgeOffset
        radarDistance = maxRadarDistance + edgeOffset
    else
        self.edgeOffset = 0
    end

    -- Bearing on the map; edge stacking compares bearings, so it stays valid while the camera turns
    local bearing = atan2(-dx, -dy)
    self.bearing = bearing

    -- recalculate coordinates to apply rotation
    local angle = bearing - heading
    dx = radarDistance * -sin(angle)
    dy = radarDistance * -cos(angle)

    -- Resize pin
    self:SetPinDimensions()

    -- Reposition pin
    self.texture:ClearAnchors()
    self.texture:SetAnchor(CENTER, MR.playerPinTexture, CENTER, dx, dy)

    -- Pointer points only for quests (not affected by range)
    if self.pointer ~= nil then
        local showPointers = MR.modeSettings.showPointers
        self.pointer:SetHidden(not showPointers)

        if showPointers then
            self.pointer:SetTextureRotation(angle, 0.5, 1)
            if radarDistance < 64 then
                self.pointer:SetDimensions(8, radarDistance)
            end
        end
    end

    self:UpdateLabel()

    callbackManager:FireCallbacks("OnMapRadar_UpdatePin", self)
end

-- Show distance near pin (only while the pin is visible); subclasses override for extra label data
function MapRadarPinBase:UpdateLabel()
    if self.label ~= nil and MR.modeSettings.showDistance then
        self.label:SetText(zoStrformat("<<1>>", self.distance))
    end
end

-- ========================================================================================
-- ctor
function MapRadarPinBase:New(key, x, y, showPointer)
    local radarPin = {}
    setmetatable(radarPin, self)
    self.__index = self

    local texture, textureKey = MR.pinPool:AcquireObject()

    radarPin.texture = texture
    radarPin.textureKey = textureKey

    radarPin.key = key

    radarPin.x = x
    radarPin.y = y

    radarPin.isOnEdge = false
    radarPin.edgeOffset = 0
    radarPin.edgeTarget = 0
    radarPin.isDuplicate = false

    radarPin:ApplyTexture()
    radarPin:ApplyTint()

    local label, labelKey = MR.pinLabelPool:AcquireObject()
    label:SetAnchor(BOTTOMLEFT, radarPin.texture, BOTTOMRIGHT)
    radarPin.label = label
    radarPin.labelKey = labelKey

    if showPointer then
        local pointerTexture, pointerKey = MR.pointerPool:AcquireObject()
        pointerTexture:SetTexture("MapRadar/textures/pointer.dds")
        pointerTexture:SetAnchor(BOTTOM, MR.playerPinTexture, CENTER)
        pointerTexture:SetAlpha(0.5)
        pointerTexture:SetDimensions(8, 64)
        pointerTexture:SetHidden(true)
        radarPin.pointer = pointerTexture
        radarPin.pointerKey = pointerKey
    end

    callbackManager:FireCallbacks("OnMapRadar_NewPin", radarPin)

    return radarPin
end

-- ========================================================================================
-- deconstruct
function MapRadarPinBase:Dispose()

    callbackManager:FireCallbacks("OnMapRadar_RemovePin", self)

    if self.animationTimeline then
        self.animationTimeline:Stop()
        self.animationTimeline = nil
        self.animation = nil
    end

    self.texture:ClearAnchors()
    MR.pinPool:ReleaseObject(self.textureKey)
    self.textureKey = nil
    self.texture = nil

    if self.pointer ~= nil then
        self.pointer:ClearAnchors()
        MR.pointerPool:ReleaseObject(self.pointerKey)
        self.pointerKey = nil
        self.pointer = nil
    end

    if self.label ~= nil then
        self.label:SetText("")
        MR.pinLabelPool:ReleaseObject(self.labelKey)
        self.labelKey = nil
        self.label = nil
    end

    self.pin = nil
    self.distance = nil
    self.size = nil
    self.scaledSize = nil
end
