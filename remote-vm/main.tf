# Version for the instructor's server (same structure as remote-vm/main.tf in the demo).
# Open the SSH tunnel first (see README):
#   ssh -N -L 16509:/var/run/libvirt/libvirt-sock -J jump@168.113.195.7 student@10.10.0.17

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

variable "vm_name" {
  description = "The server is shared; use a unique name so it does not clash with other students"
  type        = string
  default     = "gorkem-vm1"
}

variable "ssh_public_key_path" {
  description = "The SSH public key you sent to the instructor"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_private_key_path" {
  type    = string
  default = "~/.ssh/id_ed25519"
}

variable "jump_hosts" {
  description = "Jump hosts used to reach the VM (ProxyJump)"
  type        = string
  default     = "jump@168.113.195.7,student@10.10.0.17"
}

provider "libvirt" {
  uri = "qemu+tcp://localhost:16509/system"
}

# Disk based on the base image already present on the instructor's server
resource "libvirt_volume" "disk" {
  name             = "${var.vm_name}.qcow2"
  pool             = "default"
  base_volume_name = "ubuntu-noble.qcow2"
  base_volume_pool = "default"
  size             = 10 * 1024 * 1024 * 1024
}

resource "libvirt_cloudinit_disk" "init" {
  name      = "${var.vm_name}-init.iso"
  pool      = "default"
  user_data = <<-EOF
    #cloud-config
    hostname: ${var.vm_name}
    users:
      - name: ubuntu
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${jsonencode(trimspace(file(pathexpand(var.ssh_public_key_path))))}
  EOF
}

resource "libvirt_domain" "vm1" {
  name      = var.vm_name
  memory    = 1024
  vcpu      = 1
  cloudinit = libvirt_cloudinit_disk.init.id

  disk {
    volume_id = libvirt_volume.disk.id
  }

  network_interface {
    network_name   = "default"
    wait_for_lease = true
  }

  console {
    type        = "pty"
    target_port = "0"
  }
}

locals {
  vm_ip = libvirt_domain.vm1.network_interface[0].addresses[0]
}

# Generate the Ansible inventory automatically (the VM is reached through jump hosts)
resource "local_file" "inventory" {
  filename        = "${path.module}/../ansible-playbooks/inventory-remote.ini"
  file_permission = "0644"
  content         = <<-EOF
    [webservers]
    ${var.vm_name} ansible_host=${local.vm_ip} ansible_user=ubuntu ansible_ssh_private_key_file=${pathexpand(var.ssh_private_key_path)} ansible_ssh_common_args='-J ${var.jump_hosts} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null'

    [webservers:vars]
    public_url=http://localhost:8088
  EOF
}

output "ip" {
  value = libvirt_domain.vm1.network_interface[0].addresses
}

output "nginx_tunnel" {
  value = "ssh -N -L 8088:${local.vm_ip}:8080 -J jump@168.113.195.7 student@10.10.0.17"
}
