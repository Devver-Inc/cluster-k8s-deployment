data "proxmox_virtual_environment_vms" "template" {
  node_name = var.proxmox_node
  tags      = []

  filter {
    name   = "name"
    values = [var.template_name]
  }
}

resource "proxmox_virtual_environment_vm" "mixed" {
  for_each = local.mixed_nodes

  name      = each.value.hostname
  node_name = var.proxmox_node
  vm_id     = each.value.vmid
  machine   = "q35"

  clone {
    vm_id        = data.proxmox_virtual_environment_vms.template.vms[0].vm_id
    full         = true
    datastore_id = var.datastore_id
  }

  cpu {
    cores = var.master_cpu_cores
    type  = "host"
  }

  memory {
    dedicated = var.master_memory
  }

  disk {
    datastore_id = local.master_os_datastore
    interface    = "scsi0"
    size         = var.master_disk_size
    discard      = "on"
    iothread     = true
    file_format  = local.disk_file_format
  }

  # Disque dédié à etcd : etcd ne fait plus la queue derrière les écritures
  # des pods (fsync sur son propre système de fichiers, sa propre file IO).
  # Formaté et monté par ansible/playbooks/tasks/etcd-disk.yml.
  dynamic "disk" {
    for_each = var.etcd_disk_size > 0 ? [1] : []
    content {
      datastore_id = local.etcd_datastore
      interface    = "scsi1"
      size         = var.etcd_disk_size
      discard      = "on"
      iothread     = true
      file_format  = local.disk_file_format
    }
  }

  network_device {
    bridge  = "vmbr1"
    model   = "virtio"
    vlan_id = 45
  }

  initialization {
    datastore_id = var.datastore_id

    dns {
      servers = ["1.1.1.1", "1.0.0.1"]
    }

    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = var.gateway
      }
    }

    user_account {
      username = var.vm_user
      keys     = [var.ssh_public_key]
      password = var.vm_password
    }
  }

  agent {
    enabled = true
  }

  tags = concat(var.tags, ["K8s", "master"])

  on_boot = true
  started = true

  # Dérive permanente sinon (constatée sur test-dev : chaque run de la CI
  # modifiait, donc redémarrait, toutes les VMs) :
  # - tags : Proxmox les renvoie triés et en minuscules ("K8s" -> "k8s").
  # - user_account : clé/mot de passe ne servent qu'au 1er boot (cloud-init) ;
  #   une valeur relue différemment (ex: saut de ligne final de la clé
  #   publique) ou changée ensuite dans Vault ne doit pas toucher une VM
  #   existante. Pour appliquer une nouvelle clé : recréer la VM.
  lifecycle {
    # clone : ne sert qu'à la création. Le template peut changer ou disparaître
    # (rocky9-cloud-template supprimé en 2026-12) sans toucher aux VM existantes.
    ignore_changes = [tags, initialization[0].user_account, clone]

    precondition {
      condition     = var.control_plane_schedulable || var.additional_workers_count > 0
      error_message = "Control plane réservé (control_plane_schedulable = false) : il faut au moins un worker (additional_workers_count >= 1), sinon aucune application ne peut tourner."
    }
  }
}

resource "proxmox_virtual_environment_vm" "worker_only" {
  for_each = local.worker_only_nodes

  name      = each.value.hostname
  node_name = var.proxmox_node
  vm_id     = each.value.vmid
  machine   = "q35"

  clone {
    vm_id        = data.proxmox_virtual_environment_vms.template.vms[0].vm_id
    full         = true
    datastore_id = var.datastore_id
  }

  cpu {
    cores = var.worker_cpu_cores
    type  = "host"
  }

  memory {
    dedicated = var.worker_memory
  }

  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    size         = var.worker_disk_size
    discard      = "on"
    iothread     = true
    file_format  = local.disk_file_format
  }

  dynamic "disk" {
    for_each = var.worker_extra_disk_size > 0 ? [1] : []
    content {
      datastore_id = var.datastore_id
      interface    = "scsi1"
      size         = var.worker_extra_disk_size
      discard      = "on"
      iothread     = true
      file_format  = local.disk_file_format
    }
  }

  network_device {
    bridge  = "vmbr1"
    model   = "virtio"
    vlan_id = 45
  }

  initialization {
    datastore_id = var.datastore_id

    dns {
      servers = ["1.1.1.1", "1.0.0.1"]
    }

    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = var.gateway
      }
    }

    user_account {
      username = var.vm_user
      keys     = [var.ssh_public_key]
      password = var.vm_password
    }
  }

  agent {
    enabled = true
  }

  tags = concat(var.tags, ["K8s", "worker"])

  on_boot = true
  started = true

  # Dérive permanente sinon (constatée sur test-dev : chaque run de la CI
  # modifiait, donc redémarrait, toutes les VMs) :
  # - tags : Proxmox les renvoie triés et en minuscules ("K8s" -> "k8s").
  # - user_account : clé/mot de passe ne servent qu'au 1er boot (cloud-init) ;
  #   une valeur relue différemment (ex: saut de ligne final de la clé
  #   publique) ou changée ensuite dans Vault ne doit pas toucher une VM
  #   existante. Pour appliquer une nouvelle clé : recréer la VM.
  lifecycle {
    # clone : ne sert qu'à la création. Le template peut changer ou disparaître
    # (rocky9-cloud-template supprimé en 2026-12) sans toucher aux VM existantes.
    ignore_changes = [tags, initialization[0].user_account, clone]
  }
}
