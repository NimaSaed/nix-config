# Tests for devvm, run by `nix flake check` (see test.nix).
#
# Proxmox, Bitwarden, ssh and sudo are fakes. The check for unsaved work runs for
# real, on git repositories in a temporary folder that stands in for the VM.
# Usage: bash test.sh DEVVM_BINARY

set -euo pipefail

T=$(mktemp -d)
trap 'chmod -R u+rwX "$T"; rm -rf "$T"' EXIT
export T HOME="$T/home" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset XDG_STATE_HOME XDG_DATA_HOME
mkdir -p "$T/bin" "$T/probe" "$HOME"
git config --file "$T/gitconfig" user.name test
git config --file "$T/gitconfig" user.email test@example.com
git config --file "$T/gitconfig" init.defaultBranch main

# The packaged script without its PATH line, which would hide the fakes.
sed '/^export PATH=/d' "$1" >"$T/devvm"

# --- Fakes -------------------------------------------------------------------

fake() {
  { echo "#!$BASH"; cat; } >"$T/bin/$1"
  chmod +x "$T/bin/$1"
}

fake bw <<'EOF'
case "$1 ${2:-}" in
  "status "*) echo '{"status":"unlocked"}' ;;
  "get password") echo 'devvm@pve!cli=TOKEN' ;;
  "get item") echo '{"fields":[{"name":"GH_TOKEN","value":"it'"'"'s $ecret"}]}' ;;
esac
EOF

# Answers from $T/vms.json and logs every change as "METHOD PATH DATA...".
fake curl <<'EOF'
[[ "$*" != *remote_ip* ]] || { echo "${PVE_ADDRESS:-10.0.0.2 8006}"; exit; }
data="" prev="" method=""
for arg; do
  [[ $prev != -X ]] || method=$arg
  [[ $prev != --data-urlencode ]] || data+=" $arg"
  [[ $arg != *TOKEN* ]] || echo "TOKEN IN ARGUMENTS" >>"$T/log"
  prev=$arg
done
path=${prev#*/api2/json}
[[ $method == GET ]] || echo "$method $path$data" >>"$T/log"
case "$method $path" in
  *"/clone")
    [[ -z ${CLONE_DENIED:-} ]] || { echo '{"message":"no permission"}'; exit 22; }
    [[ -z ${UNREACHABLE:-} ]] || exit 7
    grep -o 'Created by devvm.*' <<<"$data" >"$T/description"
    echo '{"data":"UPID:task"}' ;;
  *"/firewall/"*)
    [[ -z ${FIREWALL_DENIED:-} ]] || { echo '{"message":"no permission"}'; exit 22; }
    echo '{"data":null}' ;;
  "GET "*"/config") jq -Rs '{data: {name: "x", description: .}}' "$T/description" ;;
  *"/tasks/"*)
    [[ -z ${OFFLINE:-} ]] || exit 28
    if [[ -n ${FLAKY:-} && ! -e $T/dropped ]]; then touch "$T/dropped"; exit 28; fi
    echo "{\"data\":{\"status\":\"stopped\",\"exitstatus\":\"${TASK_RESULT:-OK}\"}}" ;;
  *"/cluster/resources") cat "$T/vms.json" ;;
  *"/cluster/nextid") echo '{"data":"150"}' ;;
  *"/network-get-interfaces")
    [[ -z ${NO_AGENT:-} ]] || { echo '{"message":"QEMU guest agent is not running"}'; exit 22; }
    echo '{"data":{"result":[{"name":"podman0","ip-addresses":[{"ip-address-type":"ipv4","ip-address":"10.88.0.1"}]},{"name":"eth0","ip-addresses":[{"ip-address-type":"ipv4","ip-address":"10.0.0.5"}]}]}}' ;;
  *"/file-read") echo '{"data":{"content":"ssh-ed25519 AAAA root@vm"}}' ;;
  "DELETE "*"/${IN_USE:-none}") echo '{"message":"base volume in use"}'; exit 22 ;;
  *) echo '{"data":"UPID:task"}' ;;
