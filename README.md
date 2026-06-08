# Hetzner Dedicated Server Recovery Toolkit

A comprehensive package of modular Bash scripts to automate recovery operations, diagnostics, and lock-out mitigation for dedicated Hetzner servers. 

---

## 📁 Repository Structure

```
robotrecovery/
├── servers/
│   └── physical-servers.conf   # Central INI-style config database (gitignored)
├── lib/
│   └── robot-auth.sh           # Core Hetzner Robot API curl basic-auth client
├── tools/
│   ├── rescue-activate.sh      # Enables rescue, reboots hardware, polls SSH, connects
│   ├── reset-server.sh         # Hardware reset execution with safety prompts
│   ├── vnc-console.sh          # Activates and fetches credentials for vKVM/VNC console
│   ├── wg-repair.sh            # Auto-mounts server disk in rescue mode to repair WireGuard
│   ├── firewall-unlock.sh      # Appends temporary accept rules for local public IP on switch
│   ├── ssh-recover.sh          # Automatic SSH polling loop for server recovery
│   ├── vault-unseal.sh         # Resolves unseal keys (1Password/Manual) and unseals Vault
│   ├── snapshot-backup.sh      # Creates Vault raft snapshot and uploads to Storage Box
│   ├── proxmox-check.sh        # Dumps Proxmox VM/LXC statuses and storage health
│   ├── network-diag.sh         # Local diagnostics (pings, local routes, MTR traces)
│   ├── robot-status.sh         # Fetches status dashboard from the Hetzner Robot API
│   └── raid-check.sh           # Remotely details software RAID-1 arrays
├── .env                        # Local credentials file (gitignored)
├── .gitignore                  # Keeps configurations out of git version control
├── use-physical-server.sh      # Sources chosen server parameters into current shell
└── recover.sh                  # Main interactive CLI menu entrypoint
```

---

## 🚀 Setup & Configuration

