#!/bin/bash
# macOS settings, applied by setup.sh (the macos-defaults step).
#
# Safe to rerun: each setting is written only when it differs, and Finder,
# the Dock, and the menu bar restart only when something changed.
#
# Turn a setting off by putting "# " in front of its line. To undo one
# later, change the value, or run: defaults delete <domain> <key>
#
# Checked against macOS 26 Tahoe and macos-defaults.com. Apple renames keys
# now and then; a key that stops working is harmless (it's just ignored).
#
# Deliberately not set, though popular dotfiles do:
#   LSQuarantine false, frameworks.diskimages skip-verify
#       both switch off macOS's checks on downloaded apps and disk images
#   NSAutomaticWindowAnimationsEnabled false, Dock/Finder animation tweaks
#       cosmetic, and several no longer work on Tahoe

CHANGED=0; ERRORS=0

# shown <value> <type>: a value as it reads in the list of changes:
# booleans as true or false, your home folder as ~, and "unset" for a
# setting that wasn't there.
shown() {
    # shellcheck disable=SC2088  # a literal ~ is the point
    case "$2:$1" in
        *:)                           echo "unset" ;;
        -bool:1|-bool:true|-bool:yes) echo "true" ;;
        -bool:*)                      echo "false" ;;
        *:"$HOME"/*)                  echo "~/${1#"$HOME"/}" ;;
        *)                            echo "$1" ;;
    esac
}

# d <domain> <key> <type> <value>: writes the value only if it differs,
# and prints what changed.
# Domain "-g" means every app; "-currentHost <domain>" means this Mac only.
d() {
    local domain="$1" key="$2" type="$3" value="$4" host="" now want
    # defaults wants -currentHost before read/write, not after.
    case "$domain" in
        "-currentHost "*) host="-currentHost"; domain="${domain#* }" ;;
    esac
    # shellcheck disable=SC2086  # $host is empty or one word
    now="$(defaults $host read "$domain" "$key" 2>/dev/null)"
    want="$value"
    case "$type" in
        -bool) case "$value" in true|yes|1) want=1 ;; *) want=0 ;; esac ;;
    esac
    [ "$now" = "$want" ] && return 0
    # shellcheck disable=SC2086
    if defaults $host write "$domain" "$key" "$type" "$value"; then
        CHANGED=$((CHANGED + 1))
        # What changed, as "domain key: old -> new". -g is every app.
        [ "$domain" = "-g" ] && domain="global"
        echo "    $domain${host:+ (this Mac)} $key: $(shown "$now" "$type")" \
            "-> $(shown "$value" "$type")"
    else
        echo "    couldn't set $domain $key" >&2; ERRORS=$((ERRORS + 1))
    fi
}

## Typing

# Code and commands don't want autocorrect or smart punctuation.
d -g NSAutomaticCapitalizationEnabled -bool false
d -g NSAutomaticInlinePredictionEnabled -bool false     # inline predictions
# No period from a double space.
d -g NSAutomaticPeriodSubstitutionEnabled -bool false
d -g NSAutomaticSpellingCorrectionEnabled -bool false
d -g NSAutomaticTextCorrectionEnabled -bool false
d -g WebAutomaticSpellingCorrectionEnabled -bool false  # ...in web views too
# Smart quotes and dashes stay on, for prose in Mail, Notes, and Pages.
# Code editors and terminals ignore them either way.
# d -g NSAutomaticDashSubstitutionEnabled -bool false
# d -g NSAutomaticQuoteSubstitutionEnabled -bool false

## Keyboard

# Holding a key repeats it (for editors) instead of showing accents.
d -g ApplePressAndHoldEnabled -bool false
d -g AppleKeyboardUIMode -int 2  # Tab reaches every control in dialogs
# Key repeat changes apply after you log out.
d -g InitialKeyRepeat -int 25    # delay before repeating (15 is shortest)
d -g KeyRepeat -int 2            # repeat speed (2 is the fastest)
# Globe/fn key does nothing (default: emoji picker).
# d com.apple.HIToolbox AppleFnUsageType -int 0

## Trackpad and mouse

# Tap to click stays off. Mouse buttons come from OpenLogi; pointer
# acceleration is in System Settings > Mouse.
# No two-finger swipe for Back.
d -g AppleEnableSwipeNavigateWithScrolls -bool false

## Windows and saving

d -g AppleInterfaceStyleSwitchesAutomatically -bool true  # light/dark by time
d -g AppleShowAllExtensions -bool true                    # always show .ext
# New documents save to disk, not iCloud.
d -g NSDocumentSaveNewDocumentsToCloud -bool false
d -g NSNavPanelExpandedStateForSaveMode -bool true        # full Save dialog
d -g NSNavPanelExpandedStateForSaveMode2 -bool true
# Ctrl+cmd+drag moves a window from anywhere.
d -g NSWindowShouldDragOnGesture -bool true
d -g PMPrintingExpandedStateForPrint -bool true           # full Print dialog
d -g PMPrintingExpandedStateForPrint2 -bool true
# Tahoe: hide icons in menus (restart apps to see it).
# d -g NSMenuEnableActionImages -bool false
# Clicking the wallpaper doesn't hide every window.
d com.apple.WindowManager EnableStandardClickToShowDesktop -bool false
# No gaps between tiled windows.
# d com.apple.WindowManager EnableTiledWindowMargins -bool false

## Finder

# Show dotfiles (cmd+shift+. toggles them).
d com.apple.finder AppleShowAllFiles -bool true
d com.apple.finder FXDefaultSearchScope -string SCev     # search This Mac
d com.apple.finder FXEnableExtensionChangeWarning -bool false
d com.apple.finder FXPreferredViewStyle -string Nlsv     # list view
# Delete Trash items after 30 days.
d com.apple.finder FXRemoveOldTrashItems -bool true
d com.apple.finder NewWindowTarget -string PfHm          # new windows show ~
d com.apple.finder ShowPathbar -bool true
d com.apple.finder ShowStatusBar -bool true
d com.apple.finder _FXEnableColumnAutoSizing -bool true  # Tahoe: fit names
d com.apple.finder _FXShowPosixPathInTitle -bool true    # full path in titles
d com.apple.finder _FXSortFoldersFirst -bool true
# No .DS_Store files on network shares or USB drives.
d com.apple.desktopservices DSDontWriteNetworkStores -bool true
d com.apple.desktopservices DSDontWriteUSBStores -bool true
chflags nohidden "$HOME/Library" 2>/dev/null             # show ~/Library
# Code projects and static sites, kept apart. Finder gives both folders
# a special icon. (setup.conf's CODE_DIR should stay ~/Developer to match.)
mkdir -p "$HOME/Developer" "$HOME/Sites"

## Desktop

# Drives and servers would show on the desktop, but desktop icons are
# hidden, so they only appear when you turn icons back on.
d com.apple.finder ShowExternalHardDrivesOnDesktop -bool true
d com.apple.finder ShowHardDrivesOnDesktop -bool true
d com.apple.finder ShowMountedServersOnDesktop -bool true
d com.apple.finder ShowRemovableMediaOnDesktop -bool true
d com.apple.WindowManager StandardHideDesktopIcons -bool true

## Dock

d com.apple.dock autohide -bool true
d com.apple.dock expose-group-apps -bool true  # Mission Control groups by app
d com.apple.dock largesize -int 96             # icon size when magnified
d com.apple.dock magnification -bool true
d com.apple.dock minimize-to-application -bool true
d com.apple.dock mru-spaces -bool false        # keep Spaces in your order
d com.apple.dock show-recents -bool false
# Dim the icons of hidden apps. Reported not to work on some releases.
# d com.apple.dock showhidden -bool true
d com.apple.dock tilesize -int 48              # icon size
d com.apple.dock wvous-br-corner -int 1        # no Quick Note hot corner

## Screenshots

mkdir -p "$HOME/Pictures/Screenshots"
d com.apple.screencapture disable-shadow -bool true
d com.apple.screencapture location -string "$HOME/Pictures/Screenshots"
d com.apple.screencapture show-thumbnail -bool false  # no floating preview
d com.apple.screencapture type -string png

## Apps

d com.apple.ActivityMonitor ShowCategory -int 100           # all processes
# Photos doesn't open when you plug in a phone.
d "-currentHost com.apple.ImageCapture" disableHotPlug -bool true
# New documents are plain text.
d com.apple.TextEdit RichText -int 0
# No prompt to back up every new drive you plug in.
d com.apple.TimeMachine DoNotOfferNewDisksForBackup -bool true
d com.apple.dt.Xcode IDEFileExtensionDisplayMode -int 1     # show extensions
d com.apple.dt.Xcode ShowBuildOperationDuration -bool true  # build times
d com.apple.iphonesimulator ScreenShotSaveLocation \
    -string "$HOME/Pictures/Screenshots"

## Restart

# Finder, the Dock, and the menu bar reread their settings when restarted.
if [ "$CHANGED" -gt 0 ]; then
    for app in Finder Dock SystemUIServer; do
        killall "$app" >/dev/null 2>&1
    done
fi
# Quiet when there was nothing to do.
if [ "$CHANGED" -gt 0 ] || [ "$ERRORS" -gt 0 ]; then
    msg="    defaults.sh: $CHANGED setting(s) changed"
    [ "$ERRORS" -gt 0 ] && msg="$msg, $ERRORS error(s)"
    echo "$msg"
fi
[ "$ERRORS" -eq 0 ]