esac
EOF

fake ssh <<'EOF'
echo "ssh $*" >>"$T/ssh_log"
case "$*" in
  *" true")
    [[ -z ${SSH_REFUSED:-} ]] || { echo "Permission denied (publickey)." >&2; exit 255; } ;;
  *"mkdir -p ~/.pi/agent/sessions") mkdir -p "$T/vm/.pi/agent/sessions" ;;
  *"bash -s") HOME="$T/vm" PATH="$T/vmbin:$PATH" bash -s ;;
  *"bash -s -- "*) PATH="$T/probe:$PATH" bash -c "${@: -1}" ;;
  *"/run/devvm/env"*) cat >"$T/env" ;;
  *"bash -l -s"*) cat >/dev/null ;;
  *"set -- /nix/store/abc-image/"*) cat >"$T/upload_header"; echo '{"data":"UPID:upload"}' ;;
esac
EOF

RSYNC=$(type -P rsync)
export RSYNC
fake rsync <<'EOF'
[[ -z ${RSYNC_FAILS:-} ]] || exit 1
args=()
for arg; do args+=("${arg/#*.devvm:/$T/vm/}"); done
exec "$RSYNC" "${args[@]}"
EOF
fake sudo <<'EOF'
[[ $1 == -n ]] && shift
exec "$@"
EOF
fake sleep </dev/null
# In the VM: stands in for connecting to an address. The home network becomes
# unreachable after $RULES_DELAY tries, or never does with NOT_ISOLATED.
fake timeout <<'EOF'
address=${*: -2}
echo "$address" >>"$T/probes"
case "$address" in
  "1.1.1.1 443") [[ -z ${NO_INTERNET:-} ]] ;;
  "10.0.0.2 8006")
    [[ -n ${NOT_ISOLATED:-} ]] || (($(grep -c "^10" "$T/probes") <= ${RULES_DELAY:-0})) ;;
  *) echo "unexpected address: $address" >&2; exit 0 ;;
esac
EOF
mv "$T/bin/timeout" "$T/probe/"
fake nix <<'EOF'
echo /nix/store/abc-image
EOF

# --- Helpers -----------------------------------------------------------------

failures=0
ok() { echo "ok    $1"; }
bad() {
  echo "FAIL  $1"
  sed 's/^/        /' "$T/out"
  failures=$((failures + 1))
}

devvm() {
  : >"$T/log"
  : >"$T/ssh_log"
  rm -f "$T/dropped" "$T/probes" "$T/env"
  PATH="$T/bin:$PATH" "$BASH" "$T/devvm" "$@" >"$T/out" 2>&1 </dev/null
}

# vm ID NAME [POOL] / template ID NAME: entries for vms.json
vm() { echo "{\"type\":\"qemu\",\"vmid\":$1,\"name\":\"$2\",\"pool\":\"${3:-devvm}\",\"status\":\"running\"}"; }
template() { echo "{\"type\":\"qemu\",\"vmid\":$1,\"name\":\"$2\",\"pool\":\"devvm\",\"template\":1}"; }
proxmox_has() { printf '%s\n' "$@" | jq -s '{data: .}' >"$T/vms.json"; }

code=0123456789abcdef0123456789abcdef

# A VM "proj" with ID 101, created from this machine, with one pushed repo.
setup() {
  chmod -R u+rwX "$T/vm" 2>/dev/null || true
  rm -rf "$T/vm" "$T/vmbin" "$T/remote.git" "$HOME/.local" "$HOME/.pi"
  echo "Created by devvm: $code" >"$T/description"
  mkdir -p "$T/vm" "$T/vmbin" "$HOME/.local/state/devvm/proj"
  echo 101 >"$HOME/.local/state/devvm/proj/vmid"
  echo "$code" >"$HOME/.local/state/devvm/proj/code"
  touch "$HOME/.local/state/devvm/proj/ssh_config"
  proxmox_has "$(vm 101 proj)"
  git init -q --bare "$T/remote.git"
  repo=$T/vm/proj
  git clone -q "$T/remote.git" "$repo" 2>/dev/null
  echo one >"$repo/file"
  git -C "$repo" add file
  git -C "$repo" commit -qm one
  git -C "$repo" push -q origin HEAD
}

