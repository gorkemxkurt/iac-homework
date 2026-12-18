# IaC Homework: a VM with Terraform + nginx with Ansible

Assignment (25 points):

1. A **Terraform** manifest that creates a VM (libvirt): [`local-vm/main.tf`](local-vm/main.tf), [`remote-vm/main.tf`](remote-vm/main.tf)
2. An **Ansible** playbook that installs **nginx** in the VM and serves an HTML page: [`ansible-playbooks/nginx.yaml`](ansible-playbooks/nginx.yaml)

The structure follows the instructor's demo repo ([yulyaaamih/iac-demo](https://github.com/yulyaaamih/iac-demo)): the same provider (`dmacvicar/libvirt 0.8.3`), the same resources (`libvirt_volume` → `libvirt_cloudinit_disk` → `libvirt_domain`) and the same nginx playbook (site on port 8080, `templates/index.html` + `templates/site.conf`).

```
.
├── local-vm/              # local libvirt + QEMU/HVF on a Mac (Apple Silicon)  ← run and verified
│   ├── main.tf
│   └── domain.xsl         # XSLT that adapts the domain XML to macOS
├── remote-vm/             # instructor's server (SSH tunnel + qemu+tcp), same as remote-vm in the demo
│   └── main.tf
└── ansible-playbooks/
    ├── ansible.cfg
    ├── nginx.yaml
    └── templates/{index.html,site.conf}
```

The Ansible inventory (`inventory-local.ini` / `inventory-remote.ini`) is not written by hand: `terraform apply` generates it with the VM's address.

## Environment

| | |
|---|---|
| Machine | macOS 27, Apple Silicon (arm64) |
| Terraform | v1.17.3, provider `dmacvicar/libvirt` v0.8.3, `hashicorp/local` v2.9.1 |
| libvirt / QEMU | 12.10.0 / 11.2.0 (Homebrew), acceleration: HVF |
| Ansible | ansible-core 2.22.1 |
| VM | Ubuntu 24.04 (noble) arm64 cloud image, 2 vCPU, 2 GB RAM, 10 GB disk |

## libvirt on macOS: what is different?

The demo's `vm/main.tf` is written for Linux + KVM. libvirt/QEMU works on a Mac, but there are a few differences; all of them are handled in `local-vm/`:

| Problem | Solution |
|---|---|
| No KVM on a Mac | `type = "hvf"` (macOS Hypervisor.framework), `arch = "aarch64"`, `machine = "virt"`, UEFI firmware |
| The amd64 image is very slow on Apple Silicon (emulation) | `noble-server-cloudimg-arm64.img` |
| libvirt runs in user (session) mode, but the provider tries `/var/run/libvirt/libvirt-sock` by default | `uri = "qemu:///session?socket=~/.cache/libvirt/libvirt-sock"` |
| Session mode has no `default` storage pool | Terraform creates its own pool (`local-vm/pool/`) with `libvirt_pool` |
| macOS has no libvirt NAT network (`virbr0`, `default` network), so `wait_for_lease` does not work | QEMU user-mode networking + port forwarding: Mac `127.0.0.1:2222` → VM `22`, `127.0.0.1:8188` → VM `8080` (`domain.xsl`) |
| HVF only supports GICv3 (`HVF does not support GICv2 emulation`) | `domain.xsl` → `<gic version="3"/>` |
| The aarch64 `virt` machine has no IDE, so the cloud-init CD cannot be attached | `domain.xsl` → moves the CD to virtio-scsi |

> Note: ports 8080 and 8088 on the Mac are used by other jobs (k3d, another VM), so the host side uses 8188. Inside the VM, nginx listens on 8080 as in the demo.

## A) Running locally (Mac, Apple Silicon)

### 1. Install

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform ansible libvirt qemu cdrtools
brew services start libvirt
```

`cdrtools` (mkisofs) is needed by the provider to build the cloud-init ISO (as in the demo README).

### 2. SSH key

A project-only key for connecting to the VM (not committed, it is in `.gitignore`):

```bash
mkdir -p .ssh && ssh-keygen -t ed25519 -N "" -f .ssh/id_ed25519
```

### 3. (Optional) Download the Ubuntu image in advance

By default the `base_image` variable downloads the image from the internet. To avoid downloading it on every `apply`, download it once and pass the local path:

```bash
mkdir -p images
curl -L -o images/noble-server-cloudimg-arm64.img \
  https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-arm64.img
