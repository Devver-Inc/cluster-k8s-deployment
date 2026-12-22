terraform {
  required_version = ">= 1.10"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.73"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 4.0"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.52"
    }
  }

  backend "s3" {}
}

provider "vault" {
  address = var.vault_address

  auth_login {
    path = "auth/terraform-orgs/login"

    parameters = {
      role_id   = var.vault_role_id
      secret_id = var.vault_secret_id
    }
  }
}

provider "proxmox" {
  endpoint  = var.proxmox_url
  api_token = "${data.vault_kv_secret_v2.proxmox.data["token_id"]}=${data.vault_kv_secret_v2.proxmox.data["token_secret"]}"
  insecure  = true
}

# Identifiant unique du cluster = nom du dossier clusters/<org>-<env>/ — c'est
# lui que manipulent la CI, les noms d'auth/policies Vault et les noms de VM
# (le module l'appelle encore "org" par historique). org et env en sont déduits.
locals {
  cluster_id = var.cluster_id
  org        = regex("^(.+)-(prod|staging|dev)$", var.cluster_id)[0]
  env        = regex("^(.+)-(prod|staging|dev)$", var.cluster_id)[1]

  # Domaine du cluster (règle : voir variable cluster_domain).
  default_domain = local.org == "devver" ? (
    local.env == "prod" ? var.base_domain : "${local.env}.${var.base_domain}"
  ) : "${local.cluster_id}.${var.base_domain}"
  cluster_domain = var.cluster_domain != "" ? var.cluster_domain : local.default_domain
}

provider "cloudflare" {
  api_token = data.vault_kv_secret_v2.cloudflare.data["api_token"]
}

module "cluster" {
  source = "../module"

  org                       = local.cluster_id
  network_base              = var.network_base
  network_range_start       = var.network_range_start
  network_range_end         = var.network_range_end
  subnet_size               = var.subnet_size
  org_subnet_index          = { (local.cluster_id) = var.subnet_index }
  node_count                = var.node_count
  additional_workers_count  = var.additional_workers_count
  control_plane_schedulable = var.control_plane_schedulable
  tags                      = var.tags

  proxmox_node  = var.proxmox_node
  datastore_id  = var.datastore_id
  template_name = var.template_name

  master_cpu_cores = var.master_cpu_cores
  master_memory    = var.master_memory
  master_disk_size = var.master_disk_size

  master_os_datastore_id = var.master_os_datastore_id
  etcd_disk_size         = var.etcd_disk_size
  etcd_disk_datastore_id = var.etcd_disk_datastore_id
  disk_file_format       = var.disk_file_format

  worker_cpu_cores       = var.worker_cpu_cores
  worker_memory          = var.worker_memory
  worker_disk_size       = var.worker_disk_size
  worker_extra_disk_size = var.worker_extra_disk_size

  vm_user        = data.vault_kv_secret_v2.cluster_secrets.data["vm_user"]
  ssh_public_key = data.vault_kv_secret_v2.cluster_secrets.data["ssh_public_key"]
  vm_password    = data.vault_kv_secret_v2.cluster_secrets.data["vm_password"]

  # Passées à Ansible (inventaire) puis à l'Application racine d'ArgoCD.
  cluster_vars = {
    cluster_domain          = local.cluster_domain
    nfs_server              = var.nfs_server
    nfs_share               = var.nfs_share
    kubernetes_git_revision = var.kubernetes_git_revision
  }
}

output "cluster_nodes" {
  value = module.cluster.cluster_nodes
}

output "metallb_ip" {
  value = module.cluster.metallb_ip
}

# Inventaire Ansible, recalculé depuis le state : scripts/cluster-tf.sh
# <cluster> inventory l'écrit dans ansible/inventory-<cluster>.ini (non
# committé). La pipeline ne committe plus rien sur la branche pendant un run.
output "ansible_inventory" {
  value     = module.cluster.ansible_inventory
  sensitive = true
}