### 1. Enable Hetzner Robot Webservice
The toolkit communicates with Hetzner's server management panel via the Robot API.
1. Log in to the [Hetzner Robot Web UI](https://robot.your-server.de/).
2. Navigate to **Settings** -> **Web service and app settings** in the sidebar.
3. Check the box to activate the web service.
4. Note your Webservice **Username** (typically ends with `_ws`) and set an API **Password**.

### 2. Configure Credentials (`.env`)
Create a `.env` file at the root of the project to load your API credentials:
```bash
# .env
export ROBOT_USER="your-webservice-username"
export ROBOT_PASS="your-webservice-password"
```
*Note: `.env` is automatically ignored by Git inside `.gitignore`.*

### 3. Add Servers (`servers/physical-servers.conf`)
Define your server parameters inside `servers/physical-servers.conf` in INI block format:
```ini
[hetzner-pve-1]
SERVER_DESC="Proxmox VE Host 1"
PUBLIC_IP="162.55.242.179"
SERVER_NUMBER="123456"
SERVER_SSH_KEY="~/.ssh/id_ed25519_proxmox"
RESCUE_SSH_KEY_FP="aa:bb:cc:dd:ee:ff:11:22:33:44:55:66:77:88:99:aa"
OOB_TYPE="hetzner-robot"
WG_IP="10.0.0.1"
VAULT_UNSEAL_KEYS_REF="op://vault/unseal/keys"
DRIVE_1="nvme0n1"
DRIVE_2="nvme1n1"
NIC_1="eth0"
```

---

## 💻 How to Use

### Sourcing Server Context
Before executing any tools directly, you must load a server profile into your active shell context. Run:
```bash
source use-physical-server.sh [server-alias]
```
- **If an alias is specified** (e.g., `hetzner-pve-1`), its variables are loaded immediately.
- **If no argument is passed**, the script uses `fzf` for fuzzy lookup (if installed) or prints a numbered menu of servers.
- Sourcing automatically unloads variables from previous contexts, avoiding credentials cross-pollution.

---

## 🛠️ Interactive Menu

For a guided recovery session, run the main interactive controller:
```bash
# Load credentials first
source .env

# Launch menu
./recover.sh
```
This launches a CLI dashboard mapping to each tool in the toolkit, letting you check statuses, activate rescue, unlock firewalls, and perform diagnostics interactively.

---

## 🔧 Script Reference & CLI Flags

All tools reside in the `tools/` folder. They check for active loader variables (`$SERVER_ALIAS`, `$PUBLIC_IP`) and can be run independently:

### 1. `rescue-activate.sh`
Activates rescue boot parameters, triggers hardware resets, and polls port 22 until active, opening an interactive SSH terminal.
- **Flags:**
  - `--type hw|sw|man`: Type of reset (default: `hw` power cycle).
  - `--os linux|freebsd`: Rescue system kernel (default: `linux`).
  - `--no-reset`: Prepares rescue boot without rebooting server.
  - `--no-connect`: Prepares rescue and resets but skips auto-SSH.
  - `--timeout <seconds>`: SSH poll timeout (default: `600`).
  - `--force`: Bypasses confirmation prompt (destructive actions prompt by default).
  - `--dry-run`: Prints the curl/API payload parameters without executing.

### 2. `firewall-unlock.sh`
Adds a temporary switch-level firewall accept rule for TCP and UDP from your current public IP.
- **Flags:**
  - `--ip <address>`: Manually sets local public IP (by default, resolved via redundant queries).
  - `--disable`: Disables the Hetzner switch-level firewall entirely.
  - `--dry-run`: Dry-run simulation.

### 3. `wg-repair.sh`
Performs offline repair in rescue mode. SSHes in, searches partition blocks to mount the RAID/disk containing your WireGuard installation, writes a corrected local `wg0.conf` to disk, and reboots.
- **Flags:**
  - `--config <path>`: Overrides target local config path (defaults to looking under `configs/$SERVER_ALIAS/wg0.conf`).
  - `--force`: Skips reboot prompt.

### 4. `vnc-console.sh`
Retrieves credentials and displays VNC connection details for vKVM installations.
- **Flags:**
  - `--activate`: Triggers VNC console activation.
  - `--dist <name>`: Distribution target (default: `debian`).
  - `--lang <lang>`: Keyboard/language layout (default: `en_US`).

### 5. `vault-unseal.sh`
Unseals Vault. Looks up unseal keys reference from 1Password (`op read` of `$VAULT_UNSEAL_KEYS_REF`) or prompts manually, then sends unseal requests remotely over SSH.
- **Flags:**
  - `--key <key>`: Pass unseal key manually.
  - `--no-op`: Skip 1Password check.

### 6. `snapshot-backup.sh`
Safeguard script to run pre-reboots. Triggers a Vault operator raft snapshot remotely and rsyncs it directly to your Hetzner Storage Box on port 23.
- **Flags:**
  - `--user <username>`: Storage Box user override.
  - `--path <path>`: Directory destination.
  - `--local`: Downloads the snapshot file directly to your local computer instead.

### 7. `ssh-recover.sh`
A continuous polling loop waiting for SSH (port 22) to come up, starting the terminal immediately once online.
- **Flags:**
  - `--wg` / `--wireguard`: Tries connecting to `$WG_IP` first before falling back to `$PUBLIC_IP`.
  - `--port <number>`: SSH Port (default: `22`).
  - `--timeout <seconds>`: Timeout duration (default: `300`).

---

## 🔒 Security Best Practices

1. **Restrict Configuration Permissions:** Ensure configuration databases are locked down locally:
   ```bash
   chmod 600 servers/physical-servers.conf
   chmod 600 .env
   ```
2. **1Password Secret Sourcing:** Avoid saving sensitive unseal keys or API passwords in files. Set the parameters in `servers/physical-servers.conf` as `op://vault/unseal/keys` and ensure `op` CLI is logged in.
3. **Use SSH Keys:** Always specify SSH key paths (`SERVER_SSH_KEY`) and rescue fingerprints (`RESCUE_SSH_KEY_FP`) to secure rescue environment connections.
