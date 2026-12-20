#!/data/data/com.termux/files/usr/bin/bash
# Debloat the X96Q Pro from a phone with Termux and plain adb, for when no computer is at hand.
# Same rules as run.sh: packages are DISABLED for user 0 (pm disable-user --user 0), one per shell call,
# never uninstalled, root never used, and everything is undone by "restore".
# The launcher is not installed from here: it is built from source on a computer (run.sh launcher).
#
# In Termux:
#   pkg install -y android-tools curl
#   curl -fsSLo x96q.sh https://raw.githubusercontent.com/OSBLACK/cleanyourtv/claude/project-thread-9jwenu/boxes/x96q-pro/termux.sh
#   bash x96q.sh connect <box ip>     # accept "Allow USB debugging?" on the TV, tick "Always allow"
#   bash x96q.sh scan                 # backup, then lists the candidates that are installed on the box
#   bash x96q.sh disable pkg1 pkg2 …  # disables only the packages you name
#   bash x96q.sh restore              # re-enables everything this script disabled
#   bash x96q.sh close                # switches network ADB off at the end
set -euo pipefail
BRANCH="${BRANCH:-claude/project-thread-9jwenu}"
LIST_URL="https://raw.githubusercontent.com/OSBLACK/cleanyourtv/$BRANCH/boxes/x96q-pro/debloat.txt"
STATE="$HOME/x96q"
LOG="$STATE/disabled.txt"     # one package per line, what this script disabled (used by restore)
mkdir -p "$STATE"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
sh_tv() { adb shell "$@" | tr -d '\r'; }
need_dev() {
  command -v adb >/dev/null || die "run: pkg install -y android-tools"
  [ "$(adb get-state 2>/dev/null)" = device ] || die "no box connected. Run: bash $0 connect <box ip>"
}

# Packages the box needs to boot, show a picture, take input or install apps. Refused whatever the list says.
protected() {
  case "$1" in
    android|com.android.systemui|com.android.shell|com.android.phone|com.android.settings|com.android.tv.settings) return 0 ;;
    com.android.providers.calendar|com.android.providers.contacts|com.android.providers.userdictionary|com.android.providers.blockednumber) return 1 ;;
    com.android.providers.*|com.hisilicon.*|com.google.android.overlay.modules*) return 0 ;;
    *permissioncontroller*|*packageinstaller*|*ext.services*|*ext.shared*|*modulemetadata*) return 0 ;;
    com.google.android.gms|com.google.android.gsf|com.android.vending|com.google.android.webview|com.android.webview) return 0 ;;
    *inputmethod*|*leanbackime*|*keyboard*|*bluetooth*|com.android.tv.launcher*|*launcher*) return 0 ;;
    com.cvte.*|mediatek.factorymenu*|*factory*) return 0 ;;
  esac
  return 1
}

step_connect() {
  local ip="${1:?usage: $0 connect <box ip>}"
  command -v adb >/dev/null || die "run: pkg install -y android-tools"
  adb connect "$ip:5555"
  sleep 2
  [ "$(adb get-state 2>/dev/null)" = device ] \
    || die "not authorised yet. Accept the prompt on the TV (tick 'Always allow'), then run this again."
  echo "Model: $(sh_tv getprop ro.product.model)  Android: $(sh_tv getprop ro.build.version.release) (SDK $(sh_tv getprop ro.build.version.sdk))"
  echo "Home: $(sh_tv cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -n 1)"
}

