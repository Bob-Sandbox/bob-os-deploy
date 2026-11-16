# Bob OS deploy

These scripts run [Bob OS](https://github.com/Bob-Sandbox/bob-os) on one Linux VM in any cloud, so you can test it in a setting like production. At the end, Bob OS runs on the VM with rootless Podman, and the `bobos` CLI on your Mac is logged in to it.

We do this in two parts. Part 1 deploys Bob OS and connects your Mac through an SSH tunnel. Part 2, optional, serves Bob OS over HTTPS, so you and others connect without a tunnel.

The scripts follow the [Bob OS deployment guide](https://github.com/Bob-Sandbox/bob-os/blob/main/docs/operate/deploy.md), which explains each setting.

## How it fits together

Bob OS listens only on `127.0.0.1:7700` of the VM. The CLI reaches it through an SSH tunnel (Part 1) or through Caddy, a web server that adds HTTPS (Part 2). For each session turn, the Bob OS server starts a sandbox container through the Podman socket of the VM's user.

```mermaid
flowchart LR
  cli["bobos CLI<br/>(your Mac)"] -- "SSH tunnel (Part 1)" --> api
  cli -- "HTTPS :443 (Part 2)" --> caddy["Caddy"] --> api
  subgraph vm["VM: rootless Podman"]
    api["Bob OS server<br/>127.0.0.1:7700"] --> pg["Postgres"]
    api -- "Podman socket" --> sbx["Sandbox<br/>(one per turn)"]
  end
```

| File | Where it runs | What it does |
|---|---|---|
| `ship.sh` | Your Mac | Downloads a release, checks its checksum, and copies it with the VM scripts to the VM |
| `vm/host-setup.sh` | The VM, once | Installs Podman and podman-compose, starts the Podman socket, keeps containers running after logout |
| `vm/deploy.sh` | The VM | Creates the settings and secrets on the first run, starts Bob OS and runs `bobos-admin doctor`. Run it again to upgrade |
| `vm/tls.sh` | The VM, Part 2 | Serves Bob OS over HTTPS with Caddy and a Let's Encrypt certificate |

## What you need

- **A VM** with:
  - AlmaLinux 9, Rocky Linux 9 or Oracle Linux 9, on x86_64 or arm64.
  - 2 vCPUs, 8 GB of memory (4 GB works for a light test) and a 30 GB disk.
  - A public IP address, with SSH (port 22) open from your IP.
  - Your SSH public key (`~/.ssh/id_ed25519.pub`) added when you create it. On AWS, import it as a key pair and pick it at launch.
- **On your Mac:** `gh` signed in with access to the `Bob-Sandbox` organization, and Node 22 or later.
- **A GitHub token** (classic) with only the `read:packages` scope, for the private images.

Get this repository on your Mac:

```bash
gh repo clone Bob-Sandbox/bob-os-deploy && cd bob-os-deploy
```

### Choose a VM

| Provider | VM | Cost | SSH user |
|---|---|---|---|
| AWS, new account | `m7i-flex.large` (2 vCPUs, 8 GB), the "AlmaLinux OS 9" image from the AMI catalog | Covered by the $100 sign-up credit, about $76 a month after | `ec2-user` |
| Oracle Cloud | `VM.Standard.A1.Flex` (2 Arm cores, 12 GB), Oracle Linux 9 | Always Free | `opc` |
| Any VPS, such as OVHcloud | 4 cores, 8 GB, AlmaLinux 9 or Rocky Linux 9 | From about $9 a month | Depends on the image |

Oracle's free Arm capacity is often sold out ("Out of host capacity"). Oracle may also reclaim a free VM that stays idle for 7 days.

The examples below use an AWS VM at `203.0.113.10` with the user `ec2-user`. Replace both with your VM's values.

## Part 1: Deploy Bob OS

### Copy the release to the VM

On your Mac, in this repository, copy the latest release and the VM scripts. `BOBOS_VM_USER` is the SSH user, and defaults to `opc`:

```bash
BOBOS_VM_USER=ec2-user ./ship.sh 203.0.113.10
```

It copies the release bundle, `host-setup.sh`, `deploy.sh` and `tls.sh` to the home folder of the VM user, and prints the next commands with the release version. The examples below use `0.5.0`. To copy a specific version, add it: `./ship.sh 203.0.113.10 0.5.0`.

### Prepare the host

Log in to the VM. Use SSH directly, not `sudo su`, because the user's systemd needs a real login:

```bash
ssh ec2-user@203.0.113.10
```

Install Podman and start its socket. Run this once per VM:

```bash
./host-setup.sh
```

It ends with `The host is ready.`

### Sign in to the registry

Sign in with your GitHub user name, and paste the `read:packages` token as the password:

```bash
podman login ghcr.io -u <github-user>
```

### Deploy

Start Bob OS. The second argument is the VM's public IP, which sandboxes are then blocked from reaching:

```bash
./deploy.sh 0.5.0 203.0.113.10
```

The first run pulls the images, which takes a few minutes. It ends with `bobos-admin doctor`, where every line starts with `ok`. Bob OS also starts again after a reboot.

> **Warning:** Copy `BOBOS_VAULT_KEY` from `~/bobos/.env` to a safe place off the VM, such as a password manager. Without it, the stored secrets cannot be read, also not from a backup.

### Connect from your Mac

On your Mac, install the CLI of the same version as the server:

```bash
gh release download v0.5.0 --repo Bob-Sandbox/bob-os --pattern 'bobos-0.5.0.tgz'
npm install -g ./bobos-0.5.0.tgz
```

Show the installation token, which `bobos login` asks for:

```bash
ssh ec2-user@203.0.113.10 'grep ^BOBOS_API_TOKEN= ~/bobos/.env'
```

If you go on to Part 2, skip the rest of this section and log in over HTTPS there. Otherwise, open a tunnel and leave it running:

```bash
ssh -N -L 7700:127.0.0.1:7700 ec2-user@203.0.113.10
```

In a second terminal, log in and paste the token. `--name` is the name the CLI gives this server:

```bash
bobos login http://127.0.0.1:7700 --name cloud
```

## Part 2: Reach it over HTTPS

Caddy serves Bob OS on port 443 with a Let's Encrypt certificate, and renews the certificate by itself. Bob OS stays on `127.0.0.1:7700`.

### Fix the IP and open the ports

In your cloud console:

1. Give the VM a fixed public IP: an Elastic IP on AWS, a reserved public IP on Oracle. The HTTPS name depends on it.
2. Open ports 80 and 443 to the internet in the security group or security list. Let's Encrypt checks port 80 before it issues a certificate.

If the fixed IP differs from the one you deployed with, say `198.51.100.7`, update Bob OS on the VM. This sets the new IP in `BOBOS_EGRESS_BLOCK` and restarts the server:

```bash
sed -i 's/^BOBOS_EGRESS_BLOCK=.*/BOBOS_EGRESS_BLOCK=198.51.100.7/' ~/bobos/.env && ./deploy.sh 0.5.0 198.51.100.7
```

Use the new IP in all commands from here on.

### Start Caddy

On the VM, run the script with a name that points to the VM. Without a domain of your own, use the IP with dashes under `sslip.io`, a free DNS service that resolves the name to that IP:

```bash
./tls.sh 203-0-113-10.sslip.io
```

It ends with `Bob OS answers on https://203-0-113-10.sslip.io`.

### Log in over HTTPS

On your Mac, log in with the HTTPS address, and paste the installation token:

```bash
bobos login https://203-0-113-10.sslip.io --name cloud
```

The API is now open to the internet, and the token is what protects it. Give other people project keys made with `bobos keys create`, never the installation token.

## Check it works

On your Mac, list the agents:

```bash
bobos agents list
```

A new installation prints `"agents": []`.

## Upgrade

Copy the new version and deploy it. `deploy.sh` backs up the database to `~/bobos/backup-<time>.dump` first and keeps `~/bobos/.env`:

```bash
BOBOS_VM_USER=ec2-user ./ship.sh 203.0.113.10 <new-version>
```

```bash
./deploy.sh <new-version> 203.0.113.10
```

Then install the CLI of the new version on your Mac.

## Next steps

- Store your Bob API key, which your sessions use: `bobos secrets set BOB_API_KEY --mine`.
- Add people and projects: [Projects and members](https://github.com/Bob-Sandbox/bob-os/blob/main/docs/guides/projects-and-members.md).
- Back up, rotate keys and run maintenance: [bobos-admin](https://github.com/Bob-Sandbox/bob-os/blob/main/docs/operate/admin.md).
- Learn what the sandbox isolates: [Security](https://github.com/Bob-Sandbox/bob-os/blob/main/docs/security.md).
