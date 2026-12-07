# flatcar-docker-swarm

Automated provisioning of a High-Availability (HA) **Docker Swarm** cluster on **Flatcar Container Linux** using **Butane**, **Ignition**, and **KVM/libvirt**.

## Overview

This project provides shell scripts and Butane configuration templates to generate per-node Ignition configs and deploy a multi-node Docker Swarm cluster on local KVM virtual machines:

- **3 Manager nodes** (`gpmswarmmanager1`–`gpmswarmmanager3`) for Raft consensus and High Availability
- **2 Worker nodes** (`gpmswarmworker1`–`gpmswarmworker2`) for running application workloads
- **Zero-touch Swarm bootstrap** via systemd units:
  - The primary manager initializes Docker Swarm on first boot and exports join tokens.
  - Secondary managers and workers automatically retrieve their respective join tokens over SSH and join the cluster.
- **Declarative OS configuration** using Butane/Ignition (static networking with `systemd-networkd`, hostnames, user accounts, SSH keys, and automatic OS updates via `systemd-sysupdate.timer`).

## Project Structure

```text
.
├── butane-config/
│   ├── butane-common.yaml              # Common OS config (users, hostname, static eth0 network, sysupdate)
│   ├── butane-swarm-init.yaml          # Systemd unit to initialize Swarm on the first manager
│   ├── butane-swarm-join-manager.yaml  # Systemd unit for secondary managers to join the Swarm
│   └── butane-swarm-join-worker.yaml   # Systemd unit for workers to join the Swarm
├── scripts/
│   ├── ssh-generator.sh                # Generates Butane config to inject ~/.ssh/id_rsa(.pub) for root
│   └── hosts-generator.sh              # Generates Butane /etc/hosts snippet from hostlist.sh
├── hostlist.sh                         # Cluster subnet, gateway, floating IP, and node inventory
├── generate-ignition.sh                # Compiles and merges Butane configs into ignition/<vm>.ign
├── reset-ignition.sh                   # Cleans up generated Ignition and Butane artifacts
├── start-vm.sh                         # Provisions QCOW2 disks & VMs via virt-install, or starts VMs
└── stop-vm.sh                          # Powers off VMs, strips fwcfg Ignition entry, or destroys VMs
```

## Prerequisites

