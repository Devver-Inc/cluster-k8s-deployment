# Template de cluster — copier ce dossier vers clusters/<org>-<env>/, puis :
# 1. Remplacer REPLACE_ME_ORG / REPLACE_ME_ENV (ici et backend.hcl) par le vrai nom d'org et l'env.
# 2. Ajouter <org>-<env> à org_subnet_index dans ../../ip-plan.auto.tfvars (prochain index libre).
# 3. Recréer le symlink : ln -s ../../ip-plan.auto.tfvars ip-plan.auto.tfvars
# 4. Ajuster node_count/tags/ressources ci-dessous selon le besoin réel du cluster.
# subnet_index n'est PAS défini ici : lu automatiquement depuis org_subnet_index["<org>-<env>"].
#
# Le nom du dossier DOIT être "<org>-<env>" : c'est l'identifiant de cluster
# utilisé par la CI (scripts/list-orgs.sh), les noms de VM, devver-infra-deployment/<org>-<env>
# et la structure Vault Kubernetes (terraform/vault/k8s-secrets.tf).

org                      = "REPLACE_ME_ORG"
env                      = "REPLACE_ME_ENV" # prod | staging | dev
node_count               = 1                # control planes : 1 ou 3 (2 interdit, quorum etcd)
additional_workers_count = 2                # workers (applications). 0 seulement avec control_plane_schedulable = true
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
# Stockage (bench du 2026-12-08, homelab/bench-storage/RECAP.md) : etcd est
# très sensible à la latence de fsync, il a son propre disque sur le stockage
# le plus rapide, comme le système du control plane ; workers et cloud-init
# sur SSD-PVE-DATA.
datastore_id           = "SSD-PVE-DATA"
master_os_datastore_id = "M2-PVE-DATA" # système du control plane, avec etcd
etcd_disk_size         = 10
etcd_disk_datastore_id = "M2-PVE-DATA"
template_name          = "tpl-rocky10-cloudinit"

# Ressources personnalisables indépendamment par org/environnement (valeurs par
# défaut dans module/variables.tf si omises ici).
# Control plane réservé au système : petit.
master_cpu_cores = 2
master_memory    = 4096
master_disk_size = 40

# Workers : les applications (~11 GiB pour la stack devver).
worker_cpu_cores = 4
worker_memory    = 8192
worker_disk_size = 40
# worker_extra_disk_size = 0 # disque additionnel, aucun playbook ne l'utilise
#
# Cluster de test sans worker (control_plane_schedulable = true,
# additional_workers_count = 0) : toute la stack sur le control plane, prévoir
# master_cpu_cores = 4 et master_memory = 10240.
