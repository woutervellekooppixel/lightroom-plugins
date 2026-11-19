--[[----------------------------------------------------------------------------
Crop & Roll Export - by Wouter Vellekoop

Lightroom Classic export service that sorts exported photos into folders by
aspect ratio: 3x2, 4x5, 1x1, 16x9, 9x16, 4x3, 5x7 and "unmatched".

Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

local LrFileUtils     = import 'LrFileUtils'
local LrPathUtils     = import 'LrPathUtils'
local LrLogger        = import 'LrLogger'
local LrProgressScope = import 'LrProgressScope'
local LrTasks         = import 'LrTasks'
local LrDialogs       = import 'LrDialogs'
local LrView          = import 'LrView'
local LrShell         = import 'LrShell'

local PLUGIN_NAME = 'Crop & Roll Export'

-- Debug logging is off by default. When it is turned on in the export dialog,
-- export details (file names, ratios, folders) are written to
-- Documents/LrClassicLogs/CropAndRollExport.log
local logger = LrLogger('CropAndRollExport')
local loggerEnabled = false
local debugLogging = false

local function enableLoggerIfNeeded()
  if loggerEnabled then return end
  logger:enable('logfile')
  loggerEnabled = true
end

local function logInfo(message)
  if not debugLogging then return end
  enableLoggerIfNeeded()
  logger:info(message)
end

local function logWarn(message)
  if not debugLogging then return end
  enableLoggerIfNeeded()
  logger:warn(message)
end

local exportServiceProvider = {}

-- ===== Ratios =====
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
local UNMATCHED = 'unmatched'

-- ===== File types =====
-- Rendered formats that Lightroom Classic can export.
local IMAGE_EXTENSIONS = {
  jpg = true, jpeg = true, png = true, tif = true, tiff = true, psd = true, psb = true,
  dng = true, heic = true, heif = true, avif = true, jxl = true, webp = true,
}
-- Camera raw files, exported with Image Format: Original. Lightroom writes an
-- XMP sidecar with the develop settings next to these.
local RAW_EXTENSIONS = {
  ['3fr'] = true, arw = true, cr2 = true, cr3 = true, crw = true, dcr = true, erf = true,
  fff = true, gpr = true, iiq = true, kdc = true, mef = true, mos = true, mrw = true,
  nef = true, nrw = true, orf = true, pef = true, raf = true, raw = true, rw2 = true,
  rwl = true, sr2 = true, srf = true, srw = true, x3f = true,
}

-- ===== Settings =====
local DEFAULTS = {
  tolerance               = 0.035, -- "Balanced"
  addSuffix               = true,
  preserveStructure       = false,
  useSourceFolderAsTarget = false,
  openAfterExport         = false,
  openAppName             = '',    -- empty: the default app for the file type
  debugLogging            = false,
}

-- Saved with each export preset.
exportServiceProvider.exportPresetFields = {
  { key = 'tolerance',               default = DEFAULTS.tolerance },
  { key = 'addSuffix',               default = DEFAULTS.addSuffix },
  { key = 'preserveStructure',       default = DEFAULTS.preserveStructure },
  { key = 'useSourceFolderAsTarget', default = DEFAULTS.useSourceFolderAsTarget },
  { key = 'openAfterExport',         default = DEFAULTS.openAfterExport },
  { key = 'openAppName',             default = DEFAULTS.openAppName },
  { key = 'debugLogging',            default = DEFAULTS.debugLogging },
}

local function setting(props, key)
  local value = props and props[key]
  if value == nil then return DEFAULTS[key] end
  return value
end

-- ===== Helpers =====
local function extensionOf(path)
  return string.lower(LrPathUtils.extension(path) or '')
end

-- Width / height of the photo as Lightroom exports it: after crop, crop angle
-- and rotation. Lightroom reports this as the photo's cropped dimensions.
-- (The crop values in the develop settings are fractions of the original
-- width and height, so they don't give the ratio on their own.)
local function exportRatio(photo)
  local dims = photo:getRawMetadata('croppedDimensions')
  if type(dims) == 'table' and (dims.width or 0) > 0 and (dims.height or 0) > 0 then
    return dims.width / dims.height
  end
  return photo:getRawMetadata('aspectRatio')
end

local function classifyRatio(ratio, tolerance)
  if not ratio or ratio <= 0 then return UNMATCHED end
  tolerance = tolerance or DEFAULTS.tolerance
  local bestKey, bestDiff
  for key, target in pairs(BUCKETS) do
    local diff = math.abs(ratio - target) / target
    if not bestDiff or diff < bestDiff then bestDiff, bestKey = diff, key end
  end
  if bestKey and bestDiff <= tolerance then
    return NORMALIZE[bestKey] or bestKey
  end
  return UNMATCHED
end

local function addSuffix(path, suffix)
  if not suffix or suffix == '' then return path end
  local parent = LrPathUtils.parent(path)
  local leaf   = LrPathUtils.leafName(path)
  local base, ext = leaf:match('^(.-)%.([^%.]+)$')
  if not base then return LrPathUtils.child(parent, leaf .. '_' .. suffix) end
  return LrPathUtils.child(parent, string.format('%s_%s.%s', base, suffix, ext))
end

-- Never overwrite: "name.jpg" becomes "name (1).jpg", "name (2).jpg", ...
local function uniquePath(path)
  if not LrFileUtils.exists(path) then return path end
  local dir  = LrPathUtils.parent(path)
  local leaf = LrPathUtils.leafName(path)
  local base, ext = leaf:match('^(.-)%.([^%.]+)$')
  base = base or leaf
  ext  = ext and ('.' .. ext) or ''
  local i, candidate = 1, path
  repeat
    candidate = LrPathUtils.child(dir, string.format('%s (%d)%s', base, i, ext))
    i = i + 1
  until not LrFileUtils.exists(candidate)
  return candidate
end

-- Name of the folder that holds the original photo in Lightroom.
local function sourceFolderLeaf(photo)
  local src = photo:getRawMetadata('path')
  if not src then return nil end
  local leaf = LrPathUtils.leafName(LrPathUtils.parent(src))
  if leaf == '' then return nil end
  return leaf
end

-- Keep the XMP sidecar with an exported raw file. Lightroom writes it next to
-- the rendered file; if it isn't there, copy the one next to the original.
local function carrySidecar(renderedPath, finalPath, photo)
  local target = LrPathUtils.replaceExtension(finalPath, 'xmp')
  if LrFileUtils.exists(target) then
    logInfo('XMP sidecar already exists, left as it is: ' .. target)
    return
  end

  local written = LrPathUtils.replaceExtension(renderedPath, 'xmp')
  if LrFileUtils.exists(written) then
    LrFileUtils.move(written, target)
    logInfo('Moved XMP sidecar to: ' .. target)
    return
  end

  local original = photo:getRawMetadata('path')
  local originalXmp = original and LrPathUtils.replaceExtension(original, 'xmp')
  if originalXmp and LrFileUtils.exists(originalXmp) then
    local ok, err = LrFileUtils.copy(originalXmp, target)
    logInfo('Copied XMP sidecar from the original photo: ' .. tostring(ok) ..
      (err and (' | error: ' .. tostring(err)) or ''))
  else
    logWarn('No XMP sidecar found for: ' .. finalPath)
  end
end

-- ===== Open in an external app =====
-- Quote a string for the macOS shell.
local function shellQuote(s)
  local escaped = tostring(s):gsub("'", "'\\''")
  return "'" .. escaped .. "'"
end

-- Opens a file in the chosen app, or in the default app for the file type when
-- no app is set. The app is a full path (as picked with Browse: the .app on
-- macOS, the .exe on Windows) or, on macOS, an app name ("Adobe Photoshop 2026").
local function openFile(appName, filePath)
  if not filePath or filePath == '' then return end
  local hasApp = appName ~= nil and appName ~= ''
  local isPath = hasApp and (appName:find('/', 1, true) or appName:find('\\', 1, true)) and true or false

  LrTasks.startAsyncTask(function()
    if isPath then
      local ok, err = LrTasks.pcall(LrShell.openFilesInApp, { filePath }, appName)
      if not ok then
        logWarn('Could not open ' .. filePath .. ' in ' .. appName .. ': ' .. tostring(err))
      end
      return
    end

    local command
    if WIN_ENV then
      if hasApp then
        command = string.format('cmd /C start "" "%s" "%s"', appName, filePath)
      else
        command = string.format('cmd /C start "" "%s"', filePath)
      end
    elseif hasApp then
      command = 'open -a ' .. shellQuote(appName) .. ' ' .. shellQuote(filePath)
    else
      command = 'open ' .. shellQuote(filePath)
    end

    local status = LrTasks.execute(command)
    if status ~= 0 then
      logWarn(string.format('Could not open %s (exit code %s)', filePath, tostring(status)))
    end
  end)
end

-- ===== Export dialog =====
local function toleranceLabel(value)
  local tolerance = value or DEFAULTS.tolerance
  if tolerance <= 0.01 then return 'Very Strict'
  elseif tolerance <= 0.025 then return 'Strict'
  elseif tolerance <= 0.05 then return 'Balanced'
  elseif tolerance <= 0.075 then return 'Flexible'
  else return 'Very Flexible' end
end

local function toleranceHint(value)
  local tolerance = value or DEFAULTS.tolerance
  if tolerance <= 0.01 then return 'Only exact ratios are detected'
  elseif tolerance <= 0.025 then return 'Strict matching'
  elseif tolerance <= 0.05 then return 'Recommended for real-world crops'
  elseif tolerance <= 0.075 then return 'More tolerant matching'
  else return 'Very tolerant matching' end
end

local function structurePreview(props)
  if props.useSourceFolderAsTarget then
    return '<export folder>/[Lightroom folder]/[ratio]/[file name]'
  elseif props.preserveStructure then
    return '<export folder>/[ratio]/[Lightroom folder]/[file name]'
  end
  return '<export folder>/[ratio]/[file name]'
end

function exportServiceProvider.sectionsForTopOfDialog(f, props)
  if not f or not props then return {} end

  for key, value in pairs(DEFAULTS) do
    if props[key] == nil then props[key] = value end
  end
  if props.previewKey == nil then props.previewKey = 0 end

  if props.addObserver and not props._cropAndRollObservers then
    -- The two folder-structure options exclude each other.
    local busy = false
    local function onStructureChange(_, key, value)
      props.previewKey = (props.previewKey or 0) + 1 -- refresh the preview
      if busy or value ~= true then return end
      busy = true
      if key == 'preserveStructure' then
        props.useSourceFolderAsTarget = false
      elseif key == 'useSourceFolderAsTarget' then
        props.preserveStructure = false
      end
      busy = false
    end
    props:addObserver('preserveStructure', onStructureChange)
    props:addObserver('useSourceFolderAsTarget', onStructureChange)
    props._cropAndRollObservers = true
  end

  local function chooseExternalApp()
    local result = LrDialogs.runOpenPanel {
      title = 'Choose an app to open the exported files',
      canChooseFiles = true,
      canChooseDirectories = false,
      allowsMultipleSelection = false,
      fileTypes = { 'app', 'exe' },
    }
    if result and #result > 0 then
      props.openAppName = result[1]
    end
  end

  return {
    {
      title = PLUGIN_NAME,
      bind_to_object = props,

      f:group_box {
        title = 'Export structure',
        fill_horizontal = 1,
        f:column {
          f:checkbox {
            title = 'Add filename suffix (e.g. _3x2)',
            value = LrView.bind('addSuffix'),
            tooltip = 'Adds the ratio to the file name. Files in "unmatched" keep their name.',
          },
          f:checkbox {
            title = 'Keep original folder structure',
            value = LrView.bind('preserveStructure'),
            tooltip = 'Adds a subfolder with the name of the Lightroom folder inside each ratio folder. '
              .. 'Only the folder name is used, not the full path.',
            enabled = LrView.bind {
              key = 'useSourceFolderAsTarget',
              transform = function(value) return not value end,
            },
          },
          f:checkbox {
            title = 'Use Lightroom folder name as main export folder',
            value = LrView.bind('useSourceFolderAsTarget'),
            tooltip = 'Exports into a folder named after the Lightroom folder, with ratio subfolders inside.',
            enabled = LrView.bind {
              key = 'preserveStructure',
              transform = function(value) return not value end,
            },
          },
          f:spacer { height = 4 },
          f:row {
            f:static_text { title = 'Preview:', font = '<system/small>' },
            f:static_text {
              title = LrView.bind {
                key = 'previewKey',
                transform = function() return structurePreview(props) end,
              },
              font = '<system/small>',
              width_in_chars = 50,
            },
          },
        },
      },

      f:spacer { height = 8 },

      f:group_box {
        title = 'After export',
        fill_horizontal = 1,
        f:column {
          f:checkbox {
            title = 'Open exported files in an app',
            value = LrView.bind('openAfterExport'),
          },
          f:row {
            f:static_text { title = 'App:', width_in_chars = 6, alignment = 'right' },
            f:edit_field {
              value = LrView.bind('openAppName'),
              width_in_chars = 40,
              enabled = LrView.bind('openAfterExport'),
              tooltip = 'Leave empty to use the default app for the file type, or click Browse to pick an app. '
                .. 'On macOS you can also type an app name, such as Adobe Photoshop 2026.',
            },
            f:spacer { width = 4 },
            f:push_button {
              title = 'Browse…',
              action = chooseExternalApp,
              enabled = LrView.bind('openAfterExport'),
            },
          },
        },
      },

      f:spacer { height = 8 },

      f:group_box {
        title = 'Ratio detection',
        fill_horizontal = 1,
        f:column {
          f:row {
            f:static_text { title = 'Tolerance:', width_in_chars = 10, alignment = 'right' },
            f:slider {
              value = LrView.bind('tolerance'),
              min = 0.005,
              max = 0.1,
              width_in_digits = 3,
              precision = 3,
            },
            f:static_text {
              title = LrView.bind { key = 'tolerance', transform = toleranceLabel },
              width_in_chars = 12,
              font = '<system/bold>',
            },
            f:static_text {
              title = LrView.bind {
                key = 'tolerance',
                transform = function(value)
                  return string.format('(%.3f)', value or DEFAULTS.tolerance)
                end,
              },
              width_in_chars = 8,
            },
          },
          f:spacer { height = 2 },
          f:static_text {
            title = LrView.bind { key = 'tolerance', transform = toleranceHint },
            font = '<system/small>',
            width_in_chars = 60,
          },
        },
      },

      f:spacer { height = 8 },

      f:group_box {
        title = 'How it works',
        fill_horizontal = 1,
        f:column {
          f:static_text {
            title = table.concat({
              '• The ratio comes from the crop, or from the full photo when it is not cropped.',
              '• Each exported file is moved into the folder shown in Preview. Nothing is overwritten.',
              '• Only the chosen file format is exported; originals are not copied.',
              '• Raw files exported as Original keep their XMP sidecar. Other formats never get one.',
            }, '\n'),
            font = '<system/small>',
            width_in_chars = 70,
          },
          f:spacer { height = 6 },
          f:checkbox {
            title = 'Enable debug logging (writes export details to the Lightroom log)',
            value = LrView.bind('debugLogging'),
            tooltip = 'Off by default. Writes file names, ratios and folders to '
              .. 'Documents/LrClassicLogs/CropAndRollExport.log.',
          },
        },
      },
    },
  }
end

-- ===== Export =====
local function sortRendition(rendition, renderedPath, options)
  local photo = rendition.photo
  local ratio = exportRatio(photo)
  local bucket = classifyRatio(ratio, options.tolerance)
  local path = renderedPath

  if debugLogging then
    logInfo(string.format('%s | ratio %s | cropped %s | folder %s',
      tostring(photo:getFormattedMetadata('fileName')),
      ratio and string.format('%.4f', ratio) or 'nil',
      tostring(photo:getRawMetadata('isCropped')),
      bucket))
  end

  if options.addSuffix and bucket ~= UNMATCHED then
    local suffixed = addSuffix(path, bucket)
    if suffixed ~= path then
      suffixed = uniquePath(suffixed)
      LrFileUtils.move(path, suffixed)
      path = suffixed
    end
  end

  local exportDir = LrPathUtils.parent(path)
  local sourceLeaf = sourceFolderLeaf(photo)
  local targetDir
  if options.useSourceFolderAsTarget then
    targetDir = LrPathUtils.child(sourceLeaf and LrPathUtils.child(exportDir, sourceLeaf) or exportDir, bucket)
  else
    targetDir = LrPathUtils.child(exportDir, bucket)
    if options.preserveStructure and sourceLeaf then
      targetDir = LrPathUtils.child(targetDir, sourceLeaf)
    end
  end

  LrFileUtils.createAllDirectories(targetDir)
  local finalPath = uniquePath(LrPathUtils.child(targetDir, LrPathUtils.leafName(path)))
  LrFileUtils.move(path, finalPath)

  if RAW_EXTENSIONS[extensionOf(finalPath)] then
    carrySidecar(renderedPath, finalPath, photo)
  end

  if options.openAfterExport then
    openFile(options.openAppName, finalPath)
  end
end

function exportServiceProvider.processRenderedPhotos(functionContext, exportContext)
  local props = exportContext.propertyTable
  local options = {
    tolerance               = setting(props, 'tolerance'),
    addSuffix               = setting(props, 'addSuffix'),
    preserveStructure       = setting(props, 'preserveStructure'),
    useSourceFolderAsTarget = setting(props, 'useSourceFolderAsTarget'),
    openAfterExport         = setting(props, 'openAfterExport'),
    openAppName             = setting(props, 'openAppName'),
  }
  debugLogging = setting(props, 'debugLogging') == true

  local exportSession = exportContext.exportSession
  local total = exportSession:countRenditions()

  local progressScope = LrProgressScope {
    title = PLUGIN_NAME .. ' running...',
    functionContext = functionContext,
  }
  progressScope:setCaption(PLUGIN_NAME)
  progressScope:setCancelable(true)

  local done = 0
  for _, rendition in exportSession:renditions { stopIfCanceled = true } do
    if progressScope:isCanceled() then break end

    local ok, pathOrMessage = rendition:waitForRender()
    if not ok then
      logWarn('Render failed: ' .. tostring(pathOrMessage))
    elseif IMAGE_EXTENSIONS[extensionOf(pathOrMessage)] or RAW_EXTENSIONS[extensionOf(pathOrMessage)] then
      sortRendition(rendition, pathOrMessage, options)
    else
      logInfo('Unknown file type, left in the export folder: ' .. tostring(pathOrMessage))
    end

    done = done + 1
    progressScope:setPortionComplete(done, total)
  end
end

return exportServiceProvider
