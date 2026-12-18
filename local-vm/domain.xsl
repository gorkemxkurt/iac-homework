<?xml version="1.0"?>
<!-- Terraform'un ürettiği domain XML'ini macOS'a uyarlar:
     * QEMU user-mode (SLIRP) ağı + host port yönlendirme ekler
     * macOS QEMU'sunda olmayan SPICE grafik/ses aygıtlarını kaldırır
     * aarch64 "virt" makinesinde IDE yok: cloud-init CD'sini SCSI veriyoluna taşır
     * HVF yalnızca GICv3 kesme denetleyicisini destekler -->
<xsl:stylesheet version="1.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:qemu="http://libvirt.org/schemas/domain/qemu/1.0">
  <xsl:output omit-xml-declaration="yes" indent="yes"/>

  <xsl:template match="node()|@*">
    <xsl:copy>
      <xsl:apply-templates select="node()|@*"/>
    </xsl:copy>
  </xsl:template>

  <xsl:template match="/domain/features"/>

  <xsl:template match="/domain/devices/graphics"/>
  <xsl:template match="/domain/devices/video"/>
  <xsl:template match="/domain/devices/channel[@type='spicevmc']"/>

  <xsl:template match="/domain/devices/disk[@device='cdrom']/target/@bus">
    <xsl:attribute name="bus">scsi</xsl:attribute>
  </xsl:template>
  <xsl:template match="/domain/devices/disk[@device='cdrom']/target/@dev">
    <xsl:attribute name="dev">sda</xsl:attribute>
  </xsl:template>

  <xsl:template match="/domain/devices">
    <xsl:copy>
      <xsl:apply-templates select="node()|@*"/>
      <controller type="scsi" model="virtio-scsi"/>
    </xsl:copy>
  </xsl:template>

  <xsl:template match="/domain">
    <xsl:copy>
      <xsl:apply-templates select="node()|@*"/>
      <features>
        <acpi/>
        <gic version="3"/>
      </features>
      <qemu:commandline>
        <qemu:arg value="-netdev"/>
        <qemu:arg value="user,id=net0,hostfwd=tcp:127.0.0.1:${ssh_port}-:22,hostfwd=tcp:127.0.0.1:${http_port}-:8080"/>
        <qemu:arg value="-device"/>
        <qemu:arg value="virtio-net-pci,netdev=net0,bus=pcie.0,addr=0x1e"/>
      </qemu:commandline>
    </xsl:copy>
  </xsl:template>
</xsl:stylesheet>
