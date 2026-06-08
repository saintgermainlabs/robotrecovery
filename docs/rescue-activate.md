# rescue-activate.sh

`rescue-activate.sh` is the most important script in the toolkit — it's your primary escape hatch when everything else has failed. SSH locked out, WireGuard misconfigured, Proxmox firewall blocking you, server frozen — this script handles all of those by going around the OS entirely and talking directly to Hetzner Robot.

---

## What it does end to end

```
Your machine → Hetzner Robot API → server gets rescue flag set → hardware reset triggered → rescue OS boots → SSH session opens
```

The server never needs to be reachable for this to work. Robot talks to the hardware directly, independent of whatever state the OS is in.

The full sequence:

1. Checks `$SERVER_ALIAS`, `$PUBLIC_IP`, `$ROBOT_USER`, `$ROBOT_PASS` are loaded — bails if not
2. Calls Robot API to enable rescue mode (sets the rescue OS type and which SSH key gets injected)
3. Calls Robot API to trigger a hardware reset
4. Polls `$PUBLIC_IP:22` in a loop until SSH responds (rescue OS takes 2–4 minutes to boot)
5. Drops you into an SSH session as root in the rescue environment

---

## The Robot API calls involved

Rescue activation is two separate API calls. Both go through `robot-auth.sh`'s `robot_api` wrapper which handles Basic Auth:

```bash
# Step 1 — enable rescue mode
robot_api POST "/boot/${PUBLIC_IP}/rescue" \
  "os=linux&arch=64&authorized_key=${RESCUE_SSH_KEY_FP}"

# Step 2 — trigger hardware reset
robot_api POST "/reset/${PUBLIC_IP}" \
  "type=hw"
```

The `type=hw` on the reset is important — `hw` is a true hardware reset (power cycle), whereas `sw` sends a software reboot signal which won't help if the OS is frozen. There's also `man` (manual) which just sets the rescue flag without resetting, useful if the server is still reachable and you can reboot it yourself.

The script exposes `--type sw|hw|man` as a flag so you can choose.

---

## The SSH polling loop

This is where most of the wait time is. The rescue OS needs to boot from Hetzner's network image, which takes 2–4 minutes. The loop looks roughly like:

```bash
echo "Waiting for SSH on ${PUBLIC_IP}..."
until ssh -o ConnectTimeout=5 \
          -o StrictHostKeyChecking=no \
          -o BatchMode=yes \
          -i "${SERVER_SSH_KEY}" \
          root@"${PUBLIC_IP}" true 2>/dev/null; do
  printf "."
  sleep 10
done
echo ""
echo "SSH is up — connecting..."
ssh -i "${SERVER_SSH_KEY}" root@"${PUBLIC_IP}"
```

Notable SSH flags:

- **`StrictHostKeyChecking=no`** — necessary because the rescue OS presents a different host key than your normal OS. Without this, SSH refuses to connect because the key doesn't match what's in `~/.ssh/known_hosts`. The script also passes `-o UserKnownHostsFile=/dev/null` to avoid polluting your known_hosts with the rescue key.
- **`BatchMode=yes`** — during the polling loop, prevents SSH from hanging waiting for a password prompt if key auth fails. It fails immediately instead, so the loop can retry.
- The final connection drops `BatchMode` so you get an interactive session.

---

## What you land in

The Hetzner rescue OS is a minimal Debian-based Linux environment. From there you can:

- Mount your actual OS drives and `chroot` into them — fix configs, reset passwords, edit network settings
- Run `mdadm --assemble` to bring up your RAID array if needed
- Run `fdisk`/`parted` for partition work
- Copy files over SCP from your local machine into the mounted filesystem
- Run `wg-repair.sh` from the toolkit, which does the `chroot` mount and config patching automatically

The rescue environment has the SSH key specified in `RESCUE_SSH_KEY_FP` pre-authorized for root login — that's the key registered in Hetzner Robot (`id_ed25519_proxmox`).

---

## Flags

| Flag | Values | Default | Description |
|------|--------|---------|-------------|
| `--type` | `hw`, `sw`, `man` | `hw` | Reset type. `hw` = power cycle, `sw` = software reboot signal, `man` = set rescue flag only without resetting |
| `--os` | `linux`, `freebsd` | `linux` | Rescue OS to boot |
| `--no-reset` | — | — | Set rescue flag only, don't trigger a reset |
| `--no-connect` | — | — | Reset and poll but don't open an SSH session at the end |
| `--timeout` | seconds | `600` | How long to poll before giving up |
| `--force` | — | — | Skip the confirmation prompt (for use in automated recovery scripts) |
| `--dry-run` | — | — | Print the API calls without executing them |

`--dry-run` is particularly useful — it lets you see exactly what Robot API calls would be made without touching anything, good for verifying your credentials and config are correct before a real incident.

---

## Safety confirmation

A hardware reset is destructive if anything was in-flight — unsaved data, running transactions, active Vault writes. The script always prints a confirmation prompt before firing the reset:

```
  ⚠  About to hardware reset: hetzner-pve-1
     IP:       162.55.242.179
     Reset:    hw (power cycle)
     Rescue:   linux (64-bit)

  This will immediately cut power to the server.
  Type the server alias to confirm: _
```

Requiring you to type the alias (not just `y`) means you can't accidentally confirm by holding enter or running the script non-interactively. Use `--force` to bypass this in automated recovery scripts where you've already made the decision upstream.

---

## Dependencies

| Dependency | Purpose |
|------------|---------|
| `use-physical-server.sh` | Must be sourced first — provides `$PUBLIC_IP`, `$ROBOT_USER`, `$ROBOT_PASS`, `$SERVER_SSH_KEY`, `$RESCUE_SSH_KEY_FP` |
| `robot-auth.sh` | Sourced internally — provides the `robot_api` wrapper function |
| `curl` | Robot API calls |
| `ssh` | Polling loop and final connection |

---

## Connection to the rest of the toolkit

After `rescue-activate.sh` gets you a shell, the typical next steps are:

- **`wg-repair.sh`** — if you were locked out due to a WireGuard misconfiguration, this patches the config on the mounted filesystem and exits rescue
- **`firewall-unlock.sh`** — if the Proxmox firewall was the culprit, fix it via Robot's API without needing to touch the server
- **`snapshot-backup.sh`** — run this first before making any changes in rescue, to get a Vault snapshot out to the Storage Box as a safety net

The script is also the reference implementation that `robot-auth.sh`'s API wrapper gets extracted from, and the pattern every other tool in the toolkit follows.

---

## Typical recovery session

```bash
# 1. Load the server you're recovering
source use-physical-server.sh hetzner-pve-1

# 2. Check what state Robot thinks the server is in
source tools/robot-status.sh

# 3. Activate rescue and get a shell (dry run first if unsure)
source tools/rescue-activate.sh --dry-run
source tools/rescue-activate.sh

# 4. Once in rescue — take a Vault snapshot before touching anything
source tools/snapshot-backup.sh

# 5. Fix the root cause (WireGuard, firewall, filesystem, etc.)
source tools/wg-repair.sh

# 6. Reboot back into the normal OS
reboot
```
