# devvm - ephemeral development VMs on Proxmox. See `devvm help`.
#
# Talks to Proxmox only through its API, with a token limited to one resource
# pool. Secrets are read from Bitwarden on this machine:
#   devvm-proxmox    password = API token, as USER@REALM!TOKENID=SECRET
#   devvm-<variant>  each custom field becomes an environment variable in the VM
# Never put a secret in a devvm-<variant> item that pi should not have, such as
# the Proxmox token: the VM gets every field.
#
# Settings (DEVVM_*) come from ./default.nix.

shopt -s inherit_errexit
umask 077 # local state and copied pi sessions are private

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/devvm"
pve_token=""

usage() {
  cat <<'EOF'
Usage:
  devvm up REPO [options]        create a VM with REPO cloned and ready
      REPO                       owner/repo (GitHub) or a git URL
      -n, --name NAME            VM name (default: the repo name)
      -b, --branch BRANCH        switch to BRANCH, creating it if needed
      -v, --variant VARIANT      image to use (default: personal)
      --cores N / --memory MIB / --disk GIB
  devvm ssh NAME                 attach to the VM's tmux session
  devvm list                     list VMs and templates
  devvm down NAME [--force]      save pi sessions and destroy the VM
                                 (refuses if work is not pushed)
  devvm image [VARIANT] [options] [-- NIX_BUILD_ARGS...]
                                 build the image and make it the new template
      --flake REF                build from here instead of GitHub, e.g. `.`
                                 for local changes
      --build-host USER@HOST     build on this machine, over your own SSH, and
                                 upload from there
EOF
}

info() { printf '==> %s\n' "$*" >&2; }
warn() { printf 'devvm: %s\n' "$*" >&2; }
die() {
  warn "$*"
  exit 1
}

# --- Bitwarden ---------------------------------------------------------------

vault_unlock() {
  local status
  status=$(bw status | jq -r .status)
  case "$status" in
    unauthenticated) die "Bitwarden is not logged in. Run: bw login --sso" ;;
    locked)
      BW_SESSION=$(bw unlock --raw </dev/tty)
      export BW_SESSION
      ;;
  esac
  # The CLI reads a local copy of the vault; refresh it to get rotated tokens.
  bw sync >/dev/null ||
    die "Bitwarden sync failed. If the login expired: bw logout, then bw login --sso"
}

load_pve_token() {
  pve_token=$(bw get password devvm-proxmox)
  [[ $pve_token == *@*!*=* ]] ||
    die "the password of 'devvm-proxmox' must look like USER@REALM!TOKENID=SECRET"
}

# Print the variant's secrets as shell `export` lines.
vm_environment() {
  bw get item "devvm-$1" | jq -er '
    (.fields // [])
    | if length == 0 then error("the item has no custom fields") else . end
    | .[]
    | if (.name | test("^[A-Z_][A-Z0-9_]*$")) then . else error("invalid variable name: \(.name)") end
    | "export \(.name)=\(.value | @sh)"'
}

# --- Proxmox API -------------------------------------------------------------

# api METHOD PATH [CURL_ARGS...]: print the `data` field of the response.
# A --max-time in CURL_ARGS replaces the default.
api() {
  local method=$1 path=$2 body
  shift 2
  local args=(--silent --show-error --fail-with-body --cacert "$DEVVM_PVE_CA" -X "$method"
    --connect-timeout 10 --max-time 60)
  case "$method" in GET | DELETE) args+=(-G) ;; esac
  # The token goes through a file descriptor to keep it out of `ps`.
  if ! body=$(curl "${args[@]}" \
    -H @<(printf 'Authorization: PVEAPIToken=%s\n' "$pve_token") \
    "$@" "$DEVVM_PVE_URL/api2/json$path"); then
    warn "Proxmox API: $method $path failed: $body"
    return 1
  fi
  jq -r '.data // empty' <<<"$body"
}

# Run an API call that starts a background task, and wait for its result.
# The explicit returns matter: bash ignores errexit in `api_task ... || ...`.
api_task() {
  local upid
  upid=$(api "$@") || return 1
  wait_task "$upid"
}

