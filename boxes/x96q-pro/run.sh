#!/usr/bin/env bash
# Debloat an X96Q Pro (HiSilicon hi3798mv310, Android 9) and give it the Omarchy-style launcher theme, using
# the repo's own tools (tools/disable.sh, tools/restore.sh, launcher/build-and-install.sh, tools/theme.sh),
# so every safety check they carry still applies. Read boxes/x96q-pro/README.md first.
#
# Usage: TV_HOST=<box ip> boxes/x96q-pro/run.sh <step>
#
#   setup       make tools/venv (the Python ADB client) - needs no box
#   connect     connect, accept the prompt on the TV, check model and Android version
#   backup      save package lists, getprop, settings and Home into backup/x96q-pro-<time>/
#   plan        build work/x96q-pro/plan.txt from debloat.txt: installed packages only, asking about each "ask" line
#   debloat     disable the plan in batches of 8, with a screenshot and a question after each batch
#   launcher    build the launcher, install it and make it Home (the stock launcher stays enabled)
#   theme       push the Omarchy-style theme in boxes/x96q-pro/omarchy
#   drop-stock  after a reboot with the new Home, disable the stock launcher too (optional)
#   check       screenshot of Home, what owns Home, and which packages are disabled
#   close       switch ADB off on the box and check that port 5555 is closed
#   restore     undo everything: re-enable what was disabled, give Home back to the stock launcher, drop the theme
#   all         setup, connect, backup, plan, debloat, launcher, theme, check - in order, stopping on any error
#
# Nothing here uses root, pm uninstall, or edits a system file.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
cd "$ROOT"
WORK="$ROOT/work/x96q-pro"
SHOTS="$ROOT/shots/x96q-pro"
LIST="$HERE/debloat.txt"
THEME="$HERE/omarchy"
BATCH_SIZE="${BATCH_SIZE:-8}"
HOME_QUERY='cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME'
PY=tools/venv/bin/python
[ -x "$PY" ] || PY=tools/venv/Scripts/python.exe
export MSYS_NO_PATHCONV=1

say()  { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
ask()  { # ask "question" default(y|n) -> returns 0 for yes
  local q="$1" def="$2" a hint="[y/N]"
  [ "$def" = y ] && hint="[Y/n]"
  printf '%s %s ' "$q" "$hint"; read -r a || a=""
  a="${a:-$def}"
  case "$a" in [Yy]*) return 0 ;; *) return 1 ;; esac
}
need_venv() { [ -x "$PY" ] || die "run '$0 setup' first (makes tools/venv)."; }
need_host() { [ -n "${TV_HOST:-}" ] || die "set TV_HOST to the box's IP, e.g. TV_HOST=192.168.1.50 $0 $STEP"; }
tv()   { "$PY" -I tools/tv.py "$@"; }
home_owner() { tv "$HOME_QUERY" 2>/dev/null | tail -n 1 | tr -d '\r' || true; }

step_setup() {
  say "Making tools/venv with the Python ADB client"
  command -v python3 >/dev/null || die "python3 is not installed."
  [ -d tools/venv ] || python3 -m venv tools/venv
  PY=tools/venv/bin/python
  [ -x "$PY" ] || PY=tools/venv/Scripts/python.exe
  "$PY" -m pip install -q -r tools/requirements.txt
  echo "OK."
}

step_connect() {
  need_venv; need_host
  say "Connecting to $TV_HOST (watch the TV: accept 'Allow USB debugging?' and tick 'Always allow')"
  tv --probe
  local sdk
  sdk=$(tv 'getprop ro.build.version.sdk' | tr -dc '0-9')
  [ -n "$sdk" ] || die "the box did not answer getprop."
  [ "$sdk" -ge 26 ] || die "SDK $sdk is below the launcher's minSdk 26. The debloat steps still work; the launcher does not."
  echo "SDK $sdk, ABI $(tv 'getprop ro.product.cpu.abi' | tr -d '\r'), Home: $(home_owner)"
  case "$(tv 'getprop ro.adb.secure' | tr -d '\r')" in
    1) ;;
    *) echo "Note: ro.adb.secure is not 1 on this box, so port 5555 lets any device on your network in" \
            "without a prompt while debugging is on. Run '$0 close' when you are done." ;;
  esac
}

