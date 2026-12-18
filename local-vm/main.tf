# Yerel (macOS / Apple Silicon) sürüm: libvirt + QEMU, HVF hızlandırma, aarch64 Ubuntu 24.04.
# Hocanın demo'sundaki vm/main.tf ile aynı yapı; macOS farkları yorumlarda açıklandı.

terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.8.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

variable "base_image" {
  description = "Ubuntu cloud imajı (yerel yol veya URL). Apple Silicon için arm64 olmalı."
  type        = string
  default     = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-arm64.img"
}

variable "ssh_public_key_path" {
  description = "VM'e eklenecek SSH public key"
  type        = string
  default     = "../.ssh/id_ed25519.pub"
}

variable "ssh_host_port" {
  description = "Mac'te VM'in 22 portuna yönlenen port"
  type        = number
  default     = 2222
}

variable "http_host_port" {
  description = "Mac'te VM'deki nginx'e (8080) yönlenen port"
  type        = number
  default     = 8088
}

variable "brew_prefix" {
  type    = string
  default = "/opt/homebrew"
}

# macOS'ta libvirt sistem değil kullanıcı (session) modunda çalışır (Homebrew servisi).
# Provider'ın Go istemcisi varsayılan olarak /var/run/libvirt/libvirt-sock'a bağlanmaya
# çalıştığı için session soketini açıkça veriyoruz.
provider "libvirt" {
  uri = "qemu:///session?socket=${pathexpand("~/.cache/libvirt/libvirt-sock")}"
}

# Session modunda hazır "default" havuz yok, kendimiz oluşturuyoruz.
resource "libvirt_pool" "iac" {
  name = "iac-homework"
  type = "dir"
  target {
    path = "${abspath(path.module)}/pool"
  }
}

# base image
resource "libvirt_volume" "base" {
  name   = "ubuntu-noble-arm64-base.qcow2"
  pool   = libvirt_pool.iac.name
  source = var.base_image
  format = "qcow2"
}

# VM disk based on the base image
resource "libvirt_volume" "disk" {
  name           = "vm1.qcow2"
  pool           = libvirt_pool.iac.name
  base_volume_id = libvirt_volume.base.id
  size           = 10 * 1024 * 1024 * 1024 # 10 GB
}

resource "libvirt_cloudinit_disk" "init" {
  name      = "vm1-init.iso"
  pool      = libvirt_pool.iac.name
  user_data = <<-EOF
    #cloud-config
    hostname: vm1
    users:
      - name: ubuntu
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${jsonencode(trimspace(file(var.ssh_public_key_path)))}
  EOF
}

resource "libvirt_domain" "vm1" {
  name     = "vm1"
  type     = "hvf" # macOS Hypervisor.framework (Linux'taki kvm'in karşılığı)
  arch     = "aarch64"
  machine  = "virt"
  emulator = "${var.brew_prefix}/bin/qemu-system-aarch64"
  firmware = "${var.brew_prefix}/share/qemu/edk2-aarch64-code.fd"
  memory   = 2048
  vcpu     = 2

  cpu {
    mode = "host-passthrough"
  }

  cloudinit = libvirt_cloudinit_disk.init.id

  disk {
    volume_id = libvirt_volume.disk.id
  }

  # macOS'ta libvirt'in NAT ağı (virbr0 / "default" network) yok, bu yüzden
  # network_interface yerine QEMU user-mode ağı + port yönlendirme kullanıyoruz
  # (bkz. domain.xsl). VM'e 127.0.0.1:<port> üzerinden erişilir.
  xml {
    xslt = templatefile("${path.module}/domain.xsl", {
      ssh_port  = var.ssh_host_port
      http_port = var.http_host_port
    })
  }

  console {
    type        = "pty"
    target_port = "0"
  }
}

# Ansible envanterini otomatik üret
resource "local_file" "inventory" {
  filename        = "${path.module}/../ansible-playbooks/inventory-local.ini"
  file_permission = "0644"
  content         = <<-EOF
    [webservers]
    vm1 ansible_host=127.0.0.1 ansible_port=${var.ssh_host_port} ansible_user=ubuntu ansible_ssh_private_key_file=${abspath("${path.module}/../.ssh/id_ed25519")} ansible_ssh_common_args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null'

    [webservers:vars]
    public_url=http://localhost:${var.http_host_port}
  EOF
}

output "ssh" {
  value = "ssh -i ../.ssh/id_ed25519 -p ${var.ssh_host_port} ubuntu@127.0.0.1"
}

output "url" {
  value = "http://localhost:${var.http_host_port}"
}
