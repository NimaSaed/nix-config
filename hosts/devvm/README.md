# devvm

Ephemeral development VMs on Proxmox. Nix builds an image, the image becomes a
template, and each VM is a linked clone that is destroyed after use.

## Usage

```bash
devvm up owner/repo      # create a VM with the repo cloned
devvm ssh repo           # attach to tmux (`ssh repo.devvm` works too)
devvm list               # list VMs and templates
devvm down repo          # save pi sessions, destroy (refuses unpushed work)
devvm image              # build the image, see "Building the image"
devvm help
```

| Command | Option | Meaning | Default |
|---|---|---|---|
| `up` | `-n`, `--name NAME` | VM name | repo name |
| | `-b`, `--branch BRANCH` | Switch to this branch, create it if needed | repo's default |
| | `-v`, `--variant VARIANT` | Image to use | `personal` |
| | `--cores N` | CPU cores | 4 |
| | `--memory MIB` | RAM in MiB | 8192 |
| | `--disk GIB` | Disk in GiB | 40 |
| `down` | `-f`, `--force` | Skip the check for unsaved work | |
| `image` | `VARIANT` | Image to build | `personal` |
| | `--flake REF` | Build from here | this repo on GitHub |
| | `--build-host USER@HOST` | Build on this machine | your machine |
| | `-- ARGS` | Passed on to `nix build` | |

Defaults are set in `pkgs/devvm/default.nix`.

Pi sessions are saved to `~/.pi/agent/sessions/`, so `pi --resume` shows them.
Their folder does not exist on your machine, so pi asks how to open them.

## Workflow

Commits made in the VM are unsigned, because the signing key stays in Bitwarden.
Sign them on your own machine after reviewing:

1. In the VM: pi commits and pushes the branch.
2. In your local clone, review it:

   ```bash
   git fetch origin
   git switch my-branch
   git diff origin/main...
   ```

3. Rebase onto `main`, which also signs every commit, and push:

   ```bash
   git rebase --force-rebase origin/main
   git push --force-with-lease
   ```

4. Open the pull request, but do not merge it on GitHub:

   ```bash
   gh pr create --fill
   ```

5. Merge the branch into `main` with a merge commit and push. GitHub then marks
   the pull request as merged:

   ```bash
   git switch main
   git pull --ff-only
   git merge --no-ff --no-edit my-branch
   git push origin main
   ```

   The `protect-main` ruleset rejects a fast-forward, so `--no-ff` is required.

6. Delete the branch, on GitHub and locally:

   ```bash
   git push origin --delete my-branch
   git branch -d my-branch
   ```

7. `devvm down repo`

Merging locally keeps every commit on `main` signed by your key only. Anything
GitHub commits for you is signed with its own key: the merge button, **Update
branch**, edits in the web UI and review suggestions.

If pi has to continue after step 3, first run this in the VM (it discards
anything not pushed), then repeat from step 1:

```bash
git fetch && git reset --hard origin/my-branch
```

## Files

| Path | Contents |
|---|---|
| `hosts/devvm/default.nix` | Shared system config |
| `hosts/devvm/proxmox.nix` | Disk image, guest agent, network, cloud-init |
| `hosts/devvm/personal.nix` | Personal variant |
| `home/nima/devvm/` | Home config |
| `pkgs/devvm/` | The `devvm` command, its settings and tests |

## Setup

1. In the Proxmox web shell, create a pool and an API token limited to it:

   ```bash
   pveum pool add devvm
   pveum user add devvm@pve
   pveum role add DevVM --privs "Pool.Audit VM.Allocate VM.Clone VM.Audit VM.PowerMgmt VM.GuestAgent.Audit VM.GuestAgent.FileRead VM.Config.Disk VM.Config.CPU VM.Config.Memory VM.Config.Network VM.Config.Options VM.Config.HWType VM.Config.CDROM VM.Config.Cloudinit Datastore.Audit Datastore.AllocateSpace Datastore.AllocateTemplate SDN.Use"
   for path in /pool/devvm /storage/local /storage/local-zfs /sdn/zones/localnetwork/vmbr0; do
     pveum acl modify "$path" --users devvm@pve --roles DevVM
   done
   pveum user token add devvm@pve cli --privsep 0
   ```

2. In the Proxmox UI, enable **Import** under Datacenter → Storage → `local` →
   Edit → Content.

3. Check `DEVVM_PVE_URL` in `pkgs/devvm/default.nix`. Its host name must match
   the Proxmox ACME certificate.

