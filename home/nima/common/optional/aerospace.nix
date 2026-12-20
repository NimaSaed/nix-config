{ pkgs, ... }:

let
  # Spotlight is already running, so `open -a Spotlight` doesn't show the
  # search panel. Send Cmd-Space with explicit flags so Option isn't included.
  spotlight = pkgs.writeText "spotlight.js" ''
    ObjC.import('CoreGraphics');
    for (const down of [true, false]) {
      const space = $.CGEventCreateKeyboardEvent(null, 49, down);
      $.CGEventSetFlags(space, $.kCGEventFlagMaskCommand);
      $.CGEventPost($.kCGSessionEventTap, space);
    }
  '';

  # Request an actual lock, not display sleep. This is the private macOS API
  # used by Hammerspoon; report a missing symbol if a macOS update removes it.
  lockScreen = pkgs.writeText "lock-screen.js" ''
    try {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/login.framework').load;
      ObjC.bindFunction('SACLockScreenImmediate', ['void', []]);
      $.SACLockScreenImmediate();
    } catch (error) {
      const app = Application.currentApplication();
      app.includeStandardAdditions = true;
      app.displayAlert('Could not lock the screen. Press Control-Command-Q.', { message: String(error) });
    }
  '';
in
{
  home.file.".aerospace.toml".text = ''
    # Managed by home-manager — do not edit directly
    # Source: home/nima/common/optional/aerospace.nix

    after-login-command = []
    after-startup-command = ['workspace 1']

    start-at-login = true

    # Keep explicit Sway-style splits, even with one child or nested splits
    # in the same direction. Flattening would undo `split` immediately.
    enable-normalization-flatten-containers = false
    enable-normalization-opposite-orientation-for-nested-containers = false

    accordion-padding = 30
    default-root-container-layout = 'tiles'
    default-root-container-orientation = 'auto'

    key-mapping.preset = 'qwerty'

    on-focused-monitor-changed = ['move-mouse monitor-lazy-center']

    [gaps]
    inner.horizontal = 10
    inner.vertical   = 10
    outer.left       = 10
    outer.bottom     = 10
    outer.top        = 10
    outer.right      = 10

    [mode.main.binding]
    # Option stands in for Sway's Super, leaving Command for macOS apps.
    alt-enter = 'exec-and-forget open -n -b org.alacritty'
    alt-shift-q = 'close'
    alt-shift-c = 'reload-config'

    alt-d = 'exec-and-forget /usr/bin/osascript -l JavaScript ${spotlight}'
    alt-backspace = 'exec-and-forget /usr/bin/osascript -l JavaScript ${lockScreen}'

    # Region / full screen to clipboard, not files.
    alt-shift-s = 'exec-and-forget /usr/sbin/screencapture -ic'
    alt-shift-p = 'exec-and-forget /usr/sbin/screencapture -c'

    # Vertical / horizontal accordion approximate stacking / tabbed.
    alt-b = 'split horizontal'
    alt-v = 'split vertical'
    alt-e = 'layout tiles horizontal vertical'
    alt-s = 'layout v_accordion'
    alt-w = 'layout h_accordion'
    alt-f = 'fullscreen --no-outer-gaps'
    alt-shift-space = 'layout floating tiling'

    # Allow focus and movement across monitor edges, as in Sway.
    alt-h     = 'focus --boundaries all-monitors-outer-frame left'
    alt-j     = 'focus --boundaries all-monitors-outer-frame down'
    alt-k     = 'focus --boundaries all-monitors-outer-frame up'
    alt-l     = 'focus --boundaries all-monitors-outer-frame right'
    alt-left  = 'focus --boundaries all-monitors-outer-frame left'
    alt-down  = 'focus --boundaries all-monitors-outer-frame down'
    alt-up    = 'focus --boundaries all-monitors-outer-frame up'
    alt-right = 'focus --boundaries all-monitors-outer-frame right'

    alt-shift-h     = 'move --boundaries all-monitors-outer-frame left'
    alt-shift-j     = 'move --boundaries all-monitors-outer-frame down'
    alt-shift-k     = 'move --boundaries all-monitors-outer-frame up'
    alt-shift-l     = 'move --boundaries all-monitors-outer-frame right'
    alt-shift-left  = 'move --boundaries all-monitors-outer-frame left'
    alt-shift-down  = 'move --boundaries all-monitors-outer-frame down'
    alt-shift-up    = 'move --boundaries all-monitors-outer-frame up'
    alt-shift-right = 'move --boundaries all-monitors-outer-frame right'

    # Like sway.nix, handle both side-by-side and vertically stacked screens.
    alt-comma  = ['move-workspace-to-monitor left', 'move-workspace-to-monitor up']
    alt-period = ['move-workspace-to-monitor right', 'move-workspace-to-monitor down']

    # Number row: switch, or send a window without following it.
    alt-1 = 'workspace 1'
    alt-2 = 'workspace 2'
    alt-3 = 'workspace 3'
    alt-4 = 'workspace 4'
    alt-5 = 'workspace 5'
    alt-6 = 'workspace 6'
    alt-7 = 'workspace 7'
    alt-8 = 'workspace 8'
    alt-9 = 'workspace 9'
    alt-0 = 'workspace 10'

    alt-shift-1 = 'move-node-to-workspace 1'
    alt-shift-2 = 'move-node-to-workspace 2'
    alt-shift-3 = 'move-node-to-workspace 3'
    alt-shift-4 = 'move-node-to-workspace 4'
    alt-shift-5 = 'move-node-to-workspace 5'
    alt-shift-6 = 'move-node-to-workspace 6'
    alt-shift-7 = 'move-node-to-workspace 7'
    alt-shift-8 = 'move-node-to-workspace 8'
    alt-shift-9 = 'move-node-to-workspace 9'
    alt-shift-0 = 'move-node-to-workspace 10'

    # Keep the Voyager's right-hand shortcuts and move-and-follow behavior.
    # Shift+P is now the full screenshot; use Shift+5 to send to workspace 5.
    alt-y = 'workspace 1'
    alt-u = 'workspace 2'
    alt-i = 'workspace 3'
    alt-o = 'workspace 4'
    alt-p = 'workspace 5'
    alt-n = 'workspace 6'
    alt-m = 'workspace 7'

    alt-shift-y = ['move-node-to-workspace 1', 'workspace 1']
    alt-shift-u = ['move-node-to-workspace 2', 'workspace 2']
    alt-shift-i = ['move-node-to-workspace 3', 'workspace 3']
    alt-shift-o = ['move-node-to-workspace 4', 'workspace 4']
    alt-shift-n = ['move-node-to-workspace 6', 'workspace 6']
    alt-shift-m = ['move-node-to-workspace 7', 'workspace 7']

    alt-space = 'mode apps'
    alt-shift-semicolon = 'mode service'
    alt-r = 'mode resize'

    [mode.resize.binding]
    h     = 'resize width -10'
    j     = 'resize height +10'
    k     = 'resize height -10'
    l     = 'resize width +10'
    left  = 'resize width -10'
    down  = 'resize height +10'
    up    = 'resize height -10'
    right = 'resize width +10'
    enter = 'mode main'
    esc   = 'mode main'

    [mode.apps.binding]
    esc = 'mode main'
    t = ['exec-and-forget open -b org.alacritty', 'mode main']
    b = ['exec-and-forget open /Applications/Safari.app', 'mode main']
    s = ['exec-and-forget open /Applications/Slack.app', 'mode main']
    m = ['exec-and-forget open /Applications/Microsoft\ Teams.app', 'mode main']
    e = ['exec-and-forget open /System/Applications/Mail.app', 'mode main']
    c = ['exec-and-forget open /System/Applications/Calendar.app', 'mode main']

    [mode.service.binding]
    esc       = ['reload-config', 'mode main']
    r         = ['flatten-workspace-tree', 'mode main']
    f         = ['layout floating tiling', 'mode main']
    backspace = ['close-all-windows-but-current', 'mode main']

    alt-shift-h = ['join-with left', 'mode main']
    alt-shift-j = ['join-with down', 'mode main']
    alt-shift-k = ['join-with up', 'mode main']
    alt-shift-l = ['join-with right', 'mode main']

    # Window assignment rules

    # Terminal → workspace 1
    [[on-window-detected]]
    if.app-id = 'org.alacritty'
    run = 'move-node-to-workspace 1'

    # Browser → workspace 2
    [[on-window-detected]]
    if.app-id = 'com.apple.Safari'
    run = 'move-node-to-workspace 2'

    [[on-window-detected]]
    if.app-id = 'com.brave.Browser'
    run = 'move-node-to-workspace 2'

    [[on-window-detected]]
    if.app-id = 'org.mozilla.firefox'
    run = 'move-node-to-workspace 2'

    # Bitwarden → floating (AeroSpace doesn't support resize in on-window-detected)
    [[on-window-detected]]
    if.app-id = 'com.bitwarden.desktop'
    run = 'layout floating'

    # Communication → workspace 3
    [[on-window-detected]]
    if.app-id = 'com.tinyspeck.slackmacgap'
    run = 'move-node-to-workspace 3'

    [[on-window-detected]]
    if.app-id = 'com.microsoft.teams2'
    run = 'move-node-to-workspace 3'

    # Zoom (as on Sway), Mail & Calendar → workspace 4
    [[on-window-detected]]
    if.app-id = 'us.zoom.xos'
    run = 'move-node-to-workspace 4'

    [[on-window-detected]]
    if.app-id = 'com.apple.mail'
    run = 'move-node-to-workspace 4'

    [[on-window-detected]]
    if.app-id = 'com.apple.iCal'
    run = 'move-node-to-workspace 4'

    # 3D / CAD → workspace 5
    [[on-window-detected]]
    if.app-id = 'com.bambulab.bambu-studio'
    run = 'move-node-to-workspace 5'

    [[on-window-detected]]
    if.app-id = 'org.freecadweb.FreeCAD'
    run = 'move-node-to-workspace 5'

    [[on-window-detected]]
    if.app-id = 'org.blenderfoundation.blender'
    run = 'move-node-to-workspace 5'
  '';
}
