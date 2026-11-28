# EmuLauncher

A native SwiftUI game library for macOS 26 or later. EmuLauncher reads the installed macOS version of ES-DE, its local gamelists, downloaded media, ROM folders and emulator configuration.

## Run

Open `EmuLauncher.xcodeproj` in Xcode 26 or later, select the **EmuLauncher** scheme and **My Mac**, then press ⌘R. Press ⌘U to run the compatibility tests.

You can also build and launch the app from the terminal.

~~~sh
./script/build_and_run.sh
~~~

Use `./script/build_and_run.sh --build` to build `dist/EmuLauncher.app` without launching it. To run the tests from the terminal, use the same Xcode scheme.

~~~sh
xcodebuild -project EmuLauncher.xcodeproj -scheme EmuLauncher -destination "platform=macOS,arch=$(uname -m)" test
~~~

## Library

The default data folder is `~/ES-DE`. The File menu lets you choose a different data folder or ES-DE application and reload the library. The ROM and media roots come from ES-DE’s settings. The sidebar shows only platforms with games. Search filters the current view.

Single-click a cover to inspect its metadata. Double-click it, press Return in the focused grid, or use **Launch Game** to play. EmuLauncher applies ES-DE’s game-specific emulator choice when enabled, then the system choice, then the first configured command. The corresponding emulator and any required core must be installed.

EmuLauncher times the process it starts. A custom wrapper should wait for its emulator to exit for accurate timing. Closing the library window keeps tracking active. On exit, EmuLauncher merges the session count, total seconds and last-played timestamp into the latest gamelist. An unlisted ROM gets a minimal entry on its first session. The time limit follows ES-DE’s `MaxPlayTimeTracking` setting.

