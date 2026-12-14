--[[----------------------------------------------------------------------------
Crop & Roll Export - aspect ratios, shared by the export and the crop command
Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

local Ratios = {}

-- Portrait and landscape versions share one folder (2x3 goes into 3x2 and so
-- on), except 16x9 and 9x16, which stay separate.
local BUCKETS = {
  ['3x2']  = 3/2,  ['2x3']  = 2/3,
  ['4x5']  = 4/5,  ['5x4']  = 5/4,
  ['16x9'] = 16/9, ['9x16'] = 9/16,
  ['1x1']  = 1,
  ['5x7']  = 5/7,  ['7x5']  = 7/5,
  ['4x3']  = 4/3,  ['3x4']  = 3/4,
}
local NORMALIZE = { ['2x3'] = '3x2', ['5x4'] = '4x5', ['7x5'] = '5x7', ['3x4'] = '4x3' }

Ratios.UNMATCHED = 'unmatched'
Ratios.TOLERANCE = 0.035 -- "Balanced"
-- Order in the dialogs.
Ratios.FOLDERS = { '3x2', '4x5', '1x1', '16x9', '9x16', '4x3', '5x7', Ratios.UNMATCHED }

-- Width / height of the photo as Lightroom exports it: after crop, crop angle
-- and rotation. Lightroom reports this as the photo's cropped dimensions.
-- (The crop values in the develop settings are fractions of the original
-- width and height, so they don't give the ratio on their own.)
function Ratios.of(photo)
  local dims = photo:getRawMetadata('croppedDimensions')
  if type(dims) == 'table' and (dims.width or 0) > 0 and (dims.height or 0) > 0 then
    return dims.width / dims.height
  end
  return photo:getRawMetadata('aspectRatio')
end

function Ratios.classify(ratio, tolerance)
  if not ratio or ratio <= 0 then return Ratios.UNMATCHED end
  local bestKey, bestDiff
  for key, target in pairs(BUCKETS) do
    local diff = math.abs(ratio - target) / target
    if not bestDiff or diff < bestDiff then bestDiff, bestKey = diff, key end
  end
  if bestKey and bestDiff <= (tolerance or Ratios.TOLERANCE) then
    return NORMALIZE[bestKey] or bestKey
  end
  return Ratios.UNMATCHED
end

return Ratios
