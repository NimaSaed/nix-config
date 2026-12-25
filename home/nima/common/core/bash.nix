{
  config,
  pkgs,
  lib,
  ...
}:

{
  programs.bash = {
    enable = true;

    # =========================================================================
    # Shell Aliases - Organized by category
    # =========================================================================
    shellAliases = {
      # Vi mode
      sl = "ls";

      # vim -> nvim
      vim = "nvim";

      # List directory contents
      la = "ls -AF";
      ll = "ls -hl";
      l = "ls -a";
      l1 = "ls -1";

      # Navigation
      ".." = "cd ..";
      "cd.." = "cd ..";
      "..." = "cd ../..";
      "...." = "cd ../../..";
      "~" = "cd ~";

      # Clear screen
      c = "clear";
      k = "clear";
      cls = "clear";
      q = "exit";

      # Sudo
      "_" = "sudo";
      svim = "sudo vim";

      # Grep with color
      grep = "grep --color=auto";
      fgrep = "fgrep --color=auto";
      egrep = "egrep --color=auto";

      # Clipboard (X11)
      xclip = "xclip -selection c";

      # Python/Ruby
      p = "python";
      python3 = "python3.13";
      pip3 = "pip";

      # Cat with bat
      cat = "bat";
      ccat = "cat -n";

      # Docker -> Podman
      docker = "podman";
      arch = "docker run --rm -it archlinux/base";
      barch = "docker run --rm -it blackarch bash";
      dockerbash = "docker run --rm -it --entrypoint=/bin/bash";
      dockershell = "docker run --rm -it --entrypoint=/bin/sh";
      nginxservehere = ''docker run --rm -it -p 80:80 -p 443:443 -v "$(pwd):/srv/data" nimasaed/nginxserve'';

      # Edit configs
      vbrc = "vim ~/.bashrc";
      vbpf = "vim ~/.bash_profile";
      vrc = "vim ~/.vimrc";
      vi3c = "vim ~/.config/i3/config";
      vi3b = "vim ~/.config/i3/i3blocks.conf";

      # Notes shortcuts
      en = "cd $n && vim note_index.md && cd";
      gn = "ranger ~/Dropbox/Notes";
      sn = "tree $n";
      n = "~/.scripts/createNote.sh";
      t = "~/.scripts/todo";
    };

    # =========================================================================
    # Bash RC Extra - Custom functions and advanced configuration
    # =========================================================================
    bashrcExtra = ''
            # =======================================================================
            # Special Aliases (require -- flag)
            # =======================================================================
            alias -- -='cd -'  # Go back to previous directory

            # =======================================================================
            # Vi Mode Configuration
            # =======================================================================
            set -o vi
            bind -m vi-command 'Control-l: clear-screen'
            bind -m vi-insert 'Control-l: clear-screen'

            # =======================================================================
            # History Configuration
            # =======================================================================
            export HISTSIZE=10000000
            export HISTCONTROL=ignoredups
            export HISTTIMEFORMAT="%d/%m/%y %T "

            # Append to history, don't overwrite
            shopt -s histappend

            # =======================================================================
            # Environment Variables
            # =======================================================================
            export LC_ALL='en_US.UTF-8'
            export BAT_THEME="Solarized (light)"
            export n=~/Dropbox/Notes/

            # LESS configuration with colors
            export LESS=-R
            export LESS_TERMCAP_mb=$'\E[4;49;31m'     # begin blink
            export LESS_TERMCAP_md=$'\E[1;49;36m'     # begin bold
            export LESS_TERMCAP_me=$'\E[0m'           # reset bold/blink
            export LESS_TERMCAP_so=$'\E[7;49;35m'     # begin reverse video
            export LESS_TERMCAP_se=$'\E[0m'           # reset reverse video
            export LESS_TERMCAP_us=$'\E[4;49;34m'     # begin underline
            export LESS_TERMCAP_ue=$'\E[0m'           # reset underline

            # =======================================================================
            # Platform-Specific Configuration
            # =======================================================================
            if [ "$(uname)" = "Darwin" ]; then
                # macOS
                eval $(gdircolors -b ~/.dircolors/dircolors 2>/dev/null || echo "")
                alias ls='gls --color=auto'
            else
                # Linux
                eval $(dircolors -b ~/.dircolors/dircolors 2>/dev/null || echo "")
                alias ls='ls --color=auto'
                export TERMINAL="st"
                export TERMCMD="st"
                export RUBYOPT="-W0"
                export BROWSER="firefox"
            fi

            # =======================================================================
            # Bitwarden Integration
            # =======================================================================
            if command -v bw &>/dev/null; then
                export SOPS_AGE_KEY_CMD="bw-sops-key"
            fi

            # =======================================================================
            # FZF Configuration
            # =======================================================================
            eval "$(fzf --bash)"

            _fzf_comprun() {
              local command=$1
              shift

              case "$command" in
                cd)           fzf --preview 'tree -L 2 -C {} | head -200'   "$@" ;;
                export|unset) fzf --preview "eval 'echo \$'{}

      "         "$@" ;;
                ssh)          fzf --preview 'dig +short {}'                   "$@" ;;
                *)            fzf --preview 'bat -n --color=always {}' "$@" ;;
              esac
            }

            # =======================================================================
            # Custom Functions
            # =======================================================================

            # Git branch display for prompt
            function git_branch() {
                if [ ! -z "$(git branch 2>/dev/null | grep ^*)" ]; then
                    echo -n "$(git branch 2>/dev/null | grep ^* | colrm 1 2)"
                fi
            }

            # AWS profile display for prompt
            function get_aws_profile {
                if [ ! -z "$AWS_PROFILE" ]; then
                    echo "(''${AWS_PROFILE}[''${AWS_REGION}])";
                fi
            }

            # AWS profile selector
            function aws_profile() {
                local aws_home="$HOME/.aws"
                local profiles=($(cat ''${aws_home}/config | grep "\[profile" | sed 's/\[//g;s/\]//g' | cut -d " " -f 2))

                PS3="Select a profile: [none = 0] "
                select profile in ''${profiles[@]}; do
                    selected=$profile
                    break
                done

                unset $PS3
                if [ ! -z ''${profile} ]; then
                    export AWS_PROFILE="''${profile}"
                    export AWS_REGION=$(cat ''${aws_home}/config | sed -n "/''${profile}/,/\[/p" | grep region | cut -d '=' -f 2 | sed 's/ //g')
                    export AWS_DEFAULT_REGION=$(cat ''${aws_home}/config | sed -n "/''${profile}/,/\[/p" | grep region | cut -d '=' -f 2 | sed 's/ //g')
                    export AWS_ACCESS_KEY_ID=$(cat ''${aws_home}/credentials | sed -n "/''${profile}/,/\[/p" | grep aws_access_key_id | cut -d '=' -f 2 | sed 's/ //g')
                    export AWS_SECRET_ACCESS_KEY=$(cat ''${aws_home}/credentials | sed -n "/''${profile}/,/\[/p" | grep aws_secret_access_key | cut -d '=' -f 2 | sed 's/ //g')
                else
                    export AWS_PROFILE=""
                    export AWS_REGION=""
                    export AWS_ACCESS_KEY_ID=""
                    export AWS_SECRET_ACCESS_KEY=""
                    export AWS_SESSION_TOKEN=""
                    export AWS_ROLE_ARN=""
                fi
            }

            # AWS MFA authentication
            function aws_mfa () {
                aws_profile
                read -s -p "AWS MFA: " MFA

                aws_user=$(aws iam get-user | jq .User.UserName -r)
                mfa_arn=$(aws iam list-mfa-devices --user-name $aws_user | jq .MFADevices[0].SerialNumber -r)
                json=$(aws sts get-session-token --serial-number $mfa_arn --token-code $MFA)

                export AWS_SECRET_ACCESS_KEY=$(echo $json | jq -r .Credentials.SecretAccessKey)
                export AWS_SESSION_TOKEN=$(echo $json | jq -r .Credentials.SessionToken)
                export AWS_ACCESS_KEY_ID=$(echo $json | jq -r .Credentials.AccessKeyId)

                aws_admin_role=$(aws iam list-roles | jq -r '.Roles[] | select(.RoleName=="admin") | .Arn')
                json=$(aws sts assume-role --role-arn $aws_admin_role --role-session-name admin)

                export AWS_SECRET_ACCESS_KEY=$(echo $json | jq -r .Credentials.SecretAccessKey)
                export AWS_SESSION_TOKEN=$(echo $json | jq -r .Credentials.SessionToken)
                export AWS_ACCESS_KEY_ID=$(echo $json | jq -r .Credentials.AccessKeyId)
                export AWS_ROLE_ARN=$aws_admin_role
            }

            # AWS region selector
            function aws_region(){
                aws_regions=($(aws ec2 describe-regions --all-regions --query "Regions[].{Name:RegionName}" --output text))

                PS3="Select a region: [none = 0] "
                select region in ''${aws_regions[@]}; do
                    selected=$region
                    break
                done

                unset $PS3
                if [ ! -z ''${region} ]; then
                    export AWS_REGION="$selected"
                else
                    aws_profile
                fi
            }

            # Connect to a host and attach to a tmux session that uses my tmux config.
            # Usage: tssh [ssh options] <host>       (plain ssh)
            #        ttsh [tsh ssh options] <host>   (Teleport: tsh ssh)
            #
            # The portable config (tmux.nix -> remote.conf) travels inside the SSH
            # command as base64, so there is one connection and no scp. On the
            # remote it is written to ~/.cache/tmux-nima.conf and tmux runs on its
            # own socket (-L nima): tmux only reads -f when a server starts, so a
            # shared default server would ignore it, and the host's own tmux setup
            # stays untouched. Re-running either command re-attaches to the same
            # session.
            #
            # When the session ends (detach, exit or a dropped connection) the
            # remote bash history is copied into a per-host file here; search it
            # with `rhist`.

            # Prints the command to run on the remote host.
            function _tmux_remote_command() {
                local conf="${config.xdg.configHome}/tmux/remote.conf"
                if [ ! -r "$conf" ]; then
                    echo "$conf not found" >&2
                    return 1
                fi
                local payload
                payload=$(base64 < "$conf" | tr -d '\n')
                echo "mkdir -p ~/.cache && echo $payload | base64 -d > ~/.cache/tmux-nima.conf && exec tmux -L nima -f ~/.cache/tmux-nima.conf new-session -A -s main"
            }

            # Copies the remote session's bash history (written by the HISTFILE
            # settings in remote.conf) into a per-host file on this machine.
            # Usage: _tmux_remote_history_fetch <host> <connect command...>
            #
            # The whole remote file is fetched every time and merged by
            # timestamp+command, so repeated fetches add nothing twice and a
            # truncated or reinstalled remote never removes entries already here.
            # Lines before the first timestamp (e.g. a login banner) are ignored.
            function _tmux_remote_history_fetch() {
                local host="''${1##*@}"; shift
                local dir="${config.xdg.dataHome}/remote-history"
                local file="$dir/$host.history" new
                mkdir -p "$dir" || return
                if ! new=$("$@" 'cat ~/.cache/bash_history-nima 2>/dev/null || true'); then
                    echo "could not fetch bash history from $host" >&2
                    return 1
                fi
                [ -n "$new" ] || return 0
                touch "$file"
                printf '%s\n' "$new" | awk '
                    function flush() { if (rec != "" && !seen[rec]++) printf "%s", rec }
                    /^#[0-9]+$/ { flush(); rec = $0 "\n"; next }
                    rec != "" { rec = rec $0 "\n" }
                    END { flush() }
                ' "$file" - > "$file.tmp" && mv "$file.tmp" "$file"
            }

            function tssh() {
                if [ $# -eq 0 ]; then
                    echo "usage: tssh [ssh options] <host>" >&2
                    return 2
                fi
                local cmd
                cmd=$(_tmux_remote_command) || return
                ssh -t "$@" "$cmd"
                local rc=$?
                _tmux_remote_history_fetch "''${@: -1}" ssh "$@"
                return $rc
            }

            function ttsh() {
                if [ $# -eq 0 ]; then
                    echo "usage: ttsh [tsh ssh options] <host>" >&2
                    return 2
                fi
                local cmd
                cmd=$(_tmux_remote_command) || return
                tsh ssh -t "$@" "$cmd"
                local rc=$?
                _tmux_remote_history_fetch "''${@: -1}" tsh ssh "$@"
                return $rc
            }

            # Search a remote host's fetched history with the same fzf picker as
            # Ctrl-R, and print the chosen command.
            # Usage: rhist [host]   (no host: pick one; skipped when there is only one)
            #
            # Runs fzf's own Ctrl-R function in a subshell whose history list has
            # been replaced by the remote file, so nothing leaks into this shell's
            # history.
            function rhist() {
                local dir="${config.xdg.dataHome}/remote-history" host="$1" file
                if [ -z "$host" ]; then
                    host=$(command ls "$dir" 2>/dev/null | sed -n 's/\.history$//p' \
                        | fzf --select-1 --exit-0 --height 40% --prompt 'host> ') || return
                fi
                file="$dir/$host.history"
                if [ ! -r "$file" ]; then
                    echo "rhist: no history for $host" >&2
                    return 1
                fi
                (history -c; history -r "$file"; unset READLINE_POINT; __fzf_history__)
            }

            # Tab completion for rhist: the hosts that have a fetched history file.
            function _rhist_complete() {
                local dir="${config.xdg.dataHome}/remote-history" hosts
                [ "$COMP_CWORD" -eq 1 ] || return
                hosts=$(command ls "$dir" 2>/dev/null | sed -n 's/\.history$//p')
                COMPREPLY=($(compgen -W "$hosts" -- "$2"))
            }
            complete -F _rhist_complete rhist

            # Proxy management
            function SetProxy(){
                location=''${2:-"localhost:8080"}
                if [ "''${1:-set}" = "set" ]; then
                    echo "Setting http and https proxy to $location"
                    export HTTP_PROXY=http://''${location}
                    export HTTPS_PROXY=http://''${location}
                    export all_proxy=http://''${location}
                elif [ "''${1:-set}" = "unset" ]; then
                    echo "Unsetting http and https proxy"
                    unset -v HTTP_PROXY
                    unset -v HTTPS_PROXY
                    unset -v all_proxy
                fi
            }

            # Public IP lookup
            function public_ip() {
                public_ip=$(dig +short myip.opendns.com @resolver1.opendns.com)
                echo -n $public_ip
            }

            # Utility functions
            function news() { curl -s getnews.tech/"$@"; }
            function cht() { curl -s cht.sh/"$@"; }
            function rate() { curl -s rate.sx/"$@"; }
            function dic() { curl -s dict://dict.org/d:"$@"; }

            function wttr() {
                local request="wttr.in/''${1-}?0"
                [ "$COLUMNS" -lt 125 ] && request+='?n'
                curl -SH "Accept-Language: ''${LANG%_*}" --compressed "$request"
            }

            # Docker helper functions
            function sslscan(){ docker run --rm -e URL=''${1:-localhost} -e PORT=''${2:-443} nimasaed/sslscan; }
            function dockerbashhere() {
                dirname=''${PWD##*/}
                docker run --rm -it --entrypoint=/bin/bash -v `pwd`:/''${dirname} -w /''${dirname} "$@"
            }
            function dockershellhere() {
                dirname=''${PWD##*/}
                docker run --rm -it --entrypoint=/bin/sh -v `pwd`:/''${dirname} -w /''${dirname} "$@"
            }
            function dockerpwshhere() {
                dirname=''${PWD##*/}
                docker run --rm -it -v `pwd`:/''${dirname} -w /''${dirname} mcr.microsoft.com/powershell
            }
            function webgoat(){ docker run --rm -p 8080:8080 -p 9090:9090 -e TZ=Europe/Amsterdam --name webgoat webgoat/goatandwolf; }

            # List users (educational)
            function list_users() {
                while IFS=: read login a b c name e; do
                    printf "%-30s %s\n" "$login" "$name"
                done < /etc/passwd
            }


            # YouTube transcript helper
            #yt() {
            #    if [ "$#" -eq 0 ] || [ "$#" -gt 2 ]; then
            #        echo "Usage: yt [-t | --timestamps] youtube-link"
            #        echo "Use the '-t' flag to get the transcript with timestamps."
            #        return 1
            #    fi

            #    transcript_flag="--transcript"
            #    if [ "$1" = "-t" ] || [ "$1" = "--timestamps" ]; then
            #        transcript_flag="--transcript-with-timestamps"
            #        shift
            #    fi
            #    local video_link="$1"
            #    fabric-ai -y "$video_link" $transcript_flag
            #}

            # =======================================================================
            # Fabric AI Pattern Aliases
            # =======================================================================
            #if [ -d "$HOME/.config/fabric/patterns" ]; then
            #    for pattern_file in $HOME/.config/fabric/patterns/*; do
            #        if [ -f "$pattern_file" ]; then
            #            pattern_name=$(basename "$pattern_file")
            #            alias $pattern_name="fabric-ai --pattern $pattern_name"
            #        fi
            #    done
            #fi

            # =======================================================================
            # Custom Prompt (PS1) - Replaces Starship
            # =======================================================================
            PS1="\n"
            PS1+="\[\e[0;49;36m\]\[\e[0;49;96m\]\w\[\e[0;49;36m\] "
            PS1+="\[\e[0;49;33m\]\$(git_branch) "
            PS1+="\[\e[7;49;93m\]\$(get_aws_profile)"
            PS1+="\[\e[0;49;39m\]"
            PS1+="\[\e[1;49;39m\]>_\[\e[0;49;39m\] "
            PS2=">> "

            # =======================================================================
            # PATH Additions
            # =======================================================================
            export PATH="/Users/nima/.lmstudio/bin:$PATH"
            export PATH="/Users/nima/.local/bin:$PATH"

            # =======================================================================
            # MSF (Metasploit) Docker Aliases
            # =======================================================================
            msf_path="''${HOME}/Dropbox/Projects/dockers/msf/docker-compose.yml"
            if [ -f "$msf_path" ]; then
                alias msf="docker-compose -f ''${msf_path} up --detach"
                alias msf2="docker-compose -f ''${msf_path} up --scale msf=2 --detach"
                alias msf3="docker-compose -f ''${msf_path} up --scale msf=3 --detach"
                alias msfcon="docker attach msf-msf-1"
                alias msfcon2="docker attach msf-msf-2"
                alias msfcon3="docker attach msf-msf-3"
                alias msfstop="docker-compose -f ''${msf_path} stop"
                alias msfdown="docker-compose -f ''${msf_path} down"
            fi
    '';

    # =========================================================================
    # Interactive shells only
    # =========================================================================
    # bashrcExtra is also sourced for `ssh host command`, which has no terminal.
    initExtra = ''
      # Make C-s work with C-r (search command)
      stty stop undef

      # Tmux Auto-Start (Optional - comment out if not desired)
      if [ -z "$TMUX" ]; then
          tmux new -t Main
      fi
    '';
  };
}
