# Lightroom Classic plug-ins by Wouter Vellekoop

Free, open-source plug-ins for Adobe Lightroom Classic, made by concert photographer Wouter Vellekoop for his own workflow.

| Plug-in | What it does | Download |
| --- | --- | --- |
| [Crop & Roll Export](#crop--roll-export) | Sorts your exports into folders by aspect ratio (3x2, 4x5, 1x1, 9x16, ...) | [CropAndRollExport.zip](https://github.com/woutervellekooppixel/lightroom-plugins/releases/latest/download/CropAndRollExport.zip) |

## Crop & Roll Export

Crop your photos in Lightroom, export once, and get one folder per aspect ratio: 3x2 for the website, 4x5 for the Instagram feed, 9x16 for Stories.

Crop & Roll Export is an export destination for Lightroom Classic. Lightroom renders the files as usual, then the plug-in moves each file into the folder for its aspect ratio:

```
My Export/
  3x2/        IMG_0012_3x2.jpg   IMG_0019_3x2.jpg
  4x5/        IMG_0040_4x5.jpg
  9x16/       IMG_0101_9x16.jpg
  unmatched/  IMG_0200.jpg
```

### Requirements

- Adobe Lightroom Classic 11 or later, on macOS or Windows.
- It does not work in Lightroom (the cloud-based app) or Lightroom mobile: those don't support plug-ins.
- Developed and used on macOS. The Windows code paths have not been tested yet.

### Install

**From Terminal** (Mac), in one line. Lightroom Classic loads plug-ins from this folder automatically; restart it afterwards:

```sh
mkdir -p "$HOME/Library/Application Support/Adobe/Lightroom/Modules" && curl -fsSL https://github.com/woutervellekooppixel/lightroom-plugins/releases/latest/download/CropAndRollExport.zip -o /tmp/CropAndRollExport.zip && ditto -x -k /tmp/CropAndRollExport.zip "$HOME/Library/Application Support/Adobe/Lightroom/Modules"
```

**Or by hand:**

1. Download [`CropAndRollExport.zip`](https://github.com/woutervellekooppixel/lightroom-plugins/releases/latest/download/CropAndRollExport.zip) from the [latest release](https://github.com/woutervellekooppixel/lightroom-plugins/releases/latest).
2. Unzip it. You get a folder called `CropAndRollExport.lrplugin`.
3. Move that folder to a place where it can stay, for example `Documents/Lightroom Plug-ins`. Lightroom loads the plug-in from there every time it starts.
4. In Lightroom Classic, choose **File > Plug-in Manager**, click **Add**, select `CropAndRollExport.lrplugin` and click **Done**.

To update, quit Lightroom, replace the folder with the new version and start Lightroom again.

### Usage

1. Crop your photos in the Develop module, or leave them uncropped.
2. Select the photos and choose **File > Export**.
3. At the top of the Export dialog, set **Export To** to **Crop & Roll Export**.
4. Choose the export folder, file format, size and so on as usual.
5. Set the Crop & Roll Export options and click **Export**.

Tip: save your settings as an export preset. The Crop & Roll Export options are saved with the preset.

### Settings

**Export structure**

- **Add filename suffix (e.g. _3x2)** - adds the ratio to the file name, for example `IMG_0123_4x5.jpg`. Files in `unmatched` keep their name. On by default.
- **Keep original folder structure** - adds a subfolder named after the photo's Lightroom folder inside each ratio folder: `<export folder>/4x5/<Lightroom folder>/`. Only the name of the folder that holds the photo is used, not its full path.
- **Use Lightroom folder name as main export folder** - the other way around: `<export folder>/<Lightroom folder>/4x5/`.

The last two options exclude each other. The Preview line in the dialog shows the folder structure that will be used.

**After export**

- **Open exported files in an app** - opens each exported file once it is in its folder. Leave **App** empty to use the default app for the file type, or click **Browse** and pick the app (the `.app` on macOS, the program's `.exe` on Windows). On macOS you can also type an app name, for example `Adobe Photoshop 2026`.

**Ratio detection**

- **Tolerance** - how close a photo has to be to a standard ratio. The default, 0.035 (Balanced), allows a difference of 3.5%. Photos that are not close enough to any ratio go into `unmatched`. The slider goes from 0.005 (Very Strict) to 0.1 (Very Flexible).

**How it works**

- **Enable debug logging** - off by default. When on, the plug-in writes one line per photo (file name, detected ratio, folder) to its log file. See [Troubleshooting](#troubleshooting).

### Ratio folders

| Folder | Ratios | Typical use |
| --- | --- | --- |
| `3x2` | 3:2 and 2:3 | Full-frame and APS-C cameras |
| `4x5` | 4:5 and 5:4 | Instagram feed |
| `1x1` | 1:1 | Square |
| `16x9` | 16:9 (landscape) | Screens, video stills |
| `9x16` | 9:16 (portrait) | Stories, Reels |
| `4x3` | 4:3 and 3:4 | Micro Four Thirds, phones |
| `5x7` | 5:7 and 7:5 | Prints |
| `unmatched` | anything else | Panoramas, free crops |

Portrait and landscape versions share a folder, except 16:9 and 9:16.

The ratio is the size of the photo after cropping, as Lightroom reports it, so the crop angle and rotation are taken into account. Uncropped photos use their full size.

### Raw originals and XMP sidecars

With **Image Format: Original**, raw files (CR2, CR3, NEF, ARW, RAF and other raw formats) are sorted as well, and each one keeps its XMP sidecar, with your develop settings, in the same folder. If Lightroom did not write a sidecar, the plug-in copies the one next to the original photo, if there is one.

JPEG, TIFF, PNG, PSD, DNG, HEIC, AVIF and JPEG XL exports never get an XMP file.

### Known limitations

- The plug-in moves files after Lightroom has rendered them. Options in the Export dialog that use the rendered file afterwards, such as **Add to This Catalog** and the **Post-Processing** actions (for example Open in Adobe Photoshop), point at the old location. Use the plug-in's own **Open exported files in an app** option instead.
- Files are never overwritten. When a file with the same name is already in the ratio folder, the new file gets a number: `IMG_0123_3x2 (1).jpg`. Lightroom's **Existing Files** setting does not apply to the ratio folders.
- The list of ratios and the folder names are fixed.
- Video is not supported.
- With **Open exported files in an app** on, every file is opened separately. Exporting hundreds of photos opens hundreds of files.
- Windows has not been tested yet.

### Troubleshooting

Turn on **Enable debug logging** in the export dialog and export again. The plug-in then writes one line per photo, with the detected ratio and the folder it went to, to `Documents/LrClassicLogs/CropAndRollExport.log` in your home folder.

Found a bug or have an idea? Please open an issue.

### Privacy

- Nothing is sent over the network. Everything happens on your computer.
- The plug-in reads the photo's cropped size from Lightroom, moves the exported files into folders and, for raw originals, looks for the XMP sidecar next to the original photo.
- Its settings are stored in your Lightroom export presets. There is no separate database.
- Debug logging is off by default. When you turn it on, export details such as file names are written to the local log file above.

## All Access

Part of [All Access](https://www.wouter.photo/tools), free tools for photographers by Wouter Vellekoop:

- [Pitpick](https://github.com/woutervellekooppixel/pitpick): fast culling, IPTC metadata and renaming for macOS
- [Bootleg](https://github.com/woutervellekooppixel/bootleg): finds where your photos turn up online
- [Stage Fix](https://github.com/woutervellekooppixel/stage-fix): Lightroom presets for stage light
- [Crop & Roll Export](https://github.com/woutervellekooppixel/lightroom-plugins): Lightroom Classic exports sorted by aspect ratio
- [Remix](https://github.com/woutervellekooppixel/remix): every photo in every format, in Photoshop
- [Setlist](https://github.com/woutervellekooppixel/setlist): one wide image as a series of slides, in Photoshop

## License

MIT License - see [LICENSE](LICENSE).

Copyright (c) 2026 Wouter Vellekoop

Adobe, Lightroom and Photoshop are trademarks of Adobe. These plug-ins are not affiliated with or endorsed by Adobe.

Made by [Wouter Vellekoop](https://wouter.photo), concert and event photographer. More free tools: [Pitpick](https://github.com/woutervellekooppixel/pitpick) (culling and IPTC for macOS) and [Stage Fix](https://github.com/woutervellekooppixel/stage-fix) (Lightroom presets for stage light).
