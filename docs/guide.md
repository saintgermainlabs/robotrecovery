Layer 0 — config
physical-servers.conf (already built) is the single source of truth. Every script reads from it — nothing hardcodes an IP or credential.

Layer 1 — auth
robot-auth.sh handles all Hetzner Robot API interaction: login, session management, and a thin wrapper function (robot_api GET/POST /path) that every other script calls. One place to update if Robot's API changes.
use-physical-server.sh (already built) loads the chosen server's vars into the shell before any other script runs.

Layer 2 — recovery tools (the core of the package)
rescue-activate.sh — calls the Robot API to enable rescue mode, optionally sets the rescue SSH key, triggers a reset, then polls until SSH responds and drops you in. This is the one you already have working — it becomes the template for everything else.
reset-server.sh — hardware reset only, with a --force flag and a confirmation prompt. Useful when the server is frozen but you don't need rescue mode.
vnc-console.sh — activates the Hetzner vKVM session via Robot API, fetches the one-time credentials, and either opens a VNC viewer directly or prints the connection string.
wg-repair.sh — for the WireGuard lockout scenario you've hit before. Assumes you're already in rescue mode. Mounts the main OS partition, patches wg0.conf with a corrected config (read from your local repo), and reboots back to normal.
firewall-unlock.sh — Robot's firewall API lets you add/remove rules without SSH access. This script adds a temporary allowlist rule for your current IP, so you can get back in even if the Proxmox firewall locked you out.
ssh-recover.sh — a polling loop that waits for SSH to come up on the server (post-reset or post-rescue), then connects automatically. Optional: tries WireGuard first, falls back to public IP.

Layer 3 — services / state
vault-unseal.sh — SSHes in and runs the Vault unseal sequence, pulling unseal keys from op (1Password CLI) so you're not copy-pasting secrets by hand after a reboot.
snapshot-backup.sh — wraps vault operator raft snapshot save and rsyncs the result to your Hetzner Storage Box over port 23. Can be run as a pre-recovery safety net before any destructive action.
proxmox-check.sh — connects to the Proxmox API (or SSH) and dumps VM/LXC status, storage health, and service state. Useful to run after a recovery to confirm everything came back up.

Layer 4 — diagnostics
network-diag.sh — runs ping, MTR, checks WireGuard peer handshake timestamps, and verifies routes. Designed to be run from your local machine to diagnose what exactly is unreachable before you decide which recovery tool to use.
robot-status.sh — queries the Robot API for the server's current state (running, rebooting, rescue active, etc.) and any active alerts. First thing to run when something feels wrong.
raid-check.sh — SSHes in (or works over rescue) and runs mdadm --detail /dev/md0 to check your RAID-1 health. Alerts if the array is degraded.

Entrypoint
recover.sh — an interactive menu that sources use-physical-server.sh to let you pick a server, then presents the tool list with descriptions. One command to start any recovery action from a clean terminal, no flags to remember.

Repo layout
hetzner-recovery/
├── servers/
│   └── physical-servers.conf
├── lib/
│   └── robot-auth.sh        # sourced by all tools
├── tools/
│   ├── rescue-activate.sh
│   ├── reset-server.sh
│   ├── vnc-console.sh
│   ├── wg-repair.sh
│   ├── firewall-unlock.sh
│   ├── ssh-recover.sh
│   ├── vault-unseal.sh
│   ├── snapshot-backup.sh
│   ├── proxmox-check.sh
│   ├── network-diag.sh
│   ├── robot-status.sh
│   └── raid-check.sh
├── use-physical-server.sh
└── recover.sh
Want me to start building these out? The natural order would be robot-auth.sh first (since everything depends on it), then the tools in order of how often you'd actually use them — rescue-activate.sh and reset-server.sh being the most critical.You said: Tell me more about the use-physical-server.Tell me more about the use-physical-server.sh script in the recovery toolkit8:03 PMClaude responded: You clicked through from the diagram, so here's the full picture.You clicked through from the diagram, so here's the full picture.
use-physical-server.sh sits at the foundation of the whole toolkit — it's the script that all the recovery tools depend on before they can do anything. Its job is simple but critical: read physical-servers.conf, let you pick a server, and load all its vars into your current shell session so every subsequent script just uses $PUBLIC_IP, $ROBOT_USER, $ROBOT_PASS, etc. without needing to be told which server you're working on.