wait_task() {
  local upid=$1 status result failures=0 deadline=$((SECONDS + 1800))
  [[ $upid == UPID:* ]] || {
    warn "Proxmox did not return a task: $upid"
    return 1
  }
  while :; do
    ((SECONDS < deadline)) || {
      warn "Proxmox task did not finish in 30 minutes: $upid"
      return 1
    }
    # Survive a short network drop: the task itself keeps running.
    if ! status=$(api GET "/nodes/$DEVVM_PVE_NODE/tasks/$(jq -rn --arg u "$upid" '$u | @uri')/status"); then
      ((++failures < 5)) || return 1
      sleep 2
      continue
    fi
    failures=0
    [[ $(jq -r .status <<<"$status") == stopped ]] && break
    sleep 1
  done
  result=$(jq -r .exitstatus <<<"$status")
  [[ $result == OK || $result == WARNINGS* ]] || {
    warn "Proxmox task failed: $result"
    return 1
  }
}

# Every VM and template in the devvm pool, as a JSON array.
pool_vms() {
  api GET /cluster/resources --data-urlencode type=vm |
    jq --arg pool "$DEVVM_PVE_POOL" 'map(select(.type == "qemu" and .pool == $pool))'
}

# Print the IDs of all VMs called $1. Proxmox does not keep names unique.
vm_ids() {
  pool_vms | jq -r --arg name "$1" \
    '.[] | select(.name == $name and (.template // 0) == 0) | .vmid'
}

# Print the IDs of the variant's templates, newest first. Sorted by the date in
# the name: Proxmox reuses free IDs, so a higher ID is not always newer.
template_ids() {
  pool_vms | jq -r --arg name "^devvm-$1-[0-9]{8}-[0-9]{6}$" \
    'map(select(.template == 1 and (.name | test($name)))) | sort_by(.name) | reverse[].vmid'
}

# --- Commands ----------------------------------------------------------------

# check_name KIND VALUE
check_name() {
  [[ $2 =~ ^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$ ]] ||
    die "invalid $1 '$2' (use lowercase letters, digits and dashes)"
}

# check_number OPTION VALUE
check_number() {
  [[ $2 =~ ^[1-9][0-9]*$ ]] || die "$1 must be a positive number, not '$2'"
}

# cmd_down needs the ID and code that cmd_up saved.
check_created_here() {
  [[ -s $state_dir/$1/vmid && -s $state_dir/$1/code ]] ||
    die "no VM '$1' was created from this machine. Use the machine that created it, or the Proxmox UI"
}

# Print the address and port of the Proxmox API, for check_isolation.
# Seen from here: its name may not resolve in the VM, which uses public DNS.
pve_address() {
  local address
  address=$(curl -4 --silent --show-error --cacert "$DEVVM_PVE_CA" --connect-timeout 10 \
    --max-time 60 --output /dev/null --write-out '%{remote_ip} %{remote_port}' "$DEVVM_PVE_URL")
  # With any other address, "the VM cannot reach it" would prove nothing.
  [[ $address =~ ^(10|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9.]+\ [0-9]+$ ]] ||
    die "Proxmox must be reached at its home network address, not '$address'"
  printf '%s\n' "$address"
}

# Limit the VM to the internet: only SSH from the home network gets in, and
# nothing gets out to private addresses. Enforced by Proxmox, because pi is root
# in the VM. Has no effect until the firewall is enabled for the datacenter too,
# see check_isolation.
isolate_vm() {
  local path="/nodes/$DEVVM_PVE_NODE/qemu/$1/firewall"
  local private=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16
  # Also "this network", carrier NAT (Tailscale), link-local, and multicast up to
  # broadcast.
  local not_internet=$private,0.0.0.0/8,100.64.0.0/10,169.254.0.0/16,224.0.0.0/3
  # Proxmox adds each new rule at the top, so the last one here is checked first.
  # The policy rejects what no rule allows: all IPv6, as devices at home can have
  # public IPv6 addresses.
  api POST "$path/rules" --data-urlencode type=out --data-urlencode action=ACCEPT \
    --data-urlencode enable=1 --data-urlencode dest=0.0.0.0/0
  api POST "$path/rules" --data-urlencode type=out --data-urlencode action=REJECT \
    --data-urlencode enable=1 --data-urlencode "dest=$not_internet"
  api POST "$path/rules" --data-urlencode type=in --data-urlencode action=ACCEPT \
    --data-urlencode enable=1 --data-urlencode "source=$private" \
    --data-urlencode proto=tcp --data-urlencode dport=22
  api PUT "$path/options" --data-urlencode enable=1 --data-urlencode dhcp=1 \
    --data-urlencode policy_in=DROP --data-urlencode policy_out=REJECT
}