destroyed() { grep -q "^DELETE .*/qemu/$1 " "$T/log"; }

# refuses DESCRIPTION EXPECTED_OUTPUT ARGS...: must fail and change nothing.
refuses() {
  local description=$1 expected=$2
  shift 2
  if devvm "$@" || [[ -s $T/log ]] || ! grep -q -- "$expected" "$T/out"; then
    bad "$description"
  else
    ok "$description"
  fi
}

# destroys DESCRIPTION ID ARGS...
destroys() {
  local description=$1 id=$2
  shift 2
  if devvm "$@" && destroyed "$id"; then ok "$description"; else bad "$description"; fi
}

# --- down: unsaved work ------------------------------------------------------

setup
destroys "down: destroys when everything is pushed" 101 down proj
[[ ! -e $HOME/.local/state/devvm/proj ]] || bad "down: removes the local state"

setup; echo two >"$repo/file"
refuses "down: modified file" "uncommitted changes" down proj
setup; touch "$repo/new"
refuses "down: untracked file" "uncommitted changes" down proj
setup; touch "$repo/new"; git -C "$repo" config status.showUntrackedFiles no
refuses "down: untracked file, hidden by git config" "uncommitted changes" down proj
setup; git -C "$repo" commit -q --allow-empty -m two
refuses "down: unpushed commit" "unpushed commits" down proj
setup; git -C "$repo" checkout -q --detach; git -C "$repo" commit -q --allow-empty -m two
refuses "down: unpushed commit on no branch" "unpushed commits" down proj
setup; git -C "$repo" branch -q other; git -C "$repo" checkout -q other
git -C "$repo" commit -q --allow-empty -m two; git -C "$repo" checkout -q --orphan empty
git -C "$repo" rm -rqf .
refuses "down: unpushed commit while HEAD has none" "unpushed commits" down proj
setup; echo two >"$repo/file"; git -C "$repo" stash -q
refuses "down: stash" "stashed changes" down proj
setup; touch "$repo"/new{01..12}
refuses "down: shows what is not committed" "?? new10" down proj
! grep -q "new11" "$T/out" || bad "down: shortens a long list"
setup; mkdir -p "$T/vm/work/team/deep"; git -C "$T/vm/work/team/deep" init -q; touch "$T/vm/work/team/deep/f"
refuses "down: another repo, deeper down" "team/deep: uncommitted" down proj
setup; git init -q "$T/vm/node_modules"; touch "$T/vm/node_modules/new"
refuses "down: a repo that is called node_modules" "node_modules: uncommitted" down proj
setup; echo node_modules/ >"$repo/.gitignore"; git -C "$repo" add .gitignore
git -C "$repo" commit -qm ignore; git -C "$repo" push -q origin HEAD
mkdir "$repo/node_modules"; git init -q "$repo/node_modules/dep"; touch "$repo/node_modules/dep/new"
destroys "down: skips downloaded dependencies" 101 down proj
setup; git -C "$repo" worktree add -q "$T/vm/tree" -b tree; touch "$T/vm/tree/new"
refuses "down: worktree" "tree: uncommitted" down proj
setup; git clone -q "$T/remote.git" "$T/vm/a
b"; touch "$T/vm/a
b/new"
refuses "down: folder name with a newline" "uncommitted changes" down proj
setup; git init -q "$T/vm/empty"
destroys "down: a repo without commits is fine" 101 down proj

# --- down: incomplete checks -------------------------------------------------

if [[ $(id -u) != 0 ]]; then
  setup; mkdir -p "$T/vm/locked/repo"; chmod 000 "$T/vm/locked"
  refuses "down: unreadable folder" "could not check" down proj