- **Linux host with KVM/QEMU and libvirt** installed (`qemu-img`, `virt-install`, `virsh`, `virt-xml`) and a configured libvirt bridge network (default: `virbr4`).
- **Butane** binary available in `$PATH` or in the project root directory. Download it from [coreos/butane releases](https://github.com/coreos/butane/releases):

  ```bash
  wget -c https://github.com/coreos/butane/releases/download/v0.25.1/butane-x86_64-unknown-linux-gnu -O butane
  chmod +x butane
  ```

- **SSH RSA key pair** at `~/.ssh/id_rsa` and `~/.ssh/id_rsa.pub` (used by `scripts/ssh-generator.sh` to configure passwordless SSH between nodes and from the host). If you do not have one yet:

  ```bash
  ssh-keygen -t rsa -b 4096
  ```

- **Allocatable static IP addresses** on your KVM bridge subnet for each VM.
- **Internet connection** to download the Flatcar Container Linux QEMU UEFI image.

## Default Cluster Topology & VM Specs

Default settings are defined in [`hostlist.sh`](./hostlist.sh) and [`start-vm.sh`](./start-vm.sh):

- **Subnet:** `192.168.104.0/24`
- **Gateway / DNS:** `192.168.104.1`
- **Floating IP (defined in `hostlist.sh`):** `192.168.104.99`
- **Bridge Interface:** `virbr4`
- **VM Spec per Node:** 2 vCPU, 4096 MB RAM, 20 GB QCOW2 disk (thin-provisioned from the Flatcar template image)

| Hostname | IP Address | Role | Bootstrap Unit |
| :--- | :--- | :--- | :--- |
| `gpmswarmmanager1` | `192.168.104.101` | Primary Manager | `docker-swarm-init.service` |
| `gpmswarmmanager2` | `192.168.104.102` | Manager | `docker-swarm-join-manager.service` |
| `gpmswarmmanager3` | `192.168.104.103` | Manager | `docker-swarm-join-manager.service` |
| `gpmswarmworker1` | `192.168.104.104` | Worker | `docker-swarm-join.service` |
| `gpmswarmworker2` | `192.168.104.105` | Worker | `docker-swarm-join.service` |

> **Note on node role detection:** `generate-ignition.sh` assigns roles based on hostname and IP:
> - The node with IP `<subnet-prefix>.101` initializes the Swarm (`butane-swarm-init.yaml`).
> - Other hostnames containing `manager` join as Swarm managers (`butane-swarm-join-manager.yaml`).
> - All other hostnames join as Swarm workers (`butane-swarm-join-worker.yaml`).

## How It Works

1. **Ignition Generation (`generate-ignition.sh`):** Merges `butane-config/butane-common.yaml`, the generated SSH config (`butane-autogen/butane-ssh.yaml`), and the role-specific Swarm Butane template into an Ignition file at `ignition/<vm>.ign`.
2. **VM Provisioning (`start-vm.sh --provision`):** Creates a 20 GB copy-on-write QCOW2 overlay disk for each VM backed by `images/flatcar_production_qemu_uefi_image.img` and boots it with `virt-install`, passing the Ignition file via QEMU `fw_cfg` (`opt/com.coreos/config`). A 10-second delay is inserted between VM launches so the primary manager boots first.
3. **Swarm Bootstrap:**
   - `gpmswarmmanager1` runs `docker-swarm-init.service`, initializes the Swarm, and writes the manager and worker join tokens to `/run/swarm-tokens/`.
   - Secondary managers and workers run their join services, fetch the appropriate token from `gpmswarmmanager1` via SSH, and join on port `2377` (automatically retrying every 10 seconds until the primary manager is ready).

## Configuration

Before provisioning, customize the environment as needed:

- **Network & Nodes ([`hostlist.sh`](./hostlist.sh)):** Update `IP_SUBNET`, `IP_GATEWAY`, `IP_FLOATING`, and the `hostlist` node entries.
- **VM Resources & Bridge ([`start-vm.sh`](./start-vm.sh)):** Adjust `VCPU`, `MEMORY_MB`, `NETWORK_IFACE`, or disk size (`20G`).
- **User Passwords ([`butane-config/butane-common.yaml`](./butane-config/butane-common.yaml)):** Replace the default `password_hash` values for the `root` and `swarm` users. Generate a new SHA-512 hash with:

  ```bash
  openssl passwd -6 -salt "yoursalt"
  ```

## Usage

### 1. Download the Flatcar Linux Image

Download the latest stable Flatcar QEMU UEFI image into the `images/` directory:

```bash
mkdir -p images
wget -c https://stable.release.flatcar-linux.net/amd64-usr/current/flatcar_production_qemu_uefi_image.img -O images/flatcar_production_qemu_uefi_image.img
```

### 2. Generate Ignition Configurations

Run the generator with `--init` on the first run to generate the SSH and hosts Butane configs (`butane-autogen/`) and compile all `ignition/<vm>.ign` files:

```bash
bash generate-ignition.sh --init
```

To re-generate Ignition files later after editing `butane-config/` without recreating `butane-autogen/`:

```bash
bash generate-ignition.sh
```

### 3. Provision the Cluster

Create the VM disks and start all nodes with their Ignition configurations:

```bash
bash start-vm.sh --provision
```

> **Note:** `start-vm.sh` truncates `$HOME/.ssh/known_hosts` at the end of each run to avoid SSH host key mismatch errors when VMs are re-provisioned. Back up `~/.ssh/known_hosts` beforehand if you store other host keys there.

### 4. Verify the Cluster

Once the VMs finish booting and joining the Swarm, SSH into the primary manager and verify all nodes are active:

```bash
ssh root@192.168.104.101 "docker node ls"
```

Example output:
```bash
gpmswarmmanager1 ~ # docker node ls
ID                            HOSTNAME           STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
eu9w3ia7lgzbsnbm4582rknk5 *   gpmswarmmanager1   Ready     Active         Leader           28.4.0
xy4q55ds9vlojoabdba3np6re     gpmswarmmanager2   Ready     Active         Reachable        28.4.0
a76cq964d3bvodfmiwdwktdka     gpmswarmmanager3   Ready     Active         Reachable        28.4.0
829g3jpo8p05o3rcjz8c6iiso     gpmswarmworker1    Ready     Active                          28.4.0
toebjbd3otynn0z5s631gs21r     gpmswarmworker2    Ready     Active                          28.4.0
```

You can also inspect bootstrap service logs on any node with:

```bash
journalctl -u docker-swarm-init.service          # On primary manager
journalctl -u docker-swarm-join-manager.service  # On secondary managers
journalctl -u docker-swarm-join.service          # On workers
```

## Managing VMs & Cleanup

- **Stop VMs** (powers off VMs and removes the Ignition `fwcfg` sysinfo entry so Ignition does not re-run on subsequent starts):

  ```bash
  bash stop-vm.sh
  ```

- **Start existing VMs:**

  ```bash
  bash start-vm.sh
  ```

- **Reset generated Ignition files:**

  ```bash
  bash reset-ignition.sh            # Removes ignition/<vm>.ign files only
  bash reset-ignition.sh --destroy  # Also deletes butane-autogen/, butane-generated/, and ignition/
  ```

- **Destroy all VMs and their disk storage:**

  ```bash
  bash stop-vm.sh --destroy
  ```

## License

This project is licensed under the GNU General Public License v3.0 — see the [LICENSE](./LICENSE) file for details.