Why it has to be sourced
This is the most important thing to understand about it. You run it as:
bashsource use-physical-server.sh
# or
. use-physical-server.sh
Never as bash use-physical-server.sh or ./use-physical-server.sh. If you execute it as a subprocess, it spawns a child shell, exports the vars there, and then the child exits — your parent shell sees nothing. Sourcing runs it in your current shell, so the exports stick.
The script guards against this mistake at the top — it checks $BASH_SOURCE[0] vs $0 and exits with a clear error if you ran it wrong.

What it actually does, step by step

Finds physical-servers.conf — defaults to the same directory as the script, but respects $USE_PHYSICAL_SERVER_CONF if you've set it to a custom path.
Parses the conf file into an in-memory associative array — one key per server alias, value is all that server's KEY=value pairs concatenated. It strips surrounding quotes from values.
Picks a server — three paths:

You passed an alias as an argument (source use-physical-server.sh hetzner-pve-1) → loads it directly
fzf is installed → fuzzy selector with the alias and SERVER_DESC shown side by side
Neither → numbered menu printed to the terminal


Unloads any previously loaded server vars — so switching servers mid-session doesn't leave stale vars from the previous one bleeding into the new context. This covers all the known keys plus any DRIVE_N_* and NIC_N_* dynamic vars.
Exports everything from the selected block — each KEY=value line becomes a proper shell export.
Sets convenience aliases:

$server_ssh — ready-to-use user@ip string
$server_robot — Robot web URL if OOB_TYPE=hetzner-robot
$server_oob — generic OOB URL for non-Hetzner providers


Prints a summary table to the terminal — hostname, provider, location, IPs, OOB details, hardware at a glance.


How the recovery tools use it
Every tool in the toolkit starts with the same two lines:
bash[[ -z "$SERVER_ALIAS" ]] && { echo "Run: source use-physical-server.sh first"; return 1; }
[[ -z "$PUBLIC_IP" ]]    && { echo "No PUBLIC_IP set — check your config"; return 1; }
They check that the vars are already in the environment and bail early with a clear message if not. This means use-physical-server.sh is the handshake — you run it once at the start of a recovery session and then every tool just works.
The flow in practice:
bash# Start a recovery session
source use-physical-server.sh          # pick: hetzner-pve-1
source tools/rescue-activate.sh        # uses $PUBLIC_IP, $ROBOT_USER, $ROBOT_PASS
source tools/ssh-recover.sh            # uses $PUBLIC_IP, $SERVER_SSH_KEY
source tools/wg-repair.sh             # uses $WG_IP, $PUBLIC_IP
No flags, no repeated credential prompts, no copy-pasting IPs between scripts.

The one thing it doesn't do
It doesn't handle secrets that shouldn't be in a flat config file — specifically ROBOT_PASS. Right now that lives in physical-servers.conf in plaintext, which is fine if the file is chmod 600 and not in a public repo, but it's worth noting. The planned improvement for the toolkit is to have robot-auth.sh pull ROBOT_PASS from 1Password via op read at runtime instead, so the conf file only stores the ROBOT_USER and the 1Password item reference, not the password itself.You said: Tell me more about the rescue-activate.Tell me more about the rescue-activate.sh script8:09 PMClaude responded: rescue-activate.rescue-activate.sh is the most important script in the toolkit — it's your primary escape hatch when everything else has failed. SSH locked out, WireGuard misconfigured, Proxmox firewall blocking you, server frozen — this script handles all of those by going around the OS entirely and talking directly to Hetzner Robot.

What it does end to end
Your machine → Hetzner Robot API → server gets rescue flag set → hardware reset triggered → rescue OS boots → SSH session opens
The server never needs to be reachable for this to work. Robot talks to the hardware directly, independent of whatever state the OS is in.
The full sequence:

