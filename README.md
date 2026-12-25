# Touch Bar Arrows

A small macOS menu bar helper for MacBook Pros with a Touch Bar. It puts **↑** and **↓** on the left and display brightness, volume, and mute controls on the right. The arrows send each tap to the app you’re already using without taking keyboard focus. They also work with held modifiers, such as Shift–↑ to extend a selection.

![Touch Bar Arrows on a MacBook Pro: up and down arrow keys on the left, with brightness, volume, and mute controls on the right.](docs/touch-bar.png)

## Build and run

With Xcode or the Xcode Command Line Tools installed, run:

```sh
./build.sh
open 'build/Touch Bar Arrows.app'
```

1. From the **↑↓** menu in the Mac’s menu bar, choose **Enable Keyboard Access…** and enable **Touch Bar Arrows** in Accessibility settings. macOS requires this permission to send keystrokes to other apps. If the app isn’t listed, use **+** to add the copy you’re running.
2. Go back to the app you want to control and tap **↑** or **↓**. The two sun buttons lower and raise display brightness; the speaker buttons lower volume, raise volume, and toggle mute. These behave like the corresponding macOS media keys, so support depends on your display and audio output.
3. To restore the usual Touch Bar controls, choose **Hide Arrow Keys** in the menu bar. Use **Show Arrow Keys** (or the **↑↓** launcher in the Touch Bar’s Control Strip, if visible) to bring them back. The menu also lets you quit.

## Install and open at login

To install for all users, quit any running copy and copy `build/Touch Bar Arrows.app` to `/Applications`. Open the copy in `/Applications`, then choose **Open at Login** from its **↑↓** menu (macOS 13 or later). This setting applies to your user account. You can turn it off from the same menu or in **System Settings → General → Login Items**.

## Troubleshooting

If the arrows aren’t visible, check **System Settings → Keyboard → Touch Bar Settings**. Choose **App Controls** under **Touch Bar shows**, then use **Show Arrow Keys**. **Show Control Strip** makes the Touch Bar launcher available. For a quick test, place the cursor on the middle line of a multi-line document in TextEdit and check that each arrow moves it a line without changing focus.

If the buttons do nothing even though Accessibility is enabled, macOS may have saved permission for an older build. Remove the old entry, click **+** to add `/Applications/Touch Bar Arrows.app` (or the exact copy you’re running), and turn it on. Quit and reopen the app if it still reports that access is blocked. When rebuilding an installed copy, use the same signing identity (`CODE_SIGN_IDENTITY='<local signing identity>' ./build.sh`) to keep its code requirement stable across updates.

The helper uses a private macOS API to show the arrows across apps, so compatibility may change in a future macOS release.
