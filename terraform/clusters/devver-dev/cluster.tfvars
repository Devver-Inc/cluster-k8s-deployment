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
# Stockage : tout sur le RAID 1 SSD du NAS (nfs-pve-prod-ssd, qcow2), comme
# le reste du homelab depuis la migration du 19-22/12/2026 (disques déplacés
# à chaud ; homelab/bench-storage/EXPORT-CONVERSATION.md). Sous charge, etcd
# y attend au pire ~70 ms, contre 13 à 17 s sur M2-PVE-DATA. SSD-PVE-DATA
# n'est plus qu'un SSD seul (PBS) : rien de K8s dessus.
datastore_id           = "nfs-pve-prod-ssd"
master_os_datastore_id = "nfs-pve-prod-ssd"
etcd_disk_size         = 10 # disque etcd à part (sa propre file IO), même datastore
etcd_disk_datastore_id = "nfs-pve-prod-ssd"
disk_file_format       = "qcow2" # format réel des disques sur le NAS
template_name          = "tpl-rocky10-cloudinit"

# Ressources personnalisables indépendamment par org/environnement (valeurs par
# défaut dans module/variables.tf si omises ici) :
# Control plane réservé au système (control_plane_schedulable = false) : petit.
master_cpu_cores = 2
master_memory    = 6144 # 4 Go saturé (~80 %) depuis la supervision (12-2026)
master_disk_size = 40

worker_cpu_cores = 4
worker_memory    = 10240
worker_disk_size = 40 # OS, RKE2 et images
# Disque applicatif monté sur /var/lib/kubelet (emptyDir : builds et caches
# des projets clients).
worker_extra_disk_size = 100
