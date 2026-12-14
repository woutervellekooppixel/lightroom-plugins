--[[----------------------------------------------------------------------------
Crop & Roll Export - Make Crops: virtual copies of the selected photos with a
centered crop, ready to be moved by hand
Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

local LrApplication     = import 'LrApplication'
local LrApplicationView = import 'LrApplicationView'
local LrBinding         = import 'LrBinding'
local LrDialogs         = import 'LrDialogs'
local LrFunctionContext = import 'LrFunctionContext'
local LrPrefs           = import 'LrPrefs'
local LrTasks           = import 'LrTasks'
local LrView            = import 'LrView'

local Ratios = require 'Ratios'

local CROPS = {
  { key = '4x5',  w = 4,  h = 5,  title = '4x5 (portrait)',   default = true },
  { key = '9x16', w = 9,  h = 16, title = '9x16 (portrait)',  default = true },
  { key = '1x1',  w = 1,  h = 1,  title = '1x1 (square)',     default = false },
  { key = '16x9', w = 16, h = 9,  title = '16x9 (landscape)', default = false },
}
local ROTATED = { BC = true, DA = true, CB = true, AD = true }

local function hasRatio(photo, crop)
  local ratio, target = Ratios.of(photo), crop.w / crop.h
  return ratio ~= nil and math.abs(ratio - target) / target < 0.01
end

-- The crop of a photo in Lightroom's develop settings: CropLeft, CropTop and
-- CropRight, CropBottom are two opposite corners of the (straightened) crop, as
-- fractions of the photo as the camera stored it, before it is rotated upright.
-- Returns the largest centered crop with the new ratio inside the current one.
local function cropSettings(photo, crop)
  local settings = photo:getDevelopSettings()
  local full, shown = photo:getRawMetadata('dimensions'), photo:getRawMetadata('croppedDimensions')
  if not settings or not full or not shown then return nil end

  local left, top = settings.CropLeft or 0, settings.CropTop or 0
  local right, bottom = settings.CropRight or 1, settings.CropBottom or 1
  local angle = math.rad(settings.CropAngle or 0)
  local cos, sin = math.cos(angle), math.sin(angle)

  local width, height, ratio = shown.width, shown.height, crop.w / crop.h
  if ROTATED[settings.orientation] then width, height, ratio = height, width, 1 / ratio end

  -- Find how the numbers fit together: the crop they describe must have the size
  -- that Lightroom reports.
  local best
  for _, size in ipairs { { full.width, full.height }, { full.height, full.width } } do
    for _, sign in ipairs { 1, -1 } do
      local dx, dy = (right - left) * size[1], (bottom - top) * size[2]
      local w = dx * cos - sign * dy * sin
      local h = sign * dx * sin + dy * cos
      local off = math.abs(w - width) / width + math.abs(h - height) / height
      if not best or off < best.off - 1e-6 then best = { off = off, w = size[1], h = size[2], sign = sign } end
    end
  end
  if best.off > 0.02 then return nil end

  if width / height > ratio then width = height * ratio else height = width / ratio end
  local dx = width * cos + best.sign * height * sin
  local dy = -best.sign * width * sin + height * cos
  local x, y = (left + right) / 2, (top + bottom) / 2
  return {
    CropLeft = x - dx / best.w / 2, CropRight = x + dx / best.w / 2,
    CropTop = y - dy / best.h / 2, CropBottom = y + dy / best.h / 2,
    CropAngle = settings.CropAngle or 0,
    CropConstrainAspectRatio = true,
  }
end

-- Lightroom updates the dimensions a moment after the crop.
local function waitForRatio(photos, crop)
  local wrong
  for _ = 1, 25 do
    wrong = {}
    for _, photo in ipairs(photos) do
      if not hasRatio(photo, crop) then table.insert(wrong, photo) end
    end
    if #wrong == 0 then break end
    LrTasks.sleep(0.2)
  end
  return wrong
end

local function changeAll(catalog, crop, photos, change)
  catalog:withWriteAccessDo('Crop ' .. crop.key, function()
    for _, photo in ipairs(photos) do change(photo) end
  end, { timeout = 60 })
  return waitForRatio(photos, crop)
end

-- Returns the photos that did not get the ratio.
local function cropPhotos(catalog, crop, photos)
  local settings = {}
  for _, photo in ipairs(photos) do settings[photo] = cropSettings(photo, crop) end
  local wrong = changeAll(catalog, crop, photos, function(photo)
    if settings[photo] then photo:applyDevelopSettings(settings[photo], 'Crop ' .. crop.key) end
  end)
  -- Otherwise let Lightroom work out the crop, as in Quick Develop.
  if #wrong > 0 then
    wrong = changeAll(catalog, crop, wrong, function(photo)
      photo:quickDevelopCropAspect { w = crop.w, h = crop.h }
    end)
  end
  return wrong
end

-- The photo that a crop was made from.
local function masterOf(photo)
  return photo:getRawMetadata('isVirtualCopy') and photo:getRawMetadata('masterPhoto') or photo
end

local function alreadyCropped(photo, crop)
  if hasRatio(photo, crop) then return true end
  for _, copy in ipairs(masterOf(photo):getRawMetadata('virtualCopies') or {}) do
    if hasRatio(copy, crop) then return true end
  end
  return false
end

-- Virtual copies with another ratio than their original are crops themselves.
local function isCrop(photo)
  return photo:getRawMetadata('isVirtualCopy')
    and Ratios.classify(Ratios.of(photo)) ~= Ratios.classify(Ratios.of(masterOf(photo)))
end

-- Selects photos and checks that Lightroom did so: createVirtualCopies copies
-- whatever is selected.
local function select(catalog, photos)
  catalog:setSelectedPhotos(photos[1], photos)
  local wanted = {}
  for _, photo in ipairs(photos) do wanted[photo.localIdentifier] = true end
  for _ = 1, 15 do
    local selected, matches = catalog:getTargetPhotos(), true
    for _, photo in ipairs(selected) do matches = matches and wanted[photo.localIdentifier] end
    if matches and #selected == #photos then return true end
    LrTasks.sleep(0.2)
  end
  return false
end

local function askCrops(context, count)
  local f, prefs = LrView.osFactory(), LrPrefs.prefsForPlugin()
  local props = LrBinding.makePropertyTable(context)
  local rows = {
    bind_to_object = props,
    spacing = f:control_spacing(),
    f:static_text { title = string.format('Make a virtual copy of %d %s for:', count, count == 1 and 'photo' or 'photos') },
  }
  local function add(key, title, default)
    props[key] = prefs[key]
    if props[key] == nil then props[key] = default end
    table.insert(rows, f:checkbox { title = title, value = LrView.bind(key) })
  end
  for _, crop in ipairs(CROPS) do add('crop_' .. crop.key, crop.title, crop.default) end
  table.insert(rows, f:spacer { height = 4 })
  add('skipExisting', 'Skip photos that already have this crop', true)
  table.insert(rows, f:static_text {
    title = 'The crop is centered. The new copies are selected, so you can move the crops in Develop.',
    font = '<system/small>',
  })

  local answer = LrDialogs.presentModalDialog { title = 'Make Crops', contents = f:column(rows), actionVerb = 'Make Crops' }
  if answer ~= 'ok' then return nil end
  local chosen = {}
  prefs.skipExisting = props.skipExisting
  for _, crop in ipairs(CROPS) do
    prefs['crop_' .. crop.key] = props['crop_' .. crop.key]
    if props['crop_' .. crop.key] then table.insert(chosen, crop) end
  end
  return chosen, props.skipExisting
end

local function makeCrops(context)
  LrDialogs.attachErrorDialogToFunctionContext(context)
  local catalog = LrApplication.activeCatalog()
  if not catalog:getTargetPhoto() then
    LrDialogs.message('Make Crops', 'Select one or more photos first.')
    return
  end

  local photos = {}
  for _, photo in ipairs(catalog:getTargetPhotos()) do
    if not photo:getRawMetadata('isVideo') and not isCrop(photo) then table.insert(photos, photo) end
  end
  if #photos == 0 then
    LrDialogs.message('Make Crops', 'The selected photos are crops already. Select the original photos.')
    return
  end

  local crops, skipExisting = askCrops(context, #photos)
  if not crops or #crops == 0 then return end

  -- Virtual copies can only be made reliably in the Library grid.
  LrApplicationView.switchToModule('library')
  LrApplicationView.showView('grid')
  LrTasks.sleep(0.5)

  local made, wrong, skipped = {}, 0, 0
  for _, crop in ipairs(crops) do
    local todo = {}
    for _, photo in ipairs(photos) do
      if skipExisting and alreadyCropped(photo, crop) then
        skipped = skipped + 1
      else
        table.insert(todo, photo)
      end
    end
    if #todo > 0 then
      if not select(catalog, todo) then
        LrDialogs.message('Make Crops', 'Lightroom could not select the photos, so no '
          .. crop.key .. ' copies were made. Open the folder of these photos and try again.', 'warning')
        break
      end
      local copies = catalog:createVirtualCopies(crop.key)
      for _, copy in ipairs(copies) do table.insert(made, copy) end
      wrong = wrong + #cropPhotos(catalog, crop, copies)
    end
  end

  if #made > 0 then catalog:setSelectedPhotos(made[1], made) end
  if wrong > 0 then
    LrDialogs.message('Make Crops', string.format('%d of %d new copies could not be cropped. Crop these by hand.',
      wrong, #made), 'warning')
  else
    LrDialogs.showBezel(string.format('%d crops made%s', #made,
      skipped > 0 and string.format(', %d existed already', skipped) or ''), 4)
  end
end

LrFunctionContext.postAsyncTaskWithContext('Make Crops', makeCrops)
