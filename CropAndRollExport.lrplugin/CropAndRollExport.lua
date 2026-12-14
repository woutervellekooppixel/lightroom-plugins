--[[----------------------------------------------------------------------------
Crop & Roll Export - by Wouter Vellekoop

Lightroom Classic export service that sorts exported photos into folders by
aspect ratio: 3x2, 4x5, 1x1, 16x9, 9x16, 4x3, 5x7 and "unmatched". It can make
a web size and a high-res version of every photo in one export.

Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

local LrFileUtils     = import 'LrFileUtils'
local LrPathUtils     = import 'LrPathUtils'
local LrLogger        = import 'LrLogger'
local LrProgressScope = import 'LrProgressScope'
local LrTasks         = import 'LrTasks'
local LrDialogs       = import 'LrDialogs'
local LrExportSession = import 'LrExportSession'
local LrView          = import 'LrView'
local LrShell         = import 'LrShell'

local Ratios = require 'Ratios'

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

local UNMATCHED = Ratios.UNMATCHED
local RATIO_FOLDERS = Ratios.FOLDERS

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
  tolerance               = Ratios.TOLERANCE,
  addSuffix               = true,
  preserveStructure       = false,
  useSourceFolderAsTarget = false,
  yearFolder              = false, -- 2026/[Lightroom folder]/...
  openAfterExport         = false,
  openAppName             = '',    -- empty: the default app for the file type
  showWhenDone            = false,
  debugLogging            = false,

  -- First version: the size and quality set in Lightroom's own sections.
  firstEnabled            = true,
  firstPrefix             = '',    -- 'LR' gives LR-3x2, LR-4x5, ...
  -- Second version, rendered in the same export.
  secondEnabled           = false,
  secondPrefix            = 'HR',
  secondFullSize          = true,
  secondLongEdge          = 4000,
  secondQuality           = 100,
  secondResolution        = 300,
}
-- Which ratios each version exports: all of them for the first version, just the
-- uncropped 3x2 photos for the second.
local function ratioKey(version, folder) return version .. '_' .. folder end
for _, folder in ipairs(RATIO_FOLDERS) do
  DEFAULTS[ratioKey('first', folder)] = true
  DEFAULTS[ratioKey('second', folder)] = folder == '3x2'
end

-- Optional add-on: a DownloadLink.lua in the plug-in folder, not part of the
-- public plug-in. It gets the list of exported files when the export is done.
local addOn
if LrFileUtils.exists(LrPathUtils.child(_PLUGIN.path, 'DownloadLink.lua')) then
  addOn = require 'DownloadLink'
  for key, default in pairs(addOn.defaults) do DEFAULTS[key] = default end
end

-- Saved with each export preset.
exportServiceProvider.exportPresetFields = {}
for key, default in pairs(DEFAULTS) do
  table.insert(exportServiceProvider.exportPresetFields, { key = key, default = default })
end

local function setting(props, key)
  local value = props and props[key]
  if value == nil then return DEFAULTS[key] end
  return value
end

-- ===== Helpers =====
local function extensionOf(path)
  return string.lower(LrPathUtils.extension(path) or '')
end

local function splitName(leaf)
  local base, ext = leaf:match('^(.+)%.([^%.]+)$')
  if base then return base, '.' .. ext end
  return leaf, ''
end

-- What the user typed as a folder prefix, safe to use in a folder name.
local function cleanPrefix(value)
  local prefix = tostring(value or ''):gsub('[/\\:%*%?"<>|%c]', ''):gsub('^[%s%.%-_]+', ''):gsub('[%s%-_]+$', '')
  return prefix
end

-- 'LR' and '4x5' give 'LR-4x5'.
local function folderName(prefix, ratioFolder)
  prefix = cleanPrefix(prefix)
  if prefix == '' then return ratioFolder end
  return prefix .. '-' .. ratioFolder
end

-- IMG_0012.jpg and '4x5' give IMG_0012_4x5.jpg.
local function withSuffix(leaf, suffix)
  local base, ext = splitName(leaf)
  return base .. '_' .. suffix .. ext
end

-- A virtual copy has the same file name as its master, so Lightroom numbers it:
-- IMG_0012.jpg and IMG_0012-2.jpg. The ratio folders already keep them apart, so
-- drop the number again: the 3x2 and the 4x5 of a photo then share one name.
-- `sources` maps the file names in this export to their original photo, so a name
-- that really ends in -2 stays as it is.
local function withoutCopyNumber(leaf, source, sources)
  local base, ext = splitName(leaf)
  local plain = base:match('^(.+)%-%d+$')
  if plain and source and sources[string.lower(plain .. ext)] == source then return plain .. ext end
  return leaf
end

-- First free name: "name.jpg", "name (1).jpg", "name (2).jpg", ...
local function uniquePath(path)
  if not LrFileUtils.exists(path) then return path end
  local dir = LrPathUtils.parent(path)
  local base, ext = splitName(LrPathUtils.leafName(path))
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

-- '2026' from a Lightroom folder such as 2026-12-31_Ahoy, so a show that ends
-- after midnight stays together. Otherwise the year the photo was taken.
local function yearOf(photo)
  local leaf = sourceFolderLeaf(photo) or ''
  local taken = photo:getRawMetadata('dateTimeOriginalISO8601') or ''
  return leaf:match('^(20%d%d)%D') or tostring(taken):match('^(%d%d%d%d)') or os.date('%Y')
end

-- Keep the XMP sidecar with an exported raw file. Lightroom writes it next to
-- the rendered file; if it isn't there, copy the one next to the original.
local function carrySidecar(renderedPath, finalPath, photo, replace)
  local target = LrPathUtils.replaceExtension(finalPath, 'xmp')
  if replace and LrFileUtils.exists(target) then
    LrFileUtils.delete(target)
  elseif LrFileUtils.exists(target) then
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

-- The ratios that are switched on for a version.
local function chosenRatios(props, version)
  local chosen = {}
  if props[version .. 'Enabled'] then
    for _, folder in ipairs(RATIO_FOLDERS) do
      if props[ratioKey(version, folder)] then table.insert(chosen, folder) end
    end
  end
  return chosen
end

-- Example paths, for the dialog.
local function structurePreview(props)
  local lines = {}
  for _, version in ipairs { 'first', 'second' } do
    for i, folder in ipairs(chosenRatios(props, version)) do
      if i > 2 then break end
      local path = folderName(props[version .. 'Prefix'], folder)
      if props.useSourceFolderAsTarget then
        path = (props.yearFolder and '[year]/' or '') .. '[Lightroom folder]/' .. path
      elseif props.preserveStructure then
        path = path .. '/[Lightroom folder]'
      end
      local suffix = props.addSuffix and folder ~= UNMATCHED and '_' .. folder or ''
      table.insert(lines, path .. '/IMG_0012' .. suffix .. '.jpg')
    end
  end
  return table.concat(lines, '\n')
end

-- Why the export can't start with these settings, or nil.
local function settingsProblem(props)
  if not props.firstEnabled and not props.secondEnabled then
    return 'Switch on at least one version in Crop & Roll Export.'
  end
  for _, version in ipairs { 'first', 'second' } do
    if props[version .. 'Enabled'] and #chosenRatios(props, version) == 0 then
      return string.format('Choose at least one ratio for the %s version, or switch it off.', version)
    end
  end
  if props.firstEnabled and props.secondEnabled
    and string.lower(cleanPrefix(props.firstPrefix)) == string.lower(cleanPrefix(props.secondPrefix)) then
    return 'Give the second version its own folder prefix, for example HR.'
  end
  return nil
end

function exportServiceProvider.sectionsForTopOfDialog(f, props)
  if not f or not props then return {} end

  for key, value in pairs(DEFAULTS) do
    if props[key] == nil then props[key] = value end
  end

  if props.addObserver and not props._cropAndRollObservers then
    -- The two folder-structure options exclude each other.
    local busy = false
    local function onStructureChange(_, key, value)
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

    -- Disables the Export button and shows the reason.
    local function checkSettings() props.LR_cantExportBecause = settingsProblem(props) end
    for _, version in ipairs { 'first', 'second' } do
      props:addObserver(version .. 'Enabled', checkSettings)
      props:addObserver(version .. 'Prefix', checkSettings)
      for _, folder in ipairs(RATIO_FOLDERS) do props:addObserver(ratioKey(version, folder), checkSettings) end
    end
    checkSettings()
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

  local previewKeys = { 'addSuffix', 'preserveStructure', 'useSourceFolderAsTarget', 'yearFolder' }
  for _, version in ipairs { 'first', 'second' } do
    table.insert(previewKeys, version .. 'Enabled')
    table.insert(previewKeys, version .. 'Prefix')
    for _, folder in ipairs(RATIO_FOLDERS) do table.insert(previewKeys, ratioKey(version, folder)) end
  end

  -- The rows that both versions share. They are only active when the version is on.
  local function label(title)
    return f:static_text { title = title, width = LrView.share 'versionLabel', alignment = 'right' }
  end
  local function prefixRow(version, hint)
    return f:row {
      label 'Folder prefix:',
      f:edit_field {
        value = LrView.bind(version .. 'Prefix'),
        width_in_chars = 8,
        immediate = true,
        enabled = LrView.bind(version .. 'Enabled'),
        tooltip = 'LR gives the folders LR-3x2, LR-4x5 and so on. Leave empty for just 3x2, 4x5.',
      },
      f:static_text { title = hint, font = '<system/small>' },
    }
  end
  local function ratioRow(version)
    local row = { label 'Export ratios:' }
    for _, folder in ipairs(RATIO_FOLDERS) do
      table.insert(row, f:checkbox {
        title = folder,
        value = LrView.bind(ratioKey(version, folder)),
        enabled = LrView.bind(version .. 'Enabled'),
      })
    end
    return f:row(row)
  end
  local secondEnabled = LrView.bind('secondEnabled')

  local sections = {
    {
      title = PLUGIN_NAME,
      bind_to_object = props,

      f:group_box {
        title = 'Versions',
        fill_horizontal = 1,
        f:column {
          spacing = f:control_spacing(),
          f:checkbox {
            title = 'First version: size and quality as set below, in File Settings and Image Sizing',
            value = LrView.bind('firstEnabled'),
          },
          prefixRow('first', 'optional, e.g. LR for LR-3x2'),
          ratioRow('first'),
          f:separator { fill_horizontal = 1 },
          f:checkbox {
            title = 'Second version (JPEG) in the same export',
            value = secondEnabled,
            tooltip = 'For example a web size and a high-res version of your photos, in one go.',
          },
          prefixRow('second', 'e.g. HR for HR-3x2'),
          f:row {
            label 'Size:',
            f:radio_button {
              title = 'Full size',
              value = LrView.bind('secondFullSize'),
              checked_value = true,
              enabled = secondEnabled,
            },
            f:radio_button {
              title = 'Long edge',
              value = LrView.bind('secondFullSize'),
              checked_value = false,
              enabled = secondEnabled,
            },
            f:edit_field {
              value = LrView.bind('secondLongEdge'),
              width_in_chars = 6,
              precision = 0,
              min = 100,
              max = 65000,
              enabled = LrView.bind {
                keys = { 'secondEnabled', 'secondFullSize' },
                operation = function() return props.secondEnabled and not props.secondFullSize end,
              },
            },
            f:static_text { title = 'pixels' },
          },
          f:row {
            label 'Quality:',
            f:edit_field {
              value = LrView.bind('secondQuality'),
              width_in_chars = 4,
              precision = 0,
              min = 0,
              max = 100,
              enabled = secondEnabled,
            },
            f:spacer { width = 12 },
            f:static_text { title = 'Resolution:' },
            f:edit_field {
              value = LrView.bind('secondResolution'),
              width_in_chars = 4,
              precision = 0,
              min = 1,
              max = 2400,
              enabled = secondEnabled,
            },
            f:static_text { title = 'pixels per inch' },
          },
          ratioRow('second'),
        },
      },

      f:spacer { height = 8 },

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
          f:row {
            f:spacer { width = 18 },
            f:checkbox {
              title = 'inside a folder for the year (2026)',
              value = LrView.bind('yearFolder'),
              enabled = LrView.bind('useSourceFolderAsTarget'),
              tooltip = 'The year in the name of the Lightroom folder, or else the year the photo was taken.',
            },
          },
          f:spacer { height = 4 },
          f:row {
            f:static_text { title = 'Preview:', font = '<system/small>' },
            f:static_text {
              title = LrView.bind {
                keys = previewKeys,
                operation = function() return structurePreview(props) end,
              },
              font = '<system/small>',
              width_in_chars = 60,
              height_in_lines = 4,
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
            title = 'Show the ratio folders when the export is done',
            value = LrView.bind('showWhenDone'),
          },
          f:checkbox {
            title = 'Open exported files in an app',
            value = LrView.bind('openAfterExport'),
            tooltip = 'Opens the first version only.',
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

    },
    {
      title = PLUGIN_NAME .. ' - advanced',
      bind_to_object = props,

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

      f:checkbox {
        title = 'Enable debug logging (writes export details to the Lightroom log)',
        value = LrView.bind('debugLogging'),
        tooltip = 'Off by default. Writes file names, ratios and folders to '
          .. 'Documents/LrClassicLogs/CropAndRollExport.log.',
      },
    },
  }
  if addOn then table.insert(sections, 2, addOn.section(f, props)) end
  return sections
end

-- ===== Export =====
-- What to do with a file that is already in the ratio folder: Lightroom's own
-- Existing Files setting. With "Ask what to do" it asks once for the whole export.
local function existingFileAction(run, path)
  if run.existing == 'ask' then
    local answer = LrDialogs.confirm(
      'Some photos are already in the ratio folders',
      string.format('"%s" is already in "%s".\n\nYour choice applies to all files in this export.',
        LrPathUtils.leafName(path), LrPathUtils.leafName(LrPathUtils.parent(path))),
      'Replace', 'Skip', 'Keep Both')
    run.existing = (answer == 'ok' and 'overwrite') or (answer == 'other' and 'rename') or 'skip'
  end
  return run.existing
end

-- Moves the file and returns whether it arrived.
local function moveFile(from, to)
  local ok, err = LrFileUtils.move(from, to)
  if LrFileUtils.exists(to) and not LrFileUtils.exists(from) then return true end
  return false, tostring(err or ok)
end

-- Like moveFile, but `to` exists. The old file is only deleted once the new one
-- is in place; when that fails (full or disconnected disk) it is put back.
local function replaceFile(from, to)
  local old = uniquePath(to .. '.old')
  local aside, err = moveFile(to, old)
  if not aside then return false, err end
  local moved
  moved, err = moveFile(from, to)
  if not moved then
    LrFileUtils.move(old, to)
    return false, err
  end
  LrFileUtils.delete(old)
  return true
end

-- Remembers a file of this export, for the add-on.
local function addToResult(run, photo, path, folder)
  table.insert(run.files, { photo = photo, path = path, folder = folder })
end

-- The folder a photo goes to, for one version.
local function targetFolder(photo, exportDir, prefix, bucket, options)
  local sourceLeaf = sourceFolderLeaf(photo)
  if options.useSourceFolderAsTarget and sourceLeaf then
    if options.yearFolder then exportDir = LrPathUtils.child(exportDir, yearOf(photo)) end
    return LrPathUtils.child(LrPathUtils.child(exportDir, sourceLeaf), folderName(prefix, bucket))
  end
  local folder = LrPathUtils.child(exportDir, folderName(prefix, bucket))
  if options.preserveStructure and sourceLeaf then folder = LrPathUtils.child(folder, sourceLeaf) end
  return folder
end

local function sortRendition(rendition, renderedPath, version, run)
  local options = run.options
  local photo = rendition.photo
  local source = photo:getRawMetadata('path')
  local ratio = Ratios.of(photo)
  local bucket = Ratios.classify(ratio, options.tolerance)

  local exportDir = LrPathUtils.parent(renderedPath)
  run.exportDir = run.exportDir or exportDir
  local targetDir = targetFolder(photo, exportDir, version.prefix, bucket, options)

  local renderedLeaf = LrPathUtils.leafName(renderedPath)
  local first = version.second and run.first[photo.localIdentifier]
  local leaf
  if first then
    -- Same name as in the first version. Lightroom numbers the second version by
    -- itself, so a sequence number could otherwise differ between the two.
    local _, ext = splitName(renderedLeaf)
    leaf = splitName(first.leaf) .. ext
  else
    leaf = withoutCopyNumber(renderedLeaf, source, version.sources)
    version.sources[string.lower(renderedLeaf)] = source
    if options.addSuffix and bucket ~= UNMATCHED then
      leaf = withSuffix(leaf, bucket)
      renderedLeaf = withSuffix(renderedLeaf, bucket)
    end
    if run.written[string.lower(LrPathUtils.child(targetDir, leaf))] then
      -- Two crops of the same photo with the same ratio: keep Lightroom's number.
      leaf = renderedLeaf
    end
    if not version.second then run.first[photo.localIdentifier] = { leaf = leaf, exportDir = exportDir } end
  end
  local finalPath = LrPathUtils.child(targetDir, leaf)

  logInfo(string.format('%s | ratio %s | cropped %s | %s',
    tostring(photo:getFormattedMetadata('fileName')),
    ratio and string.format('%.4f', ratio) or 'nil',
    tostring(photo:getRawMetadata('isCropped')),
    finalPath))

  LrFileUtils.createAllDirectories(targetDir)
  local replace = false
  if run.written[string.lower(finalPath)] then
    finalPath = uniquePath(finalPath)
  elseif LrFileUtils.exists(finalPath) then
    local action = existingFileAction(run, finalPath)
    if action == 'skip' then
      LrFileUtils.delete(renderedPath)
      run.skipped = run.skipped + 1
      addToResult(run, photo, finalPath, folderName(version.prefix, bucket))
      return
    end
    replace = action == 'overwrite'
    if not replace then finalPath = uniquePath(finalPath) end
  end

  local moved, err = (replace and replaceFile or moveFile)(renderedPath, finalPath)
  if not moved then
    logWarn('Could not move ' .. renderedPath .. ': ' .. err)
    table.insert(run.problems, LrPathUtils.leafName(renderedPath) .. ': could not be moved, it is still in the export folder')
    return
  end
  run.written[string.lower(finalPath)] = true
  run.firstFolder = run.firstFolder or targetDir
  addToResult(run, photo, finalPath, folderName(version.prefix, bucket))

  if RAW_EXTENSIONS[extensionOf(finalPath)] then
    carrySidecar(renderedPath, finalPath, photo, replace)
  end

  if options.openAfterExport and not version.second then
    openFile(options.openAppName, finalPath)
  end
end

-- With Existing Files set to Skip, don't render a second version that is already there.
local function withoutExisting(photos, run)
  if run.existing ~= 'skip' then return photos end
  local needed = {}
  for _, photo in ipairs(photos) do
    local first = run.first[photo.localIdentifier]
    local bucket = Ratios.classify(Ratios.of(photo), run.options.tolerance)
    local folder = first and targetFolder(photo, first.exportDir, run.options.secondPrefix, bucket, run.options)
    local path = folder and LrPathUtils.child(folder, splitName(first.leaf) .. '.jpg')
    if path and LrFileUtils.exists(path) then
      run.skipped = run.skipped + 1
      addToResult(run, photo, path, folderName(run.options.secondPrefix, bucket))
    else
      table.insert(needed, photo)
    end
  end
  return needed
end

-- The settings from the export dialog, with the size and quality of the second version.
local function secondVersionSettings(props, run)
  local options = run.options
  local settings = {}
  for key, value in props:pairs() do settings[key] = value end

  -- Same folder as the first version. Without this, Lightroom would ask again
  -- when Export To is set to "Choose folder later".
  if run.exportDir and settings.LR_export_destinationType ~= 'sourceFolder' then
    settings.LR_export_destinationType = 'specificFolder'
    settings.LR_export_destinationPathPrefix = run.exportDir
    settings.LR_export_useSubfolder = false
    settings.LR_export_destinationPathSuffix = ''
  end

  settings.LR_exportServiceProvider = 'com.adobe.ag.export.file'
  settings.LR_exportServiceProviderTitle = nil
  settings.LR_export_postProcessing = 'doNothing'
  settings.LR_reimportExportedPhoto = false

  settings.LR_format = 'JPEG'
  settings.LR_jpeg_quality = math.max(0, math.min(100, options.secondQuality)) / 100
  settings.LR_jpeg_useLimitSize = false
  settings.LR_export_colorSpace = settings.LR_export_colorSpace or 'sRGB'

  settings.LR_size_doConstrain = not options.secondFullSize
  settings.LR_size_userWantsConstrain = not options.secondFullSize
  if not options.secondFullSize then
    settings.LR_size_resizeType = 'longEdge'
    settings.LR_size_units = 'pixels'
    settings.LR_size_maxWidth = options.secondLongEdge
    settings.LR_size_maxHeight = options.secondLongEdge
    settings.LR_size_doNotEnlarge = true
  end
  settings.LR_size_resolution = options.secondResolution
  settings.LR_size_resolutionUnits = 'inch'
  return settings
end

-- Renders and sorts one version. `total` is the number of photos in the session.
local function exportVersion(session, version, total, run)
  -- Lightroom only stops rendering on Cancel when it gets the progress scope.
  local progress = LrProgressScope { title = version.title, functionContext = run.functionContext }
  progress:setCancelable(true)
  local done = 0

  for _, rendition in session:renditions { progressScope = progress, stopIfCanceled = true } do
    if progress:isCanceled() then break end
    if not rendition.wasSkipped then
      local ok, pathOrMessage = rendition:waitForRender()
      if not ok and progress:isCanceled() then break end
      if not ok then
        local name = tostring(rendition.photo:getFormattedMetadata('fileName'))
        logWarn('Render failed: ' .. name .. ': ' .. tostring(pathOrMessage))
        table.insert(run.problems, name .. ': ' .. tostring(pathOrMessage or 'could not be exported'))
      elseif IMAGE_EXTENSIONS[extensionOf(pathOrMessage)] or RAW_EXTENSIONS[extensionOf(pathOrMessage)] then
        sortRendition(rendition, pathOrMessage, version, run)
      else
        logInfo('Unknown file type, left in the export folder: ' .. tostring(pathOrMessage))
      end
      done = done + 1
      progress:setPortionComplete(done, total)
    end
  end

  run.canceled = progress:isCanceled()
  progress:done()
end

-- Tells Lightroom not to render the photos that the first version leaves out.
-- Returns how many are left. Their names are remembered: a virtual copy is also
-- numbered (IMG_0012-2) when its original is left out.
local function skipRatiosThatAreOff(session, wanted, version, run)
  local left = 0
  for _, rendition in session:renditions() do
    local path = rendition.destinationPath
    if path then
      run.exportDir = run.exportDir or LrPathUtils.parent(path)
      local name = string.lower(LrPathUtils.leafName(path))
      version.sources[name] = version.sources[name] or rendition.photo:getRawMetadata('path')
    end
    if wanted(rendition.photo) then
      left = left + 1
    else
      rendition:skipRender()
    end
  end
  return left
end

local function reportProblems(problems)
  if #problems == 0 then return end
  local shown = {}
  for i = 1, math.min(#problems, 10) do shown[i] = problems[i] end
  if #problems > 10 then table.insert(shown, string.format('... and %d more', #problems - 10)) end
  LrDialogs.message(
    string.format('%s: %d %s not exported correctly', PLUGIN_NAME, #problems, #problems == 1 and 'photo was' or 'photos were'),
    table.concat(shown, '\n'), 'warning')
end

function exportServiceProvider.processRenderedPhotos(functionContext, exportContext)
  local props = exportContext.propertyTable
  local options = {}
  for key in pairs(DEFAULTS) do options[key] = setting(props, key) end
  debugLogging = options.debugLogging == true

  local function isWanted(version, photo)
    if not options[version .. 'Enabled'] then return false end
    if photo:getRawMetadata('isVideo') then return version == 'first' end
    return options[ratioKey(version, Ratios.classify(Ratios.of(photo), options.tolerance))] == true
  end

  local exportSession = exportContext.exportSession
  local photos, secondPhotos, leftOut = {}, {}, 0
  for photo in exportSession:photosToExport() do
    table.insert(photos, photo)
    local second = isWanted('second', photo)
    if second then table.insert(secondPhotos, photo) end
    if not second and not isWanted('first', photo) then leftOut = leftOut + 1 end
  end

  local run = {
    options  = options,
    existing = props.LR_collisionHandling or 'rename',
    written  = {},  -- files made by this export, never replaced by it
    files    = {},  -- every file that belongs to this export, with its photo
    first    = {},  -- per photo: file name and export folder of the first version
    problems = {},
    skipped  = 0,
    functionContext = functionContext,
  }

  -- The add-on asks its questions now, so the export can run unattended.
  local addOnRequest = addOn and leftOut < #photos and addOn.prepare(options, photos, functionContext) or nil

  local function title(prefix)
    local name = cleanPrefix(prefix)
    return name ~= '' and #secondPhotos > 0 and PLUGIN_NAME .. ': ' .. name or PLUGIN_NAME
  end

  local first = { prefix = options.firstPrefix, sources = {}, title = title(options.firstPrefix) }
  local firstCount = skipRatiosThatAreOff(exportSession, function(photo) return isWanted('first', photo) end, first, run)
  if firstCount > 0 then exportVersion(exportSession, first, firstCount, run) end

  if not run.canceled then
    secondPhotos = withoutExisting(secondPhotos, run)
    if #secondPhotos > 0 then
      local session = LrExportSession {
        photosToExport = secondPhotos,
        exportSettings = secondVersionSettings(props, run),
      }
      exportVersion(session, {
        prefix = options.secondPrefix, sources = {}, second = true, title = title(options.secondPrefix),
      }, #secondPhotos, run)
    end
  end

  logInfo(string.format('Done: %d files, %d skipped, %d problems', #run.files, run.skipped, #run.problems))

  if options.showWhenDone and run.firstFolder then
    LrShell.revealInShell(run.firstFolder)
  end
  if leftOut > 0 then
    LrDialogs.showBezel(string.format('%s: %d of %d photos left out, their ratio is switched off',
      PLUGIN_NAME, leftOut, #photos), 4)
  end
  reportProblems(run.problems)
  if addOnRequest and not run.canceled and #run.files > 0 then
    addOn.finish(addOnRequest, run.files, functionContext)
  end
end

return exportServiceProvider