# check_isolation NAME ADDRESS PORT: stop unless the VM can reach the internet
# but not Proxmox. Proxmox accepts firewall rules without applying them when its
# firewall is off, so only a real connection shows that they work.
check_isolation() {
  local name=$1 result
  info "Checking that $name can reach the internet but not the home network"
  # shellcheck disable=SC2029 # the arguments are meant to expand here
  result=$(ssh "$name.devvm" "bash -s -- $2 $3" <<'EOF'
can_reach() {
  timeout 3 bash -c 'exec 3<>"/dev/tcp/$1/$2"' _ "$1" "$2" </dev/null 2>/dev/null
}
# Retry: Proxmox can take 10 seconds to apply new rules.
for _ in {1..15}; do
  internet=blocked home=blocked
  if can_reach 1.1.1.1 443; then internet=open; fi
  if can_reach "$1" "$2"; then home=open; fi
  [ "$internet $home" != "open blocked" ] || break
  sleep 2
done
echo "$internet $home"
EOF
  )
  case "$result" in
    "open blocked") ;;
    *" open") die "'$name' can reach the home network, so not sending credentials.
Is the Proxmox firewall enabled for the datacenter? See hosts/devvm/README.md.
Remove the VM with: devvm down $name --force" ;;
    *) die "'$name' cannot reach the internet, so not sending credentials.
Remove the VM with: devvm down $name --force" ;;
  esac
}

wait_for_ip() {
  local id=$1 ip response=""
  for _ in {1..90}; do
    # Fails until the guest agent is up; the last error is shown on timeout.
    response=$(api GET "/nodes/$DEVVM_PVE_NODE/qemu/$id/agent/network-get-interfaces" \
      --max-time 10 2>&1) || {
      sleep 2
      continue
    }
    ip=$(jq -r '[.result[]
        | select(.name | test("^(lo|podman|veth|tailscale)") | not)
        | ."ip-addresses"[]?
        | select(."ip-address-type" == "ipv4")
        | ."ip-address"
        | select(startswith("169.254.") | not)][0] // empty' <<<"$response")
    if [[ -n $ip ]]; then
      printf '%s\n' "$ip"
      return
    fi
    sleep 2
  done
  die "VM $id did not report an IP address (is there DHCP on $DEVVM_PVE_BRIDGE?)
Last answer: $response"
}

# Read the SSH host key through the guest agent, so the first connection is
# verified too: it carries credentials.
wait_for_host_key() {
  local id=$1 key response=""
  for _ in {1..30}; do
    response=$(api GET "/nodes/$DEVVM_PVE_NODE/qemu/$id/agent/file-read" \
      --data-urlencode file=/etc/ssh/ssh_host_ed25519_key.pub --max-time 10 2>&1) || {
      sleep 2
      continue
    }
    key=$(jq -r '.content // empty' <<<"$response")
    if [[ $key =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+ ]]; then
      printf '%s\n' "${BASH_REMATCH[0]}"
      return
    fi
    sleep 2
  done
  die "could not read the SSH host key of VM $id
Last answer: $response"
}

write_ssh_config() {
  local name=$1 ip=$2 key=$3 dir="$state_dir/$1"
  printf '%s.devvm %s\n' "$name" "$key" >"$dir/known_hosts"
  # One shared connection, so the SSH agent asks for approval only once.
  # ServerAlive ends it when the network drops, instead of hanging.
  cat >"$dir/ssh_config" <<EOF
Host $name.devvm
  HostName $ip
  User nima
  HostKeyAlias $name.devvm
  UserKnownHostsFile $dir/known_hosts
  StrictHostKeyChecking yes
  ForwardAgent no
  ControlMaster auto
  ControlPath $dir/ctl
  ControlPersist 10m
  ServerAliveInterval 15
  ServerAliveCountMax 3
EOF
}

