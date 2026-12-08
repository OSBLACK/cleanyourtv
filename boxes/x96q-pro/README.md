# X96Q Pro: debloat and an Omarchy-style home screen

For one box: an **X96Q Pro** that reports as "D9 PRO 5G" (build `X96QPRO-20251220-H313-2`, HiSilicon
hi3798mv310, 32-bit ARM, Android 9). Despite the "H313" in its build name it is not an Allwinner box,
which is why the generic H313 guides don't match it.

What you end up with:

- The phone leftovers, ad-pushing app stores, cleaners and the Adups updater **disabled** (never
  uninstalled, never with root), in small batches, with a backup taken first and a one-command undo.
- This repo's launcher as Home, with an **Omarchy-style theme**: Tokyo Night navy, a tiled-window wallpaper
  with a blue-to-violet focus border, a crisp rim focus instead of glass, no bounce, a status line
  under the clock (CPU, memory, storage) like a bar, and icons on even tiles with their names showing.
  Omarchy is a Linux desktop setup, not an Android launcher, so this borrows its look and leaves its
  logo out.

![wallpaper](omarchy/wallpaper.jpg)

## What you need

1. **A computer on the same network as the box** (macOS, Linux, or Windows with
   [Git for Windows](https://git-scm.com/download/win), whose Git Bash runs these scripts).
2. **Python 3**, which the scripts use as the ADB client. You don't need `adb` itself.
3. **For the launcher only:** JDK 17 (a full JDK such as Temurin 17, not a JRE) and the Android SDK
   with platform 34 and build-tools 34.0.0. Installing [Android Studio](https://developer.android.com/studio)
   once gives you the SDK. The launcher is built from source on your computer, because this repo never ships
   APKs. It is plain Java, so it runs on this box's 32-bit ARM chip as it is.
4. **On the box:** Settings, then Device Preferences, then About. Press OK on **Build** 7 times. Go back to
   Developer options and switch on **USB debugging** (and **Network debugging / ADB over network** if it is
   listed). Find the box's IP address under Settings, then Network.

## Run it, step by step

From the root of this repo, with your box's IP in place of `<box ip>`:

```sh
export TV_HOST=<box ip>          # Windows Git Bash too; e.g. export TV_HOST=192.168.1.50

boxes/x96q-pro/run.sh setup      # 1. makes tools/venv (one time)
boxes/x96q-pro/run.sh connect    # 2. watch the TV: accept "Allow USB debugging?", tick Always allow
boxes/x96q-pro/run.sh backup     # 3. package lists, settings, Home -> backup/x96q-pro-<time>/
boxes/x96q-pro/run.sh plan       # 4. answers a few questions, writes work/x96q-pro/plan.txt
                                 #    (open it and delete any line you want to keep)
boxes/x96q-pro/run.sh debloat    # 5. disables the plan 8 apps at a time, screenshot after each batch
TV_HOST=$TV_HOST tools/tv.py --reboot   # 6. reboot once, wait for the home screen
boxes/x96q-pro/run.sh launcher   # 7. builds the launcher, makes it Home, pushes the Omarchy theme
boxes/x96q-pro/run.sh check      # 8. screenshot of Home, what owns Home, what is disabled
```

Then, once you are happy:

```sh
TV_HOST=$TV_HOST tools/tv.py --reboot   # the new Home must come back by itself after a reboot
boxes/x96q-pro/run.sh drop-stock # 9. optional: disable the old launcher as well
boxes/x96q-pro/run.sh close      # 10. switch ADB off and check that port 5555 is closed
```

`boxes/x96q-pro/run.sh all` runs steps 1 to 8 in a row, stopping at the first error.

### The questions in step 4

Only apps that are really on your box are asked about:

- **Enter = disable:** ES File Explorer, Dangbei and Shafa app stores, cleaners, the old AOSP music
  player and gallery, dead Google apps (Play Music, Play Movies), recommendation rows, and **Adups FOTA**.
  Adups is the updater that was caught sending phone owners' messages and contacts to servers in China,
  and a no-name box is unlikely to get a real update from it anyway.
- **Enter = keep:** other firmware updaters, Chromecast built-in, AirPlay/AirScreen receivers, the
  Google voice app, the Ambient screensaver, and every streaming app (YouTube, Netflix, Prime Video,
  Disney+, Spotify, Kodi and others).

The phone leftovers (Dialer, Messages, Contacts, Calendar, Email, Clock, Calculator and so on) are
disabled without a question, if they are installed.

`plan` also writes `work/x96q-pro/not-in-list.txt`: everything else installed on the box. To disable
something from it, check what it is first (`tools/tv.py 'dumpsys package <name>' | head -40`), put its
name on a line in `work/x96q-pro/extra.txt`, and run `plan` again. Never add `com.hisilicon.*` (the chip's
video, HDMI and remote services), the keyboard, Bluetooth, Play Store or Play Services.
`tools/disable.sh` refuses Android's core packages anyway, with no override.

## What keeps it safe

- Every step goes through the repo's own scripts, so their safety checks apply: core Android packages
  are refused, the app that owns Home is never disabled before another app can answer Home, and anything
  that drives an input or opens Settings is skipped.
- Disabling happens in batches of 8. After each one the script takes a screenshot (`shots/x96q-pro/`)
  and asks whether the box still looks and responds normally. If anything looks wrong, say no and run
  `restore`.
- The old launcher stays enabled until the new one has survived a reboot as Home (`drop-stock`, step 9).
- Nothing is uninstalled and root is never used, so a factory reset brings everything back, too.

## Undo

```sh
boxes/x96q-pro/run.sh restore
```

This re-enables every package the batches disabled, in reverse order, then compares with the backup
and re-enables anything still disabled that was enabled before. It also gives Home back to the old
launcher and removes the theme. You need debugging on for it, so after `close`, switch USB debugging
on again first. To bring back a single app instead:
`TV_HOST=$TV_HOST tools/tv.py 'pm enable --user 0 <package>'`.

## Changing the look

The theme is [`omarchy/config.json`](omarchy/config.json), and the keys are listed in
[`themes/README.md`](../../themes/README.md). Edit it and push it again with
`boxes/x96q-pro/run.sh theme`. Changes that are often wanted:

- **The dock:** `dock_apps`, in order (YouTube, Netflix, Kodi, Play Store and Settings to begin with; apps
  you don't have are skipped and the free slots fill with your first apps). You can also reorder on the TV
  itself: hold OK on the Settings button and choose Reorder apps.
- **Tiles per row:** `columns` (6).
- **Wallpaper:** replace `omarchy/wallpaper.jpg` with any dark 1920x1080 JPEG, or redraw it with
  `python3 boxes/x96q-pro/omarchy/make_wallpaper.py` (needs Pillow and NumPy). Set `"wallpaper": false` for
  plain Tokyo Night navy.
- **Clock screensaver:** `home_idle_clock_minutes` (15; 0 turns it off).

## Things to know about this box

- It is a **test-keys build with root**. Any app the root manager allows can do anything on it, so be careful
  what you grant. This guide doesn't change that, because unrooting needs a different firmware.
- **Port 5555 is plaintext** while debugging is on: anyone on your network could reach a shell. Run `close`
  when you are done.
- With **Location off**, Android 9 hides the Wi-Fi name from apps, so the launcher's Wi-Fi button may just say
  Wi-Fi.
- The box has no HDMI input or tuner, so the theme hides the Inputs button (`show_inputs_pill: false`).

## Prefer an assistant to do it with you?

If you have Claude Code (or another coding assistant with shell access) on the same computer, open this repo in
it and paste [`PROMPT.md`](../../PROMPT.md) with your model name. It goes through the same steps on the
box, looks at screenshots after each change, and asks about anything it is unsure of. Point it at
`boxes/x96q-pro/debloat.txt` and `boxes/x96q-pro/omarchy/` so it starts from this list and this theme.
