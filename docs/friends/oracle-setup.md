# Oracle Cloud setup (play with friends server)

How to put the game server (`server/`) on one Oracle Cloud **Always Free** ARM VM, behind Caddy for `wss://` on a free DuckDNS name (PLAN-friends.md §0).

- **Part A** is for **you** (the account owner): about 30–45 minutes of clicking.
- **Part B** is for the **operator** (whoever installs the server over SSH, for example Claude from this PC).

Files used: `server/tool/deploy/cardgame-server.service`, `server/tool/deploy/cardgame.env.example`, `server/tool/deploy/Caddyfile`, `server/tool/backup.sh`.

Items marked **[verify]** depend on Oracle, DuckDNS or upstream projects and can change. Check them on the day you set up, and fix this file if they differ.

---

## Part A: what you do

### A1. Create the Oracle Cloud account

1. Go to <https://www.oracle.com/cloud/free/> and choose **Start for free**.
2. Enter your country, name and e-mail, then verify the e-mail.
3. Choose your **home region**. **It cannot be changed later**, and Always Free ARM machines can only be created in the home region.
   - From India, pick **India West (Mumbai)** or **India South (Hyderabad)**.
   - If one region often says "out of capacity" (see A3), the other may work better. **[verify]** Current capacity is not published; ask around or just try.
4. Add a payment card for identity verification. Oracle places a small temporary hold and refunds it; Always Free resources are not charged. **[verify]** Some debit or prepaid cards are refused. A credit card usually works.
5. Wait for the "Your account is ready" e-mail (from a few minutes up to a few hours), then sign in at <https://cloud.oracle.com>.

### A2. Make an SSH key on this PC

In PowerShell (OpenSSH is built into Windows 10/11):

```powershell
ssh-keygen -t ed25519 -f $HOME\.ssh\oracle_cardgame -C cardgame-vm
```

- Press Enter twice for no passphrase, or set one if you prefer.
- This makes two files:
  - `oracle_cardgame` is the **private** key. Never upload or share it.
  - `oracle_cardgame.pub` is the **public** key. You upload this one in A3.

### A3. Create the VM (Always Free ARM, Ubuntu)

1. In the console menu, open **Compute → Instances → Create instance**.
2. **Name:** `cardgame-1`.
3. **Placement:** keep the default availability domain. If creation fails for capacity reasons, try another AD here.
4. **Image and shape → Edit:**
   - **Image:** Change image → **Canonical Ubuntu** → **24.04** (the aarch64 build is chosen automatically for the Ampere shape). **[verify]** 22.04 also works if 24.04 is not offered.
   - **Shape:** Change shape → **Ampere** → **VM.Standard.A1.Flex**, with **1 OCPU and 6 GB memory**. That is plenty for this game.
   - **[verify]** The Always Free allowance for A1 is up to 4 OCPU and 24 GB in total across all A1 VMs. It must say "Always Free-eligible".
5. **Networking:** "Create new virtual cloud network" and "Create new public subnet" (the defaults), and **Assign a public IPv4 address: Yes**.
6. **Add SSH keys:** "Upload public key files (.pub)", then pick `oracle_cardgame.pub`.
7. **Boot volume:** keep the default (about 47 GB). **[verify]** Always Free includes up to 200 GB of block storage in total.
8. Click **Create**. When it shows **Running**, copy the **Public IP address**.

If you get **"Out of capacity for shape VM.Standard.A1.Flex"**:
- Try another availability domain, or try again later (early morning often works).
- Or upgrade the account to **Pay As You Go** (Billing → Upgrade). Always Free resources stay free on PAYG, and PAYG accounts get capacity more easily. **[verify]** Check the current terms first, and set a budget alert (Billing → Budgets, for example ₹100) so you are told if anything ever costs money.

**Idle reclamation [verify]:** Oracle may stop Always Free VMs that stay almost idle for 7 days (low CPU, network and memory use). A PAYG account is not affected. Read the current "Always Free idle compute instances" policy. If you stay on the free tier and see the VM stopped, start it again from the console.

### A4. Open ports 80 and 443 (Oracle security list)

The Oracle network blocks everything except SSH (22) by default.

