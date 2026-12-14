--[[----------------------------------------------------------------------------
Crop & Roll Export - by Wouter Vellekoop
Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

return {
  LrSdkVersion = 11.0,
  LrSdkMinimumVersion = 11.0,

  LrToolkitIdentifier = 'com.woutervellekoop.cropandroll',
  LrPluginName = 'Crop & Roll Export',
  LrPluginAuthor = 'Wouter Vellekoop',
  LrPluginDescription = 'Sorts exported photos into folders by aspect ratio, and makes web size and high-res in one export.',
  LrPluginInfoProvider = 'PluginInfoProvider.lua',
  LrPluginInfoUrl = 'https://github.com/woutervellekooppixel/lightroom-plugins',

  LrExportServiceProvider = {
    title = 'Crop & Roll Export',
    id = 'cropandroll-export',
    file = 'CropAndRollExport.lua',
    builtInPresetsDir = 'Presets',
  },

  -- Library > Plug-in Extras, and File > Plug-in Extras (also in Develop).
  LrLibraryMenuItems = { { title = 'Make Crops...', file = 'MakeCrops.lua', enabledWhen = 'photosSelected' } },
  LrExportMenuItems = { { title = 'Make Crops...', file = 'MakeCrops.lua', enabledWhen = 'photosSelected' } },

  VERSION = { major = 1, minor = 1, revision = 0, build = 0 },
}
