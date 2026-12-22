variable "org" {
  description = "Nom de l'organisation/environnement (ex: prod, preprod, orgaX)"
  type        = string
}

variable "network_base" {
  description = "Deux premiers octets du réseau /24 (ex: 192.168.45)"
  type        = string
  default     = "192.168.45"
}

variable "gateway" {
  description = "Gateway réseau des VMs"
  type        = string
  default     = "192.168.45.254"
}

variable "network_range_start" {
  description = "Début de la plage globale disponible pour tous les clusters (voir network.tfvars)"
  type        = number
}

variable "network_range_end" {
  description = "Fin de la plage globale disponible pour tous les clusters (voir network.tfvars)"
  type        = number
}

variable "subnet_size" {
  description = "Nombre d'IP réservées par org (noeuds + 1 IP MetalLB en dernière position), voir network.tfvars"
  type        = number
}

variable "org_subnet_index" {
  description = "{ org => subnet_index }. La stack n'y met que le cluster courant ; l'unicité entre clusters est vérifiée par scripts/check-clusters.sh."
  type        = map(number)

  validation {
    condition     = length(distinct(values(var.org_subnet_index))) == length(var.org_subnet_index)
    error_message = "Deux orgs partagent le même subnet_index dans org_subnet_index — corriger avant de continuer, une collision d'IP serait sinon possible."
  }
}

variable "node_count" {
  description = "Nombre de control planes (etcd + API Kubernetes) : 1 ou 3. Les applications tournent sur les workers (additional_workers_count), sauf si control_plane_schedulable = true."
  type        = number

  # 2 est refusé : avec 2 membres etcd, la perte d'un seul noeud fait perdre
  # le quorum — moins disponible qu'un seul control plane. Plus de 3 : pas
  # d'IP prévue (les 3 premières IP de la sous-plage leur sont réservées).
  validation {
    condition     = contains([1, 3], var.node_count)
    error_message = "node_count (control planes) doit valoir 1 ou 3. 2 est interdit (quorum etcd)."
  }
}

variable "control_plane_schedulable" {
  description = "true : les control planes font aussi tourner les applications (cluster de test sans worker). false : taint CriticalAddonsOnly, seuls les composants système y tournent, il faut au moins un worker."
  type        = bool
  default     = false
}

variable "additional_workers_count" {
  description = "Nombre de workers (applications), en plus des node_count control planes. Au plus subnet_size - 4 (3 IP réservées aux control planes, 1 à MetalLB)."
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags supplémentaires appliqués à toutes les VMs de ce cluster (en plus de org/K8s/role)"
  type        = list(string)
  default     = []
}

variable "proxmox_node" {
  description = "Nom du noeud Proxmox cible"
  type        = string
}

variable "datastore_id" {
  description = "Datastore Proxmox pour disques et cloud-init"
  type        = string
}

variable "template_name" {
  description = "Nom du template VM Proxmox à cloner"
  type        = string
  default     = "tpl-rocky10-cloudinit"
}

variable "master_cpu_cores" {
  description = "Nombre de coeurs CPU des control planes"
  type        = number
  default     = 4
}

variable "master_memory" {
  description = "RAM (Mo) des control planes"
  type        = number
  default     = 6144
}

variable "master_disk_size" {
  description = "Taille du disque système (Go) des control planes"
  type        = number
  default     = 40
}

variable "master_os_datastore_id" {
  description = "Datastore du disque système (scsi0) des masters. Vide = datastore_id. Le changer DÉPLACE le disque (pas de recréation de VM) ; le clone et le cloud-init restent sur datastore_id."
  type        = string
  default     = ""
}

variable "etcd_disk_size" {
  description = "Taille (Go) d'un disque dédié à etcd (scsi1) sur chaque master, monté sur /var/lib/rancher/rke2/server/db. 0 = pas de disque dédié (etcd sur le disque système)."
  type        = number
  default     = 0

  validation {
    condition     = var.etcd_disk_size == 0 || var.etcd_disk_size >= 5
    error_message = "etcd_disk_size : 0 (désactivé) ou >= 5 Go."
  }
}

variable "etcd_disk_datastore_id" {
  description = "Datastore du disque etcd. Vide = même datastore que le disque système."
  type        = string
  default     = ""
}

variable "disk_file_format" {
  description = "Format des disques des VMs (système, etcd, disque additionnel) : qcow2 sur un stockage NFS (nfs-pve-prod-ssd), raw sur ZFS. Vide = format choisi par le provider. Doit correspondre au format réel, sinon Terraform voit un écart."
  type        = string
  default     = ""

  validation {
    condition     = contains(["", "qcow2", "raw"], var.disk_file_format)
    error_message = "disk_file_format : \"\", \"qcow2\" ou \"raw\"."
  }
}

variable "worker_cpu_cores" {
  description = "Nombre de coeurs CPU pour les noeuds worker-only"
  type        = number
  default     = 4
}

variable "worker_memory" {
  description = "RAM (Mo) pour les noeuds worker-only"
  type        = number
  default     = 6144
}

variable "worker_disk_size" {
  description = "Taille du disque système (Go) pour les noeuds worker-only"
  type        = number
  default     = 40
}

variable "worker_extra_disk_size" {
  description = "Taille (Go) d'un disque additionnel (scsi1) sur chaque worker. 0 = aucun (défaut) : aucun playbook ne l'utilise, les volumes des applications sont sur le NAS."
  type        = number
  default     = 0
}

variable "vm_user" {
  description = "Utilisateur cloud-init des VMs (depuis Vault)"
  type        = string
  sensitive   = true
}

variable "ssh_public_key" {
  description = "Clé SSH publique injectée via cloud-init (depuis Vault)"
  type        = string
  sensitive   = true
}

variable "vm_password" {
  description = "Mot de passe cloud-init de l'utilisateur VM (depuis Vault) — permet une connexion en console Proxmox si besoin, en plus de SSH par clé."
  type        = string
  sensitive   = true
}

variable "cluster_vars" {
  description = "Variables supplémentaires du cluster, écrites telles quelles dans [k8s_cluster:vars] de l'inventaire Ansible (domaine, partage NFS, révision git du repo kubernetes… — voir clusters/_template/providers.tf)"
  type        = map(string)
  default     = {}
}
