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
  LrPluginDescription = 'Sorts exported photos into folders by aspect ratio, based on the crop.',
  LrPluginInfoProvider = 'PluginInfoProvider.lua',
  LrPluginInfoUrl = 'https://github.com/woutervellekooppixel/lightroom-plugins',

  LrExportServiceProvider = {
    title = 'Crop & Roll Export',
    id = 'cropandroll-export',
    file = 'CropAndRollExport.lua',
  },

  VERSION = { major = 1, minor = 0, revision = 0, build = 0 },
}