# Open the shared SSH connection that the later steps reuse. ssh waits silently
# while Bitwarden asks for approval, hence the message and the time limit.
try_connect() {
  local name=$1 log="$state_dir/$1/ssh_error"
  # Log to a file, not $(...): the background connection could keep a pipe open.
  timeout --foreground 60 ssh -o ConnectTimeout=5 "$name.devvm" true </dev/null 2>"$log"
}

connect() {
  local name=$1 tries=0 log="$state_dir/$1/ssh_error" status
  [[ -e $state_dir/$name/ssh_config ]] ||
    die "'$name' never finished booting. Remove it with: devvm down $name --force"
  info "Connecting to $name (approve the SSH key in Bitwarden if it asks)"
  while :; do
    status=0
    try_connect "$name" || status=$?
    if ((status == 0)); then
      return
    elif ((status == 124)) || grep -q "Permission denied" "$log"; then
      cat "$log" >&2
      warn "SSH login not approved. Open the Bitwarden app, unlock it and approve the SSH key."
      read -r -p "Press Enter to try again, or Ctrl-C to stop. " </dev/tty
    elif ((++tries < ${2:-1})); then
      sleep 2
    else
      die "cannot connect to $name.devvm: $(<"$log")"
    fi
  done
}

cmd_up() {
  local repo="" name="" branch="" variant=personal
  local cores=$DEVVM_CORES memory=$DEVVM_MEMORY disk=$DEVVM_DISK
  while (($#)); do
    case "$1" in
      -n | --name) name=${2:?missing value for $1}; shift 2 ;;
      -b | --branch) branch=${2:?missing value for $1}; shift 2 ;;
      -v | --variant) variant=${2:?missing value for $1}; shift 2 ;;
      --cores) cores=${2:?missing value for $1}; shift 2 ;;
      --memory) memory=${2:?missing value for $1}; shift 2 ;;
      --disk) disk=${2:?missing value for $1}; shift 2 ;;
      -*) die "unknown option: $1" ;;
      *)
        [[ -z $repo ]] || die "unexpected argument: $1"
        repo=$1
        shift
        ;;
    esac
  done
  [[ -n $repo ]] || die "missing REPO, e.g. devvm up owner/repo"
  check_name variant "$variant"
  check_number --cores "$cores"
  check_number --memory "$memory"
  check_number --disk "$disk"

  local dir
  dir=$(basename "$repo" .git)
  dir=${dir#.} # `devvm down` does not check hidden directories
  if [[ -z $name ]]; then
    name=$(tr '[:upper:]' '[:lower:]' <<<"$dir" | tr -c 'a-z0-9\n' '-')
  fi
  check_name "VM name" "$name"
  case "$repo" in
    *://* | *@*:*) ;;
    github.com/*) repo="https://$repo" ;;
    */*) repo="https://github.com/$repo" ;;
    *) die "REPO must be owner/repo or a git URL" ;;
  esac

  # Everything that can fail cheaply goes before creating the VM.
  vault_unlock
  load_pve_token
  local environment template id code address
  environment=$(vm_environment "$variant")
  unset BW_SESSION
  id=$(vm_ids "$name")
  [[ -z $id ]] || die "VM '$name' already exists. Attach with: devvm ssh $name"
  template=$(template_ids "$variant" | head -n 1)
  [[ -n $template ]] || die "no template for '$variant'. Create it with: devvm image $variant"
  address=$(pve_address)

  id=$(api GET /cluster/nextid)
  info "Creating VM $id ($name) from template $template"
  # Names and IDs do not prove that a VM is ours: both can be reused, and a clone
  # can fail or succeed without us hearing about it. So the VM gets a random code
  # in its description, saved here first, and `devvm down` compares the two.
  code=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  rm -rf "${state_dir:?}/$name"
  mkdir -p "$state_dir/$name"
  printf '%s\n' "$code" >"$state_dir/$name/code"
  printf '%s\n' "$id" >"$state_dir/$name/vmid"
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu/$template/clone" \
    --data-urlencode "newid=$id" --data-urlencode "name=$name" \
    --data-urlencode "description=Created by devvm, do not edit: $code" \
    --data-urlencode "pool=$DEVVM_PVE_POOL" --data-urlencode full=0 ||
    die "could not create '$name'. If \`devvm list\` shows it anyway, remove it with: devvm down $name --force"
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu/$id/config" \
    --data-urlencode "cores=$cores" --data-urlencode "memory=$memory"
  api_task PUT "/nodes/$DEVVM_PVE_NODE/qemu/$id/resize" \
    --data-urlencode disk=scsi0 --data-urlencode "size=${disk}G"
  isolate_vm "$id"
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu/$id/status/start"

  local ip key host="$name.devvm"
  info "Waiting for the VM to boot"
  ip=$(wait_for_ip "$id")
  key=$(wait_for_host_key "$id")
  write_ssh_config "$name" "$ip" "$key"
  connect "$name" 30
  # shellcheck disable=SC2086 # address and port
  check_isolation "$name" $address

  info "Sending credentials"
  ssh "$host" 'umask 077; cat >/run/devvm/env' <<<"$environment"

  info "Cloning $repo"
  # shellcheck disable=SC2029 # the arguments are meant to expand here
  ssh "$host" "bash -l -s -- $(printf '%q ' "$repo" "$dir" "$branch")" <<'EOF'