step_backup() {
  need_venv; need_host
  local dir="$ROOT/backup/x96q-pro-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$dir"
  say "Backing up to $dir"
  tv 'pm list packages -f --user 0'          > "$dir/packages-all.txt"
  tv 'pm list packages -d --user 0'          > "$dir/packages-disabled.txt"
  tv 'pm list packages -e --user 0'          > "$dir/packages-enabled.txt"
  tv 'pm list packages -3 --user 0'          > "$dir/packages-third-party.txt"
  tv 'getprop'                               > "$dir/getprop.txt"
  tv 'settings list global'                  > "$dir/settings-global.txt"
  tv 'settings list secure'                  > "$dir/settings-secure.txt"
  tv 'settings list system'                  > "$dir/settings-system.txt"
  tv "$HOME_QUERY"                           > "$dir/home.txt"
  tv 'wm size; wm density'                   > "$dir/display.txt"
  [ -s "$dir/packages-all.txt" ] || die "the package list came back empty; nothing is backed up."
  ln -sfn "$dir" "$ROOT/backup/x96q-pro-latest"
  echo "$(grep -c '^package:' "$dir/packages-all.txt") packages, $(grep -c '^package:' "$dir/packages-disabled.txt") already disabled."
  echo "This folder holds your box's serial and IDs: keep it, never commit or share it (backup/ is in .gitignore)."
}

latest_backup() {
  local b="$ROOT/backup/x96q-pro-latest"
  [ -d "$b" ] || die "no backup yet: run '$0 backup' first."
  echo "$b"
}

step_plan() {
  need_venv; need_host
  local b; b=$(latest_backup)
  mkdir -p "$WORK"
  local installed enabled plan="$WORK/plan.txt"
  installed=$(sed -n -E 's/^package:(.*=)?([A-Za-z0-9_.]+)\r?$/\2/p' "$b/packages-all.txt" | sort -u)
  enabled=$(tv 'pm list packages -e --user 0' | tr -d '\r' | sed -n -E 's/^package:(.*)$/\1/p' | sort -u)
  say "Building the plan from boxes/x96q-pro/debloat.txt (only packages installed and enabled on this box)"
  {
    echo "# Plan for this X96Q Pro, made $(date '+%Y-%m-%d %H:%M') by boxes/x96q-pro/run.sh plan from boxes/x96q-pro/debloat.txt."
    echo "# Edit freely before 'run.sh debloat': delete a line to keep that app."
  } > "$plan"
  local line pkg rest n=0
  while IFS= read -r line <&3 || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    pkg=$(printf '%s' "$line" | awk '{print $1}')
    rest=$(printf '%s' "$line" | sed -n -E 's/^[^#]*#[[:space:]]*//p')
    printf '%s\n' "$enabled" | grep -qxF "$pkg" || continue
    case "$rest" in
      ask-yes:*) ask "Disable ${rest#ask-yes: } ($pkg)?" y || continue ;;
      ask-no:*)  ask "Disable ${rest#ask-no: } ($pkg)?" n || continue ;;
    esac
    printf '%s\n' "$pkg" >> "$plan"; n=$((n + 1))
  done 3< "$LIST"
  # Packages the user listed by hand in work/x96q-pro/extra.txt, after reading the survey below.
  if [ -f "$WORK/extra.txt" ]; then
    while IFS= read -r line <&3 || [ -n "$line" ]; do
      pkg=$(printf '%s' "${line%%#*}" | awk '{print $1}')
      [ -n "$pkg" ] || continue
      printf '%s\n' "$enabled" | grep -qxF "$pkg" || continue
      grep -qxF "$pkg" "$plan" && continue
      ask "Disable $pkg (from extra.txt)?" y || continue
      printf '%s\n' "$pkg" >> "$plan"; n=$((n + 1))
    done 3< "$WORK/extra.txt"
  fi
  echo "$n packages in $plan"
  # Survey: everything installed that the list does not mention, so you can decide on the rest yourself.
  local listed unknown="$WORK/not-in-list.txt"
  listed=$(grep -vE '^[[:space:]]*(#|$)' "$LIST" | awk '{print $1}' | sort -u)
  {
    echo "# Installed on this box and not in boxes/x96q-pro/debloat.txt. Path tells you where it came from:"
    echo "# /system/priv-app = system with extra rights (leave alone unless you are sure), /system/app or /vendor ="
    echo "# preloaded, /data/app = installed later. To disable one, put its name in work/x96q-pro/extra.txt and"
    echo "# run 'run.sh plan' again. Check what it is first: tools/tv.py 'dumpsys package <name>' | head -40"
    echo "# Never: com.hisilicon.*, com.android.* core (systemui, settings, shell, phone, providers, ...), keyboard,"
    echo "# Bluetooth, Play Store / Play Services. tools/disable.sh refuses the core ones anyway."
    sed -n -E 's/^package:(.*)=([A-Za-z0-9_.]+)\r?$/\2\t\1/p' "$b/packages-all.txt" | sort \
      | while IFS=$'\t' read -r p path; do
          printf '%s\n' "$listed" | grep -qxF "$p" && continue
          printf '%-55s %s\n' "$p" "$path"
        done
  } > "$unknown"
  echo "Other installed packages, for your own review: $unknown ($(grep -vc '^#' "$unknown") of them)"
  echo "Read the plan, delete any line you want to keep, then run: $0 debloat"
}

