# Modèle de cluster : SEUL fichier à écrire pour un nouveau cluster.
# Le plus simple : terraform/scripts/new-cluster.sh <org>-<env> (copie ce
# fichier et choisit le prochain subnet_index libre). Le nom du dossier
# clusters/<org>-<env>/ donne l'identifiant du cluster : org et env en sont
# déduits (env = prod, staging ou dev). Voir clusters/README.md.

subnet_index             = -1 # REMPLACÉ par new-cluster.sh : prochain index libre
node_count               = 1  # control planes : 1 ou 3 (2 interdit, quorum etcd)
additional_workers_count = 2  # workers (applications). 0 seulement avec control_plane_schedulable = true
# control_plane_schedulable = true # cluster de test sans worker : tout sur le control plane
tags = ["devver", "REPLACE_ME_ORG", "REPLACE_ME_ENV"]

# Stockage : partage NFS DÉDIÉ à ce cluster, créé au préalable sur le NAS
# (accès NFS réservé aux IP des noeuds de ce cluster). Nom EXACT du partage
# sur le NAS (convention : /volume1/NFS_K8S_<ORG>_<ENV>, en majuscules, "_").
nfs_server = "10.1.10.5"
nfs_share  = "/volume1/NFS_K8S_REPLACE_ME"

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

# Révision du repo Devver-Inc/kubernetes suivie par ArgoCD : main (ou un tag)
# en usage normal ; pendant un test, la branche testée (elle doit contenir le
# chart racine argocd/ — sinon ArgoCD ne déploie rien).
kubernetes_git_revision = "main"

proxmox_node = "pve-01"
# Stockage (bench du 13/12/2026, homelab/bench-storage/EXPORT-CONVERSATION.md) :
# tout sur le RAID 1 SSD du NAS, en qcow2. etcd garde son propre disque (sa
# propre file IO) ; sous charge, il y attend au pire ~70 ms, contre plusieurs
# secondes sur les SSD locaux (M2-PVE-DATA, SSD-PVE-DATA : à ne pas utiliser).
datastore_id           = "nfs-pve-prod-ssd"
master_os_datastore_id = "nfs-pve-prod-ssd"
etcd_disk_size         = 10
etcd_disk_datastore_id = "nfs-pve-prod-ssd"
disk_file_format       = "qcow2" # qcow2 sur NFS (raw sur un datastore ZFS)
template_name          = "tpl-rocky10-cloudinit"

# Ressources personnalisables indépendamment par org/environnement (valeurs par
# défaut dans module/variables.tf si omises ici).
# Control plane réservé au système : petit.
master_cpu_cores = 2
master_memory    = 6144 # 4 Go saturé (~80 %) depuis la supervision (12-2026)
master_disk_size = 40

# Workers : les applications (~11 GiB pour la stack devver).
worker_cpu_cores       = 4
worker_memory          = 10240
worker_disk_size       = 40  # OS, RKE2 et images
worker_extra_disk_size = 100 # /var/lib/kubelet : emptyDir (builds et caches des projets clients)
#
# Cluster de test sans worker (control_plane_schedulable = true,
# additional_workers_count = 0) : toute la stack sur le control plane, prévoir
# master_cpu_cores = 4 et master_memory = 10240.