```

### 4. `terraform apply` → VM

```bash
cd local-vm
terraform init
terraform apply -var base_image=$PWD/../images/noble-server-cloudimg-arm64.img
```

Real output (shortened):

```
local_file.inventory: Creating...
libvirt_pool.iac: Creating...
local_file.inventory: Creation complete after 0s [id=d5e550fa7097918ec9620c4dfd2d2cedefa66137]
libvirt_pool.iac: Creation complete after 0s [id=6a5d5bda-df07-49bf-8a14-380ad60f0a18]
libvirt_cloudinit_disk.init: Creating...
libvirt_volume.base: Creating...
libvirt_volume.base: Creation complete after 1s [id=/Users/gorkem/iac-homework/local-vm/pool/ubuntu-noble-arm64-base.qcow2]
libvirt_cloudinit_disk.init: Creation complete after 1s [id=/Users/gorkem/iac-homework/local-vm/pool/vm1-init.iso;f5f5ed7a-d40a-48eb-bef3-8b55c3085504]
libvirt_volume.disk: Creating...
libvirt_volume.disk: Creation complete after 0s [id=/Users/gorkem/iac-homework/local-vm/pool/vm1.qcow2]
libvirt_domain.vm1: Creating...
libvirt_domain.vm1: Creation complete after 0s [id=82637bee-2378-497c-b7a1-531829f38cb8]

Apply complete! Resources: 6 added, 0 changed, 0 destroyed.

Outputs:

ssh = "ssh -i ../.ssh/id_ed25519 -p 2222 ubuntu@127.0.0.1"
url = "http://localhost:8188"
```

```
$ virsh -c qemu:///session list --all
 Id   Name   State
----------------------
 6    vm1    running

$ virsh -c qemu:///session dumpxml vm1 | grep -E "domain type|gic|hostfwd"
<domain type='hvf' id='6' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
    <gic version='3'/>
    <qemu:arg value='user,id=net0,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:8188-:8080'/>
```

The VM is ready for SSH in about 15 seconds (`ssh -i .ssh/id_ed25519 -p 2222 ubuntu@127.0.0.1`).

### 5. `ansible-playbook` → nginx

```bash
cd ../ansible-playbooks
ansible-playbook nginx.yaml        # ansible.cfg → inventory-local.ini
```

Real output:

```
TASK [Gathering Facts] *********************************************************
ok: [vm1]
TASK [Wait for cloud-init to finish] *******************************************
ok: [vm1]
TASK [Install nginx] ***********************************************************
changed: [vm1]
TASK [Ensure nginx is running and enabled] *************************************
ok: [vm1]
TASK [Create site directory] ***************************************************
changed: [vm1]
TASK [Deploy index page] *******************************************************
changed: [vm1]
TASK [Deploy nginx site config] ************************************************
changed: [vm1]
TASK [Enable site] *************************************************************
changed: [vm1]
TASK [Apply pending handlers] **************************************************
RUNNING HANDLER [Validate nginx config] ****************************************
ok: [vm1]
RUNNING HANDLER [Reload nginx service] *****************************************
changed: [vm1]
TASK [Check that site responds] ************************************************
ok: [vm1]
TASK [Show site URL] ***********************************************************
ok: [vm1] => {
    "msg": "Inside VM: http://10.0.2.15:8080 | From Mac: http://localhost:8188"
}

PLAY RECAP *********************************************************************
vm1                        : ok=12   changed=6    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

A second run changes nothing (idempotent):

```
PLAY RECAP *********************************************************************
vm1                        : ok=10   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

### 6. `curl` → HTML page

```
$ curl -i http://localhost:8188
HTTP/1.1 200 OK
Server: nginx/1.24.0 (Ubuntu)
Date: Fri, 18 Dec 2026 11:57:45 GMT
Content-Type: text/html
Content-Length: 391
Last-Modified: Fri, 18 Dec 2026 11:57:38 GMT
Connection: keep-alive
ETag: "6b251fb2-187"
Accept-Ranges: bytes