fi
if [[ $(id -u) != 0 ]]; then
  # As in the VM: root's find can read the folder, but git cannot.
  setup; mkdir "$repo/locked"; touch "$repo/locked/work"; chmod 000 "$repo/locked"
  cat >"$T/vmbin/sudo" <<EOF
#!$BASH
shift
chmod 755 "$repo/locked"
"\$@" >"$T/found"
chmod 000 "$repo/locked"
cat "$T/found"
EOF
  chmod +x "$T/vmbin/sudo"
  refuses "down: git warns about an unreadable folder" "warning: could not open directory" down proj
  echo locked/ >"$repo/.gitignore"; git -C "$repo" add .gitignore
  git -C "$repo" commit -qm ignore; git -C "$repo" push -q origin HEAD
  destroys "down: an unreadable folder in .gitignore is fine" 101 down proj
fi
setup; printf '#!%s\nexit 128\n' "$BASH" >"$T/vmbin/git"; chmod +x "$T/vmbin/git"
refuses "down: git fails" "could not check" down proj
setup; printf '#!%s\nexit 1\n' "$BASH" >"$T/vmbin/sudo"; chmod +x "$T/vmbin/sudo"
refuses "down: sudo fails" "could not check" down proj
setup
SSH_REFUSED=1 refuses "down: SSH login refused" "not approved" down proj
RSYNC_FAILS=1 refuses "down: sessions cannot be saved" "could not save" down proj

# --- down: --force -----------------------------------------------------------

setup; echo two >"$repo/file"
destroys "down --force: discards unsaved work" 101 down proj --force
setup
SSH_REFUSED=1 destroys "down --force: works without SSH" 101 down proj --force
setup
RSYNC_FAILS=1 destroys "down --force: works without a session backup" 101 down proj --force
setup; rm "$HOME/.local/state/devvm/proj/ssh_config"
destroys "down --force: removes a VM that never booted" 101 down proj --force

# --- down: the right VM ------------------------------------------------------

setup; proxmox_has "$(vm 100 proj)" "$(vm 101 proj)"
destroys "down: same name twice, takes its own" 101 down proj
! destroyed 100 || bad "down: leaves the other VM alone"
setup; echo "Created by devvm: ${code//0/f}" >"$T/description"
refuses "down --force: same name and ID, other code" "Not touching it" down proj --force
setup; : >"$T/description"
refuses "down --force: no code on the VM" "Not touching it" down proj --force
setup; : >"$HOME/.local/state/devvm/proj/code"
refuses "down --force: no code saved" "was created from this machine" down proj --force
for damaged in "" "${code:1}" "*"; do
  setup; echo "$damaged" >"$HOME/.local/state/devvm/proj/code"
  refuses "down --force: damaged code '$damaged'" "damaged" down proj --force
done
setup; proxmox_has "$(vm 200 proj)"
refuses "down --force: ID is gone" "does not exist" down proj --force
setup; proxmox_has "$(vm 101 proj production)"
refuses "down --force: VM outside the pool" "does not exist" down proj --force
setup; rm -r "$HOME/.local/state/devvm/proj"
refuses "down --force: created elsewhere" "was created from this machine" down proj --force

# --- Arguments ---------------------------------------------------------------

setup
refuses "down: two names" "one VM at a time" down proj other --force
refuses "down: no name" "usage" down
refuses "down: unknown option" "unknown option" down proj --forse
refuses "ssh: two names" "usage" ssh proj other
refuses "list: extra argument" "usage" list proj
refuses "up: invalid variant" "invalid variant" up me/new -v 'x.*'
refuses "up: invalid name" "invalid VM name" up me/new -n 'a b'
refuses "up: invalid cores" "positive number" up me/new --cores four
refuses "up: invalid memory" "positive number" up me/new --memory 8G
refuses "up: invalid disk" "positive number" up me/new --disk 0
refuses "up: not a repo" "owner/repo" up new
refuses "image: invalid variant" "invalid variant" image 'x;y'
refuses "image: two variants" "unexpected argument" image personal work

