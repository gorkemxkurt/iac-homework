# IaC Ödevi: Terraform ile VM + Ansible ile nginx

Ödev (25 puan):

1. Bir VM oluşturan **Terraform** manifest'i (libvirt): [`local-vm/main.tf`](local-vm/main.tf), [`remote-vm/main.tf`](remote-vm/main.tf)
2. VM'e **nginx** kurup bir HTML sayfası yayınlayan **Ansible** playbook'u: [`ansible-playbooks/nginx.yaml`](ansible-playbooks/nginx.yaml)

Yapı hocanın demo repo'sunu ([yulyaaamih/iac-demo](https://github.com/yulyaaamih/iac-demo)) izliyor: aynı provider (`dmacvicar/libvirt 0.8.3`), aynı kaynaklar (`libvirt_volume` → `libvirt_cloudinit_disk` → `libvirt_domain`) ve aynı nginx playbook'u (site 8080 portunda, `templates/index.html` + `templates/site.conf`).

```
.
├── local-vm/              # Mac'te (Apple Silicon) yerel libvirt + QEMU/HVF  ← çalıştırıldı ve doğrulandı
│   ├── main.tf
│   └── domain.xsl         # domain XML'ini macOS'a uyarlayan XSLT
├── remote-vm/             # Hocanın sunucusu (SSH tüneli + qemu+tcp), demo'daki remote-vm ile aynı
│   └── main.tf
└── ansible-playbooks/
    ├── ansible.cfg
    ├── nginx.yaml
    └── templates/{index.html,site.conf}
```

Ansible envanteri (`inventory-local.ini` / `inventory-remote.ini`) elle yazılmıyor: `terraform apply` VM'in adresiyle birlikte kendisi üretiyor.

## Ortam

| | |
|---|---|
| Makine | macOS 27, Apple Silicon (arm64) |
| Terraform | v1.17.3, provider `dmacvicar/libvirt` v0.8.3, `hashicorp/local` v2.9.1 |
| libvirt / QEMU | 12.10.0 / 11.2.0 (Homebrew), hızlandırma: HVF |
| Ansible | ansible-core 2.22.1 |
| VM | Ubuntu 24.04 (noble) arm64 cloud image, 2 vCPU, 2 GB RAM, 10 GB disk |

## macOS'ta libvirt: neler farklı?

Demo'daki `vm/main.tf` Linux + KVM için yazılmış. Mac'te libvirt/QEMU çalışıyor ama birkaç fark var; hepsi `local-vm/` içinde çözüldü:

| Sorun | Çözüm |
|---|---|
| Mac'te KVM yok | `type = "hvf"` (macOS Hypervisor.framework), `arch = "aarch64"`, `machine = "virt"`, UEFI firmware |
| amd64 imajı Apple Silicon'da çok yavaş (emülasyon) | `noble-server-cloudimg-arm64.img` |
| libvirt kullanıcı (session) modunda çalışıyor, provider varsayılan olarak `/var/run/libvirt/libvirt-sock`'a bağlanmaya çalışıyor | `uri = "qemu:///session?socket=~/.cache/libvirt/libvirt-sock"` |
| Session modunda `default` storage pool yok | Terraform `libvirt_pool` ile kendi pool'unu (`local-vm/pool/`) oluşturuyor |
| macOS'ta libvirt'in NAT ağı (`virbr0`, `default` network) yok, `wait_for_lease` çalışmaz | QEMU user-mode ağı + port yönlendirme: Mac `127.0.0.1:2222` → VM `22`, `127.0.0.1:8088` → VM `8080` (`domain.xsl`) |
| HVF yalnızca GICv3 destekliyor (`HVF does not support GICv2 emulation`) | `domain.xsl` → `<gic version="3"/>` |
| aarch64 `virt` makinesinde IDE yok, cloud-init CD'si takılamıyor | `domain.xsl` → CD'yi virtio-scsi'ye taşıyor |