<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>IaC homework: Terraform + Ansible + nginx</title>
</head>
<body>
  <h1>IaC homework: Terraform + Ansible + nginx</h1>
  <p>This page was deployed by Ansible to a VM created with Terraform.</p>
  <ul>
    <li>Host: vm1</li>
    <li>OS: Ubuntu 24.04 (aarch64)</li>
    <li>nginx port: 8080</li>
  </ul>
</body>
</html>
```

### 7. Cleanup

```bash
cd local-vm
terraform destroy -var base_image=$PWD/../images/noble-server-cloudimg-arm64.img
```

```
local_file.inventory: Destroying... [id=d5e550fa7097918ec9620c4dfd2d2cedefa66137]
libvirt_domain.vm1: Destroying... [id=82637bee-2378-497c-b7a1-531829f38cb8]
libvirt_cloudinit_disk.init: Destroying... [id=/Users/gorkem/iac-homework/local-vm/pool/vm1-init.iso;f5f5ed7a-d40a-48eb-bef3-8b55c3085504]
libvirt_volume.disk: Destroying... [id=/Users/gorkem/iac-homework/local-vm/pool/vm1.qcow2]
libvirt_volume.base: Destroying... [id=/Users/gorkem/iac-homework/local-vm/pool/ubuntu-noble-arm64-base.qcow2]
libvirt_pool.iac: Destroying... [id=6a5d5bda-df07-49bf-8a14-380ad60f0a18]
Destroy complete! Resources: 6 destroyed.
```

Optionally, stop the libvirt service and delete the downloaded image:

```bash
brew services stop libvirt
rm -rf images/
```

## B) Running on the instructor's server

[`remote-vm/main.tf`](remote-vm/main.tf) is the same as `remote-vm` in the demo: it connects to libvirt through an SSH tunnel with `qemu+tcp://localhost:16509/system`, uses the `ubuntu-noble.qcow2` image already on the server as its base, and uses the `default` NAT network. Differences:

- The server is shared, so the VM, disk and ISO names come from the `vm_name` variable (default `gorkem-vm1`); they do not clash with other students' `vm1`.
- The Ansible inventory (`inventory-remote.ini`) is generated automatically with the VM's DHCP IP and the jump hosts.

### 1. Send your SSH key to the instructor

```bash
ssh-keygen -t ed25519            # if ~/.ssh/id_ed25519 does not exist
cat ~/.ssh/id_ed25519.pub        # send this line to the instructor in a private message
```

Only the `.pub` (public) file is sent; the private key is never shared.

### 2. Open a tunnel to libvirt (keep it open in a separate terminal)

```bash
ssh -N -L 16509:/var/run/libvirt/libvirt-sock -J jump@168.113.195.7 student@10.10.0.17
```

### 3. Create the VM

```bash
cd remote-vm
terraform init
terraform apply                  # optional: -var vm_name=<yourname>-vm1
terraform output                 # ip and the nginx_tunnel command
```

### 4. Install nginx

```bash
cd ../ansible-playbooks
ansible-playbook -i inventory-remote.ini nginx.yaml
```

### 5. Check the page

```bash
# run the terraform output nginx_tunnel command in a separate terminal, e.g.:
ssh -N -L 8188:<VM_IP>:8080 -J jump@168.113.195.7 student@10.10.0.17
curl http://localhost:8188
```

### 6. Cleanup

```bash
cd remote-vm && terraform destroy
```

> This version cannot be run without access to the instructor's server (the public key must be added first), so it was only checked with `terraform validate` (`Success! The configuration is valid.`). The resource definitions are the same as the working `remote-vm` in the demo.

## Security

`.gitignore` keeps these out of git: `*.tfstate*`, `.terraform/`, `*.tfvars`, `.ssh/` and `id_*` keys, downloaded images (`images/`), VM disks (`local-vm/pool/`) and generated inventory files. There are no passwords in the repo: the VM is accessed only with an SSH key (cloud-init `ssh_authorized_keys`).
