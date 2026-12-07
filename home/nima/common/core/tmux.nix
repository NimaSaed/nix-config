{
  config,
  pkgs,
  lib,
  ...
}:

{
  programs.tmux = {
    enable = true;

    package = pkgs.tmux.override { withSixel = false; };
    terminal = "xterm-256color";

    # Start window and pane numbering at 1 (0 is too far!)
    baseIndex = 1;

    # Vi mode keybindings
    keyMode = "vi";

    # Default 500ms disambiguates a bare Esc from the start of an Alt/arrow
    # escape sequence, but it makes Esc feel laggy in vim.
    escapeTime = 10;

    # Mouse support
    mouse = false;

    # Increase history limit significantly
    historyLimit = 10000000;

    # Custom configuration
    extraConfig = ''
      # =========================================================================
      # Prefix Key
      # =========================================================================
      # Local: default C-b prefix; the keyboard's J+K chord emits it in one tap.
      #
      # Remote (over SSH): switch to C-a so a nested tmux is reachable. The
      # outer/local tmux consumes C-b, so the inner server must answer to a
      # different key. The server inherits SSH_CONNECTION/SSH_TTY from the
      # shell that started it, so this is evaluated once at server start.
      # C-a C-a sends a literal C-a through (readline beginning-of-line).
      if-shell '[ -n "$SSH_CONNECTION" ] || [ -n "$SSH_TTY" ]' {
        unbind-key C-b
        set-option -g prefix C-a
        bind-key C-a send-prefix
      }

      # =========================================================================
      # Extended Keys
      # =========================================================================
      # Pass through modified keys (Shift/Ctrl/Alt+Enter, etc.) via the CSI-u /
      # modifyOtherKeys protocol so TUIs like pi can distinguish them. Without
      # this tmux collapses e.g. Shift+Enter down to a plain Enter.
      set -s extended-keys on
      # -q: the option only exists in tmux >= 3.5. This config is also shipped
      # to remote hosts (see remote.conf below) that may run an older tmux,
      # where it would otherwise report "invalid option" at every start.
      set -gq extended-keys-format csi-u
      set -as terminal-features 'xterm*:extkeys'

      # =========================================================================
      # Clipboard (OSC 52)
      # =========================================================================
      set -s set-clipboard on

      # =========================================================================
      # Vi Copy Mode Settings
      # =========================================================================
      set-window-option -g mode-keys vi

      # Setup 'v' to begin selection as in Vim
      bind-key -T copy-mode-vi 'v' send -X begin-selection

      # Platform-specific clipboard integration
      ${
        if pkgs.stdenv.isDarwin then
          ''
            # macOS - use pbcopy
            bind-key -T copy-mode-vi 'y' send -X copy-pipe-and-cancel "pbcopy"
          ''
        else
          ''
            # Linux/Wayland - use wl-copy. This system runs Wayland, and xclip
            # is an X11 client (and is not installed).
            bind-key -T copy-mode-vi 'y' send -X copy-pipe-and-cancel '${pkgs.wl-clipboard}/bin/wl-copy'
          ''
      }

      # =========================================================================
      # Session Environment
      # =========================================================================
      # Refresh Wayland variables from the attaching client. tmux's default
      # update-environment list covers DISPLAY but not WAYLAND_DISPLAY /
      # SWAYSOCK, so a tmux server that outlives the compositor it was started
      # under keeps handing the old socket to new panes, and Wayland apps
      # (fuzzel, wl-copy, swaymsg) fail with "failed to connect to wayland".
      set-option -ga update-environment "WAYLAND_DISPLAY SWAYSOCK"

      # =========================================================================
      # Pane Styling
      # =========================================================================
      set -g pane-border-style fg=colour15
      set -g pane-active-border-style fg=colour1

      # =========================================================================
      # Status Bar Configuration
      # =========================================================================
      set-option -g status-style bg=default
      set-option -g status-style fg=default
      set -g status-left '''
      set -g status-right '''
      set -g status-interval 0
      set-option -g status-position bottom

      # =========================================================================
      # Key Bindings
      # =========================================================================

      # Reload tmux config
      bind r source-file ${config.xdg.configHome}/tmux/tmux.conf

      # Clear history
      bind-key L clear-history

      # Move pane to other windows
      bind m command-prompt "move-pane -t ':%%'"

      # Move window
      bind M command-prompt "move-window -t ':%%'"

      # Pi session picker: tree of only the windows running pi, with their
      # state glyph in the name (set by the pi tmux-status extension via the
      # @pi_state window option). Enter jumps to the selected window.
      #
      # Custom -F: tmux's default row format appends the pane title, which pi
      # sets to "π - <session> - <dir>", so the session name showed twice.
      # Rows: pane -> command; window -> name + dimmed path; session -> count.
      bind P choose-tree -w -f '#{@pi_state}' -F '#{?pane_format,#{pane_current_command},#{?window_format,#{window_name}#{window_flags}  #[dim]#{s|^${config.home.homeDirectory}|~|:#{pane_current_path}},#{session_windows} windows#{?session_attached, (attached),}}}'

      # Open new pane in current path
      bind '"' split-window -v -c "#{pane_current_path}"
      bind % split-window -h -c "#{pane_current_path}"

      # Use vim-like keys for splits and windows
      bind-key v split-window -h -c "#{pane_current_path}"
      bind-key s split-window -v -c "#{pane_current_path}"

      # =========================================================================
      # Vim-Style Pane Navigation
      # =========================================================================
      bind-key -r h select-pane -L
      bind-key -r j select-pane -D
      bind-key -r k select-pane -U
      bind-key -r l select-pane -R

      # =========================================================================
      # Pane Resizing via the Oryx Nav Layer
      # =========================================================================
      # Prefix + Nav-H/J/K/L emits these arrows. Repeatable arrow events avoid
      # holding base h/j/k, which would turn into home-row modifiers.
      bind-key -r Left resize-pane -L 5
      bind-key -r Down resize-pane -D 5
      bind-key -r Up resize-pane -U 5
      bind-key -r Right resize-pane -R 5

      # =========================================================================
      # Shell Configuration
      # =========================================================================
      set-option -g default-shell ${pkgs.bash}/bin/bash
      set-option -g default-command ${pkgs.bash}/bin/bash
    '';
  };

  # ===========================================================================
  # Portable copy for non-Nix remote hosts
  # ===========================================================================
  # The `tssh` shell function (bash.nix) sends this file over SSH and starts
  # tmux with it. It is the generated tmux.conf minus the lines that only work
  # on this machine:
  #   - anything naming a /nix/store path (wl-copy binding, default-shell,
  #     default-command): those paths do not exist on the remote, and a missing
  #     default-command makes every pane exit immediately;
  #   - the macOS pbcopy binding.
  # tmux has no default `y` in copy-mode-vi, so the dropped clipboard binding
  # is replaced by one that copies to the tmux buffer; set-clipboard then
  # forwards it to the local terminal's clipboard through OSC 52.
  xdg.configFile."tmux/remote.conf".text =
    let
      full = config.xdg.configFile."tmux/tmux.conf".text;
      isLocalOnly = line: lib.hasInfix "/nix/store" line || lib.hasInfix "pbcopy" line;
      portable = lib.filter (line: !isLocalOnly line) (lib.splitString "\n" full);
      remoteOnly = ''

        # Remote-only: no clipboard tool to pipe to, rely on OSC 52 instead.
        bind-key -T copy-mode-vi 'y' send -X copy-selection-and-cancel

        # Remote-only: bash in these panes keeps its own history file and
        # appends to it after every command, so tssh/ttsh (bash.nix) can copy
        # it to the laptop and `rhist` can search it there. The separate file
        # keeps my commands apart from other logins on a shared account.
        # HISTTIMEFORMAT/HISTCONTROL/HISTSIZE mirror "History Configuration"
        # in bash.nix.
        #
        # These arrive as environment variables, so the remote's own bashrc
        # runs after them and can overwrite them: Debian/Ubuntu's default sets
        # HISTCONTROL=ignoreboth and HISTSIZE=1000. PROMPT_COMMAND runs before
        # every prompt, i.e. after bashrc, so it re-applies the two that get
        # overwritten. A bashrc that replaces PROMPT_COMMAND still defeats this.
        set-environment -g HISTFILE ~/.cache/bash_history-nima
        set-environment -g HISTTIMEFORMAT '%d/%m/%y %T '
        set-environment -g HISTCONTROL ignoredups
        set-environment -g HISTSIZE 10000000
        set-environment -g PROMPT_COMMAND 'HISTCONTROL=ignoredups; HISTSIZE=10000000; history -a'
      '';
    in
    # `bind r` must reload the file tssh writes on the remote, not the local path.
    builtins.replaceStrings [ "${config.xdg.configHome}/tmux/tmux.conf" ] [ "~/.cache/tmux-nima.conf" ]
      (lib.concatStringsSep "\n" portable + remoteOnly);
}
