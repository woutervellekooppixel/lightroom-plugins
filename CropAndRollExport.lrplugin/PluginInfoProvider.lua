--[[----------------------------------------------------------------------------
Crop & Roll Export - Plug-in Manager panel
Copyright (c) 2026 Wouter Vellekoop. Released under the MIT License, see LICENSE.
------------------------------------------------------------------------------]]

local infoProvider = {}

function infoProvider.sectionsForTopOfDialog(f, _)
  return {
    {
      title = 'Crop & Roll Export',
      f:column {
        spacing = f:control_spacing(),

        f:static_text {
          title = 'by Wouter Vellekoop',
          font = '<system/bold>',
        },

        f:static_text {
          title = 'Sorts your exports into folders by aspect ratio (3x2, 4x5, 1x1, 16x9, 9x16, 4x3, 5x7, unmatched).',
          width_in_chars = 70,
        },

        f:static_text {
          title = 'How to use',
          font = '<system/bold>',
        },

        f:static_text {
          title = table.concat({
            '1) Select photos and choose File > Export.',
            '2) At the top of the dialog, set Export To: Crop & Roll Export.',
            '3) Pick the export folder, file settings and the Crop & Roll options, then click Export.',
          }, '\n'),
          width_in_chars = 70,
        },

        f:static_text {
          title = 'How it works',
          font = '<system/bold>',
        },

        f:static_text {
          title = table.concat({
            '- Lightroom renders the export as usual.',
            '- The plug-in reads the ratio from the crop, or from the full photo when it is not cropped.',
            '- The exported file is moved into the matching ratio folder.',
            '- Each version can be switched on or off, and so can each ratio (LR-3x2, LR-4x5, HR-3x2).',
            '- Library > Plug-in Extras > Make Crops makes virtual copies with a centered 4x5, 9x16, 1x1 or 16x9 crop.',
            '- Files that already exist are handled as set in Existing Files, under Export Location.',
            '- Raw files exported as Original keep their XMP sidecar. Other formats never get one.',
            '- "Keep original folder structure" and "Use Lightroom folder name..." exclude each other.',
            '- Debug logging is off by default. When on, export details such as file names go to the local Lightroom log.',
            '- Nothing is sent over the network.',
          }, '\n'),
          width_in_chars = 70,
        },

        f:static_text {
          title = 'Free and open source under the MIT License. Not affiliated with or endorsed by Adobe.',
          font = '<system/small>',
        },
      },
    },
  }
end

return infoProvider
