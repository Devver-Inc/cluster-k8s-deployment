# cluster-k8s-deployment

Provisionnement et déploiement de clusters Kubernetes (RKE2) sur une
infrastructure Proxmox on-prem, pour plusieurs organisations/environnements,
piloté par Terraform + Ansible et automatisé via des pipelines CI sur runner
self-hosted.

## Vue d'ensemble

Un cluster = **un fichier**, `terraform/clusters/<org>-<env>/cluster.tfvars`
(créé par `terraform/scripts/new-cluster.sh`). Tout le reste (code Terraform,
playbooks) est commun.

Deux workflows GitHub Actions :

- **`CI`** ([`ci.yml`](.github/workflows/ci.yml)), sur chaque PR vers `main` :
  `terraform fmt`/`validate`, cohérence des dossiers de clusters
  (`check-clusters.sh`), actionlint et shellcheck. Aucun accès à
  l'infrastructure.
- **`Provision cluster`** ([`provision-cluster.yml`](.github/workflows/provision-cluster.yml)),
  sur le runner self-hosted :
  - **au push sur `main`** (clusters, code Terraform commun, scripts,
    `ansible/`) : crée la structure Vault d'un nouveau cluster, ajoute ou
    retire des workers (drain avant destruction), détruit un cluster dont le
    dossier a disparu. Jamais de création de VM sur un push ;
  - **en lancement manuel** (`plan`, `create`, `configure`, `argocd`,
    `destroy`) : création d'un cluster, mise à jour sur place, relance
    d'Ansible, destruction.

L'action est déduite d'un vrai `terraform plan`, pas d'un diff de commits.
Un seul run à la fois, sur le commit qui l'a déclenché ; chaque apply
applique un plan sauvegardé et vérifié (`plan-guard.sh` : aucune VM
supprimée ou recréée, sauf un worker retiré après son drain). La pipeline ne
pousse rien sur le repo.

Procédures : [`terraform/clusters/README.md`](terraform/clusters/README.md)
(créer, modifier, supprimer), [`terraform/DEPLOY.md`](terraform/DEPLOY.md)
(pipeline, amorçage, cas particuliers), [`ansible/README.md`](ansible/README.md)
(playbooks).

## Composants

| Composant | Rôle |
|---|---|
| **Terraform** | Décrit et provisionne les VMs Proxmox (masters + workers RKE2), l'allocation IP, la structure Vault. |
| **Proxmox** | Hyperviseur on-prem qui héberge les VMs des clusters. |
| **HashiCorp Vault** | Source unique des secrets (credentials Proxmox, backend B2, SSH/login VM par organisation) — jamais de secret en clair dans le repo. |
| **Backblaze B2** | Stockage du `state` Terraform (backend compatible S3), un fichier par module (`vault/`, puis `clusters/<org>-<env>/terraform.tfstate` par cluster). Pas de verrou : B2 ne le permet pas, la pipeline sérialise les runs. |
| **GitHub Actions** | `CI` (contrôles des PR, runners GitHub) et `Provision cluster` (runner self-hosted on-prem : structure Vault, infra Proxmox, configuration Ansible). |
| **Ansible** | Configuration des VMs : RKE2, branchement Vault, bootstrap ArgoCD, routes du reverse proxy frontal. Inventaire relu dans le state Terraform. |

## Structure du repo

```
.
├── .github/
│   ├── workflows/            # ci.yml (contrôles des PR), provision-cluster.yml (Vault + Proxmox + Ansible), build-ansible-image.yml
│   └── actions/setup-terraform/  # installe Terraform sur le runner self-hosted (sans unzip)
├── runner-images/
│   └── ansible/              # Dockerfile de l'image du job Ansible, taguée par l'empreinte de son contenu (voir ansible/README.md#isolation)
├── terraform/
│   ├── README.md            # documentation technique détaillée (le "pourquoi")
│   ├── DEPLOY.md            # procédure pas-à-pas, manuelle ET pipeline (le "comment")
│   ├── backend.hcl          # backend B2 commun (clé du state par cluster)
│   ├── network.tfvars       # plage IP commune
│   ├── login.sh             # helper d'authentification Vault pour l'usage local
│   ├── stack/                # code Terraform commun à tous les clusters
│   ├── module/               # module Terraform réutilisable (VMs RKE2, allocation IP, inventaire Ansible)
│   ├── vault/                # structure Vault (mount, policies, secrets par org) en Terraform
│   ├── clusters/
│   │   ├── README.md           # créer, modifier, supprimer un cluster
│   │   ├── _template/          # modèle du fichier de cluster
│   │   └── <org>-<env>/        # UN fichier par cluster : cluster.tfvars
│   └── scripts/               # cluster-tf.sh (point d'entrée Terraform), new-cluster.sh, scripts de la pipeline
└── ansible/                  # playbooks 01 à 07 : RKE2, Vault, ArgoCD, frontal (voir ansible/README.md)
```

## Pour commencer

- **Comprendre l'architecture** (allocation IP, convention Vault, pourquoi
  chaque mécanisme existe) → [`terraform/README.md`](terraform/README.md).
- **Déployer un cluster** (procédure manuelle pas-à-pas, ou setup de la
  pipeline CI) → [`terraform/DEPLOY.md`](terraform/DEPLOY.md).
- **Créer, modifier ou supprimer un cluster** →
  [`terraform/clusters/README.md`](terraform/clusters/README.md) :
  `terraform/scripts/new-cluster.sh <org>-<env>`, un seul fichier à relire.

## Principes de conception

- **Un seul point d'entrée côté admin** : toute l'opération (créer, modifier,
  supprimer un cluster) passe par `terraform/clusters/`. La pipeline déduit
  automatiquement l'action à mener.
- **Vault comme source unique de secrets** : aucun credential (Proxmox, B2,
  SSH, mot de passe VM) n'est jamais commité ni codé en dur — voir la
  [convention Vault](terraform/README.md#convention-vault) pour le détail des
  chemins et de ce que Terraform écrit ou lit seulement.
- **Validation humaine avant toute action sensible** : la structure Vault
  d'un nouveau cluster est créée automatiquement, avec des valeurs à
  remplacer ; la création des VM n'a lieu qu'au lancement manuel
  `action=create`, une fois les vrais secrets (`vm_password`, clés SSH)
  saisis dans Vault. Sur un push, la revue de la PR tient lieu de
  validation, complétée par `plan-guard.sh` (aucune VM supprimée ou recréée
  hors retrait d'un worker) et par le drain du worker, qui arrête tout s'il
  bloque.
- **Isolation par organisation** : chaque cluster a son propre state Terraform,
  sa propre plage IP, ses propres secrets — la panne ou la modification d'un
  cluster n'affecte jamais les autres.