step_debloat() {
  need_venv; need_host
  local plan="$WORK/plan.txt"
  [ -s "$plan" ] || die "no plan yet: run '$0 plan' first."
  latest_backup >/dev/null
  local pkgs; pkgs=$(grep -vE '^[[:space:]]*(#|$)' "$plan" | awk '{print $1}')
  [ -n "$pkgs" ] || die "the plan lists no packages."
  mkdir -p "$SHOTS"
  rm -f "$WORK"/batch-*.txt
  printf '%s\n' "$pkgs" | split -l "$BATCH_SIZE" - "$WORK/batch-"
  local f i=0 total
  total=$(ls "$WORK"/batch-* | wc -l | tr -d ' ')
  for f in "$WORK"/batch-*; do
    i=$((i + 1))
    mv "$f" "$f.txt"; f="$f.txt"
    { echo "# X96Q Pro, batch $i of $total from work/x96q-pro/plan.txt"; cat "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
    say "Batch $i of $total:"
    grep -v '^#' "$f" | sed 's/^/  /'
    bash tools/disable.sh "$f" || die "batch $i did not fully apply (see above). Undo with '$0 restore'."
    tv --screenshot "$SHOTS/batch-$i.png" HOME --wait 3 || true
    echo "Screenshot: $SHOTS/batch-$i.png"
    if [ "$i" -lt "$total" ]; then
      ask "Does the box still look and respond normally (picture, remote, Wi-Fi)? Continue with the next batch?" y \
        || die "stopped after batch $i. Undo everything with '$0 restore'."
    fi
  done
  say "Waiting 15 s so Android writes the package state to disk"
  tv 'sync' >/dev/null || true
  sleep 15
  echo "Done. Reboot the box once now (TV_HOST=$TV_HOST tools/tv.py --reboot), wait for Home, then run '$0 check'."
}

step_launcher() {
  need_venv; need_host
  say "Building and installing the launcher (needs JDK 17 and the Android SDK, see README)"
  echo "Home now: $(home_owner). The stock launcher stays enabled in this step; '$0 drop-stock' is optional, later."
  (cd launcher && STOCK_LAUNCHER=none ./build-and-install.sh)
  step_theme
}

step_theme() {
  need_venv; need_host
  say "Pushing the Omarchy-style theme"
  bash tools/theme.sh "$THEME"
}

step_drop_stock() {
  need_venv; need_host
  local owner stock
  owner=$(home_owner)
  case "$owner" in
    com.gathin.tvhome/*) ;;
    *) die "Home resolves to '${owner:-nothing}', not the new launcher. Run '$0 launcher' and reboot first." ;;
  esac
  stock=$(tv 'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME' \
    | tr -d '\r' | grep -o '^[[:space:]]*[A-Za-z0-9_.]*/' | tr -d ' /' | sort -u | grep -vxE 'com\.gathin\.tvhome|android|com\.android\.settings|com\.android\.tv\.settings' || true)
  [ -n "$stock" ] || die "no other app claims Home; nothing to disable."
  echo "Other apps that answer Home:"; printf '  %s\n' $stock
  ask "Did the new launcher come back as Home after a reboot, and does the remote's Home button open it?" n \
    || die "then leave the stock launcher enabled; reboot and check first."
  mkdir -p "$WORK"
  { echo "# X96Q Pro stock launcher(s), disabled by run.sh drop-stock after the new launcher was Home across a reboot"
    printf '%s\n' $stock; } > "$WORK/stock-launcher.txt"
  for s in $stock; do
    ask "Disable $s?" y || sed -i.bak "/^$s\$/d" "$WORK/stock-launcher.txt"
  done
  rm -f "$WORK/stock-launcher.txt.bak"
  grep -qv '^#' "$WORK/stock-launcher.txt" || { echo "Nothing chosen."; return 0; }
  bash tools/disable.sh "$WORK/stock-launcher.txt"
  tv 'input keyevent HOME' >/dev/null; sleep 2
  tv 'dumpsys activity activities' | tr -d '\r' | grep -m1 mFocusedApp || true
}

step_check() {
  need_venv; need_host
  mkdir -p "$SHOTS"
  say "Home and disabled packages"
  echo "Home resolves to: $(home_owner)"
  tv 'input keyevent HOME' >/dev/null; sleep 2
  tv 'dumpsys activity activities' | tr -d '\r' | grep -m1 -E 'mFocusedApp|mResumedActivity' || true
  tv --screenshot "$SHOTS/home.png" || true
  echo "Screenshot: $SHOTS/home.png"
  echo "Disabled now:"; tv 'pm list packages -d --user 0' | tr -d '\r' | sed 's/^package:/  /'
  echo "Free memory:"; tv 'cat /proc/meminfo' | tr -d '\r' | grep -E '^(MemTotal|MemAvailable)'
}

step_close() {
  need_venv; need_host
  say "Closing ADB on the box"
  echo "This switches USB/network debugging off. You need the remote (Settings > Device Preferences >"
  echo "Developer options) to turn it on again before any later run of this script, restore included."
  ask "Switch ADB off now?" n || { echo "Left on. Remember port 5555 is open to your whole network."; return 0; }
  # The connection drops as soon as this lands, so a failure here is expected.
  tv 'settings put global adb_enabled 0' >/dev/null 2>&1 || true
  echo "Now reboot the box with the remote (or unplug it for 10 s), wait for Home, then press Enter."
  read -r _ || true
  "$PY" -I tools/adb-closed.py "${TV_HOST%%:*}"
}

step_restore() {
  need_venv; need_host
  say "Restoring"
  local f stock_pkg b
  b=$(latest_backup)
  stock_pkg=$(tr -d '\r' < "$b/home.txt" | sed -n -E 's#^([A-Za-z0-9_.]+)/.*#\1#p' | tail -n 1)
  bash tools/theme.sh --reset || true
  if [ -f "$WORK/stock-launcher.txt" ]; then
    bash tools/restore.sh "$WORK/stock-launcher.txt" "${stock_pkg:-com.google.android.tvlauncher}" || true
  fi
  for f in $(ls -r "$WORK"/batch-*.txt 2>/dev/null); do
    bash tools/restore.sh "$f" "${stock_pkg:-com.google.android.tvlauncher}" || true
  done
  # Safety net: anything disabled now that was enabled at backup time gets enabled again.
  local before now extra="$WORK/restore-extra.txt"
  before=$(sed -n -E 's/^package:([A-Za-z0-9_.]+)\r?$/\1/p' "$b/packages-disabled.txt" | sort -u)
  now=$(tv 'pm list packages -d --user 0' | tr -d '\r' | sed -n -E 's/^package:(.*)$/\1/p' | sort -u)
  mkdir -p "$WORK"; : > "$extra"
  for p in $now; do
    printf '%s\n' "$before" | grep -qxF "$p" || echo "pm enable --user 0 $p" >> "$extra"
  done
  if [ -s "$extra" ]; then
    echo "Re-enabling what the per-batch restores left disabled:"; sed 's/^/  /' "$extra"
    tv --batch < "$extra" || true
  fi
  if [ -n "$stock_pkg" ] && [ "$stock_pkg" != android ]; then
    tv "cmd package set-home-activity --user 0 \$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME $stock_pkg | tail -n 1)" || true
  fi
  local owner; owner=$(home_owner)
  echo "Home resolves to: ${owner:-nothing}"
  case "$owner" in
    com.gathin.tvhome/*) echo "The new launcher still owns Home: press Home on the remote and pick the stock one, or" \
                              "set it in Settings > Apps > Default apps > Home app." ;;
    *) echo "The new launcher app stays installed but is no longer Home; remove it in Settings > Apps if you like." ;;
  esac
}

STEP="${1:-}"
case "$STEP" in
  setup) step_setup ;;
  connect) step_connect ;;
  backup) step_backup ;;
  plan) step_plan ;;
  debloat) step_debloat ;;
  launcher) step_launcher ;;
  theme) step_theme ;;
  drop-stock) step_drop_stock ;;
  check) step_check ;;
  close) step_close ;;
  restore) step_restore ;;
  all) step_setup; step_connect; step_backup; step_plan; step_debloat; step_launcher; step_check ;;
  *) sed -n '2,24p' "$HERE/run.sh" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