> Not: 8080 Mac'te başka bir iş (k3d) tarafından kullanıldığı için host tarafında 8088 kullanıldı. VM içinde nginx demo'daki gibi 8080'de.

## A) Yerel çalıştırma (Mac, Apple Silicon)

### 1. Kurulum

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform ansible libvirt qemu cdrtools
brew services start libvirt
```

`cdrtools` (mkisofs) provider'ın cloud-init ISO'sunu üretmesi için gerekli (demo README'sindeki gibi).

### 2. SSH anahtarı

VM'e bağlanmak için projeye özel bir anahtar (git'e girmez, `.gitignore`'da):

```bash
mkdir -p .ssh && ssh-keygen -t ed25519 -N "" -f .ssh/id_ed25519
```

### 3. (İsteğe bağlı) Ubuntu imajını önceden indir

`base_image` değişkeni varsayılan olarak imajı internetten indirir. Her `apply`'da tekrar indirmemek için bir kez indirip yerel yolu verebilirsiniz:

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

Gerçek çıktı (kısaltılmış):

```
libvirt_pool.iac: Creating...
local_file.inventory: Creating...
local_file.inventory: Creation complete after 0s [id=1e16029c35b9196cfaa9a814475a16f77dc44de0]
libvirt_pool.iac: Creation complete after 0s [id=d008e2fc-7d22-4676-8f6e-2d539a895e36]
libvirt_cloudinit_disk.init: Creating...
libvirt_volume.base: Creating...
libvirt_volume.base: Creation complete after 1s [id=/Users/gorkem/iac-homework/local-vm/pool/ubuntu-noble-arm64-base.qcow2]
libvirt_cloudinit_disk.init: Creation complete after 1s [id=/Users/gorkem/iac-homework/local-vm/pool/vm1-init.iso;a22c069c-417e-4060-93a5-94f39d560019]
libvirt_volume.disk: Creating...
libvirt_volume.disk: Creation complete after 0s [id=/Users/gorkem/iac-homework/local-vm/pool/vm1.qcow2]
libvirt_domain.vm1: Creating...
libvirt_domain.vm1: Creation complete after 1s [id=c54e1559-9ea0-4ea2-acea-ce2c508ba4f5]

Apply complete! Resources: 6 added, 0 changed, 0 destroyed.

Outputs:

ssh = "ssh -i ../.ssh/id_ed25519 -p 2222 ubuntu@127.0.0.1"
url = "http://localhost:8088"
```

```
$ virsh -c qemu:///session list --all
 Id   Name   State
----------------------
 4    vm1    running

$ virsh -c qemu:///session dumpxml vm1 | grep -E "domain type|gic|hostfwd"
<domain type='hvf' id='4' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
    <gic version='3'/>
    <qemu:arg value='user,id=net0,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:8088-:8080'/>
```

VM ~10 saniyede SSH'ye hazır oluyor (`ssh -i .ssh/id_ed25519 -p 2222 ubuntu@127.0.0.1`).

### 5. `ansible-playbook` → nginx

```bash
cd ../ansible-playbooks
ansible-playbook nginx.yaml        # ansible.cfg → inventory-local.ini
```

Gerçek çıktı:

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
RUNNING HANDLER [Validate nginx config] ****************************************
ok: [vm1]
RUNNING HANDLER [Reload nginx service] *****************************************
changed: [vm1]
TASK [Check that site responds] ************************************************
ok: [vm1]
TASK [Show site URL] ***********************************************************
ok: [vm1] => {
    "msg": "VM içi: http://10.0.2.15:8080 | Mac'ten: http://localhost:8088"
}

PLAY RECAP *********************************************************************
vm1                        : ok=12   changed=6    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

İkinci çalıştırma hiçbir şeyi değiştirmiyor (idempotent):

```
PLAY RECAP *********************************************************************
vm1                        : ok=10   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

### 6. `curl` → HTML sayfası