1. Open the instance page, then the **Subnet** link (under Primary VNIC), then **Security Lists → Default Security List for …**.
2. Click **Add Ingress Rules** and add two rules:

   | Source CIDR | IP Protocol | Destination port range | Description |
   |---|---|---|---|
   | `0.0.0.0/0` | TCP | `80` | HTTP (Let's Encrypt challenge, redirect) |
   | `0.0.0.0/0` | TCP | `443` | HTTPS / wss |

3. Do **not** open 8080. The game server only listens on the VM itself, behind Caddy.

The VM's own firewall also has to allow 80/443. The operator does that in B2.

### A5. Keep the IP address fixed (recommended)

By default the public IP is **ephemeral**: it can change if the VM is stopped and started.

- To keep it fixed, go to **Networking → IP management → Reserved public IPs**, reserve one, and attach it to the VM's VNIC (instance → Attached VNICs → the VNIC → IPv4 addresses → edit → Reserved public IP).
- **[verify]** Check that reserved public IPs are free on your account type.
- If you skip this, the operator sets up the DuckDNS updater in B9 so the name follows the IP.

### A6. Get a free DuckDNS name

1. Go to <https://www.duckdns.org> and sign in (GitHub, Google, …).
2. Add a sub-domain, for example `mycardgame`, which gives `mycardgame.duckdns.org`.
3. Put the VM's public IP in **current ip** and click **update ip**.
4. Note the **token** shown at the top. It is a secret, like a password.

Check it: `nslookup mycardgame.duckdns.org` should print the VM's IP (it can take a minute).

### A7. Check SSH, then hand over

```powershell
ssh -i $HOME\.ssh\oracle_cardgame ubuntu@<PUBLIC_IP>
```

- Answer "yes" to the fingerprint question. You should get an Ubuntu prompt. Type `exit`.
- The default user on Oracle's Ubuntu images is `ubuntu`.

Send the operator:
- the public IP;
- the DuckDNS name;
- the DuckDNS token, only if you skipped A5;
- confirmation that the key is at `~/.ssh/oracle_cardgame` on this PC.

---

## Part B: operator steps (over SSH)

```bash
ssh -i ~/.ssh/oracle_cardgame ubuntu@<PUBLIC_IP>
```

### B1. Update the system and enable automatic security updates

```bash
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y unattended-upgrades sqlite3 unzip git curl rsync
sudo dpkg-reconfigure -plow unattended-upgrades   # answer Yes
sudo reboot                                        # if a new kernel came in
```

### B2. Firewall on the VM: allow 80 and 443

**[verify]** Oracle's Ubuntu images ship with **iptables rules** (`/etc/iptables/rules.v4`, loaded by `netfilter-persistent`) that reject everything except SSH, not with `ufw`. Oracle's documentation has warned against enabling `ufw` on its images, because it can conflict with those rules (which also allow the boot volume and metadata traffic). Prefer the iptables way:

```bash
sudo iptables -L INPUT -n --line-numbers         # find the REJECT line (often 5 or 6)
sudo iptables -I INPUT <REJECT_LINE> -m state --state NEW -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT <REJECT_LINE> -m state --state NEW -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save                   # keep after reboot
sudo iptables -L INPUT -n --line-numbers         # 80 and 443 now above REJECT
```

**Only if the image really uses ufw** (`sudo ufw status` says active, and there is no stock REJECT rule), use ufw instead:

```bash
sudo ufw allow OpenSSH && sudo ufw allow 80/tcp && sudo ufw allow 443/tcp
sudo ufw enable && sudo ufw status
```

Never open 8080: the server binds to `127.0.0.1` (`BIND_ADDRESS` in the env file).

### B3. Service user and folders

```bash
sudo useradd --system --home /var/lib/cardgame --shell /usr/sbin/nologin cardgame
sudo mkdir -p /opt/cardgame/bundle /opt/cardgame/tool /etc/cardgame \
              /var/backups/cardgame /var/log/cardgame
sudo chown cardgame:cardgame /var/backups/cardgame /var/log/cardgame
```

`/var/lib/cardgame` (the database) is created by systemd (`StateDirectory=`) when the service first starts.

### B4. Install the Dart SDK (ARM64)

**[verify]** Dart's apt repository is for amd64 only, so on ARM use the SDK zip. Use the same version as on the dev PC (`dart --version`; 3.14.0 at the time of writing). The SDK must support `dart build cli`.

```bash
DART_VERSION=3.14.0
cd /tmp
curl -fLO "https://storage.googleapis.com/dart-archive/channels/stable/release/${DART_VERSION}/sdk/dartsdk-linux-arm64-release.zip"
sudo rm -rf /opt/dart-sdk && sudo unzip -q dartsdk-linux-arm64-release.zip -d /opt
echo 'export PATH="$PATH:/opt/dart-sdk/bin"' >> ~/.bashrc && source ~/.bashrc
dart --version
```

(Alternative without Dart on the VM: build the Docker image there with `server/Dockerfile`, which also uses `dart build cli`. This guide uses the native build.)

### B5. Get the source and build the bundle

The server needs `server/` and the path dependency `packages/engine_29/`.

```bash
# Either clone (private repo: add a read-only deploy key to GitHub first) …
git clone https://github.com/<owner>/Card-Games-App.git ~/CardGame
# … or copy from the dev PC (run on the PC, in Git Bash):
#   rsync -av --exclude .dart_tool --exclude build \
#     server packages ubuntu@<PUBLIC_IP>:~/CardGame/

cd ~/CardGame/server
dart pub get
dart test                               # optional; ~30 s on 1 OCPU
dart build cli -o build/cli/linux_arm64
ls build/cli/linux_arm64/bundle/bin build/cli/linux_arm64/bundle/lib
#   bin/server   lib/libsqlite3.so
```

- The `dart build cli` step runs `package:sqlite3`'s build hook. It downloads a prebuilt SQLite for linux-arm64 (sha256-pinned), so it needs internet once.
- If downloads are not possible, use the system SQLite instead (see "Native SQLite library" in `server/README.md`).

### B6. Install the bundle, env file and service

```bash
cd ~/CardGame/server
sudo rsync -a --delete build/cli/linux_arm64/bundle/ /opt/cardgame/bundle/
sudo install -m 755 tool/backup.sh /opt/cardgame/tool/backup.sh
sudo install -m 640 -o root -g cardgame tool/deploy/cardgame.env.example /etc/cardgame/cardgame.env
sudo nano /etc/cardgame/cardgame.env      # review; defaults are right for this VM
sudo install -m 644 tool/deploy/cardgame-server.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now cardgame-server
systemctl status cardgame-server --no-pager
journalctl -u cardgame-server -n 20 --no-pager    # "rooms_loaded", then "listening" with store SqliteRoomStore
curl -s http://127.0.0.1:8080/healthz             # ok
```

### B7. Install Caddy (TLS + wss)

**[verify]** These are the official apt instructions at the time of writing; check <https://caddyserver.com/docs/install#debian-ubuntu-raspbian>.

```bash
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
  | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
  | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo apt update && sudo apt install -y caddy
caddy version                                      # ≥ 2.7 for stream_close_delay

sudo cp ~/CardGame/server/tool/deploy/Caddyfile /etc/caddy/Caddyfile
sudo sed -i 's/YOURNAME.duckdns.org/<name>.duckdns.org/; s/you@example.com/<your e-mail>/' /etc/caddy/Caddyfile
sudo mkdir -p /var/log/caddy && sudo chown caddy:caddy /var/log/caddy
caddy validate --config /etc/caddy/Caddyfile
sudo systemctl reload caddy
journalctl -u caddy -n 30 --no-pager               # "certificate obtained successfully"
curl -s https://<name>.duckdns.org/healthz         # ok (from the VM and from the PC)
```

- If getting the certificate fails, check in this order:
  1. DNS points at the VM (`nslookup`);
  2. ports 80/443 are open in **both** the security list (A4) and the VM firewall (B2);
  3. nothing else is listening on port 80.
- The app's server URL is `wss://<name>.duckdns.org/ws`.

### B8. Nightly backup

`tool/backup.sh` makes an online, consistent copy (safe while the server runs), checks it with `PRAGMA integrity_check`, gzips it and keeps 14 days.

```bash
sudo -u cardgame SQLITE_PATH=/var/lib/cardgame/rooms.db /opt/cardgame/tool/backup.sh   # try once
ls -l /var/backups/cardgame
sudo crontab -u cardgame -e
# add:
17 3 * * * SQLITE_PATH=/var/lib/cardgame/rooms.db /opt/cardgame/tool/backup.sh >>/var/log/cardgame/backup.log 2>&1
```

- Off-VM copies (optional, later): create an Object Storage bucket (Always Free includes some storage **[verify]** how much). Then install and configure the `oci` CLI for the `cardgame` user (API key, or instance principal with a dynamic group and policy), and add `OCI_BUCKET=<bucket>` to the cron line.
- Restore steps: `server/README.md` → Storage → Restore. The service is called `cardgame-server`.

### B9. DuckDNS updater (only without a reserved IP)

```bash
sudo -u cardgame crontab -e
# add (replace NAME and TOKEN; the token is a secret):
*/5 * * * * curl -fsS "https://www.duckdns.org/update?domains=NAME&token=TOKEN&ip=" >/dev/null 2>&1
```

### B10. Deploying a new version

```bash
cd ~/CardGame && git pull                  # or rsync from the PC
cd server && dart pub get && dart test && dart build cli -o build/cli/linux_arm64
sudo -u cardgame SQLITE_PATH=/var/lib/cardgame/rooms.db /opt/cardgame/tool/backup.sh   # optional safety copy
sudo rsync -a --delete build/cli/linux_arm64/bundle/ /opt/cardgame/bundle/
sudo systemctl restart cardgame-server
journalctl -u cardgame-server -n 20 --no-pager
```

On restart, the server:
1. sends every client `serverRestarting` and closes with 1012;
2. starts again and reloads the open rooms from SQLite;
3. lets each player who reconnects within the 60 s grace keep their seat.

Avoid restarting during a busy evening.

### B11. Everyday checks

| What | Command |
|---|---|
| Server running? | `systemctl status cardgame-server` |
| Live logs (JSON) | `journalctl -u cardgame-server -f` |
| Open sockets and rooms | the `metrics` log line every 60 s |
| Health from outside | `curl https://<name>.duckdns.org/healthz` |
| Disk | `df -h /` and `du -sh /var/lib/cardgame /var/backups/cardgame` |
| Caddy and certificate | `journalctl -u caddy -n 50` |

Facts to recheck at setup time, in one place: home-region choice and A1 capacity, card verification, Always Free limits (A1 OCPU/RAM, block storage, reserved IPs, Object Storage), the idle-reclamation policy, the iptables-vs-ufw advice for Oracle Ubuntu images, the Dart ARM64 SDK URL and version, and Caddy's install commands and version.
