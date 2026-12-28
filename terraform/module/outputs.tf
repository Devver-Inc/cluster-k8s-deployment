# L'inventaire était un fichier local (local_file) écrit sur le runner puis
# committé. Il est retiré du state au prochain apply, sans toucher au
# fichier : ce n'est plus qu'une sortie (ansible_inventory ci-dessous).
removed {
  from = local_file.ansible_inventory

  lifecycle {
    destroy = false
  }
}

# Inventaire Ansible du cluster, en sortie plutôt qu'en fichier local : il se
# relit depuis le state à tout moment (terraform output), sans commit.
output "ansible_inventory" {
  description = "Inventaire Ansible du cluster (contenu INI)"
  # vm_user vient de Vault (valeur sensible) : terraform output -raw l'affiche quand même.
  sensitive = true
  value = templatefile("${path.module}/inventory.tpl", {
    org               = var.org
    vm_user           = var.vm_user
    mixed_nodes       = local.mixed_nodes
    worker_only_nodes = local.worker_only_nodes
    metallb_ip        = local.metallb_ip
    cluster_vars = merge(var.cluster_vars, {
      etcd_disk                 = tostring(var.etcd_disk_size > 0)
      data_disk                 = tostring(var.worker_extra_disk_size > 0)
      control_plane_schedulable = tostring(var.control_plane_schedulable)
    })
  })
}

output "cluster_nodes" {
  description = "Map complète des noeuds (ip, vmid, hostname) du cluster"
  value       = local.all_nodes
}

output "metallb_ip" {
  description = "IP réservée pour MetalLB (dernière IP de la sous-plage de l'org)"
  value       = local.metallb_ip
}