# --- up ----------------------------------------------------------------------

# The newest template has the lower ID on purpose.
setup
templates=("$(template 120 devvm-personal-20260101-000000)" "$(template 110 devvm-personal-20260301-000000)"
  "$(template 130 devvm-work-20260401-000000)")
proxmox_has "${templates[@]}"
if devvm up me/New.Repo -b topic && grep -q "^POST .*/qemu/110/clone newid=150 name=new-repo " "$T/log" &&
  [[ $(<"$HOME/.local/state/devvm/new-repo/vmid") == 150 ]] &&
  grep -q "HostName 10.0.0.5" "$HOME/.local/state/devvm/new-repo/ssh_config" &&
  [[ $("$BASH" -c '. "$T/env"; echo "$GH_TOKEN"') == "it's \$ecret" ]] &&
  grep -q "https://github.com/me/New.Repo New.Repo topic" "$T/ssh_log" &&
  ! grep -q "TOKEN IN ARGUMENTS" "$T/log"; then
  ok "up: clones the newest template of the variant"
else
  bad "up: clones the newest template of the variant"
fi
if devvm up me/.dotfiles && grep -q "me/.dotfiles dotfiles " "$T/ssh_log"; then
  ok "up: hidden repo gets a visible folder"
else
  bad "up: hidden repo gets a visible folder"
fi

# In the order Proxmox checks them: it puts each new rule at the top.
if devvm up me/isolated && diff - <(grep -o "/150/.*" "$T/log" | sed '/firewall\/rules/!d' | tac) >>"$T/out" <<'EOF' &&
/150/firewall/rules type=in action=ACCEPT enable=1 source=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16 proto=tcp dport=22
/150/firewall/rules type=out action=REJECT enable=1 dest=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,0.0.0.0/8,100.64.0.0/10,169.254.0.0/16,224.0.0.0/3
/150/firewall/rules type=out action=ACCEPT enable=1 dest=0.0.0.0/0
EOF
  grep -A1 "^PUT .*/150/firewall/options enable=1 dhcp=1 policy_in=DROP policy_out=REJECT$" "$T/log" |
    grep -q "/150/status/start"; then
  ok "up: sets the firewall before starting the VM"
else
  bad "up: sets the firewall before starting the VM"
fi
if RULES_DELAY=5 devvm up me/slow && [[ -s $T/env ]]; then
  ok "up: waits until Proxmox applies the firewall"
else
  bad "up: waits until Proxmox applies the firewall"
fi

# no_credentials DESCRIPTION EXPECTED_OUTPUT: `up` must fail before sending any.
no_credentials() {
  if devvm up me/exposed || [[ -e $T/env ]] || ! grep -q "$2" "$T/out"; then bad "$1"; else ok "$1"; fi
}
NOT_ISOLATED=1 no_credentials "up: no credentials when the home network is reachable" "can reach the home network"
NO_INTERNET=1 no_credentials "up: no credentials without internet" "cannot reach the internet"
FIREWALL_DENIED=1 no_credentials "up: stops when the firewall cannot be set" "no permission"
! grep -q "status/start" "$T/log" || bad "up: does not start a VM without firewall"
for address in "127.0.0.1 8006" "203.0.113.5 8006" ""; do
  PVE_ADDRESS=${address:-none} no_credentials "up: refuses Proxmox address '$address'" "home network address"
  [[ ! -s $T/log ]] || bad "up: creates nothing with Proxmox address '$address'"
done
if NO_AGENT=1 devvm up me/broken || ! grep -q "guest agent is not running" "$T/out" ||
  [[ $(<"$HOME/.local/state/devvm/broken/vmid") != 150 ]]; then
  bad "up: failed boot shows the error and keeps the ID"
else
  ok "up: failed boot shows the error and keeps the ID"
fi
if TASK_RESULT="clone failed" devvm up me/failed || grep -q "status/start" "$T/log"; then
  bad "up: stops when the clone fails"