main() {
  set -eu
  repo=$1 dir=$HOME/$2 branch=$3
  . /run/devvm/env
  git clone "$repo" "$dir"
  cd "$dir"
  if [ -n "$branch" ]; then
    git switch "$branch" 2>/dev/null || git switch -c "$branch"
  fi
  # "Main" is the session bash.nix joins on login, so `ssh NAME.devvm` works too.
  tmux new-session -d -s Main -c "$dir"
}
main "$@" </dev/null
EOF

  info "Ready: devvm ssh $name"
}

cmd_ssh() {
  (($# == 1)) || die "usage: devvm ssh NAME"
  local name=$1
  check_name "VM name" "$name"
  check_created_here "$name"
  connect "$name"
  exec ssh -t "$name.devvm" tmux new-session -A -s Main
}

cmd_list() {
  (($# == 0)) || die "usage: devvm list"
  vault_unlock
  load_pve_token
  pool_vms | jq -r '
    ["ID", "NAME", "STATUS"],
    (sort_by(.vmid)[] | [.vmid, .name, if .template == 1 then "template" else .status end])
    | @tsv'
}

cmd_down() {
  local name="" force=""
  while (($#)); do
    case "$1" in
      -f | --force) force=1 ;;
      -*) die "unknown option: $1" ;;
      *)
        [[ -z $name ]] || die "unexpected argument: $1 (one VM at a time)"
        name=$1
        ;;
    esac
    shift
  done
  [[ -n $name ]] || die "usage: devvm down NAME [--force]"
  check_name "VM name" "$name"
  check_created_here "$name"

  vault_unlock
  load_pve_token
  unset BW_SESSION
  local id code host="$name.devvm" found description problems sessions files
  id=$(<"$state_dir/$name/vmid")
  code=$(<"$state_dir/$name/code")
  # An empty code would match every description.
  [[ $code =~ ^[0-9a-f]{32}$ ]] || die "the saved code of '$name' is damaged. Remove the VM in the Proxmox UI"
  found=$(pool_vms | jq --argjson id "$id" 'any(.vmid == $id)')
  [[ $found == true ]] || die "'$name' (ID $id) does not exist in pool $DEVVM_PVE_POOL"
  # Also with --force, see cmd_up.
  description=$(api GET "/nodes/$DEVVM_PVE_NODE/qemu/$id/config" | jq -r '.description // empty')
  [[ $description == *"$code"* ]] ||
    die "VM $id on Proxmox is not the '$name' that was created from this machine. Not touching it"

  local connected=1
  if [[ -z $force ]]; then
    connect "$name"
    info "Checking for work that is not pushed"
    problems=$(
      ssh -o ConnectTimeout=10 "$host" bash -s <<'EOF'
set -euo pipefail
# Every repo in the home directory, at any depth, except in ~/.* and in folders
# that hold downloaded dependencies. As root, because containers can leave
# folders behind that only root can read. Any failure stops the script, and
# `devvm down` then refuses: an incomplete check must not look like "all pushed".
sudo -n find "$HOME" \( -path "$HOME/.*" -o -path "$HOME/*/node_modules" -o -name .terraform \) -prune \
  -o -name .git -print0 -prune | while IFS= read -r -d '' git; do
  repo=$(dirname "$git")
  cd "$repo"
  # Assign first: inside [ ] a failing git would go unnoticed.
  # With stderr: git only warns about folders it cannot read, and still succeeds.
  changes=$(git status --porcelain --untracked-files=normal 2>&1) || {
    echo "$repo: $changes" >&2
    exit 1
  }
  stashes=$(git stash list)
  # HEAD covers commits that are on no branch. It does not exist before the
  # first commit on a new branch, but other branches still can.
  revs=(--branches)
  if git rev-parse --quiet --verify HEAD >/dev/null; then revs+=(HEAD); fi
  commits=$(git rev-list --max-count=1 "${revs[@]}" --not --remotes)
  if [ -n "$changes" ]; then
    echo "  $repo: uncommitted changes"
    printf '%s\n' "$changes" | sed -n -e '1,10s/^/      /p' -e '11s/.*/      .../p'
  fi
  [ -z "$commits" ] || echo "  $repo: unpushed commits"
  [ -z "$stashes" ] || echo "  $repo: stashed changes"
done
EOF
    ) || die "could not check '$name', so not destroying it. Use --force to skip the check"
    [[ -z $problems ]] || die "not destroying '$name' (use --force to discard this):
$problems"
  elif [[ -e $state_dir/$name/ssh_config ]]; then
    info "Connecting to $name to save the pi sessions (approve the SSH key in Bitwarden if it asks)"
    try_connect "$name" || connected=""
  else
    connected=""
  fi

  # Copy to pi's own folder, so the sessions show up in `pi --resume`. It groups
  # them by working directory. Accept only plain files, in the groups of the VM's
  # home directory, so a VM cannot touch the sessions of local projects.
  # --update: a session that was continued here is not replaced by an older one.
  sessions="$HOME/.pi/agent/sessions"
  mkdir -p "$sessions"
  if [[ -n $connected ]] &&
    ssh -o ConnectTimeout=10 "$host" 'mkdir -p ~/.pi/agent/sessions' </dev/null &&
    files=$(rsync -rt --update --no-links --out-format=%n \
      --include='/--home-nima-*/' --include='/--home-nima-*/**' --exclude='*' \
      "$host:.pi/agent/sessions/" "$sessions/"); then
    info "Saved $(grep -c '\.jsonl$' <<<"$files" || true) pi session(s) to $sessions"
  elif [[ -n $force ]]; then
    warn "could not save the pi sessions"
  else
    die "could not save the pi sessions, so not destroying '$name'. Use --force to skip this"
  fi

  info "Destroying VM $id ($name)"
  ssh -O exit "$host" 2>/dev/null || true
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu/$id/status/stop"
  api_task DELETE "/nodes/$DEVVM_PVE_NODE/qemu/$id" --data-urlencode purge=1
  rm -rf "${state_dir:?}/$name"
}

cmd_image() {
  local variant="" flake=$DEVVM_FLAKE build_host=""
  while (($#)); do
    case "$1" in
      --flake) flake=${2:?missing value for $1}; shift 2 ;;
      --build-host) build_host=${2:?missing value for $1}; shift 2 ;;
      --) shift; break ;;
      -*) die "unknown option: $1 (put nix build options after --)" ;;
      *)
        [[ -z $variant ]] || die "unexpected argument: $1"
        variant=$1
        shift
        ;;
    esac
  done
  variant=${variant:-personal}
  check_name variant "$variant"

  info "Building the $variant image from $flake${build_host:+ on $build_host}"
  local out image file="devvm-$variant.qcow2" store=()
  # Build in the other machine's store instead of using --builders: there the
  # local nix daemon connects as root, which has no access to your SSH agent.
  [[ -z $build_host ]] || store=(--eval-store auto --store "ssh-ng://$build_host")
  # tarball-ttl 0: without it nix may reuse a copy of the repo from before the
  # latest push.
  out=$(nix build --no-link --print-out-paths --tarball-ttl 0 "${store[@]}" "$@" \
    "$flake#nixosConfigurations.devvm-$variant.config.system.build.image")
  [[ $out =~ ^/nix/store/[a-zA-Z0-9+._?=-]+$ ]] || die "unexpected build output: $out"

  vault_unlock
  load_pve_token
  unset BW_SESSION
  local old id
  old=$(template_ids "$variant")

  # Fixed name: each upload replaces the last one. Deleting it afterwards would
  # need Datastore.Allocate, i.e. the right to delete anything on the storage.
  local upload="/nodes/$DEVVM_PVE_NODE/storage/$DEVVM_PVE_IMAGE_STORAGE/upload"
  if [[ -n $build_host ]]; then
    # The image is several GB and the build host is usually close to Proxmox, so
    # upload from there. The token goes through stdin: not on disk, not in `ps`.
    info "Uploading to $DEVVM_PVE_IMAGE_STORAGE from $build_host"
    local response
    # shellcheck disable=SC2029 # expand here, except for \$1
    response=$(ssh "$build_host" "set -- $out/*.qcow2 &&
      curl --progress-bar --show-error --fail-with-body -X POST -H @- \
        --connect-timeout 10 --max-time 3600 \
        -F content=import -F \"filename=@\$1;filename=$file\" \
        '$DEVVM_PVE_URL/api2/json$upload'" \
      <<<"Authorization: PVEAPIToken=$pve_token") ||
      die "upload from $build_host failed: $response"
    wait_task "$(jq -er .data <<<"$response")"
  else
    info "Uploading to $DEVVM_PVE_IMAGE_STORAGE"
    image=$(echo "$out"/*.qcow2)
    [[ -s $image ]] || die "no qcow2 file in $out"
    api_task POST "$upload" --max-time 3600 -F content=import -F "filename=@$image;filename=$file"
  fi

  id=$(api GET /cluster/nextid)
  info "Creating template $id"
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu" \
    --data-urlencode "vmid=$id" \
    --data-urlencode "name=devvm-$variant-$(date +%Y%m%d-%H%M%S)" \
    --data-urlencode "pool=$DEVVM_PVE_POOL" \
    --data-urlencode ostype=l26 \
    --data-urlencode machine=q35 \
    --data-urlencode bios=ovmf \
    --data-urlencode "efidisk0=$DEVVM_PVE_STORAGE:1,efitype=4m,pre-enrolled-keys=0" \
    --data-urlencode cpu=host \
    --data-urlencode "cores=$DEVVM_CORES" \
    --data-urlencode "memory=$DEVVM_MEMORY" \
    --data-urlencode scsihw=virtio-scsi-single \
    --data-urlencode "scsi0=$DEVVM_PVE_STORAGE:0,import-from=$DEVVM_PVE_IMAGE_STORAGE:import/$file,discard=on,iothread=1,ssd=1" \
    --data-urlencode boot=order=scsi0 \
    --data-urlencode "ide2=$DEVVM_PVE_STORAGE:cloudinit" \
    --data-urlencode "net0=virtio,bridge=$DEVVM_PVE_BRIDGE,firewall=1" \
    --data-urlencode serial0=socket \
    --data-urlencode agent=1
  # Never boot it first: clones would share its SSH host keys and machine ID.
  api_task POST "/nodes/$DEVVM_PVE_NODE/qemu/$id/template"

  local previous
  for previous in $old; do
    api_task DELETE "/nodes/$DEVVM_PVE_NODE/qemu/$previous" --data-urlencode purge=1 ||
      warn "kept old template $previous; VMs cloned from it probably still exist"
  done
  info "Template $id is ready"
}

command=${1:-help}
(($# == 0)) || shift
case "$command" in
  help | -h | --help)
    usage
    exit
    ;;
  up | ssh | list | down | image) ;;
  *)
    usage >&2
    exit 2
    ;;
esac
"cmd_$command" "$@"
