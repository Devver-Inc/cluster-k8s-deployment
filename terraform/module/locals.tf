locals {
  # subnet_index : saisi dans clusters/<cluster>/cluster.tfvars, unicité entre
  # clusters vérifiée par scripts/check-clusters.sh (detect et CI).
  subnet_index = var.org_subnet_index[var.org]

  # Sous-plage dérivée de subnet_index — aucune borne saisie à la main par org.
  subnet_start = var.network_range_start + local.subnet_index * var.subnet_size
  subnet_end   = local.subnet_start + var.subnet_size - 1

  # Les 3 premières IP de la sous-plage sont réservées aux control planes
  # (1 aujourd'hui, 3 possibles plus tard) : les workers commencent toujours à
  # la 4e. Une IP (donc un VMID) de worker ne dépend pas de node_count, et
  # passer de 3 control planes à 1 ne déplace aucun worker.
  control_plane_slots = 3
  mixed_indices       = range(var.node_count)
  worker_only_indices = range(local.control_plane_slots, local.control_plane_slots + var.additional_workers_count)
  total_nodes         = var.node_count + var.additional_workers_count

  ip_for_index = { for idx in concat(local.mixed_indices, local.worker_only_indices) :
    idx => "${var.network_base}.${local.subnet_start + idx}"
  }

  mixed_nodes = { for idx in local.mixed_indices :
    "master-${idx + 1}" => {
      ip       = local.ip_for_index[idx]
      vmid     = tonumber("${split(".", local.ip_for_index[idx])[2]}${split(".", local.ip_for_index[idx])[3]}")
      hostname = "devver-k8s-${lower(var.org)}-mw-${idx + 1}"
    }
  }

  worker_only_nodes = { for i, idx in local.worker_only_indices :
    "worker-${i + 1}" => {
      ip       = local.ip_for_index[idx]
      vmid     = tonumber("${split(".", local.ip_for_index[idx])[2]}${split(".", local.ip_for_index[idx])[3]}")
      hostname = "devver-k8s-${lower(var.org)}-w-${i + 1}"
    }
  }

  all_nodes = merge(local.mixed_nodes, local.worker_only_nodes)

  master_os_datastore = var.master_os_datastore_id != "" ? var.master_os_datastore_id : var.datastore_id
  etcd_datastore      = var.etcd_disk_datastore_id != "" ? var.etcd_disk_datastore_id : local.master_os_datastore
  # Vide = le provider garde le format existant / celui de Proxmox (raw sur ZFS).
  disk_file_format = var.disk_file_format != "" ? var.disk_file_format : null

  # IP MetalLB = dernière IP de la sous-plage dérivée (jamais assignée à un noeud).
  metallb_ip      = "${var.network_base}.${local.subnet_end}"
  last_node_octet = local.subnet_start + (var.additional_workers_count > 0 ? local.control_plane_slots + var.additional_workers_count : var.node_count) - 1
}

check "nodes_fit_in_subnet" {
  assert {
    condition     = local.last_node_octet < local.subnet_end
    error_message = "Les workers (${var.additional_workers_count}, à partir de la ${local.control_plane_slots + 1}e IP) débordent sur l'IP MetalLB réservée en fin de sous-plage (.${local.subnet_end}) — réduire additional_workers_count ou augmenter subnet_size dans network.tfvars."
  }
}

check "subnet_within_global_range" {
  assert {
    condition     = local.subnet_end <= var.network_range_end
    error_message = "La sous-plage de l'org '${var.org}' (jusqu'à .${local.subnet_end}) déborde de la plage globale (jusqu'à .${var.network_range_end}) — vérifier subnet_index (cluster.tfvars) et subnet_size (network.tfvars)."
  }
}