Checks $SERVER_ALIAS, $PUBLIC_IP, $ROBOT_USER, $ROBOT_PASS are loaded — bails if not
Calls Robot API to enable rescue mode (sets the rescue OS type and which SSH key gets injected)
Calls Robot API to trigger a hardware reset
Polls $PUBLIC_IP:22 in a loop until SSH responds (rescue OS takes 2–4 minutes to boot)
Drops you into an SSH session as root in the rescue environment


The Robot API calls involved
Rescue activation is two separate API calls. Both go through robot-auth.sh's robot_api wrapper which handles Basic Auth:
bash# Step 1 — enable rescue mode
robot_api POST "/boot/${PUBLIC_IP}/rescue" \
  "os=linux&arch=64&authorized_key=${RESCUE_SSH_KEY_FP}"

# Step 2 — trigger hardware reset
robot_api POST "/reset/${PUBLIC_IP}" \
  "type=hw"
The type=hw on the reset is important — hw is a true hardware reset (power cycle), whereas sw sends a software reboot signal which won't help if the OS is frozen. There's also man (manual) which just sets the rescue flag without resetting, useful if the server is still reachable and you can reboot it yourself.
The script will expose --type sw|hw|man as a flag so you can choose.

The SSH polling loop
This is where most of the wait time is. The rescue OS needs to boot from Hetzner's network image, which takes 2–4 minutes. The loop looks roughly like:
bashecho "Waiting for SSH on ${PUBLIC_IP}..."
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
A few things worth noting about the SSH flags here:

StrictHostKeyChecking=no is necessary because the rescue OS presents a different host key than your normal OS. Without this, SSH refuses to connect because the key doesn't match what's in ~/.ssh/known_hosts. The script should also pass -o UserKnownHostsFile=/dev/null to avoid polluting your known_hosts with the rescue key.
BatchMode=yes during the polling loop prevents SSH from hanging waiting for a password prompt if key auth fails — it fails immediately instead, so the loop can retry.
The final connection drops BatchMode so you get an interactive session.


What you land in
The Hetzner rescue OS is a minimal Debian-based Linux environment. From there you can:

Mount your actual OS drives and chroot into them — fix configs, reset passwords, edit network settings
Run mdadm --assemble to bring up your RAID array if needed
Run fdisk/parted for partition work
Copy files over SCP from your local machine into the mounted filesystem
Run wg-repair.sh from the toolkit, which does the chroot mount and config patching automatically

The rescue environment has the SSH key you specified in RESCUE_SSH_KEY_FP pre-authorized for root login — that's the key registered in Hetzner Robot, which should be id_ed25519_proxmox in your case.

Flags the script will support
--type hw|sw|man     Reset type (default: hw)
--os linux|freebsd   Rescue OS (default: linux)
--no-reset           Set rescue flag only, don't trigger reset
--no-connect         Reset and poll but don't open SSH at the end
--timeout 600        How long to poll before giving up (seconds, default: 600)
--dry-run            Print the API calls without executing them
--dry-run is particularly useful — it lets you see exactly what Robot API calls would be made without touching anything, good for verifying your credentials and config are correct before a real incident.

The safety confirmation
A hardware reset is destructive if anything was in-flight — unsaved data, running transactions, active Vault writes. The script will always print a confirmation prompt before firing the reset:
  ⚠  About to hardware reset: hetzner-pve-1
     IP:       162.55.242.179
     Reset:    hw (power cycle)
     Rescue:   linux (64-bit)

  This will immediately cut power to the server.
  Type the server alias to confirm: _
Requiring you to type the alias (not just y) means you can't accidentally confirm by holding enter or running the script non-interactively. The --force flag bypasses this for use in automated recovery scripts where you've already made the decision upstream.

Connection to the rest of the toolkit
After rescue-activate.sh gets you a shell, the typical next steps are:

wg-repair.sh — if you were locked out due to a WireGuard misconfiguration, this patches the config on the mounted filesystem and exits rescue
firewall-unlock.sh — if the Proxmox firewall was the culprit, you can fix that via Robot's API without even needing to touch the server
snapshot-backup.sh — run this first before making any changes in rescue, to get a Vault snapshot out to the Storage Box as a safety net

The script is also the one you've already got working — so it becomes the reference implementation that robot-auth.sh's API wrapper gets extracted from, and the pattern every other tool follows.