step_scan() {
  need_dev
  local dir="$STATE/backup-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$dir"
  sh_tv pm list packages -f > "$dir/packages.txt"
  sh_tv pm list packages -d > "$dir/disabled-before.txt"
  sh_tv pm list packages -3 > "$dir/third-party.txt"
  sh_tv getprop > "$dir/getprop.txt"
  for ns in global secure system; do sh_tv settings list "$ns" > "$dir/settings-$ns.txt"; done
  sh_tv cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME > "$dir/home.txt"
  echo "Backup saved in $dir"

  curl -fsSL "$LIST_URL" -o "$STATE/debloat.txt" || die "could not download the candidate list."
  sh_tv pm list packages | sed 's/^package://' | sort > "$STATE/installed.txt"
  sed 's/^package://' "$dir/disabled-before.txt" | sort > "$STATE/disabled-before.txt"

  echo
  echo "=== Candidates from the list that are installed on this box ==="
  awk -v inst="$STATE/installed.txt" -v dis="$STATE/disabled-before.txt" '
    BEGIN { while ((getline p < inst) > 0) have[p]=1; while ((getline p < dis) > 0) off[p]=1 }
    /^[a-z]/ {
      pkg=$1; tag="default: disable"
      if ($0 ~ /# ask-yes:/) { tag=$0; sub(/.*# ask-yes: */,"ask, leaning disable: ",tag) }
      else if ($0 ~ /# ask-no:/) { tag=$0; sub(/.*# ask-no: */,"ask, leaning keep: ",tag) }
      else if ($0 ~ /#/) { tag=$0; sub(/.*# */,"default: disable (",tag); tag=tag ")" }
      if (pkg in have) printf "%-45s %s%s\n", pkg, tag, (pkg in off ? "  [already disabled]" : "")
    }' "$STATE/debloat.txt"
  echo
  echo "=== Other apps installed by the vendor or you (not in the list) ==="
  sed 's/^package://' "$dir/third-party.txt" | sort | while read -r p; do
    grep -q "^$p\([[:space:]]\|$\)" "$STATE/debloat.txt" || echo "$p"
  done
  echo
  echo "Copy everything from '=== Candidates' down and paste it back in the chat."
}

step_disable() {
  need_dev
  [ "$#" -gt 0 ] || die "name the packages: $0 disable pkg1 pkg2 …"
  local p n=0
  for p in "$@"; do
    printf '%s' "$p" | grep -Eq '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$' || die "not a package name: $p"
    protected "$p" && die "$p is something the box needs; refusing (nothing after it was touched)."
  done
  for p in "$@"; do
    if ! sh_tv pm list packages | grep -qx "package:$p"; then echo "skip  $p (not installed)"; continue; fi
    out=$(sh_tv pm disable-user --user 0 "$p" 2>&1 || true)
    case "$out" in
      *"new state: disabled-user"*) echo "off   $p"; grep -qx "$p" "$LOG" 2>/dev/null || echo "$p" >> "$LOG"; n=$((n+1)) ;;
      *) echo "FAIL  $p: $out"; die "the box refused $p. Stopping here; nothing else was tried. Undo with: bash $0 restore" ;;
    esac
  done
  echo "Disabled $n package(s). Check the TV still works (Home, remote, Wi-Fi, a video) before the next batch."
}

step_restore() {
  need_dev
  [ -s "$LOG" ] || die "nothing recorded in $LOG, so nothing to re-enable."
  while read -r p; do
    [ -n "$p" ] || continue
    echo "on    $p: $(sh_tv pm enable --user 0 "$p" 2>&1 | tail -n 1)"
  done < "$LOG"
  mv "$LOG" "$LOG.restored-$(date +%Y%m%d-%H%M%S)"
  echo "All re-enabled. A reboot (adb reboot) puts everything back as it was."
}

step_close() {
  need_dev
  echo "Switching network ADB off. After this, this phone cannot reach the box until you turn it on again"
  echo "in Settings > Developer options (needed for 'restore' too)."
  sh_tv settings put global adb_enabled 0 || true
  sh_tv setprop service.adb.tcp.port -1 2>/dev/null || true
  adb disconnect || true
  echo "Done. Reboot the box from the remote; then 'adb connect <box ip>:5555' from Termux should fail."
}

STEP="${1:-}"; shift || true
case "$STEP" in
  connect) step_connect "$@" ;;
  scan) step_scan ;;
  disable) step_disable "$@" ;;
  restore) step_restore ;;
  close) step_close ;;
  *) sed -n '2,16p' "$0"; exit 1 ;;
esac
