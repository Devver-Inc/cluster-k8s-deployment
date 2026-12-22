# Identifiant du cluster = nom de son dossier clusters/<org>-<env>/. Passé par
# scripts/cluster-tf.sh (-var cluster_id=...), jamais saisi dans cluster.tfvars :
# le nom du dossier ne peut pas diverger du cluster réellement déployé.
variable "cluster_id" {
  description = "Identifiant <org>-<env> du cluster (nom du dossier clusters/<org>-<env>/)"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?-(prod|staging|dev)$", var.cluster_id))
    error_message = "cluster_id doit être <org>-<env> en minuscules (a-z, 0-9, '-'), avec env = prod, staging ou dev : il sert de chemin Vault kubernetes-cluster/<org>/<env>/ et de nom de VM."
  }
}

variable "base_domain" {
  description = "Zone DNS Cloudflare des clusters (le token partagé n'a accès qu'à elle)"
  type        = string
  default     = "devver.app"
}

# Domaine du cluster — règle par défaut (locals de providers.tf) :
#   org devver : prod -> devver.app, staging -> staging.devver.app, dev -> dev.devver.app
#   autre org  : <org>-<env>.devver.app
# Source de vérité du domaine pour tout le reste (inventaire, ArgoCD, apps).
variable "cluster_domain" {
  description = "Surcharge du domaine du cluster (vide = règle par défaut). Doit être base_domain ou un de ses sous-domaines."
  type        = string
  default     = ""
}

variable "dns_records" {
  description = "Créer dans Cloudflare le CNAME du domaine du cluster et son wildcard (*.<domaine>) vers dns_target"
  type        = bool
  default     = true
}

variable "dns_target" {
  description = "Cible des CNAME du cluster : le reverse proxy frontal"
  type        = string
  default     = "lb.lpv.vops.fr"
}

variable "nfs_server" {
  description = "Serveur NFS (NAS) du stockage persistant du cluster"
  type        = string

  validation {
    condition     = can(regex("^[0-9]{1,3}(\\.[0-9]{1,3}){3}$", var.nfs_server)) || can(regex("^[a-z0-9.-]+$", var.nfs_server))
    error_message = "nfs_server doit être une IP ou un nom d'hôte."
  }
}

variable "nfs_share" {
  description = "Partage NFS DÉDIÉ à ce cluster (isolation : accès réservé aux IP de ses noeuds), à créer sur le NAS avant le déploiement — ex: /volume1/NFS_K8S_<ORG>_<ENV>"
  type        = string

  validation {
    condition     = startswith(var.nfs_share, "/") && var.nfs_share != "/volume1/NFS_K8S_DEVVER_PROD" && !strcontains(var.nfs_share, "REPLACE_ME")
    error_message = "nfs_share doit être un chemin absolu, propre à ce cluster (jamais le partage de la prod)."
  }
}

variable "kubernetes_git_revision" {
  description = "Révision (branche ou tag) du repo Devver-Inc/kubernetes que suit ArgoCD sur ce cluster"
  type        = string
  default     = "main"
}

variable "subnet_index" {
  description = "Index de la sous-plage réseau du cluster (0, 1, 2…), unique entre clusters : vérifié par scripts/check-clusters.sh (detect et CI). IP = network_base.(network_range_start + subnet_index × subnet_size + n)."
  type        = number

  validation {
    condition     = var.subnet_index >= 0 && floor(var.subnet_index) == var.subnet_index
    error_message = "subnet_index doit être un entier >= 0 (le template vaut -1 : à remplacer par le prochain index libre, voir scripts/new-cluster.sh)."
  }
}

variable "node_count" {
  description = "Nombre de control planes : 1 ou 3."
  type        = number
}

variable "control_plane_schedulable" {
  description = "true : les control planes font aussi tourner les applications. false (défaut) : réservés au système, au moins un worker requis."
  type        = bool
  default     = false
}

variable "additional_workers_count" {
  type    = number
  default = 0
}

variable "tags" {
  type    = list(string)
  default = []
}

variable "proxmox_node" {
  type = string
}

variable "datastore_id" {
  type = string
}

variable "template_name" {
  type    = string
  default = "tpl-rocky10-cloudinit"
}

variable "master_cpu_cores" {
  type    = number
  default = 4
}

variable "master_memory" {
  type    = number
  default = 6144
}

variable "master_disk_size" {
  type    = number
  default = 40
}

variable "master_os_datastore_id" {
  description = "Datastore du disque système des masters (vide = datastore_id). Le changer déplace le disque, sans recréer la VM."
  type        = string
  default     = ""
}

variable "etcd_disk_size" {
  description = "Disque dédié à etcd sur chaque master (Go). 0 = désactivé."
  type        = number
  default     = 0
}

variable "etcd_disk_datastore_id" {
  description = "Datastore du disque etcd (vide = même que le disque système)."
  type        = string
  default     = ""
}

variable "disk_file_format" {
  description = "Format des disques : qcow2 sur NFS, raw sur ZFS, vide = choix du provider."
  type        = string
  default     = ""
}

variable "worker_cpu_cores" {
  type    = number
  default = 4
}

variable "worker_memory" {
  type    = number
  default = 6144
}

variable "worker_disk_size" {
  type    = number
  default = 40
}

variable "worker_extra_disk_size" {
  description = "Disque additionnel (Go) sur chaque worker. 0 = aucun (aucun playbook ne l'utilise)."
  type        = number
  default     = 0
}

# Plage réseau commune à tous les clusters : terraform/network.tfvars
variable "network_base" {
  type = string
}

variable "network_range_start" {
  type = number
}

variable "network_range_end" {
  type = number
}

variable "subnet_size" {
  type = number
}

variable "vault_address" {
  type    = string
  default = "https://vault.devver.app"
}

variable "vault_role_id" {
  description = "Role ID AppRole (fourni par vault/)"
  type        = string
  sensitive   = true
}

variable "vault_secret_id" {
  description = "Secret ID AppRole (vault write -f auth/terraform-orgs/role/terraform-<org>-<env>/secret-id)"
  type        = string
  sensitive   = true
}

variable "proxmox_url" {
  type    = string
  default = "https://10.1.5.3:8006/"
}