else
  ok "up: stops when the clone fails"
fi

# The clone never happened, and then another machine creates a VM with the same
# name and ID.
for reason in CLONE_DENIED UNREACHABLE; do
  proxmox_has "${templates[@]}"
  export "$reason=1"
  if devvm up me/late; then bad "up: stops on $reason"; fi
  unset "$reason"
  proxmox_has "${templates[@]}" "$(vm 150 late)"
  echo "Created by devvm: ${code//0/f}" >"$T/description"
  refuses "down --force: VM of another machine after $reason" "Not touching it" down late --force
done

# The connection drops, but Proxmox finishes the clone.
proxmox_has "${templates[@]}"
if OFFLINE=1 devvm up me/offline; then bad "up: stops when the connection drops"; fi
proxmox_has "${templates[@]}" "$(vm 150 offline)"
destroys "down --force: own VM after a lost connection" 150 down offline --force
proxmox_has "${templates[@]}"
if FLAKY=1 devvm up me/flaky; then ok "up: survives a short network drop"; else bad "up: survives a short network drop"; fi
proxmox_has "${templates[@]}" "$(vm 101 proj)"
refuses "up: name already exists" "already exists" up me/proj

# --- image -------------------------------------------------------------------

proxmox_has "${templates[@]}"
if IN_USE=120 devvm image --build-host me@builder && destroyed 110 && ! destroyed 130 &&
  grep -q "kept old template 120" "$T/out" && grep -q "^POST .*/qemu/150/template" "$T/log" &&
  [[ $(<"$T/upload_header") == "Authorization: PVEAPIToken="*TOKEN ]] && ! grep -q TOKEN "$T/ssh_log"; then
  ok "image: replaces old templates, keeps one that is in use"
else
  bad "image: replaces old templates, keeps one that is in use"
fi
if TASK_RESULT="import failed" devvm image --build-host me@builder || grep -q "^DELETE" "$T/log"; then
  bad "image: keeps the old templates when it fails"
else
  ok "image: keeps the old templates when it fails"
fi

# --- Saved sessions ----------------------------------------------------------

here=$HOME/.pi/agent/sessions
there=$T/vm/.pi/agent/sessions
group=--home-nima-proj--
# session FILE CONTENT DATE
session() { mkdir -p "$(dirname "$1")"; echo "$2" >"$1"; touch -d "$3" "$1"; }

setup
session "$there/$group/new.jsonl" vm 2026-01-01
session "$there/$group/longer-in-vm.jsonl" vm 2026-01-02
session "$here/$group/longer-in-vm.jsonl" local 2026-01-01
session "$there/$group/continued-here.jsonl" vm 2026-01-01
session "$here/$group/continued-here.jsonl" local 2026-01-02
session "$there/--Users-nima-project--/planted.jsonl" vm 2026-01-01
session "$there/planted.jsonl" vm 2026-01-01
ln -s /etc/passwd "$there/$group/link.jsonl"
destroys "sessions: down" 101 down proj
sessions_are() {
  if [[ $(cd "$here" && find . -type f -o -type l | sort | xargs grep -H .) == "$2" ]]; then ok "$1"; else
    (cd "$here" && find . | sort) >>"$T/out"
    bad "$1"
  fi
}
sessions_are "sessions: newest copy wins, only the VM's own groups" "./$group/continued-here.jsonl:local
./$group/longer-in-vm.jsonl:vm
./$group/new.jsonl:vm"
grep -q "Saved 2 pi session(s)" "$T/out" || bad "sessions: count"
if [[ -z $(find "$here/$group/new.jsonl" -perm -g=r -o -perm -o=r) ]]; then ok "sessions: private"; else bad "sessions: private"; fi
setup
destroys "sessions: none" 101 down proj
grep -q "Saved 0 pi session(s)" "$T/out" || bad "sessions: count of none"

# -----------------------------------------------------------------------------

((failures == 0)) || {
  echo "$failures failed"
  exit 1
}
echo "all passed"