4. Create two Bitwarden items:

   | Item | Contents |
   |---|---|
   | `devvm-proxmox` | Password: `devvm@pve!cli=<token secret>` |
   | `devvm-personal` | Custom fields: `ANTHROPIC_OAUTH_TOKEN` (from `claude setup-token`) and `GH_TOKEN` (fine-grained, selected repos, contents write) |

   Every field in `devvm-personal` is sent to the VM. Never put a secret there
   that pi should not have access to, such as the Proxmox token.

5. Import `home/nima/common/optional/devvm.nix` in the home config of each
   machine that runs `devvm` (the Mac has it), and apply the config there:

   | Machine | Command |
   |---|---|
   | mac | `sudo darwin-rebuild switch --flake .#mac` |
   | hazelnut | `sudo nixos-rebuild switch --flake .#hazelnut` |
   | peanut | `home-manager switch --flake .#peanut` |

6. Log in to the Bitwarden CLI. Repeat this when `devvm` reports that the sync
   failed:

   ```bash
   bw logout
   bw config server https://vault.nmsd.xyz
   bw login --sso 00000000-01DC-01DC-01DC-000000000000   # Vaultwarden's fixed identifier
   ```

7. Enable the Proxmox firewall, see "Network isolation".

8. Run `devvm list`, which should print only a header, then build the image.

## Network isolation

VMs can reach the internet but not the home network. `devvm up` sets these
firewall rules on each VM before starting it:

| Direction | Rule |
|---|---|
| In | Allow SSH from private addresses, drop the rest |
| Out | Reject private, link-local and multicast addresses, and all IPv6 |
| Out | Allow the rest |

Proxmox enforces them outside the VM, so root in the VM cannot remove them. VMs
use public DNS (1.1.1.1 and 8.8.8.8), set in `proxmox.nix`.

The rules only work when the firewall is also enabled for the datacenter. In the
Proxmox web shell:

```bash
grep -l '^enable: 1' /etc/pve/firewall/*.fw   # firewalls this will activate
pvesh set /cluster/firewall/options --policy_in ACCEPT --enable 1
pve-firewall status                           # enabled/running
```

`--policy_in ACCEPT` keeps Proxmox itself reachable as before. The default,
`DROP`, blocks most connections to it. Other VMs are not affected, unless their
own firewall is already enabled: the first command lists those.

Before sending credentials, `devvm up` checks from inside the VM that Proxmox is
unreachable, and stops if it is not.

Services you expose to the internet stay reachable through your public IP
address if your router supports that, as they are for anyone else.

## Building the image

Run this after setup and whenever the VM config changes:

```bash
devvm image                 # what is on main on GitHub
devvm image --flake .       # local changes, run in your clone
```

The image has to be built by an x86_64 Linux machine with KVM (`/dev/kvm`):

| Your machine | Build with |
|---|---|
| x86_64 Linux with KVM | `devvm image` |
| ARM or macOS | `devvm image --build-host ...` |
| x86_64 Linux, but slow or without KVM | `devvm image --build-host ...` |

For example, on chestnut:

```bash
devvm image --build-host nima@chestnut.nmsd.xyz              # main on GitHub
devvm image --flake . --build-host nima@chestnut.nmsd.xyz    # local changes
```

This builds in chestnut's Nix store and uploads from there to Proxmox, so the
image (about 4 GB) never passes through your machine. The Proxmox token is sent
to chestnut for the upload, but not stored.

The connection uses your own SSH, so unlock Bitwarden first. Nix's own
`--builders` flag connects as root, which has no access to the Bitwarden SSH
agent.

`devvm up` uses the newest template. Existing VMs keep the old one, which a later
`devvm image` removes once no VM uses it.

## Notes

- `devvm down` checks every git repo in the home directory, not only the one the
  VM was created with. It skips `~/.*`, `node_modules` and `.terraform`, and does
  not report files ignored by git, such as `.env`. If it cannot check something,
  it refuses.
- `devvm` only destroys VMs that were created from the same machine. It compares
  a code in the VM's description on Proxmox with the one saved locally, so do not
  edit the description. For other VMs, use the Proxmox UI.
- `nix flake check` runs the tests in `pkgs/devvm/test.sh`.
- If `devvm` waits at "Connecting", open the Bitwarden app: it is locked or wants
  you to approve the SSH key.
- If `devvm up` fails halfway, remove the VM with `devvm down NAME --force`.
- Pi can read the tokens in its VM: keep `GH_TOKEN` narrow and short-lived.
- VMs join `vmbr0`, which needs DHCP.
