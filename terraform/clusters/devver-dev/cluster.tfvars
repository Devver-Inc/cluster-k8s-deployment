# Cluster devver-dev : SEUL fichier à écrire pour un cluster. Le code
# Terraform est commun (terraform/stack/), le nom du dossier donne
# l'identifiant <org>-<env> (org et env en sont déduits). Voir clusters/README.md.

subnet_index              = 0 # sous-plage réseau : 192.168.45.100 à .109 (unique, voir network.tfvars)
node_count                = 1 # control planes : 1 ou 3 (2 interdit, quorum etcd)
control_plane_schedulable = false
additional_workers_count  = 2 # workers (applications), IP à partir de .103
tags                      = ["devver", "dev"]

# Stockage : partage NFS DÉDIÉ à ce cluster, créé au préalable sur le NAS
# (accès NFS réservé aux IP des noeuds de ce cluster).
nfs_server = "10.1.10.5"
nfs_share  = "/volume1/NFS_K8S_DEVVER_DEV"

# Domaine du cluster (calculé, source de vérité pour ArgoCD et les apps) :
#   org devver : prod -> devver.app, staging -> staging.devver.app, dev -> dev.devver.app
#   autre org  : <org>-<env>.devver.app
# Terraform crée dans Cloudflare <domaine> et *.<domaine> en CNAME vers
# dns_target (supprimés au destroy). Prod : supprimer d'abord l'ancien
# enregistrement devver.app (sinon la création échoue).
# base_domain    = "devver.app"                  # zone Cloudflare
# cluster_domain = ""                            # surcharge (vide = règle)
# dns_records    = true
# dns_target     = "lb.lpv.vops.fr"

# Révision du repo Devver-Inc/kubernetes suivie par ArgoCD (défaut main ;
# une branche pendant les tests, un tag en prod).
kubernetes_git_revision = "main"

proxmox_node = "pve-01"
# Stockage (bench du 2026-12-08, homelab/bench-storage/RECAP.md) :
#   - control plane (système + etcd sur scsi1, 10 Go) : M2-PVE-DATA, le disque
#     le plus rapide en fsync ;
#   - workers et cloud-init : SSD-PVE-DATA.
datastore_id           = "SSD-PVE-DATA"
master_os_datastore_id = "M2-PVE-DATA"
etcd_disk_size         = 10
etcd_disk_datastore_id = "M2-PVE-DATA"
template_name          = "tpl-rocky10-cloudinit"

# Ressources personnalisables indépendamment par org/environnement (valeurs par
# défaut dans module/variables.tf si omises ici) :
# Control plane réservé au système (control_plane_schedulable = false) : petit.
master_cpu_cores = 2
master_memory    = 4096
master_disk_size = 40

worker_cpu_cores = 4
worker_memory    = 8192
worker_disk_size = 40