```
$ curl -i http://localhost:8088
HTTP/1.1 200 OK
Server: nginx/1.24.0 (Ubuntu)
Date: Fri, 18 Dec 2026 11:21:02 GMT
Content-Type: text/html
Content-Length: 384

<!DOCTYPE html>
<html lang="tr">
<head>
  <meta charset="utf-8">
  <title>IaC ödevi: Terraform + Ansible + nginx</title>
</head>
<body>
  <h1>IaC ödevi: Terraform + Ansible + nginx</h1>
  <p>Bu sayfa Terraform ile oluşturulan VM'e Ansible ile kuruldu.</p>
  <ul>
    <li>Host: vm1</li>
    <li>OS: Ubuntu 24.04 (aarch64)</li>
    <li>nginx portu: 8080</li>
  </ul>
</body>
</html>
```

### 7. Temizlik

```bash
cd local-vm
terraform destroy -var base_image=$PWD/../images/noble-server-cloudimg-arm64.img
```

```
libvirt_domain.vm1: Destroying... [id=c54e1559-9ea0-4ea2-acea-ce2c508ba4f5]
...
Destroy complete! Resources: 6 destroyed.
```

İsterseniz libvirt servisini de durdurun ve indirilen imajı silin:

```bash
brew services stop libvirt
rm -rf images/
```

## B) Hocanın sunucusunda çalıştırma

[`remote-vm/main.tf`](remote-vm/main.tf) demo'daki `remote-vm` ile aynı: libvirt'e SSH tüneli üzerinden `qemu+tcp://localhost:16509/system` ile bağlanıyor, sunucuda hazır duran `ubuntu-noble.qcow2` imajını taban alıyor ve `default` NAT ağını kullanıyor. Farklar:

- Sunucu ortak olduğu için VM, disk ve ISO adları `vm_name` değişkeninden geliyor (varsayılan `gorkem-vm1`); başka öğrencilerin `vm1`'i ile çakışmaz.
- Ansible envanteri (`inventory-remote.ini`) VM'in DHCP IP'si ve jump host'larla otomatik üretiliyor.

### 1. SSH anahtarını hocaya gönder

```bash
ssh-keygen -t ed25519            # ~/.ssh/id_ed25519 yoksa
cat ~/.ssh/id_ed25519.pub        # bu satırı hocaya özel mesajla gönder
```

Yalnızca `.pub` (public) dosyası gönderilir; private key asla paylaşılmaz.

### 2. libvirt'e tünel aç (ayrı terminalde açık kalsın)

```bash
ssh -N -L 16509:/var/run/libvirt/libvirt-sock -J jump@168.113.195.7 student@10.10.0.17
```

### 3. VM'i oluştur

```bash
cd remote-vm
terraform init
terraform apply                  # istersen: -var vm_name=<adin>-vm1
terraform output                 # ip ve nginx_tunnel komutu
```

### 4. nginx'i kur

```bash
cd ../ansible-playbooks
ansible-playbook -i inventory-remote.ini nginx.yaml
```

### 5. Sayfayı kontrol et

```bash
# terraform output nginx_tunnel komutunu ayrı terminalde çalıştır, ör.:
ssh -N -L 8088:<VM_IP>:8080 -J jump@168.113.195.7 student@10.10.0.17
curl http://localhost:8088
```

### 6. Temizlik

```bash
cd remote-vm && terraform destroy
```

> Hocanın sunucusuna erişim (public key'in eklenmesi) olmadan bu sürüm çalıştırılamadığı için yalnızca `terraform validate` ile doğrulandı (`Success! The configuration is valid.`); kaynak tanımları demo'daki çalışan `remote-vm` ile birebir aynı.

## Güvenlik

`.gitignore` şunları dışarıda tutar: `*.tfstate*`, `.terraform/`, `*.tfvars`, `.ssh/` ve `id_*` anahtarları, indirilen imajlar (`images/`), VM diskleri (`local-vm/pool/`) ve üretilen envanter dosyaları. Repoda şifre yok: VM'e yalnızca SSH anahtarı ile girilir (cloud-init `ssh_authorized_keys`).
