# Bob OS on Oracle Cloud

This repository deploys [Bob OS](https://github.com/Bob-Sandbox/bob-os) on one free Oracle Cloud VM, to test it in a setting like production. The VM is an Always Free Ampere A1 instance (2 Arm cores, 12 GB of memory) with Oracle Linux 9 and rootless Podman. Bob OS publishes its images for arm64, so they run on it as they are.

The scripts follow the [Bob OS deployment guide](https://github.com/Bob-Sandbox/bob-os/blob/main/docs/operate/deploy.md). The API stays on `127.0.0.1` of the VM, and you reach it from your Mac through an SSH tunnel, so no port other than SSH is open.

| File | Where it runs | What it does |
|---|---|---|
| `ship.sh` | Your Mac | Downloads a release bundle, checks its checksum, and copies it with the two VM scripts to the VM |
| `vm/host-setup.sh` | The VM, once | Installs Podman and podman-compose, starts the Podman socket, turns on linger |
| `vm/deploy.sh` | The VM | Creates the settings and secrets on the first run, starts Bob OS, installs a unit that starts it at boot, runs `bobos-admin doctor`. Run it again with a new version to upgrade |
| `vm/tls.sh` | The VM, optional | Serves Bob OS over HTTPS with Caddy and a Let's Encrypt certificate, so clients connect without a tunnel |

## What you need

- An Oracle Cloud account. Sign up at [oracle.com/cloud/free](https://www.oracle.com/cloud/free/). The **home region** is permanent and is the only region where Always Free VMs run, so pick one near you with several availability domains.
- On your Mac: `gh` signed in with access to `Bob-Sandbox/bob-os`, Node 22 or later, and an SSH key (`cat ~/.ssh/id_ed25519.pub`).
- A classic GitHub token with the `read:packages` scope, for the private images.

## 1. Create the VM

In the Oracle console, go to **Compute > Instances > Create instance** and set:

- **Image:** Oracle Linux 9.
- **Shape:** Ampere, `VM.Standard.A1.Flex`, 2 OCPUs and 12 GB of memory.
- **Networking:** keep **Assign a public IPv4 address** on.
- **SSH keys:** paste your public key.

Leave the boot volume at its default size. When the instance shows **Running**, copy its public IP address.

If creation fails with "out of host capacity", pick another availability domain or try again later.

## 2. Copy the release to the VM

On your Mac, from this repository:

```bash
./ship.sh <vm-ip>
```

It copies the latest release. To pick one, add the version: `./ship.sh <vm-ip> 0.5.0`.

## 3. Deploy on the VM

Log in with SSH. Use a real login, not `sudo su`, because the user's systemd needs it:

```bash
ssh opc@<vm-ip>
```

Prepare the host, once:

```bash
./host-setup.sh
```

Sign in to the registry with your GitHub user name. Paste the `read:packages` token as the password:

```bash
podman login ghcr.io -u <github-user>
```

Deploy:

```bash
./deploy.sh 0.5.0 <vm-ip>
```

The first run pulls the images, which takes a few minutes. It ends with `bobos-admin doctor`, where every line starts with `ok`.

The settings are in `~/bobos/.env`. Copy `BOBOS_VAULT_KEY` from it to a safe place off the VM: without it, the stored secrets cannot be read, also not from a backup.

## 4. Connect from your Mac

Open a tunnel and leave it running:

```bash
ssh -N -L 7700:127.0.0.1:7700 opc@<vm-ip>
```

In a second terminal, install the CLI of the same version and log in. Paste `BOBOS_API_TOKEN` from `~/bobos/.env` on the VM when it asks:

```bash
gh release download v0.5.0 --repo Bob-Sandbox/bob-os --pattern 'bobos-0.5.0.tgz'
npm install -g ./bobos-0.5.0.tgz
bobos login http://127.0.0.1:7700 --name oracle
```

Store your Bob API key, which your sessions use:

```bash
bobos secrets set BOB_API_KEY --mine
```

To test the deployment without Bob calls or credits, set `BOBOS_FAKE_BOB=1` in `~/bobos/.env` on the VM and run `deploy.sh` again.

## 5. Optional: reach it over HTTPS, without a tunnel

`vm/tls.sh` puts Caddy in front of Bob OS, with a Let's Encrypt certificate. Bob OS stays on `127.0.0.1:7700`, and Caddy serves it on port 443.

1. Give the VM a fixed public IP (an Elastic IP on AWS, a reserved public IP on Oracle), so the name below does not change when the VM restarts.
2. Open ports 80 and 443 to the internet in the cloud firewall (security group or security list). Let's Encrypt checks port 80 before it issues the certificate.
3. On the VM, run the script with a name that resolves to the VM. Without a domain, use the IP with dashes under `sslip.io`:

   ```bash
   ./tls.sh 18-116-207-92.sslip.io
   ```

4. On your Mac, log in with the HTTPS address:

   ```bash
   bobos login https://18-116-207-92.sslip.io --name cloud
   ```

`BOBOS_EGRESS_BLOCK` in `~/bobos/.env` must hold the VM's public IP, so that sandboxes cannot reach the proxy. `deploy.sh` sets it on the first run; if the IP changes, change it there and run `deploy.sh` again.

## Upgrade

Copy the new version and deploy it. `deploy.sh` backs up the database to `~/bobos/backup-<time>.dump` first, keeps `~/bobos/.env`, and switches `~/bobos/current` to the new version:

```bash
./ship.sh <vm-ip> <new-version>
```

```bash
./deploy.sh <new-version> <vm-ip>
```

Install the CLI of the new version on your Mac too: the server and the CLI should have the same version.

## Other clouds

The scripts also work on an AlmaLinux 9 or Rocky Linux 9 VM at any other provider. Set the SSH user for `ship.sh`, for example `ec2-user` on the AlmaLinux images on AWS:

```bash
BOBOS_VM_USER=ec2-user ./ship.sh <vm-ip>
```

On AWS, a new account on the Free plan can run `m7i-flex.large` (2 vCPUs, 8 GB) with its credits. Allow SSH in the security group, and run the rest as above.

## Things to know

- **Idle reclaim.** Oracle may reclaim an Always Free VM when its CPU, network and memory use all stay under 20% for 7 days. A test server that sits unused can disappear.
- **arm64 only.** An image that a Bob OS environment pulls must also have an arm64 build.
- **Not real RHEL.** Oracle Linux is a RHEL rebuild with SELinux on, which is close to the RHEL 9 that Bob OS targets, but it is not the same.
- **TLS.** To let others connect without a tunnel, put a reverse proxy with TLS in front, as in Part 2 of the deployment guide, and open port 443 in the Oracle security list and in `firewalld`.
